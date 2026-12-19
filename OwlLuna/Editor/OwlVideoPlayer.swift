import SwiftUI
import UIKit
import AVFoundation
import WebKit

/// What the floating player should play. Built by OwlNotebookVideo from a source.
enum OwlPlaybackTarget: Equatable, Sendable {
    case local(URL)
    case direct(URL)
    case bilibili(bvid: String, episode: Int)
    /// index is the 1-based playlist position.
    case youtube(videoID: String, playlistID: String?, index: Int)

    var episode: Int? {
        switch self {
        case .bilibili(_, let episode): return episode
        case .youtube(_, let playlist, let index): return playlist == nil ? nil : index
        case .local, .direct: return nil
        }
    }
}

/// Playback engine for the floating window.
///
/// Bilibili plays in the app's own AVPlayer: the plain-MP4 (html5) form of
/// the part is fetched via the public playurl API and played natively, so
/// no Bilibili built-in player UI ever appears (Cynthia's explicit ask).
/// Anonymous html5 tops out at 720p; login/region/copyright-restricted
/// videos may refuse and surface an error instead. YouTube still uses its
/// IFrame embed in a WKWebView (no native route exists for it).
@MainActor
final class OwlVideoPlayback: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var isOpen = false
    @Published private(set) var ready = false
    @Published private(set) var error: String?
    @Published private(set) var isWeb = false
    @Published private(set) var playing = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double?
    @Published private(set) var rate: Double = 1
    @Published private(set) var isSeeking = false
    @Published private(set) var title = ""
    /// Play was requested but the page still isn't playing: show a big play button.
    @Published private(set) var needsTapToPlay = false
    /// Current part (Bilibili) or playlist position (YouTube), 1-based.
    @Published private(set) var episode: Int?
    /// Playlist length reported by the YouTube player, when known.
    @Published private(set) var playlistTotal: Int?
    /// Video id currently loaded in the YouTube player (changes within a playlist).
    @Published private(set) var webVideoID: String?
    /// Why the last 截图 attempt failed, in plain words, for the alert.
    private(set) var lastCaptureDiagnostic: String?

    let localPlayer = AVQueuePlayer()
    fileprivate var webView: WKWebView?

    private enum Kind { case av, bilibili, youtube }
    private var kind: Kind = .av
    private var target: OwlPlaybackTarget?
    private var loadToken = UUID()
    private var openDate = Date()
    private var everReady = false
    private var ended = false

    private var pendingSeek: Double?
    private var seekApplied = false
    private var seekRequestedAt = Date()
    private var seekReloaded = false

    private var playIntent = false
    private var playAttempts = 0
    private var lastPlayAttempt: Date?

    private var usedFallbackPage = false
    private var applyingSeek = false

    /// Native Bilibili playback: MP4 segments (usually one) queued in order,
    /// with durations for position/seek mapping across segments.
    private var segments: [(url: URL, seconds: Double)] = []
    private var segmentItems: [AVPlayerItem] = []

    /// AVURLAsset option key for custom HTTP headers (Referer for the
    /// Bilibili CDN). Not exposed as a public Swift symbol, hence the literal.
    private static let httpHeaderFieldsKey = "AVURLAssetHTTPHeaderFieldsKey"

    private static let safariUA =
        "Mozilla/5.0 (iPad; CPU OS 16_6 like Mac OS X) AppleWebKit/605.1.15 " +
        "(KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1"

    // MARK: Open / close

    func open(target: OwlPlaybackTarget, title: String, at seconds: Double? = nil, autoplay: Bool = true) {
        // Switching parts (or videos) of the same web kind reuses the mounted
        // WKWebView and just loads the new page in it. Recreating the view
        // left the old, blanked web view on screen (white screen, player
        // never detected) because SwiftUI does not remake the representable.
        let newKind: Kind
        switch target {
        case .local, .direct, .bilibili: newKind = .av
        case .youtube: newKind = .youtube
        }
        // Keep the chosen speed across episode switches.
        let keptRate = isOpen ? rate : 1
        let reuseWeb = isOpen && isWeb && webView != nil && kind == newKind && newKind != .av
        if reuseWeb {
            loadToken = UUID()
            ready = false
            everReady = false
            ended = false
            playing = false
            position = 0
            duration = nil
            error = nil
            needsTapToPlay = false
            pendingSeek = nil
            seekApplied = false
            seekReloaded = false
            isSeeking = false
            playAttempts = 0
            lastPlayAttempt = nil
            usedFallbackPage = false
            playlistTotal = nil
            webVideoID = nil
            lastCaptureDiagnostic = nil
        } else {
            close()
        }
        self.target = target
        self.title = title
        episode = target.episode
        isOpen = true
        openDate = .now
        playIntent = autoplay
        if let seconds, seconds.isFinite, seconds > 0, seconds <= 315_360_000 {
            pendingSeek = seconds
            isSeeking = true
            seekRequestedAt = .now
        }
        rate = keptRate
        switch target {
        case .local(let url), .direct(let url):
            kind = .av
            localPlayer.removeAllItems()
            localPlayer.insert(AVPlayerItem(url: url), after: nil)
            if autoplay, pendingSeek == nil { localPlayer.playImmediately(atRate: Float(rate)) }
        case .bilibili:
            kind = .bilibili
            if reuseWeb { loadWebPage(startAt: pendingSeek) } else { openWeb() }
        case .youtube:
            kind = .youtube
            if reuseWeb { loadWebPage(startAt: pendingSeek) } else { openWeb() }
        }
    }

    private func openWeb() {
        guard target != nil else { return }
        isWeb = true
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false
        // Opening is always a direct result of Cynthia tapping play / a
        // timestamp chip, so allow the page to start playing.
        config.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.scrollView.bounces = false
        view.scrollView.isScrollEnabled = false
        view.allowsBackForwardNavigationGestures = false
        view.backgroundColor = .black
        view.customUserAgent = Self.safariUA
        webView = view
        loadWebPage(startAt: pendingSeek)
    }

    /// Fetch the part's plain-MP4 form and queue it in the app player.
    /// No web view, no Bilibili player chrome.
    private func loadBilibiliNative(bvid: String, episode: Int, token: UUID) async {
        do {
            let cid = try await OwlVideoNet.bilibiliCID(bvid: bvid, episode: episode)
            let play = try await OwlVideoNet.bilibiliPlayURL(bvid: bvid, cid: cid)
            guard token == loadToken, isOpen else { return }
            segments = play.segments
            segmentItems = segments.map { segment in
                AVPlayerItem(asset: AVURLAsset(url: segment.url, options: [
                    Self.httpHeaderFieldsKey: [
                        "Referer": "https://www.bilibili.com/",
                        "User-Agent": Self.safariUA
                    ]
                ]))
            }
            let total = segments.reduce(0) { $0 + $1.seconds }
            if total > 0 { duration = total }
            localPlayer.removeAllItems()
            for item in segmentItems { localPlayer.insert(item, after: nil) }
            if pendingSeek != nil {
                await applyPendingSeek()
            } else if playIntent {
                localPlayer.playImmediately(atRate: Float(rate))
            }
        } catch {
            guard token == loadToken, isOpen else { return }
            let detail = (error as? OwlVideoInputError)?.errorDescription
                ?? error.localizedDescription
            self.error = "这个视频没法用软件自带的播放器播放。\(detail) 可能是需要登录、地区或版权限制的视频。"
        }
    }

    /// Offset of a segment's start within the whole part.
    private func segmentStart(_ index: Int) -> Double {
        segments.prefix(index).reduce(0) { $0 + $1.seconds }
    }

    /// Current position across segments, or nil when not native-segmented.
    private func segmentedPosition() -> Double? {
        guard !segments.isEmpty, let item = localPlayer.currentItem,
              let index = segmentItems.firstIndex(where: { $0 === item }) else { return nil }
        let within = localPlayer.currentTime().seconds
        guard within.isFinite, within >= 0 else { return nil }
        return segmentStart(index) + within
    }

    /// Seek within the queued segments, rebuilding the queue tail when the
    /// target lands in a different segment.
    private func seekSegmented(to seconds: Double) async -> Bool {
        guard !segments.isEmpty else { return false }
        var index = segments.count - 1
        var offset = max(0, seconds - segmentStart(index))
        for i in segments.indices {
            let length = segments[i].seconds
            if length <= 0 || seconds < segmentStart(i) + length {
                index = i
                offset = max(0, seconds - segmentStart(i))
                break
            }
        }
        if localPlayer.currentItem !== segmentItems[index] {
            let tail = segments[index...].map { segment in
                AVPlayerItem(asset: AVURLAsset(url: segment.url, options: [
                    Self.httpHeaderFieldsKey: [
                        "Referer": "https://www.bilibili.com/",
                        "User-Agent": Self.safariUA
                    ]
                ]))
            }
            segmentItems.replaceSubrange(index..., with: tail)
            localPlayer.removeAllItems()
            for item in tail { localPlayer.insert(item, after: nil) }
        }
        let time = CMTime(seconds: offset, preferredTimescale: 600)
        return await withCheckedContinuation { cont in
            localPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) {
                cont.resume(returning: $0)
            }
        }
    }

    func updateTitle(_ newTitle: String) {
        if isOpen, !newTitle.isEmpty { title = newTitle }
    }

    func close() {
        loadToken = UUID()
        localPlayer.pause()
        localPlayer.removeAllItems()
        segments = []
        segmentItems = []
        if let view = webView {
            view.navigationDelegate = nil
            view.stopLoading()
            view.loadHTMLString("", baseURL: nil)
        }
        webView = nil
        target = nil
        kind = .av
        isOpen = false
        isWeb = false
        ready = false
        everReady = false
        ended = false
        playing = false
        position = 0
        duration = nil
        rate = 1
        title = ""
        error = nil
        needsTapToPlay = false
        episode = nil
        playlistTotal = nil
        webVideoID = nil
        pendingSeek = nil
        seekApplied = false
        seekReloaded = false
        isSeeking = false
        playIntent = false
        playAttempts = 0
        lastPlayAttempt = nil
        usedFallbackPage = false
        lastCaptureDiagnostic = nil
    }

    // MARK: Web page loading

    private func loadWebPage(startAt seconds: Double?) {
        guard let view = webView, let target else { return }
        let start = seconds.map { Int($0.rounded()) } ?? 0
        switch target {
        case .bilibili(let bvid, let episode):
            let url = usedFallbackPage
                ? Self.bilibiliPageURL(bvid: bvid, episode: episode, start: start)
                : Self.bilibiliEmbedURL(bvid: bvid, episode: episode, start: start, autoplay: playIntent)
            view.load(URLRequest(url: url))
        case .youtube(let videoID, let playlistID, let index):
            // YouTube's own watch page: the built-in player with all its
            // features, and no embed restriction ("owner has disabled
            // playback on other websites" never applies here).
            view.load(URLRequest(url: Self.youtubeWatchURL(
                videoID: videoID, playlistID: playlistID, index: index, start: start)))
        case .local, .direct:
            break
        }
    }

    static func bilibiliEmbedURL(bvid: String, episode: Int, start: Int, autoplay: Bool) -> URL {
        var info = URLComponents()
        info.scheme = "https"
        info.host = "player.bilibili.com"
        info.path = "/player.html"
        var items = [
            URLQueryItem(name: "bvid", value: bvid),
            URLQueryItem(name: "page", value: String(episode)),
            URLQueryItem(name: "high_quality", value: "1"),
            URLQueryItem(name: "danmaku", value: "1"),
            URLQueryItem(name: "autoplay", value: autoplay ? "1" : "0")
        ]
        if start > 0 { items.append(URLQueryItem(name: "t", value: String(start))) }
        info.queryItems = items
        return info.url!
    }

    static func bilibiliPageURL(bvid: String, episode: Int, start: Int) -> URL {
        var info = URLComponents()
        info.scheme = "https"
        info.host = "www.bilibili.com"
        info.path = "/video/\(bvid)/"
        var items = [URLQueryItem(name: "p", value: String(episode))]
        if start > 0 { items.append(URLQueryItem(name: "t", value: String(start))) }
        info.queryItems = items
        return info.url!
    }

    static func youtubeWatchURL(videoID: String, playlistID: String?,
                                index: Int, start: Int) -> URL {
        var info = URLComponents()
        info.scheme = "https"
        info.host = "m.youtube.com"
        info.path = "/watch"
        var items = [URLQueryItem(name: "v", value: videoID)]
        if let playlistID {
            items.append(URLQueryItem(name: "list", value: playlistID))
            items.append(URLQueryItem(name: "index", value: String(max(1, index))))
        }
        if start > 0 { items.append(URLQueryItem(name: "t", value: "\(start)s")) }
        info.queryItems = items
        return info.url!
    }

    /// Embed never produced a controllable player: try the normal video page.
    private func switchToFallbackPage() {
        guard kind == .bilibili, !usedFallbackPage, isOpen else { return }
        usedFallbackPage = true
        openDate = .now
        seekReloaded = true
        error = nil
        loadWebPage(startAt: pendingSeek)
    }

    // MARK: Transport controls

    func togglePlay() {
        guard isOpen else { return }
        if playing {
            playIntent = false
            needsTapToPlay = false
            if isWeb { Task { _ = await run(bili: "v.pause(); return true", yt: "v.pause(); return true") } }
            else { localPlayer.pause() }
            playing = false
        } else {
            playIntent = true
            needsTapToPlay = false
            playAttempts = 0
            lastPlayAttempt = nil
            if ended, !isWeb {
                ended = false
                seek(to: 0)
                return
            }
            ended = false
            if isWeb { Task { await attemptPlay() } }
            else { localPlayer.playImmediately(atRate: Float(rate)) }
        }
    }

    private func attemptPlay() async {
        playAttempts += 1
        lastPlayAttempt = .now
        _ = await run(bili: "v.play().catch(() => {}); return true",
                      yt: """
                      const b = document.querySelector('.ytp-large-play-button, button[aria-label^="Play"], button[aria-label^="播放"]');
                      if (b) b.click();
                      v.play().catch(() => {}); return true
                      """)
    }

    /// Click whatever the built-in player shows at that point, so its
    /// own play button and menus work under our gesture surface.
    func tapWeb(at point: CGPoint) {
        guard isWeb else { return }
        let x = Double(point.x), y = Double(point.y)
        Task {
            _ = await run(bili: "const e = document.elementFromPoint(\(x), \(y)); if (e) e.click(); return true",
                          yt: "const e = document.elementFromPoint(\(x), \(y)); if (e) e.click(); return true")
        }
    }

    func setRate(_ speed: Double) {
        guard [0.5, 0.75, 1, 1.25, 1.5, 2].contains(speed) else { return }
        rate = speed
        if isWeb {
            Task { _ = await run(bili: "v.playbackRate = \(speed); return true",
                                 yt: "v.playbackRate = \(speed); return true") }
        } else if playing {
            localPlayer.rate = Float(speed)
        }
    }

    /// 0...1, for the right-edge vertical swipe.
    @Published private(set) var volume: Double = 1

    func setVolume(_ value: Double) {
        volume = min(max(value, 0), 1)
        if isWeb {
            let v = volume
            Task { _ = await run(bili: "v.volume = \(v); v.muted = \(v == 0); return true",
                                 yt: "v.volume = \(v); v.muted = \(v == 0); return true") }
        } else {
            localPlayer.volume = Float(volume)
        }
    }

    func jump(by delta: Double) {
        guard delta.isFinite, isOpen else { return }
        seek(to: (pendingSeek ?? position) + delta)
    }

    func seek(to seconds: Double) {
        guard isOpen, seconds.isFinite else { return }
        let clamped = min(max(seconds, 0), duration ?? 315_360_000)
        pendingSeek = clamped
        seekApplied = false
        seekReloaded = false
        seekRequestedAt = .now
        isSeeking = true
        position = clamped
        Task { await applyPendingSeek() }
    }

    /// Freshest position we can get; while a seek is in flight the target is
    /// the honest answer for 记时间点.
    func currentTime() async -> Double? {
        guard isOpen else { return nil }
        if let pendingSeek { return pendingSeek }
        if isWeb {
            if let seconds = await run(
                bili: "return v.readyState >= 1 && Number.isFinite(v.currentTime) ? v.currentTime : null",
                yt: "return v.readyState >= 1 && Number.isFinite(v.currentTime) ? v.currentTime : null") as? Double,
               seconds.isFinite, seconds >= 0 {
                return seconds
            }
            return ready ? position : nil
        }
        guard localPlayer.currentItem?.status == .readyToPlay else { return nil }
        if let segmented = segmentedPosition() { return segmented }
        let seconds = localPlayer.currentTime().seconds
        return seconds.isFinite && seconds >= 0 ? seconds : nil
    }

    // MARK: Screenshot

    /// A still frame for 截图到笔记页.
    ///
    /// Bilibili's web player renders video on a hardware surface, so a
    /// WKWebView snapshot comes back black (confirmed on device). Routes,
    /// best first:
    /// 1. Canvas drawImage of the page's <video> — exact frame, but the
    ///    canvas is usually tainted by the cross-origin stream.
    /// 2. The plain-MP4 (html5) form of the same part via the public
    ///    playurl API, frame-extracted natively with AVFoundation. This is
    ///    the route expected to work: 720p, exact second.
    /// 3. WKWebView snapshot cropped to the video area (in case a future
    ///    player renders in software).
    /// 4. Bilibili's progress-bar preview tile nearest the moment —
    ///    only ~160×90, blurry, but a real frame.
    /// Bilibili now plays natively, so route 0 is the playing asset itself.
    /// Local/direct media uses its own asset; YouTube only has route 3
    /// (its embed gives no frame access).
    func captureFrame() async -> UIImage? {
        let token = loadToken
        guard isOpen else { return nil }
        lastCaptureDiagnostic = nil

        if let target, case .bilibili(let bvid, let episode) = target {
            let seconds = await currentTime() ?? position
            guard token == loadToken else { return nil }
            var notes: [String] = []

            if let item = localPlayer.currentItem {
                let within = localPlayer.currentTime().seconds
                if within.isFinite, within >= 0,
                   let frame = await assetFrame(item.asset, at: within),
                   token == loadToken {
                    return frame
                }
            }
            notes.append("播放器取帧失败")

            var cid: Int64?
            do {
                cid = try await OwlVideoNet.bilibiliCID(bvid: bvid, episode: episode)
                if let cid {
                    let play = try await OwlVideoNet.bilibiliPlayURL(bvid: bvid, cid: cid)
                    guard token == loadToken else { return nil }
                    if let segment = play.segment(at: seconds),
                       let frame = await remoteFrame(url: segment.url, at: segment.offset),
                       token == loadToken {
                        return frame
                    }
                }
                notes.append("原视频取帧失败")
            } catch {
                notes.append((error as? OwlVideoInputError)?.errorDescription
                             ?? error.localizedDescription)
            }
            guard token == loadToken else { return nil }
            if let cid,
               let shot = try? await OwlVideoNet.bilibiliVideoshot(bvid: bvid, cid: cid),
               token == loadToken,
               let tile = shot.tile(at: seconds),
               let frame = await videoshotFrame(tile), token == loadToken {
                return frame
            }
            notes.append("预览图也拿不到")
            lastCaptureDiagnostic = notes.joined(separator: "；")
            return nil
        }

        if webView != nil {
            if let frame = await webSnapshot(), token == loadToken { return frame }
            lastCaptureDiagnostic = "这个播放器不提供可截取的画面（快照是黑的）"
            return nil
        }

        guard let asset = localPlayer.currentItem?.asset,
              let time = await currentTime(), token == loadToken else { return nil }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1600, height: 1600)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = gen.requestedTimeToleranceBefore
        guard let capture = try? await gen.image(at: CMTime(seconds: time, preferredTimescale: 600)),
              token == loadToken else { return nil }
        return UIImage(cgImage: capture.image)
    }

    /// Route 1: draw the page's <video> into a canvas. Returns nil when the
    /// canvas is tainted (the usual case for cross-origin streams).
    private func canvasFrame() async -> UIImage? {
        let dataURL = await run(bili: """
            try {
              if (!v.videoWidth || !v.videoHeight) return null;
              const scale = Math.min(1, 1280 / v.videoWidth);
              const c = document.createElement('canvas');
              c.width = Math.round(v.videoWidth * scale);
              c.height = Math.round(v.videoHeight * scale);
              c.getContext('2d').drawImage(v, 0, 0, c.width, c.height);
              return c.toDataURL('image/jpeg', 0.88);
            } catch (e) { return null; }
            """, yt: """
            try {
              if (!v.videoWidth || !v.videoHeight) return null;
              const scale = Math.min(1, 1280 / v.videoWidth);
              const c = document.createElement('canvas');
              c.width = Math.round(v.videoWidth * scale);
              c.height = Math.round(v.videoHeight * scale);
              c.getContext('2d').drawImage(v, 0, 0, c.width, c.height);
              return c.toDataURL('image/jpeg', 0.88);
            } catch (e) { return null; }
            """) as? String
        guard let dataURL, let comma = dataURL.firstIndex(of: ","),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
              let image = UIImage(data: data), Self.hasPicture(image) else { return nil }
        return image
    }

    /// Route 2: frame-extract the plain MP4 at `seconds`, with a timeout so
    /// a stuck CDN request cannot leave 截图 hanging forever.
    private func remoteFrame(url: URL, at seconds: Double) async -> UIImage? {
        let asset = AVURLAsset(url: url, options: [
            Self.httpHeaderFieldsKey: [
                "Referer": "https://www.bilibili.com/",
                "User-Agent": Self.safariUA
            ]
        ])
        return await assetFrame(asset, at: seconds)
    }

    private func assetFrame(_ asset: AVAsset, at seconds: Double) async -> UIImage? {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1600, height: 1600)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = gen.requestedTimeToleranceBefore
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        return await withCheckedContinuation { cont in
            let gate = CaptureGate(cont)
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 25) {
                gen.cancelAllCGImageGeneration()
                gate.resume(nil)
            }
            gen.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, cg, _, result, _ in
                gate.resume(result == .succeeded ? cg.map { UIImage(cgImage: $0) } : nil)
            }
        }
    }

    /// One-shot continuation guard for the timeout race above.
    private final class CaptureGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<UIImage?, Never>?
        init(_ continuation: CheckedContinuation<UIImage?, Never>) {
            self.continuation = continuation
        }
        func resume(_ image: UIImage?) {
            lock.lock()
            let cont = continuation
            continuation = nil
            lock.unlock()
            cont?.resume(returning: image)
        }
    }

    /// Route 3: WKWebView snapshot cropped to the video area; nil if black.
    private func webSnapshot() async -> UIImage? {
        guard let view = webView else { return nil }
        var rect = view.bounds
        if kind != .av,
           let box = await run(bili: """
               const r = v.getBoundingClientRect(), l = Math.max(0, r.left), t = Math.max(0, r.top);
               return [l, t, Math.min(innerWidth, r.right) - l, Math.min(innerHeight, r.bottom) - t];
               """, yt: """
               const r = v.getBoundingClientRect(), l = Math.max(0, r.left), t = Math.max(0, r.top);
               return [l, t, Math.min(innerWidth, r.right) - l, Math.min(innerHeight, r.bottom) - t];
               """) as? [Double],
           box.count == 4, box.allSatisfy(\.isFinite), box[2] >= 16, box[3] >= 16 {
            rect = CGRect(x: box[0], y: box[1], width: box[2], height: box[3]).intersection(view.bounds)
        }
        guard !rect.isNull, rect.width >= 16, rect.height >= 16 else { return nil }
        let config = WKSnapshotConfiguration()
        config.rect = rect
        config.afterScreenUpdates = true
        let captured: UIImage? = await withCheckedContinuation { cont in
            view.takeSnapshot(with: config) { image, _ in cont.resume(returning: image) }
        }
        guard let captured, Self.hasPicture(captured) else { return nil }
        return captured
    }

    /// Route 4: crop the preview tile out of its sprite sheet and upscale
    /// it smoothly so it does not look pixelated on the page.
    private func videoshotFrame(_ tile: OwlBilibiliVideoshotResponse.Tile) async -> UIImage? {
        guard let data = try? await OwlVideoNet.download(tile.sheet),
              let sheet = UIImage(data: data), let cg = sheet.cgImage else { return nil }
        let rect = CGRect(x: tile.x, y: tile.y, width: tile.width, height: tile.height)
        guard rect.maxX <= CGFloat(cg.width), rect.maxY <= CGFloat(cg.height),
              let cropped = cg.cropping(to: rect) else { return nil }
        let image = UIImage(cgImage: cropped)
        guard Self.hasPicture(image) else { return nil }
        let size = CGSize(width: tile.width * 4, height: tile.height * 4)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.interpolationQuality = .high
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func hasPicture(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage,
              let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
                                  bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return false }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        guard let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        let samples = (0..<64).map { i in
            Int(pixels[i * 4]) + Int(pixels[i * 4 + 1]) + Int(pixels[i * 4 + 2])
        }
        guard let light = samples.max(), let dark = samples.min() else { return false }
        let mean = samples.reduce(0, +) / max(samples.count, 1)
        return mean > 24 && light > 60 && light - dark > 30
    }

    // MARK: JS bridge

    /// Run a statement with `v` bound to the largest visible <video> in the
    /// page (YouTube embed page). Statements must return a value.
    private func run(bili: String, yt: String) async -> Any? {
        guard let view = webView, isWeb else { return nil }
        let token = loadToken
        let statement: String
        switch kind {
        case .bilibili: statement = bili
        case .youtube: statement = yt
        case .av: return nil
        }
        let script = """
        (() => {
          const nodes = Array.from(document.querySelectorAll('video')).map(v => {
            const r = v.getBoundingClientRect(), s = getComputedStyle(v);
            return [v, s.visibility === 'hidden' || s.display === 'none' ? 0 : r.width * r.height];
          }).filter(x => x[1] > 0).sort((a, b) => b[1] - a[1]);
          const v = nodes[0] && nodes[0][0]; if (!v) return null;
          try { \(statement) } catch (e) { return null; }
        })()
        """
        let output = try? await view.evaluateJavaScript(script)
        guard token == loadToken, isOpen else { return nil }
        return output
    }

    // MARK: Polling / seek / autoplay upkeep (driven by the view's task)

    fileprivate func refresh() async {
        guard isOpen else { return }
        if isWeb {
            await refreshWeb()
        } else if let item = localPlayer.currentItem {
            ready = item.status == .readyToPlay
            if ready { everReady = true }
            if item.status == .failed {
                error = segments.isEmpty
                    ? "无法播放此视频。请检查格式或文件是否仍在。"
                    : "这个视频没法用软件自带的播放器播放，可能是需要登录、地区或版权限制的视频，或网络不通。"
            }
            if segments.isEmpty {
                if item.duration.seconds.isFinite, item.duration.seconds > 0 {
                    duration = item.duration.seconds
                }
            } else {
                let total = segments.reduce(0) { $0 + $1.seconds }
                if total > 0 { duration = total }
                else if item.duration.seconds.isFinite, item.duration.seconds > 0 {
                    duration = item.duration.seconds
                }
            }
            if pendingSeek == nil {
                if let segmented = segmentedPosition() {
                    position = segmented
                } else if localPlayer.currentTime().seconds.isFinite {
                    position = max(0, localPlayer.currentTime().seconds)
                }
            }
            playing = localPlayer.rate != 0
            if playing { needsTapToPlay = false }
            if playIntent, ready, !playing, pendingSeek == nil, !ended,
               let duration, position < duration - 0.5 {
                localPlayer.playImmediately(atRate: Float(rate))
            }
        } else if !isWeb, everReady, !segments.isEmpty {
            // Queue drained: the part finished.
            ended = true
            playing = false
            if let duration { position = duration }
        }
        await applyPendingSeek()
        upkeepPlayIntent()
    }

    private func refreshWeb() async {
        let object: [String: Any]?
        switch kind {
        case .bilibili:
            object = await run(bili: """
                return { time: Number.isFinite(v.currentTime) ? v.currentTime : 0,
                  duration: Number.isFinite(v.duration) ? v.duration : 0,
                  playing: !v.paused && !v.ended, ended: v.ended,
                  rate: v.playbackRate, ready: v.readyState >= 1 };
                """, yt: "return null") as? [String: Any]
        case .youtube:
            object = await run(bili: "return null", yt: """
                return { time: Number.isFinite(v.currentTime) ? v.currentTime : 0,
                  duration: Number.isFinite(v.duration) ? v.duration : 0,
                  playing: !v.paused && !v.ended, ended: v.ended,
                  rate: v.playbackRate, ready: v.readyState >= 1 };
                """) as? [String: Any]
        case .av:
            object = nil
        }

        guard isOpen else { return }
        if let object, (object["ready"] as? Bool) == true {
            let firstReady = !everReady
            ready = true
            everReady = true
            // A fresh page starts at 1x; restore the chosen speed after an
            // episode switch.
            if firstReady, rate != 1 { setRate(rate) }
            if error?.hasPrefix("未检测到") == true { error = nil }
            if pendingSeek == nil || seekApplied {
                position = object["time"] as? Double ?? position
            }
            if let length = object["duration"] as? Double, length > 0 { duration = length }
            if let speed = object["rate"] as? Double, speed > 0 { rate = speed }
            playing = object["playing"] as? Bool ?? false
            ended = object["ended"] as? Bool ?? false
            if playing { needsTapToPlay = false }
        } else {
            ready = false
            if !everReady {
                let waited = Date().timeIntervalSince(openDate)
                if kind == .bilibili, !usedFallbackPage, waited > 7 {
                    switchToFallbackPage()
                } else if waited > 15, error == nil {
                    error = kind == .bilibili
                        ? "未检测到可控制的播放器。可以直接点页面里的播放按钮，或检查网络后重开。"
                        : "YouTube 播放器没加载出来。先确认 iPad 能打开 YouTube（可能需要开 VPN），再重开这个视频；也可能是这个视频不允许嵌入播放。"
                }
            }
        }
    }

    private func evaluateRaw(_ script: String) async -> Any? {
        guard let view = webView else { return nil }
        let token = loadToken
        let output = try? await view.evaluateJavaScript(script)
        guard token == loadToken, isOpen else { return nil }
        return output
    }

    private func applyPendingSeek() async {
        guard let requested = pendingSeek, isOpen, !applyingSeek else { return }
        let waited = Date().timeIntervalSince(seekRequestedAt)

        // Converged?
        if seekApplied, abs(position - requested) <= 2.5 {
            finishSeek()
            return
        }
        // JS path never became usable: reload once with a start offset baked in.
        if isWeb, !seekApplied, !ready, !seekReloaded, waited > 4 {
            seekReloaded = true
            seekRequestedAt = .now
            openDate = .now
            loadWebPage(startAt: requested)
            return
        }
        if waited > (isWeb ? 12 : 25) {
            let far = abs(position - requested) > 5
            pendingSeek = nil
            isSeeking = false
            seekApplied = false
            if far { error = "没能跳到保存的时间点，可以拖下面的进度条。" }
            if playIntent, !playing {
                if isWeb { Task { await attemptPlay() } }
                else { localPlayer.playImmediately(atRate: Float(rate)) }
            }
            return
        }
        guard ready else { return }
        applyingSeek = true
        defer { applyingSeek = false }
        let token = loadToken
        let value = min(requested, duration ?? requested)
        if isWeb {
            let done = await run(
                bili: """
                if (v.readyState < 1) return false;
                if (Math.abs(v.currentTime - \(value)) > 0.3) v.currentTime = \(value);
                return true;
                """,
                yt: "if (v.readyState < 1) return false; v.currentTime = \(value); return true") as? Bool
            guard token == loadToken, pendingSeek == requested else { return }
            if done == true {
                seekApplied = true
                position = value
                // Give the page a moment to land, then verify in refresh().
                // Verified against position in refresh().
            }
        } else {
            let finished: Bool
            if segments.isEmpty {
                let time = CMTime(seconds: value, preferredTimescale: 600)
                finished = await withCheckedContinuation { cont in
                    localPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) {
                        cont.resume(returning: $0)
                    }
                }
            } else {
                finished = await seekSegmented(to: value)
            }
            guard token == loadToken, pendingSeek == requested, finished else { return }
            seekApplied = true
            position = value
            finishSeek()
        }
    }

    private func finishSeek() {
        pendingSeek = nil
        seekApplied = false
        isSeeking = false
        if error == "没能跳到保存的时间点，可以拖下面的进度条。" { error = nil }
        if playIntent, !playing {
            playAttempts = 0
            lastPlayAttempt = nil
            if isWeb { Task { await attemptPlay() } }
            else { localPlayer.playImmediately(atRate: Float(rate)) }
        }
    }

    private func upkeepPlayIntent() {
        guard isWeb, playIntent, ready, !playing, !ended, pendingSeek == nil else { return }
        if let duration, position >= duration - 0.5 { return }
        let sinceAttempt = lastPlayAttempt.map { Date().timeIntervalSince($0) } ?? .infinity
        if playAttempts < 4, sinceAttempt > 1.5 {
            Task { await attemptPlay() }
        } else if playAttempts >= 4, sinceAttempt > 2 {
            needsTapToPlay = true
        }
    }

    // MARK: Navigation policy

    nonisolated func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Subframes (the YouTube embed, Bilibili player internals) load freely.
        guard action.targetFrame?.isMainFrame == true else {
            decisionHandler(action.targetFrame == nil ? .cancel : .allow)
            return
        }
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.scheme == "about" || url.absoluteString == "about:blank" {
            decisionHandler(.allow)
            return
        }
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            decisionHandler(.cancel)
            return
        }
        let allowedSuffixes = ["bilibili.com", "b23.tv", "youtube.com",
                               "youtube-nocookie.com", "youtu.be", "ytimg.com", "googlevideo.com"]
        let allowed = allowedSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError failure: Error) {
        guard webView === self.webView, (failure as NSError).code != NSURLErrorCancelled else { return }
        if kind == .bilibili, !usedFallbackPage {
            switchToFallbackPage()
        } else if error == nil {
            error = kind == .youtube ? "YouTube 页面加载失败。可以检查网络后重开。"
                                     : "B 站页面加载失败。可以检查网络后重开。"
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError failure: Error) {
        handleNavigationFailure(webView, failure: failure)
    }

    private func handleNavigationFailure(_ webView: WKWebView, failure: Error) {
        guard webView === self.webView, (failure as NSError).code != NSURLErrorCancelled else { return }
        if kind == .bilibili, !usedFallbackPage {
            switchToFallbackPage()
        } else if error == nil {
            error = kind == .youtube ? "YouTube 页面加载失败。可以检查网络后重开。"
                                     : "B 站页面加载失败。可以检查网络后重开。"
        }
    }
}


// MARK: - Gesture surface (UIKit recognizers: predictable where layered
// SwiftUI gestures fought each other)

/// Transparent surface over the video. One pan recognizer does everything
/// by mode: long-press first = move the window; otherwise, while controls
/// are up, swipe = scrub/volume/brightness. Pinch resizes, tap toggles.
private struct OwlVideoGestureSurface: UIViewRepresentable {
    var onTap: (CGPoint) -> Void
    var onDoubleTap: () -> Void
    var onLongPress: () -> Void
    var onPan: (_ translation: CGSize, _ start: CGPoint, _ ended: Bool) -> Void
    var onPinch: (_ scale: CGFloat, _ ended: Bool) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let c = context.coordinator
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        let doubleTap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        let press = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.pressed(_:)))
        press.minimumPressDuration = 0.8
        press.allowableMovement = 12
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.panned(_:)))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinched(_:)))
        for recognizer in [tap, doubleTap, press, pan, pinch] {
            recognizer.delegate = c
            view.addGestureRecognizer(recognizer)
        }
        tap.require(toFail: pan)
        tap.require(toFail: press)
        tap.require(toFail: doubleTap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: OwlVideoGestureSurface
        private var panStart: CGPoint = .zero
        init(parent: OwlVideoGestureSurface) { self.parent = parent }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // Pan + pinch + long-press must coexist; tap waits for them.
            !(gestureRecognizer is UITapGestureRecognizer)
                && !(other is UITapGestureRecognizer)
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) { parent.onTap(recognizer.location(in: recognizer.view)) }
        @objc func doubleTapped() { parent.onDoubleTap() }

        @objc func pressed(_ recognizer: UILongPressGestureRecognizer) {
            if recognizer.state == .began { parent.onLongPress() }
        }

        @objc func panned(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began:
                panStart = recognizer.location(in: view)
            case .changed:
                let t = recognizer.translation(in: view)
                parent.onPan(CGSize(width: t.x, height: t.y), panStart, false)
            case .ended, .cancelled, .failed:
                let t = recognizer.translation(in: view)
                parent.onPan(CGSize(width: t.x, height: t.y), panStart, true)
            default:
                break
            }
        }

        @objc func pinched(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed:
                parent.onPinch(recognizer.scale, false)
            case .ended, .cancelled, .failed:
                parent.onPinch(recognizer.scale, true)
            default:
                break
            }
        }
    }
}

// MARK: - Floating window chrome
//
// Controls float transparently over the video (no bars, no button
// backgrounds), hide themselves while playing, and come back on tap.

struct OwlVideoFloatingPlayer: View {
    @ObservedObject var playback: OwlVideoPlayback
    var episodeLabel: String
    var dockText: String
    var hasEpisodes: Bool
    var canPrev: Bool
    var canNext: Bool
    var onPrev: () -> Void
    var onNext: () -> Void
    var onShowEpisodes: () -> Void
    var onShowList: () -> Void
    var onMark: () -> Void
    var onCapture: () -> Void
    var onDismiss: () -> Void

    @AppStorage private var storedX: Double
    @AppStorage private var storedY: Double
    @AppStorage private var storedWidth: Double
    @AppStorage private var collapsed: Bool

    @Binding var fullscreen: Bool
    @State private var dragStart: CGPoint?
    @State private var resizeStart: (width: CGFloat, origin: CGPoint)?
    /// Live position/width while dragging; persisted to AppStorage only on
    /// release. Writing UserDefaults on every drag frame made dragging lag.
    @State private var liveOrigin: CGPoint?
    @State private var liveWidth: CGFloat?
    @State private var sliderPosition: Double?
    @State private var showStatus = true
    /// Overlay controls: shown on tap / pause / episode switch, auto-hidden
    /// a few seconds into playback.
    @State private var controlsVisible = false
    /// Long-press drag moves the window; plain swipes scrub / volume /
    /// brightness, so the two never fight.
    @State private var moving = false
    @State private var pinchStartWidth: CGFloat?
    @State private var swipe: SwipeState?
    @State private var swipeIndicator: String?

    private struct SwipeState {
        enum Kind { case seek, volume, brightness }
        var kind: Kind
        var startPosition: Double
        var startVolume: Double
        var startBrightness: Double
    }

    init(playback: OwlVideoPlayback, episodeLabel: String, dockText: String,
         hasEpisodes: Bool, canPrev: Bool, canNext: Bool,
         onPrev: @escaping () -> Void, onNext: @escaping () -> Void,
         onShowEpisodes: @escaping () -> Void, onShowList: @escaping () -> Void,
         onMark: @escaping () -> Void, onCapture: @escaping () -> Void,
         onDismiss: @escaping () -> Void, storageKey: String,
         fullscreen: Binding<Bool>) {
        self._fullscreen = fullscreen
        self.playback = playback
        self.episodeLabel = episodeLabel
        self.dockText = dockText
        self.hasEpisodes = hasEpisodes
        self.canPrev = canPrev
        self.canNext = canNext
        self.onPrev = onPrev
        self.onNext = onNext
        self.onShowEpisodes = onShowEpisodes
        self.onShowList = onShowList
        self.onMark = onMark
        self.onCapture = onCapture
        self.onDismiss = onDismiss
        _storedX = AppStorage(wrappedValue: 12, "owlVideo.x.\(storageKey)")
        _storedY = AppStorage(wrappedValue: 56, "owlVideo.y.\(storageKey)")
        _storedWidth = AppStorage(wrappedValue: 460, "owlVideo.width.\(storageKey)")
        _collapsed = AppStorage(wrappedValue: false, "owlVideo.collapsed.\(storageKey)")
    }

    var body: some View {
        GeometryReader { proxy in
            if playback.isOpen {
                panel(container: proxy.size)
            }
            // No full-screen background or touch surface; handwriting continues outside.
        }
        .task(id: playback.isOpen) {
            if !playback.isOpen { fullscreen = false; sliderPosition = nil }
            showStatus = true
            controlsVisible = false
            while !Task.isCancelled, playback.isOpen {
                await playback.refresh()
                try? await Task.sleep(nanoseconds: 450_000_000)
            }
        }
        // Auto-hide while playing; any pause, error or slider drag keeps
        // the controls up. Tapping the video toggles them manually.
        .task(id: controlsVisible && playback.error == nil && sliderPosition == nil) {
            guard controlsVisible, playback.error == nil, sliderPosition == nil else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled, sliderPosition == nil {
                withAnimation(.easeInOut(duration: 0.25)) { controlsVisible = false }
            }
        }
        .onChange(of: playback.episode) { _ in
            showStatus = true
        }
    }

    private func layout(container: CGSize) -> (width: CGFloat, videoHeight: CGFloat, origin: CGPoint) {
        if fullscreen {
            return (container.width, max(container.height - 40, 120), .zero)
        }
        if collapsed {
            let y = min(max(0, liveOrigin?.y ?? CGFloat(storedY)), max(0, container.height - 330))
            return (54, 96, CGPoint(x: 0, y: y))
        }
        var width = min(max(liveWidth ?? CGFloat(storedWidth), 240), max(240, container.width - 16))
        var videoHeight = width * 9 / 16
        let maxVideo = max(120, container.height - 16)
        if videoHeight > maxVideo {
            videoHeight = maxVideo
            width = min(width, videoHeight * 16 / 9)
        }
        let origin = CGPoint(
            x: min(max(0, liveOrigin?.x ?? CGFloat(storedX)), max(0, container.width - width)),
            y: min(max(0, liveOrigin?.y ?? CGFloat(storedY)), max(0, container.height - videoHeight)))
        return (width, videoHeight, origin)
    }

    private func panel(container: CGSize) -> some View {
        let frame = layout(container: container)
        return Group {
            if collapsed {
                VStack(spacing: 0) {
                    dockTop
                    videoArea(height: frame.videoHeight)
                    dockBottom(container: container)
                }
                .frame(width: frame.width)
            } else {
                VStack(spacing: 0) {
                    ZStack {
                        videoArea(height: frame.videoHeight)
                        // Gestures live on the upper part of the video so
                        // the built-in player's own bottom controls
                        // (subtitles, settings, progress) stay tappable.
                        OwlVideoGestureSurface(
                            onTap: { point in
                                playback.tapWeb(at: point)
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    controlsVisible.toggle()
                                }
                            },
                            onDoubleTap: { playback.togglePlay() },
                            onLongPress: { beginMove() },
                            onPan: { translation, start, ended in
                                handlePan(translation: translation, start: start,
                                          ended: ended, container: container, width: frame.width)
                            },
                            onPinch: { scale, ended in
                                handlePinch(scale: scale, ended: ended, container: container)
                            })
                        .frame(height: frame.videoHeight * 0.72)
                        .frame(maxHeight: .infinity, alignment: .top)
                        controlsOverlay(container: container, width: frame.width)
                            .opacity(controlsVisible ? 1 : 0)
                            .allowsHitTesting(controlsVisible)
                        if let swipeIndicator {
                            Text(swipeIndicator)
                                .font(.headline.monospacedDigit())
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(.black.opacity(0.55), in: Capsule())
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: frame.width, height: frame.videoHeight)
                    // Our buttons sit in their own bar under the video,
                    // outside the built-in player.
                    bottomChrome
                        .frame(width: frame.width)
                        .background(Color.black)
                }
                .overlay {
                    // Corner stretch zones on top while our controls are
                    // hidden; tap the video to bring buttons back.
                    if !fullscreen, !controlsVisible {
                        ZStack {
                            cornerHandle(.topLeading, container: container)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            cornerHandle(.topTrailing, container: container)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            cornerHandle(.bottomLeading, container: container)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                            cornerHandle(.bottomTrailing, container: container)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        }
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .background(Color.black, in: RoundedRectangle(cornerRadius: collapsed ? 12 : 15))
        .clipShape(RoundedRectangle(cornerRadius: collapsed ? 12 : 15))
        .shadow(color: .black.opacity(0.26), radius: 12, y: 5)
        .offset(x: frame.origin.x, y: frame.origin.y)
        .animation(.easeInOut(duration: 0.22), value: collapsed)
        .animation(.easeInOut(duration: 0.22), value: fullscreen)
    }

    // MARK: Floating controls (transparent, over the video)

    private func controlsOverlay(container: CGSize, width: CGFloat) -> some View {
        ZStack {
            // Empty overlay area: tap to hide again (buttons sit above this).
            Color.clear.allowsHitTesting(false)
            VStack(spacing: 0) {
                header(container: container, width: width)
                Spacer(minLength: 0)
            }
            if hasEpisodes {
                HStack {
                    edgeArrow("chevron.left", "上一集", enabled: canPrev, action: onPrev)
                    Spacer()
                    edgeArrow("chevron.right", "下一集", enabled: canNext, action: onNext)
                }
                .padding(.horizontal, 2)
            }
            if playback.needsTapToPlay {
                Button(action: playback.togglePlay) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 44, weight: .semibold))
                        .frame(width: 76, height: 76)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("播放")
            } else if !playback.ready, playback.error == nil {
                ProgressView().tint(.white)
            }
        }
        // No backgrounds: a soft shadow keeps white icons readable on
        // bright frames.
        .shadow(color: .black.opacity(0.65), radius: 3, y: 1)
    }

    private func header(container: CGSize, width: CGFloat) -> some View {
        HStack(spacing: 4) {
            compact("xmark", "关闭浮窗", action: onDismiss)
            compact("sidebar.left", "收起到左侧") { collapsed = true }
            Text(playback.title)
                .font(.footnote).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if hasEpisodes {
                Button(action: onShowEpisodes) {
                    Text(episodeLabel.isEmpty ? "分集" : episodeLabel)
                        .font(.footnote.weight(.semibold)).monospacedDigit().lineLimit(1)
                        .padding(.horizontal, 4).frame(minHeight: 30)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("打开分集列表，当前 \(episodeLabel)")
            }
            compact("list.bullet", "全部已添加视频", action: onShowList)
            Menu {
                ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { speed in
                    Button(Self.rateLabel(speed)) { playback.setRate(speed) }
                }
            } label: {
                Text(Self.rateLabel(playback.rate))
                    .font(.footnote.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 4).frame(minWidth: 34, minHeight: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("播放倍速，当前 \(Self.rateLabel(playback.rate))")
        }
        .padding(.horizontal, 6)
        .frame(height: 38)

    }

    private func beginMove() {
        guard !fullscreen, !collapsed else { return }
        moving = true
        dragStart = CGPoint(x: storedX, y: storedY)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func handlePan(translation: CGSize, start: CGPoint, ended: Bool,
                           container: CGSize, width: CGFloat) {
        if moving {
            if let origin = dragStart {
                liveOrigin = CGPoint(
                    x: min(max(0, origin.x + translation.width),
                           max(0, container.width - width)),
                    y: min(max(0, origin.y + translation.height),
                           max(0, container.height - 160)))
            }
            if ended {
                if let liveOrigin {
                    storedX = Double(liveOrigin.x)
                    storedY = Double(liveOrigin.y)
                }
                moving = false
                dragStart = nil
                liveOrigin = nil
            }
            return
        }
        guard pinchStartWidth == nil else {
            if ended { swipe = nil; swipeIndicator = nil; sliderPosition = nil }
            return
        }
        if swipe == nil {
            guard abs(translation.width) > 8 || abs(translation.height) > 8 else {
                if ended { swipeIndicator = nil }
                return
            }
            let horizontal = abs(translation.width) >= abs(translation.height)
            let kind: SwipeState.Kind = horizontal ? .seek
                : (start.x > width / 2 ? .volume : .brightness)
            swipe = SwipeState(kind: kind, startPosition: playback.position,
                               startVolume: playback.volume,
                               startBrightness: Double(UIScreen.main.brightness))
        }
        guard let swipe else { return }
        switch swipe.kind {
        case .seek:
            let delta = Double(translation.width / max(width, 1)) * 120
            let target = min(max(swipe.startPosition + delta, 0),
                             playback.duration ?? .greatestFiniteMagnitude)
            sliderPosition = target
            swipeIndicator = "\(Self.clock(target))  \(delta >= 0 ? "+" : "")\(Int(delta.rounded()))s"
        case .volume:
            let value = min(max(swipe.startVolume - Double(translation.height) / 220, 0), 1)
            playback.setVolume(value)
            swipeIndicator = "音量 \(Int((value * 100).rounded()))%"
        case .brightness:
            let value = min(max(swipe.startBrightness - Double(translation.height) / 220, 0.05), 1)
            UIScreen.main.brightness = CGFloat(value)
            swipeIndicator = "亮度 \(Int((value * 100).rounded()))%"
        }
        if ended {
            if swipe.kind == .seek, let target = sliderPosition {
                playback.seek(to: target)
            }
            sliderPosition = nil
            self.swipe = nil
            swipeIndicator = nil
        }
    }

    private func handlePinch(scale: CGFloat, ended: Bool, container: CGSize) {
        guard !fullscreen, !collapsed else { return }
        if pinchStartWidth == nil { pinchStartWidth = liveWidth ?? CGFloat(storedWidth) }
        if let start = pinchStartWidth {
            liveWidth = min(max(start * scale, 240),
                            min(920, max(240, container.width - 16)))
        }
        if ended {
            if let liveWidth { storedWidth = Double(liveWidth) }
            pinchStartWidth = nil
            liveWidth = nil
        }
    }

    private enum Corner { case topLeading, topTrailing, bottomLeading, bottomTrailing }

    /// An invisible corner zone: drag it to stretch the window from that
    /// corner, the opposite corner staying put.
    private func cornerHandle(_ corner: Corner, container: CGSize) -> some View {
        Color.clear
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    if resizeStart == nil {
                        resizeStart = (liveWidth ?? CGFloat(storedWidth),
                                       liveOrigin ?? CGPoint(x: storedX, y: storedY))
                    }
                    guard let start = resizeStart else { return }
                    let sideways = (corner == .topLeading || corner == .bottomLeading)
                        ? -value.translation.width : value.translation.width
                    let width = min(max(start.width + sideways, 240),
                                    min(920, max(240, container.width - 16)))
                    let delta = width - start.width
                    var origin = start.origin
                    if corner == .topLeading || corner == .bottomLeading { origin.x -= delta }
                    if corner == .topLeading || corner == .topTrailing { origin.y -= delta * 9 / 16 }
                    origin.x = min(max(0, origin.x), max(0, container.width - width))
                    origin.y = min(max(0, origin.y), max(0, container.height - width * 9 / 16))
                    liveWidth = width
                    liveOrigin = origin
                }
                .onEnded { _ in
                    if let liveWidth { storedWidth = Double(liveWidth) }
                    if let liveOrigin {
                        storedX = Double(liveOrigin.x)
                        storedY = Double(liveOrigin.y)
                    }
                    resizeStart = nil
                    liveWidth = nil
                    liveOrigin = nil
                })
            .accessibilityLabel("拖动角落调整浮窗大小")
    }

    // MARK: Collapsed dock (web view stays mounted, video keeps playing)

    private var dockTop: some View {
        VStack(spacing: 2) {
            compact("chevron.right", "展开视频浮窗") { collapsed = false }
            compact(playback.playing ? "pause.fill" : "play.fill",
                    playback.playing ? "暂停" : "播放", action: playback.togglePlay)
        }
        .padding(.top, 6)
    }

    private func dockBottom(container: CGSize) -> some View {
        let text = dockText.isEmpty
            ? Self.clock(playback.position)
            : "\(Self.clock(playback.position)) · \(dockText)"
        return ZStack {
            Text(text)
                .font(.caption2.weight(.semibold)).monospacedDigit()
                .lineLimit(1).fixedSize()
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 54, height: 150)
        .contentShape(Rectangle())
        .onTapGesture { collapsed = false }
        .gesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                if dragStart == nil { dragStart = CGPoint(x: storedX, y: storedY) }
                guard let start = dragStart else { return }
                liveOrigin = CGPoint(
                    x: start.x,
                    y: min(max(0, start.y + value.translation.height),
                           max(0, container.height - 330)))
            }
            .onEnded { _ in
                if let liveOrigin { storedY = Double(liveOrigin.y) }
                dragStart = nil
                liveOrigin = nil
            })
        .accessibilityLabel("视频已收起，\(text)，点按展开")
    }

    // MARK: Video surface

    private func videoArea(height: CGFloat) -> some View {
        ZStack {
            Color.black
            if playback.isWeb, let view = playback.webView {
                HostedPublicPlayer(view: view)
            } else {
                LocalMovieSurface(player: playback.localPlayer)
            }
        }
        .frame(height: height)
        .clipped()
    }

    private func edgeArrow(_ icon: String, _ label: String, enabled: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .bold))
                .frame(width: 38, height: 60)
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.35)
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    // MARK: Status / progress / bottom controls

    private var bottomChrome: some View {
        VStack(spacing: 0) {
            if let error = playback.error, showStatus {
                HStack(spacing: 4) {
                    Text(error).font(.caption2).lineLimit(2)
                    Spacer(minLength: 2)
                    compact("xmark", "收起提示") { showStatus = false }
                }
                .padding(.horizontal, 10)
            } else if playback.isSeeking {
                Text("正在定位…").font(.caption2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
            }
            if controlsVisible, !playback.isWeb { progressSlider }
            HStack(spacing: 4) {
                compact("gobackward.10", "后退 10 秒") { playback.jump(by: -10) }
                    .disabled(!playback.ready)
                compact(playback.playing ? "pause.fill" : "play.fill",
                        playback.playing ? "暂停" : "播放", action: playback.togglePlay)
                compact("goforward.10", "前进 10 秒") { playback.jump(by: 10) }
                    .disabled(!playback.ready)
                Text(clockText).monospacedDigit().font(.caption2)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 1)
                compact("camera", "截图到笔记页", action: onCapture)
                    .disabled(!playback.ready)
                Button(action: onMark) {
                    HStack(spacing: 3) {
                        Image(systemName: "bookmark.fill").font(.system(size: 12, weight: .semibold))
                        Text("记时间点").font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 5).frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .disabled(!playback.ready)
                .accessibilityLabel("记时间点")
                Button { fullscreen.toggle() } label: {
                    Image(systemName: fullscreen
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 36, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(fullscreen ? "退出全屏" : "全屏")
            }
            .padding(.horizontal, 6)
            .frame(height: 40)
        }
    }

    /// Slim progress bar with a small thumb; drag anywhere on it to scrub.
    private var progressSlider: some View {
        GeometryReader { geo in
            let length = playback.duration ?? 0
            let fraction = length > 0
                ? min(max((sliderPosition ?? playback.position) / length, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.35)).frame(height: 3)
                Capsule().fill(Color.white)
                    .frame(width: max(geo.size.width * fraction, 3), height: 3)
                Circle().fill(Color.white)
                    .frame(width: 10, height: 10)
                    .offset(x: min(max(geo.size.width * fraction - 5, 0), geo.size.width - 10))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard playback.ready, length > 0 else { return }
                    let f = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                    sliderPosition = f * length
                }
                .onEnded { _ in
                    if let value = sliderPosition { playback.seek(to: value) }
                    sliderPosition = nil
                })
            .accessibilityLabel("播放进度")
        }
        .padding(.horizontal, 12)
        .frame(height: 22)
    }

    private var clockText: String {
        if let duration = playback.duration, duration > 0 {
            return "\(Self.clock(playback.position)) / \(Self.clock(duration))"
        }
        return Self.clock(playback.position)
    }

    private func compact(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    static func rateLabel(_ rate: Double) -> String { String(format: "%gx", rate) }

    static func clock(_ value: Double) -> String {
        guard value.isFinite, (0...315_360_000).contains(value) else { return "00:00" }
        let seconds = Int(value)
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

/// Hosts the playback WKWebView. The container swaps its subview when the
/// web view instance changes — SwiftUI reuses the representable across
/// episode/source switches, so returning the view from makeUIView alone
/// left the old (blanked) web view on screen: white screen, no player.
private struct HostedPublicPlayer: UIViewRepresentable {
    let view: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        install(in: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if container.subviews.first !== view {
            container.subviews.forEach { $0.removeFromSuperview() }
            install(in: container)
        }
    }

    private func install(in container: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}

private struct LocalMovieSurface: UIViewRepresentable {
    let player: AVPlayer
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.playerLayer.player = player
        surface.playerLayer.videoGravity = .resizeAspect
        return surface
    }
    func updateUIView(_ view: Surface, context: Context) { view.playerLayer.player = player }
}
