import SwiftUI
import UIKit
import AVFoundation
import WebKit
import SafariServices
import UniformTypeIdentifiers

/// What the floating player should play. Built by OwlNotebookVideo from a source.
enum OwlPlaybackTarget: Equatable, Sendable {
    case local(URL)
    case direct(URL)
    case bilibili(bvid: String, episode: Int)
    /// index is the 1-based playlist position.
    case youtube(videoID: String, playlistID: String?, index: Int, byIndex: Bool = false)
    /// F09 普通网页课程卡: the page itself in the floating window.
    /// No clock is claimed unless the page exposes a plain <video>.
    case web(URL)

    var episode: Int? {
        switch self {
        case .bilibili(_, let episode): return episode
        case .youtube(_, let playlist, let index, _): return playlist == nil ? nil : index
        case .local, .direct, .web: return nil
        }
    }
}

/// Playback engine for the floating window.
///
/// Uses the native player for public Bilibili MP4 where available, the
/// official Bilibili watch-page player on request, and the YouTube IFrame player.
@MainActor
final class OwlVideoPlayback: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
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
    fileprivate var isYouTube: Bool { kind == .youtube }
    fileprivate var gestureSession: UUID { loadToken }
    // A pending screenshot must never be attached to a replacement player.
    var noteClock: OwlVideoClockID {
        OwlVideoClockID(load: loadToken, navigation: youtubePageToken,
                        seek: seekGeneration, episode: episode, videoID: markVideoID)
    }
    var markVideoID: String? {
        guard case .youtube(let id, _, _, let byIndex)? = target else { return nil }
        return webVideoID ?? (byIndex ? nil : id)
    }
    @Published private(set) var showsBilibiliOriginal = false
    /// F08 官方外链播放器 (player.bilibili.com), distinct from the
    /// full watch page and from the app's own native stream. The
    /// header always names which of the three is showing.
    @Published private(set) var showsBilibiliEmbed = false
    /// F09: author disabled embedding (101/150); the card is kept and
    /// the original-site entry stays in the header.
    @Published private(set) var embedRestricted = false
    /// F05 presentation: a local cover starts inline (small, anchored
    /// low-right until the canvas passes the cover frame), 弹出 makes
    /// it the floating window, 关闭回封面 keeps pause point + rate.
    enum Presentation { case inline, floating }
    @Published var presentation: Presentation = .floating
    /// F 就地播放锚封面： the cover's window frame when inline playback
    /// starts; the panel opens over it instead of the corner.
    @Published var inlineAnchorRect: CGRect?
    /// F06/F07 seek transaction state: a failed jump keeps its target
    /// for 重试 / 换源 instead of silently landing elsewhere.
    @Published private(set) var seekFailure: Double?
    /// Target beyond the known duration, awaiting the user's choice
    /// (保留目标 / 修正到片尾 / 取消) instead of a silent clamp (F07).
    @Published var outOfRangeTarget: Double?
    /// True while the progress slider / horizontal swipe is being
    /// dragged: marking is disabled until the seek lands (F07).
    @Published var isScrubbing = false
    /// F08 switch fallback: the session before a player-mode switch,
    /// restorable when the new view does not become ready in 12 s.
    @Published private(set) var canRestorePrevious = false
    private typealias SwitchSession = (target: OwlPlaybackTarget, title: String,
                                  seconds: Double, rate: Double, playing: Bool,
                                  original: Bool, embed: Bool)
    private var previousSession: SwitchSession?
    private var switchWatchdog: Task<Void, Never>?
    /// F07 local captions (imported SRT/VTT or an embedded legible
    /// track) and the screenshot caption switches.
    @Published private(set) var localCaptionName: String?
    @Published private(set) var hasEmbeddedCaptions = false
    @Published var captureWithCaptions: Bool =
        UserDefaults.standard.object(forKey: "owlVideo.captureCaptions") as? Bool ?? true {
        didSet { UserDefaults.standard.set(captureWithCaptions,
                                           forKey: "owlVideo.captureCaptions") }
    }
    /// The picture already carries burned-in captions: do not stack
    /// another caption layer on the screenshot (F07).
    @Published var burnedInCaptions: Bool =
        UserDefaults.standard.bool(forKey: "owlVideo.burnedInCaptions") {
        didSet { UserDefaults.standard.set(burnedInCaptions,
                                           forKey: "owlVideo.burnedInCaptions") }
    }
    private var localCaptionTimeline: OwlLocalCaptionTimeline?
    private var embeddedCaptionText: String?
    private var legibleOutput: AVPlayerItemLegibleOutput?
    /// Set by OwlNotebookVideo so an imported caption file lands in
    /// the notebook package and on the source record.
    var onCaptionImported: ((URL) -> Void)?

    /// 明示播放方式 (F08/F09): never dress a web page as native.
    var modeLabel: String {
        if case .web = target { return "网页课程 · 手动时间" }
        if isYouTube {
            switch youtubeRoute {
            case .iframe: return "YouTube 内嵌播放器"
            case .watch: return "YouTube 原网页"
            case .direct: return "YouTube 官方播放器（无时间点）"
            }
        }
        if bilibiliLink != nil {
            if showsBilibiliEmbed { return "B 站官方外链播放器" }
            if showsBilibiliOriginal { return "B 站原网页播放器" }
            return "自带播放器（B 站公开流）"
        }
        return "本地播放器"
    }

    var isWebCard: Bool {
        if case .web = target { return true }
        return false
    }
    /// A layout goal, not a claim that the site's controls or AI tracks exist.
    @Published private(set) var wantsBiliFocus = true
    @Published private(set) var biliFocusHint: String?
    private var biliFocusTask: Task<Void, Never>?
    fileprivate var usesUncoveredPlayer: Bool { isYouTube || showsBilibiliOriginal || showsBilibiliEmbed }

    private func matchesBiliPlayer(_ view: WKWebView) -> Bool {
        guard case .bilibili(let bvid, let part)? = target, let page = view.url else { return false }
        return showsBilibiliEmbed
            ? OwlBilibiliEmbed.matchesEmbed(page, video: bvid, episode: part)
            : OwlBilibiliEmbed.isOfficialWatch(page, expectedVideoID: bvid, expectedEpisode: part)
    }
    fileprivate var bilibiliLink: URL? {
        guard case .bilibili(let id, let episode)? = target else { return nil }
        return Self.bilibiliPageURL(bvid: id, episode: episode, start: linkSeconds)
    }
    private var linkSeconds: Int {
        let value = pendingSeek ?? seekFailure ?? ((isYouTube && position == 0 && !everReady) ? youtubeRequestedStart : position)
        // Floor (F08): a 201.8 s mark requests t=201, not t=202.
        return OwlVideoTime.startSecond(seconds: value)
    }
    fileprivate var youTubeLink: URL? {
        guard case .youtube(_, let list, _, _)? = target else { return nil }
        return OwlYouTubeEmbed.publicURL(videoID: markVideoID ?? youtubeListedID, playlistID: list, start: linkSeconds)
    }
    // Used only to open an official watch page. A list entry alone never
    // establishes the identity of the lesson whose clock we sampled.
    private var youtubeListedID: String?
    private var resumePlaylistSource: UUID?
    private var playlistSource: UUID?
    private var playlistCheckpoint = OwlPlaylistCheckpoint()
    private var youtubePageToken = UUID()
    private var youtubeNavigation: WKNavigation?
    /// YouTube route: IFrame API in a local page (main, keeps time
    /// points), the watch page (101/150 fallback), or a direct embed
    /// load (153 identity retry; no JS bridge, no time points).
    enum YouTubeRoute { case iframe, watch, direct }
    @Published private(set) var youtubeRoute: YouTubeRoute = .watch
    var youtubeDirect: Bool { youtubeRoute == .direct }
    @Published private(set) var youtubeCanTryDirect = false
    /// Watch page hit a login/bot wall: offer the Safari sheet.
    @Published private(set) var youtubeNeedsSafari = false
    private var youtubeRequestedStart: Double = 0
    /// When the current YouTube route started loading, whether it
    /// ever actually played, and whether the stall degrader already
    /// fired for this video (never degrade twice / loop).
    private var youtubeRouteSince = Date()
    private var youtubeEverPlayed = false
    private var youtubeAutoDegraded = false

    private enum Kind { case av, bilibili, youtube, web }
    private var kind: Kind = .av
    private var target: OwlPlaybackTarget?
    private var loadToken = UUID()
    private var openDate = Date()
    private var everReady = false
    private var ended = false

    private var pendingSeek: Double?
    private var seekApplied = false
    private var seekRequestedAt = Date()
    /// F06/F07: every jump increments the generation; late callbacks
    /// from an older jump (A, then B, then C) may not drive playback.
    private var seekGeneration = 0
    private var seekReadySince: Date?
    private var seekRetried = false

    private var playIntent = false
    private var playAttempts = 0
    private var lastPlayAttempt: Date?

    private var applyingSeek = false

    /// Native Bilibili playback: MP4 segments (usually one) queued in order,
    /// with durations for position/seek mapping across segments.
    private var segments: [(url: URL, seconds: Double)] = []
    private var segmentItems: [AVPlayerItem] = []
    private var nativeLoading: Task<Void, Never>?
    private var captionListingTask: Task<Void, Never>?
    private var captionTrackTask: Task<Void, Never>?
    private var captionTimeline: OwlBilibiliCaptionTimeline?
    private var preferredCaptionID: String? = UserDefaults.standard.string(forKey: "owlVideo.captionLanguage")
    @Published private(set) var captionTracks: [OwlBilibiliCaptionTrack] = []
    @Published private(set) var selectedCaptionID: String?
    @Published private(set) var captionLoading = false
    @Published private(set) var captionStatus: String?
    @Published private(set) var nativeCaption: String?
    /// Caption on/off as last known: native track selection, the web
    /// player's own CC state, or the result of the last 字幕 tap.
    /// nil = not known yet (web player before any caption is seen).
    @Published private(set) var captionOn: Bool?
    /// Short-lived feedback for the 字幕 button, shown in the status row.
    @Published private(set) var captionHint: String?
    private var captionHintTask: Task<Void, Never>?
    /// Last native caption track the user had on, for tap-to-toggle back on.
    private var lastNativeCaptionID: String?
    /// Caption tracks in the showing web player (Bilibili original menu,
    /// YouTube IFrame tracklist, or YouTube watch settings menu).
    struct OwlWebCaptionTrack: Identifiable, Equatable {
        let id: String
        let label: String
        var selected: Bool
        /// YouTube language code for setOption; empty for menu tracks.
        var code: String = ""
    }
    @Published private(set) var webCaptionTracks: [OwlWebCaptionTrack] = []
    @Published private(set) var webCaptionLoading = false
    @Published private(set) var webCaptionStatus: String?
    private var webCaptionMenuOpen = false
    private var webCaptionTask: Task<Void, Never>?

    fileprivate var refreshID: Int? { isOpen ? seekGeneration : nil }

    fileprivate var pollingInterval: UInt64 {
        // At 2x, the usual 500 ms poll already misses the half-second
        // confirmation window. Sample quickly only during an active seek.
        if isWeb && ready && isSeeking { return 90_000_000 }
        if !ready && error == nil { return 475_000_000 }
        if playing || isSeeking {
            return nativeCaption != nil || (captionTimeline != nil && !isWeb) ? 150_000_000 : 500_000_000
        }
        return 1_000_000_000
    }

    /// AVURLAsset option key for custom HTTP headers (Referer for the
    /// Bilibili CDN). Not exposed as a public Swift symbol, hence the literal.
    private static let httpHeaderFieldsKey = "AVURLAssetHTTPHeaderFieldsKey"

    private static let safariUA =
        "Mozilla/5.0 (iPad; CPU OS 16_6 like Mac OS X) AppleWebKit/605.1.15 " +
        "(KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1"

    // MARK: Open / close

    func open(target: OwlPlaybackTarget, title: String, at seconds: Double? = nil,
              autoplay: Bool = true, bilibiliOriginal: Bool? = nil,
              bilibiliEmbed: Bool? = nil,
              initialRate: Double? = nil, resumePlaylist: UUID? = nil,
              playlistSource: UUID? = nil, switchingPlayer: Bool = false) {
        // close() clears the outgoing player's state. Carry a snapshot
        // across that teardown only for a deliberate, same-lesson switch.
        let fallback: SwitchSession? = switchingPlayer && self.target == target
            ? (target, self.title, seconds ?? position, rate, autoplay, showsBilibiliOriginal, showsBilibiliEmbed)
            : nil
        let original: Bool
        if case .bilibili = target {
            original = bilibiliOriginal ?? UserDefaults.standard.bool(forKey: "owlVideo.bilibiliOriginal")
        } else {
            original = false
        }
        let embed = bilibiliEmbed ?? (original ? false
            : UserDefaults.standard.bool(forKey: "owlVideo.bilibiliEmbed")
              && { if case .bilibili = target { return true }; return false }())
        // Switching parts (or videos) of the same web kind reuses the mounted
        // WKWebView and just loads the new page in it. Recreating the view
        // left the old, blanked web view on screen (white screen, player
        // never detected) because SwiftUI does not remake the representable.
        let newKind: Kind
        switch target {
        case .local, .direct: newKind = .av
        case .bilibili: newKind = .bilibili
        case .youtube: newKind = .youtube
        case .web: newKind = .web
        }
        // Keep the chosen speed across episode switches.
        // Reopening after 关闭浮窗 restores the saved rate (F05);
        // switching episodes while open keeps the live one.
        let keptRate = isOpen ? rate : (initialRate.flatMap {
            [0.5, 0.75, 1, 1.25, 1.5, 2].contains($0) ? $0 : nil
        } ?? 1)
        let reuseWeb = isOpen && isWeb && webView != nil && kind == newKind
            && newKind != .av && showsBilibiliOriginal == original
            && showsBilibiliEmbed == embed && !youtubeDirect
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
            isSeeking = false
            playAttempts = 0
            lastPlayAttempt = nil
            playlistTotal = nil
            webVideoID = nil
            lastCaptureDiagnostic = nil
            captionOn = nil
            captionHint = nil
        } else {
            close()
        }
        previousSession = fallback
        canRestorePrevious = false
        seekGeneration += 1
        seekReadySince = nil
        seekRetried = false
        self.target = target
        resumePlaylistSource = resumePlaylist
        self.playlistSource = playlistSource
        playlistCheckpoint = OwlPlaylistCheckpoint()
        youtubeListedID = nil
        showsBilibiliOriginal = original
        showsBilibiliEmbed = embed
        embedRestricted = false
        seekFailure = nil
        outOfRangeTarget = nil
        isScrubbing = false
        self.title = title
        episode = target.episode
        isOpen = true
        openDate = .now
        // Every route, YouTube and the Bilibili original page included:
        // opening a video means play it.
        playIntent = autoplay
        captionOn = nil
        captionHint = nil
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
        case .bilibili(let bvid, let episode):
            kind = .bilibili
            if original || embed {
                resetCaptions()
                if reuseWeb { loadWebPage(startAt: pendingSeek) } else { openWeb() }
            } else {
                // Cancel work when changing parts/sources instead of leaving
                // URL sessions running with results that can never be shown.
                let token = loadToken
                nativeLoading = Task { [weak self] in
                    guard let self else { return }
                    await self.loadBilibiliNative(bvid: bvid, episode: episode, token: token)
                }
            }
        case .youtube(let videoID, _, _, _):
            kind = .youtube
            // #9: default directly to the official YouTube watch player when a
            // video ID is known instead of bouncing through the embedded iframe.
            youtubeRoute = (videoID != nil || markVideoID != nil || youtubeListedID != nil) ? .watch : .iframe
            youtubeCanTryDirect = false
            youtubeNeedsSafari = false
            youtubeRouteSince = .now
            youtubeEverPlayed = false
            youtubeAutoDegraded = false
            resetWebCaptions()
            youtubeRequestedStart = pendingSeek ?? 0
            if reuseWeb { loadWebPage(startAt: pendingSeek) } else { openWeb() }
        case .web:
            kind = .web
            playIntent = false
            // Manual-time card: opening never seeks.
            pendingSeek = nil
            isSeeking = false
            if reuseWeb { loadWebPage(startAt: nil) } else { openWeb() }
        }
        armSwitchWatchdog()
    }

    /// F08 切换容错: after a mode switch the new view gets 12 s to
    /// become ready; past that the error offers restoring the old
    /// session (source, trusted time, play intent) or the original
    /// site. A plain first open has nothing to restore.
    private func armSwitchWatchdog() {
        switchWatchdog?.cancel()
        guard previousSession != nil else { return }
        let token = loadToken
        switchWatchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, let self, self.loadToken == token,
                  self.isOpen, !self.ready, self.previousSession != nil
            else { return }
            self.canRestorePrevious = true
            if self.error == nil {
                self.error = "切换后的播放器 12 秒内没有就绪。可恢复切换前的播放，或打开原站。"
            }
        }
    }

    fileprivate func restorePreviousSession() {
        guard let previous = previousSession else { return }
        previousSession = nil
        canRestorePrevious = false
        switchWatchdog?.cancel()
        UserDefaults.standard.set(previous.original, forKey: "owlVideo.bilibiliOriginal")
        UserDefaults.standard.set(previous.embed, forKey: "owlVideo.bilibiliEmbed")
        open(target: previous.target, title: previous.title,
             at: previous.seconds > 0 ? previous.seconds : nil,
             autoplay: previous.playing,
             bilibiliOriginal: previous.original,
             bilibiliEmbed: previous.embed,
             initialRate: previous.rate)
    }

    fileprivate func toggleBilibiliOriginal() {
        guard let target, case .bilibili = target else { return }
        let original = !showsBilibiliOriginal
        let seconds = pendingSeek ?? immediateTime() ?? position
        let currentTitle = title
        UserDefaults.standard.set(original, forKey: "owlVideo.bilibiliOriginal")
        if original { UserDefaults.standard.set(false, forKey: "owlVideo.bilibiliEmbed") }
        open(target: target, title: currentTitle, at: seconds, autoplay: playing || playIntent,
             bilibiliOriginal: original, bilibiliEmbed: false, switchingPlayer: true)
    }

    /// F08: switch to/from the official embed player
    /// (player.bilibili.com), keeping source, episode, trusted time
    /// and play intent; the old session stays restorable for 12 s+.
    fileprivate func toggleBilibiliEmbed() {
        guard let target, case .bilibili = target else { return }
        let embed = !showsBilibiliEmbed
        let seconds = pendingSeek ?? immediateTime() ?? position
        let currentTitle = title
        UserDefaults.standard.set(embed, forKey: "owlVideo.bilibiliEmbed")
        if embed { UserDefaults.standard.set(false, forKey: "owlVideo.bilibiliOriginal") }
        open(target: target, title: currentTitle, at: seconds,
             autoplay: playing || playIntent,
             bilibiliOriginal: false, bilibiliEmbed: embed, switchingPlayer: true)
    }

    private func openWeb() {
        guard target != nil else { return }
        isWeb = true
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false
        // Allow programmatic play() so opening a video (YouTube watch
        // page included) actually starts it; with .all the JS play()
        // from attemptPlay was rejected as not-a-user-gesture and the
        // page sat on its big play button forever.
        config.mediaTypesRequiringUserActionForPlayback = []
        // Request the normal desktop watch layout via WebKit. No manual
        // user-agent, login/session, ad, or service-gate modifications.
        if kind == .bilibili {
            config.defaultWebpagePreferences.preferredContentMode = .desktop
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.scrollView.bounces = false
        view.scrollView.isScrollEnabled = showsBilibiliOriginal
        view.allowsBackForwardNavigationGestures = false
        view.backgroundColor = .black
        webView = view
        loadWebPage(startAt: pendingSeek)
    }

    /// Fetch the part's plain-MP4 form and queue it in the app player.
    /// No web view, no Bilibili player chrome.
    private func loadBilibiliNative(bvid: String, episode: Int, token: UUID) async {
        do {
            let cid = try await OwlVideoNet.bilibiliCID(bvid: bvid, episode: episode)
            guard token == loadToken, isOpen else { return }
            fetchCaptions(bvid: bvid, cid: cid, episode: episode, token: token)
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
            openDate = .now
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

    private func fetchCaptions(bvid: String, cid: Int64, episode: Int, token: UUID) {
        captionLoading = true
        captionListingTask = Task { [weak self] in
            let found = try? await OwlVideoNet.bilibiliCaptionTracks(bvid: bvid, cid: cid, episode: episode)
            guard !Task.isCancelled, let self, self.loadToken == token else { return }
            self.captionTracks = found ?? []
            self.captionLoading = false
            if self.selectedCaptionID == nil { self.captionOn = false }
            if found == nil { self.captionStatus = "字幕列表读取失败。可到 B 站原视频查看。" }
            else { self.captionStatus = self.captionTracks.isEmpty ? "B 站没有向这个播放器提供字幕。" : nil }
            if let preferred = self.preferredCaptionID,
               let track = self.captionTracks.first(where: { $0.id == preferred }) {
                self.setCaption(track, remember: false)
            }
        }
    }

    fileprivate func setCaption(_ track: OwlBilibiliCaptionTrack?, remember: Bool = true) {
        guard kind == .bilibili else { return }
        captionTrackTask?.cancel()
        captionTimeline = nil
        nativeCaption = nil
        selectedCaptionID = track?.id
        captionOn = track != nil
        if let track { lastNativeCaptionID = track.id }
        if remember {
            preferredCaptionID = track?.id
            UserDefaults.standard.set(track?.id, forKey: "owlVideo.captionLanguage")
        }
        captionStatus = nil
        captionLoading = track != nil
        guard let track else { return }
        let token = loadToken
        captionTrackTask = Task { [weak self] in
            let timeline = try? await OwlVideoNet.bilibiliCaptions(track: track)
            guard !Task.isCancelled, let self, self.loadToken == token,
                  self.selectedCaptionID == track.id else { return }
            self.captionLoading = false
            self.captionTimeline = timeline
            if timeline == nil {
                self.captionStatus = "这条字幕暂时载入不了。可切换 B 站播放器查看。"
            }
            self.updateNativeCaption()
        }
    }

    private func updateNativeCaption() {
        let text: String?
        if isSeeking {
            text = nil
        } else if kind == .bilibili && !isWeb {
            text = captionTimeline?.text(at: position)
        } else if kind == .av, captionOn == true {
            // F07 local track (imported SRT/VTT) or embedded legible.
            text = localCaptionTimeline?.text(at: position)
                ?? embeddedCaptionText
        } else {
            text = nil
        }
        if nativeCaption != text { nativeCaption = text }
    }

    /// F07: attach an imported SRT/VTT timeline to this session.
    func setLocalCaptions(_ timeline: OwlLocalCaptionTimeline?) {
        localCaptionTimeline = timeline
        localCaptionName = timeline?.name
        if timeline != nil { captionOn = true }
        updateNativeCaption()
    }

    /// F07 embedded legible track: select it on the current item and
    /// collect its cues for display + screenshot synthesis.
    func prepareEmbeddedCaptions() {
        guard kind == .av, let item = localPlayer.currentItem else { return }
        let asset = item.asset
        Task { [weak self] in
            let group = try? await asset.loadMediaSelectionGroup(for: .legible)
            guard let self, let group, !group.options.isEmpty,
                  self.localPlayer.currentItem === item else { return }
            self.hasEmbeddedCaptions = true
            if self.captionOn == nil { self.captionOn = true }
            if self.captionOn == true {
                item.select(group.defaultOption ?? group.options[0], in: group)
            }
            let output = AVPlayerItemLegibleOutput()
            output.setDelegate(self, queue: .main)
            if !item.outputs.contains(where: { $0 is AVPlayerItemLegibleOutput }) {
                item.add(output)
                self.legibleOutput = output
            }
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

    private func resetWebCaptions() {
        webCaptionTask?.cancel()
        webCaptionTask = nil
        webCaptionTracks = []
        webCaptionLoading = false
        webCaptionStatus = nil
        webCaptionMenuOpen = false
    }

    private func resetCaptions() {
        captionListingTask?.cancel()
        captionListingTask = nil
        captionTrackTask?.cancel()
        captionTrackTask = nil
        captionTracks = []
        selectedCaptionID = nil
        captionLoading = false
        captionStatus = nil
        captionTimeline = nil
        nativeCaption = nil
        captionOn = nil
        resetWebCaptions()
    }

    func close() {
        resumePlaylistSource = nil
        loadToken = UUID()
        biliFocusTask?.cancel()
        biliFocusTask = nil
        wantsBiliFocus = true
        biliFocusHint = nil
        nativeLoading?.cancel()
        nativeLoading = nil
        resetCaptions()
        localPlayer.pause()
        localPlayer.removeAllItems()
        segments = []
        segmentItems = []
        if let view = webView {
            view.navigationDelegate = nil
            view.uiDelegate = nil
            view.stopLoading()
            view.loadHTMLString("", baseURL: nil)
        }
        webView = nil
        youtubeNavigation = nil
        playlistSource = nil
        playlistCheckpoint = OwlPlaylistCheckpoint()
        youtubeRoute = .iframe
        youtubeCanTryDirect = false
        youtubeNeedsSafari = false
        youtubeRequestedStart = 0
        youtubeEverPlayed = false
        youtubeAutoDegraded = false
        showsBilibiliOriginal = false
        showsBilibiliEmbed = false
        embedRestricted = false
        presentation = .floating
        seekFailure = nil
        outOfRangeTarget = nil
        isScrubbing = false
        switchWatchdog?.cancel()
        switchWatchdog = nil
        previousSession = nil
        canRestorePrevious = false
        localCaptionTimeline = nil
        localCaptionName = nil
        embeddedCaptionText = nil
        hasEmbeddedCaptions = false
        legibleOutput = nil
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
        isSeeking = false
        playIntent = false
        playAttempts = 0
        lastPlayAttempt = nil
        lastCaptureDiagnostic = nil
        captionHintTask?.cancel()
        captionHintTask = nil
        captionOn = nil
        captionHint = nil
        lastNativeCaptionID = nil
    }

    // MARK: Web page loading

    private func loadWebPage(startAt seconds: Double?) {
        guard let view = webView, let target else { return }
        // Floor, never round (F08): 201.8 -> t=201 / start=201.
        let start = seconds.map { OwlVideoTime.startSecond(seconds: $0) } ?? 0
        switch target {
        case .bilibili(let bvid, let episode):
            if showsBilibiliEmbed {
                // Official embed: p from 1, t floored (F08).
                guard let url = OwlBilibiliEmbed.url(
                    bvid: bvid, episode: episode, start: start,
                    autoplay: playIntent) else { return }
                view.scrollView.isScrollEnabled = false
                view.load(URLRequest(url: url))
                return
            }
            guard let url = OwlBilibiliEmbed.watchURL(bvid: bvid, episode: episode, start: start) else { return }
            wantsBiliFocus = true
            biliFocusHint = nil
            biliFocusTask?.cancel()
            view.scrollView.isScrollEnabled = true
            view.load(URLRequest(url: url))
        case .youtube(let videoID, let playlistID, let index, let byIndex):
            youtubePageToken = UUID()
            youtubeRouteSince = .now
            view.scrollView.isScrollEnabled = youtubeRoute == .watch
            if youtubeRoute == .watch {
                // Direct official YouTube watch page in the persistent cookie jar (#9).
                view.customUserAgent = nil
                guard let resolved = videoID ?? markVideoID ?? youtubeListedID,
                      let watch = OwlYouTubeEmbed.publicURL(videoID: resolved, playlistID: playlistID, start: start) else {
                    error = "未确认这一集的视频，请在原站选择分集。"
                    return
                }
                youtubeNavigation = view.load(URLRequest(url: watch))
            } else if let origin = OwlYouTubeEmbed.origin(bundleID: Bundle.main.bundleIdentifier),
                      let html = OwlYouTubeEmbed.page(videoID: videoID, playlistID: playlistID,
                                                      index: index, start: start, origin: origin,
                                                      token: youtubePageToken, autoplay: playIntent, byIndex: byIndex) {
                // Main route: IFrame API in a local page whose baseURL
                // is the bundle-ID origin, matching the embed origin /
                // widget_referrer so YouTube accepts the client identity
                // (error 153 otherwise). Honest WKWebView UA here.
                view.customUserAgent = nil
                youtubeNavigation = view.loadHTMLString(html, baseURL: origin)
            } else {
                error = "无法生成 YouTube 内嵌播放器。可在 YouTube 打开。"
            }
        case .web(let url):
            view.scrollView.isScrollEnabled = true
            view.load(URLRequest(url: url))
        case .local, .direct:
            break
        }
    }

    /// Use YouTube's documented explicit-Referer integration only for
    /// connection/client-identity issues, never a content-owner restriction.
    fileprivate func tryDirectYouTube() {
        guard isOpen, isYouTube, youtubeCanTryDirect, !youtubeDirect, let view = webView,
              case .youtube(let id, let list, let index, let byIndex)? = target,
              let origin = OwlYouTubeEmbed.origin(bundleID: Bundle.main.bundleIdentifier),
              let url = OwlYouTubeEmbed.embedURL(videoID: webVideoID ?? id, playlistID: list,
                                               start: linkSeconds, origin: origin, javascript: false, autoplay: playIntent,
                                               playlistIndex: byIndex && webVideoID == nil ? index : nil)
        else { return }
        var request = URLRequest(url: url)
        request.setValue(origin.absoluteString, forHTTPHeaderField: "Referer")
        view.customUserAgent = nil
        view.scrollView.isScrollEnabled = false
        youtubeRouteSince = .now
        youtubeRequestedStart = Double(linkSeconds)
        youtubePageToken = UUID()
        seekGeneration += 1
        youtubeRoute = .direct
        // This route has no clock bridge. Keep the requested position for
        // the original-site button and leave transport to the embedded UI.
        playIntent = false
        everReady = false
        needsTapToPlay = false
        seekFailure = nil
        youtubeCanTryDirect = false
        pendingSeek = nil
        isSeeking = false
        error = nil
        ready = false
        playing = false
        youtubeNavigation = view.load(request)
    }

    /// 101/150 (author disabled embedding) or a manual request: try the
    /// watch page in the same persistent cookie jar before giving up to
    /// the Safari sheet / external app.
    fileprivate func tryWatchYouTube(reason: String? = nil) {
        guard isOpen, isYouTube, youtubeRoute != .watch, webView != nil else { return }
        guard markVideoID != nil || youtubeListedID != nil else {
            playIntent = false
            isSeeking = false
            ready = false
            youtubeNeedsSafari = true
            let message = "未能确认播放列表中的这一集。请点「原站播放」选择分集，或重试播放。已保留原时间点。"
            if error != message { error = message }
            return
        }
        let requested = pendingSeek ?? seekFailure ?? (everReady ? position : youtubeRequestedStart)
        youtubeRoute = .watch
        youtubeNeedsSafari = false
        youtubeCanTryDirect = false
        seekGeneration += 1
        seekReadySince = nil
        seekRetried = false
        seekApplied = false
        seekFailure = nil
        pendingSeek = requested > 0 ? requested : nil
        isSeeking = pendingSeek != nil
        seekRequestedAt = .now
        playIntent = true
        ready = false
        everReady = false
        playing = false
        error = nil
        needsTapToPlay = false
        playAttempts = 0
        lastPlayAttempt = nil
        openDate = .now
        resetWebCaptions()
        loadWebPage(startAt: pendingSeek ?? position)
        if let reason { setCaptionHint(reason) }
    }

    /// Pause whatever is playing (recording start, F04).
    func pause() {
        guard isOpen else { return }
        if youtubeDirect { webView?.pauseAllMediaPlayback(completionHandler: nil); return }
        guard playing || playIntent else { return }
        playIntent = false
        if isWeb {
            Task { _ = await run(bili: "v.pause(); return true",
                                 yt: "p.pauseVideo(); return true") }
        } else {
            localPlayer.pause()
        }
        playing = false
    }

    fileprivate func pauseForSafariSheet() {
        playIntent = false
        if youtubeDirect { webView?.pauseAllMediaPlayback(completionHandler: nil) }
        else if isWeb { Task { _ = await run(bili: "v.pause(); return true", yt: "p.pauseVideo(); return true") } }
        else { localPlayer.pause() }
        playing = false
    }

    fileprivate func retryPublicPlayer() {
        guard isOpen, let target else { return }
        var retry = target
        if case .youtube(_, let list, let index, _) = target, let video = markVideoID {
            retry = .youtube(videoID: video, playlistID: list, index: episode ?? index)
        }
        open(target: retry, title: title, at: pendingSeek ?? seekFailure ?? (isYouTube && !everReady ? youtubeRequestedStart : position),
             autoplay: playing || playIntent || isYouTube,
             bilibiliOriginal: showsBilibiliOriginal, playlistSource: playlistSource)
    }

    fileprivate func openOfficialPage(_ url: URL) {
        playIntent = false
        if youtubeDirect { webView?.pauseAllMediaPlayback(completionHandler: nil) }
        else if isWeb {
            Task { _ = await run(bili: "v.pause(); return true", yt: "p.pauseVideo(); return true") }
        } else { localPlayer.pause() }
        UIApplication.shared.open(url, options: [:]) { [weak self] opened in
            guard !opened else { return }
            Task { @MainActor [weak self] in self?.error = "暂时打不开官方页面。请检查系统浏览器是否可用。" }
        }
    }

    static func bilibiliPageURL(bvid: String, episode: Int, start: Int) -> URL? {
        OwlBilibiliEmbed.watchURL(bvid: bvid, episode: episode, start: start)
    }

    /// Use Bilibili's own “网页全屏”, which retains the real controls
    /// (including account-visible CC/AI choices), not a cropped site or
    /// third-party reimplementation. No click if we cannot identify that
    /// exact control. Default layout never programmatically clicks Play.
    fileprivate func toggleBiliFocus() {
        requestBiliFocus(!wantsBiliFocus)
    }

    private func requestBiliFocus(_ focus: Bool) {
        guard showsBilibiliOriginal, let view = webView,
              case .bilibili(let bvid, let part)? = target,
              view.url.map({ OwlBilibiliEmbed.isOfficialWatch($0, expectedVideoID: bvid, expectedEpisode: part) }) == true
        else { return }
        biliFocusTask?.cancel()
        wantsBiliFocus = focus
        biliFocusHint = nil
        view.scrollView.isScrollEnabled = !focus
        let token = loadToken
        let script = OwlBiliWatchScript.focus(wanted: focus)
        biliFocusTask = Task { [weak self, weak view] in
            guard let self, let view else { return }
            var clicked = false
            for _ in 0..<24 {
                guard !Task.isCancelled, self.loadToken == token, self.webView === view else { return }
                let result = try? await view.callAsyncJavaScript(script, arguments: ["mayClick": !clicked],
                    in: nil, contentWorld: .defaultClient) as? String
                guard !Task.isCancelled, self.loadToken == token else { return }
                if result == "matched" { return }
                if result == "clicked" { clicked = true }
                try? await Task.sleep(for: .milliseconds(350))
            }
            guard !Task.isCancelled, self.loadToken == token else { return }
            view.scrollView.isScrollEnabled = true
            self.wantsBiliFocus = false
            self.biliFocusHint = focus
                ? "B 站未进入网页全屏。可用原页的「网页全屏」，或在 B 站打开。"
                : "当前仍是 B 站网页全屏；可使用画面里的退出按钮。"
        }
    }

    // MARK: Transport controls

    func togglePlay() {
        guard isOpen, !youtubeDirect else { return }
        if playing {
            playIntent = false
            needsTapToPlay = false
            if isWeb { Task { _ = await run(bili: "v.pause(); return true", yt: "p.pauseVideo(); return true") } }
            else { localPlayer.pause() }
            playing = false
        } else {
            playIntent = true
            needsTapToPlay = false
            playAttempts = 0
            lastPlayAttempt = nil
            // A late manual play gets a fresh stall window; without
            // this the degrader would fire on the next poll before
            // playback has a chance to start.
            if isYouTube, youtubeRoute == .iframe, !youtubeEverPlayed {
                youtubeRouteSince = .now
            }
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
        guard isOpen, isWeb, playIntent, !youtubeDirect else { return }
        if isYouTube, youtubeRoute == .iframe {
            playAttempts += 1
            lastPlayAttempt = .now
            _ = await run(bili: "return true", yt: "p.playVideo(); return true")
            return
        }
        if isYouTube, let host = webView?.url?.host?.lowercased(),
           host.hasPrefix("consent.") || host == "accounts.google.com" {
            return
        }
        playAttempts += 1
        lastPlayAttempt = .now
        _ = await run(bili: "v.play().catch(() => {}); return true",
                      yt: """
                      v.setAttribute('playsinline', '');
                      v.setAttribute('webkit-playsinline', '');
                      if (!v.paused && !v.ended) return true;
                      // A click plus play() could toggle a page already starting
                      // back into pause. Leave a denied gesture to the user.
                      const result = v.play();
                      if (result) result.catch(() => {});
                      return true;
                      """)
    }

    // MARK: Caption toggle (the 字幕 button)

    private func setCaptionHint(_ hint: String) {
        captionHint = hint
        captionHintTask?.cancel()
        captionHintTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            self?.captionHint = nil
        }
    }

    /// Tap on 字幕 toggles captions directly in whichever player is
    /// showing: the native caption track, or the web player's own
    /// CC/subtitle control. Long-press keeps language/track choices.
    fileprivate func toggleCaptions() {
        guard isOpen else { return }
        if isWeb {
            if youtubeDirect {
                setCaptionHint("此模式请点画面内 YouTube 的 CC 字幕按钮")
                return
            }
            Task { await toggleWebCaptions() }
            return
        }
        if kind == .av {
            // F07 local: imported SRT/VTT or embedded legible track.
            if localCaptionTimeline == nil && !hasEmbeddedCaptions {
                setCaptionHint("这个视频还没有字幕轨，点「字幕」可导入 SRT/VTT 字幕文件")
                return
            }
            captionOn = captionOn != true
            setCaptionHint(captionOn == true
                ? "字幕已开：\(localCaptionName ?? "内嵌字幕轨")"
                : "字幕已关")
            updateNativeCaption()
            return
        }
        guard kind == .bilibili else { return }
        if let selectedCaptionID {
            lastNativeCaptionID = selectedCaptionID
            // remember: false keeps the stored language preference.
            setCaption(nil, remember: false)
            setCaptionHint("字幕已关")
            return
        }
        let track = captionTracks.first(where: { $0.id == lastNativeCaptionID })
            ?? captionTracks.first(where: { $0.id == preferredCaptionID })
            ?? captionTracks.first(where: { $0.isAI })
            ?? captionTracks.first
        guard let track else {
            captionOn = false
            setCaptionHint(captionLoading ? "正在读取 B 站字幕，稍后再点"
                : "此视频未向自带播放器提供字幕，可切到 B 站播放器开 CC/AI 字幕")
            return
        }
        setCaption(track)
        setCaptionHint("字幕已开：\(track.displayName)")
    }

    private func toggleWebCaptions() async {
        guard let view = webView, isWeb, !youtubeDirect else { return }
        if isYouTube, youtubeRoute == .iframe {
            let token = loadToken
            let turningOn = captionOn != true
            let result = await youtubeJS(turningOn
                ? "s.captionsWanted = true; s.captionAttempts = 0; if (s.pickCaptions) s.pickCaptions(); return true"
                : "s.captionsWanted = false; try { p.unloadModule('captions'); } catch (_) {} return true")
            guard token == loadToken, isOpen else { return }
            if result != nil {
                captionOn = turningOn
                setCaptionHint(turningOn ? "已请求打开 YouTube 字幕（自动字幕）" : "字幕已关")
                if !turningOn {
                    webCaptionTracks = webCaptionTracks.map { var t = $0; t.selected = false; return t }
                }
            } else {
                setCaptionHint("播放器未就绪，稍后再点字幕")
            }
            return
        }
        if showsBilibiliOriginal {
            guard case .bilibili(let bvid, let part)? = target,
                  view.url.map({ OwlBilibiliEmbed.isOfficialWatch($0, expectedVideoID: bvid, expectedEpisode: part) }) == true
            else {
                setCaptionHint("B 站页面未就绪，稍后再点字幕")
                return
            }
        }
        let token = loadToken
        let script = isYouTube ? Self.youtubeCaptionToggleScript : Self.bilibiliCaptionToggleScript
        let result = try? await view.callAsyncJavaScript(script, arguments: [:],
                                                         in: nil, contentWorld: .defaultClient)
        guard token == loadToken, isOpen, webView === view else { return }
        let state = (result as? [String: Any])?["state"] as? String
        let label = (result as? [String: Any])?["label"] as? String
        switch state {
        case "on":
            captionOn = true
            setCaptionHint(label.map { "字幕已开：\($0)" } ?? "字幕已开")
        case "off":
            captionOn = false
            setCaptionHint("字幕已关")
        case "menu":
            setCaptionHint(isYouTube ? "已打开 YouTube 设置，请在画面内选「字幕」"
                                     : "已打开 B 站字幕菜单，请在画面内选择")
        default:
            setCaptionHint(isYouTube ? "没找到 YouTube 字幕按钮，可点画面内设置里的「字幕」"
                                     : "没找到 B 站字幕按钮，可点画面内的 CC/字幕菜单")
        }
    }

    /// Click Bilibili's own subtitle button; if it opens a menu, pick
    /// 关闭 when captions were on, else the AI/Chinese track.
    private static let bilibiliCaptionToggleScript = """
        const sleep = ms => new Promise(r => setTimeout(r, ms));
        const visible = el => {
          if (!el) return false;
          const r = el.getBoundingClientRect(), s = getComputedStyle(el);
          return r.width > 0 && r.height > 0 && s.display !== 'none' && s.visibility !== 'hidden';
        };
        const textOf = el => (el.innerText || el.textContent || '').trim();
        const panelOn = Array.from(document.querySelectorAll(
          '.bpx-player-subtitle-panel-text, .bpx-player-subtitle-panel span'))
          .some(el => visible(el) && textOf(el));
        let button = null;
        for (const selector of ['.bpx-player-ctrl-subtitle',
                                '.bilibili-player-video-btn-subtitle',
                                '.squirtle-subtitle-wrap']) {
          button = document.querySelector(selector);
          if (button) break;
        }
        if (!button) return {state: 'notfound'};
        let wasOn = panelOn || button.getAttribute('aria-pressed') === 'true'
          || /active|selected/.test(button.className || '');
        button.click();
        await sleep(450);
        const items = Array.from(document.querySelectorAll(
          '.bpx-player-ctrl-subtitle-menu-item, .bilibili-player-video-subtitle-menu-item,'
          + ' [class*="subtitle-menu"] [class*="item"], [class*="subtitle"] [class*="menu-item"]'))
          .filter(visible);
        if (!items.length) return {state: wasOn ? 'off' : 'on'};
        const selected = items.find(el => /active|selected|checked/.test(el.className || '')
          || el.getAttribute('aria-checked') === 'true');
        if (selected && !/关闭|off/i.test(textOf(selected))) wasOn = true;
        let pick = null;
        if (wasOn) {
          pick = items.find(el => /关闭|off/i.test(textOf(el)));
        } else {
          pick = items.find(el => /AI|中文|简体|繁体/i.test(textOf(el)) && !/关闭/.test(textOf(el)))
            || items.find(el => !/关闭|off/i.test(textOf(el)));
        }
        if (!pick) return {state: 'menu'};
        const label = textOf(pick);
        pick.click();
        await sleep(250);
        return {state: wasOn ? 'off' : 'on', label: label};
        """

    /// Click YouTube's own CC button when present; on the mobile watch
    /// page captions live in the settings menu, so walk that instead:
    /// gear -> 字幕/Captions -> 关闭/Off or a language (auto-generated
    /// preferred, which keeps the watch page's auto captions).
    private static let youtubeCaptionToggleScript = """
        const sleep = ms => new Promise(r => setTimeout(r, ms));
        const visible = el => {
          if (!el) return false;
          const r = el.getBoundingClientRect(), s = getComputedStyle(el);
          return r.width > 0 && r.height > 0 && s.display !== 'none' && s.visibility !== 'hidden';
        };
        const textOf = el => (el.innerText || el.textContent || '').trim();
        const firstVisible = selectors => {
          for (const selector of selectors) {
            const found = Array.from(document.querySelectorAll(selector)).find(visible);
            if (found) return found;
          }
          return null;
        };
        const cc = firstVisible(['.ytp-subtitles-button',
          'button[aria-label*="字幕"]', 'button[aria-label*="Captions"]',
          'button[aria-label*="Subtitles"]', 'button[aria-label*="captions"]']);
        if (cc) {
          const wasOn = cc.getAttribute('aria-pressed') === 'true';
          cc.click();
          await sleep(300);
          const pressed = cc.getAttribute('aria-pressed');
          return {state: pressed === 'true' ? 'on' : pressed === 'false' ? 'off'
            : (wasOn ? 'off' : 'on')};
        }
        const gear = firstVisible(['.ytp-settings-button',
          'button[aria-label*="设置"]', 'button[aria-label*="Settings"]']);
        if (!gear) return {state: 'notfound'};
        gear.click();
        await sleep(550);
        const menuItems = () => Array.from(document.querySelectorAll(
          '.ytp-menuitem, ytm-menu-item, [role="menuitem"], tp-yt-paper-item, .menu-item'))
          .filter(visible);
        const captionItem = menuItems().find(el => /字幕|Captions|Subtitles/i.test(textOf(el)));
        if (!captionItem) return {state: 'menu'};
        const captionText = textOf(captionItem);
        const wasOn = !/关闭|Off|无/i.test(captionText);
        captionItem.click();
        await sleep(550);
        const options = menuItems();
        if (!options.length) return {state: 'menu'};
        let pick = null;
        if (wasOn) {
          pick = options.find(el => /关闭|Off/i.test(textOf(el)));
        } else {
          pick = options.find(el => /自动生成|auto-generated|中文/i.test(textOf(el))
              && !/关闭|Off/i.test(textOf(el)))
            || options.find(el => !/关闭|Off/i.test(textOf(el)));
        }
        if (!pick) return {state: 'menu'};
        const label = textOf(pick);
        pick.click();
        await sleep(250);
        return {state: wasOn ? 'off' : 'on', label: label};
        """

    // MARK: Web caption track list (the 字幕 panel)

    /// Load the showing web player's caption tracks for the panel:
    /// Bilibili original reads its subtitle menu, YouTube IFrame reads
    /// the captions tracklist, YouTube watch walks its settings menu.
    fileprivate func loadWebCaptionTracks() {
        guard isOpen, isWeb, !youtubeDirect else { return }
        webCaptionLoading = true
        webCaptionStatus = nil
        webCaptionTask?.cancel()
        let token = loadToken
        webCaptionTask = Task { [weak self] in
            guard let self else { return }
            let tracks = await self.fetchWebCaptionTracks()
            guard !Task.isCancelled, self.loadToken == token, self.isOpen else { return }
            self.webCaptionLoading = false
            if let tracks {
                self.webCaptionTracks = tracks
                if let selected = tracks.first(where: { $0.selected }) {
                    self.captionOn = !Self.isCaptionOffLabel(selected.label)
                }
                self.webCaptionStatus = tracks.isEmpty
                    ? (self.isYouTube ? "此视频没有可用的字幕轨，或播放器还没载入字幕列表。"
                                      : "B 站字幕菜单里没有可用的字幕轨。")
                    : nil
            } else {
                self.webCaptionStatus = self.isYouTube
                    ? "没读到 YouTube 字幕列表，可点画面内设置里的「字幕」。"
                    : "没读到 B 站字幕列表，可点画面内的 CC/字幕菜单。"
            }
        }
    }

    static func isCaptionOffLabel(_ label: String) -> Bool {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return text == "关闭" || text == "off" || text == "无" || text.hasPrefix("关闭字幕")
    }

    private func fetchWebCaptionTracks() async -> [OwlWebCaptionTrack]? {
        if isYouTube, youtubeRoute == .iframe {
            let result = await youtubeJS("""
                let list = [];
                try { list = p.getOption('captions', 'tracklist') || []; } catch (_) {}
                let current = null;
                try { current = p.getOption('captions', 'track'); } catch (_) {}
                const currentCode = current && current.languageCode ? current.languageCode : '';
                return list.map(t => ({
                  id: String(t.languageCode || '') + '|' + String(t.kind || ''),
                  code: String(t.languageCode || ''),
                  label: String(t.displayName || t.languageName || t.languageCode || '')
                    + (t.kind === 'asr' ? '（自动生成）' : ''),
                  selected: !!currentCode && t.languageCode === currentCode
                })).filter(t => t.id && t.label);
                """)
            guard let rows = result as? [[String: Any]] else { return nil }
            return rows.compactMap { row in
                guard let id = row["id"] as? String, let label = row["label"] as? String else { return nil }
                return OwlWebCaptionTrack(id: id, label: label,
                                          selected: row["selected"] as? Bool ?? false,
                                          code: row["code"] as? String ?? "")
            }
        }
        guard let view = webView else { return nil }
        if showsBilibiliOriginal {
            guard case .bilibili(let bvid, let part)? = target,
                  view.url.map({ OwlBilibiliEmbed.isOfficialWatch($0, expectedVideoID: bvid, expectedEpisode: part) }) == true
            else { return nil }
        }
        let script = isYouTube ? Self.youtubeCaptionMenuScript : Self.bilibiliCaptionMenuScript
        let result = try? await view.callAsyncJavaScript(script, arguments: ["mode": "list", "label": ""],
                                                         in: nil, contentWorld: .defaultClient)
        guard let dict = result as? [String: Any], dict["state"] as? String == "ok",
              let rows = dict["tracks"] as? [[String: Any]] else { return nil }
        webCaptionMenuOpen = true
        var seen = Set<String>()
        return rows.compactMap { row in
            guard let label = (row["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !label.isEmpty, label.count <= 40, !label.contains("设置"),
                  !label.lowercased().contains("settings"), seen.insert(label).inserted else { return nil }
            return OwlWebCaptionTrack(id: label, label: label, selected: row["selected"] as? Bool ?? false)
        }
    }

    /// Select a track from the panel; nil turns captions off.
    fileprivate func selectWebCaption(_ track: OwlWebCaptionTrack?) {
        // The panel dismissing must not also close the web menu under
        // the selection script; selecting closes it itself.
        webCaptionMenuOpen = false
        guard isOpen, isWeb, !youtubeDirect else { return }
        let token = loadToken
        webCaptionTask?.cancel()
        webCaptionTask = Task { [weak self] in
            guard let self else { return }
            if self.isYouTube, self.youtubeRoute == .iframe {
                let code = (track?.code ?? "").filter { $0.isLetter || $0.isNumber || $0 == "-" }
                let result = await self.youtubeJS(track == nil
                    ? "s.captionsWanted = false; try { p.unloadModule('captions'); } catch (_) {} return true"
                    : "s.captionsWanted = true; try { p.loadModule('captions'); } catch (_) {} try { p.setOption('captions', 'track', {languageCode: '\(code)'}); } catch (_) {} return true")
                guard !Task.isCancelled, self.loadToken == token, self.isOpen else { return }
                if result != nil {
                    self.captionOn = track != nil
                    self.webCaptionTracks = self.webCaptionTracks.map {
                        var t = $0; t.selected = t.id == track?.id; return t
                    }
                    self.setCaptionHint(track.map { "字幕已开：\($0.label)" } ?? "字幕已关")
                } else {
                    self.setCaptionHint("播放器未就绪，稍后再选字幕")
                }
                return
            }
            guard let view = self.webView else { return }
            let script = self.isYouTube ? Self.youtubeCaptionMenuScript : Self.bilibiliCaptionMenuScript
            let result = try? await view.callAsyncJavaScript(
                script, arguments: ["mode": "select", "label": track?.label ?? "__off__"],
                in: nil, contentWorld: .defaultClient)
            guard !Task.isCancelled, self.loadToken == token, self.isOpen, self.webView === view else { return }
            let state = (result as? [String: Any])?["state"] as? String
            switch state {
            case "on":
                self.captionOn = true
                self.webCaptionTracks = self.webCaptionTracks.map {
                    var t = $0; t.selected = t.id == track?.id; return t
                }
                self.setCaptionHint(track.map { "字幕已开：\($0.label)" } ?? "字幕已开")
            case "off":
                self.captionOn = false
                self.webCaptionTracks = self.webCaptionTracks.map {
                    var t = $0; t.selected = Self.isCaptionOffLabel(t.label); return t
                }
                self.setCaptionHint("字幕已关")
            default:
                self.setCaptionHint("没能在画面内切换字幕，可点画面内的字幕菜单选择")
            }
        }
    }

    /// Panel dismissed without a selection: close the web menu we opened.
    fileprivate func closeWebCaptionMenuIfNeeded() {
        guard webCaptionMenuOpen, isWeb, !youtubeDirect,
              !(isYouTube && youtubeRoute == .iframe), let view = webView else {
            webCaptionMenuOpen = false
            return
        }
        webCaptionMenuOpen = false
        let script = isYouTube ? Self.youtubeCaptionMenuScript : Self.bilibiliCaptionMenuScript
        Task { _ = try? await view.callAsyncJavaScript(script, arguments: ["mode": "close", "label": ""],
                                                       in: nil, contentWorld: .defaultClient) }
    }

    /// Bilibili subtitle menu: list / select by label / close.
    private static let bilibiliCaptionMenuScript = """
        const sleep = ms => new Promise(r => setTimeout(r, ms));
        const visible = el => {
          if (!el) return false;
          const r = el.getBoundingClientRect(), s = getComputedStyle(el);
          return r.width > 0 && r.height > 0 && s.display !== 'none' && s.visibility !== 'hidden';
        };
        const textOf = el => (el.innerText || el.textContent || '').trim();
        let button = null;
        for (const selector of ['.bpx-player-ctrl-subtitle',
                                '.bilibili-player-video-btn-subtitle',
                                '.squirtle-subtitle-wrap']) {
          button = document.querySelector(selector);
          if (button) break;
        }
        const items = () => Array.from(document.querySelectorAll(
          '.bpx-player-ctrl-subtitle-menu-item, .bilibili-player-video-subtitle-menu-item,'
          + ' [class*="subtitle-menu"] [class*="item"], [class*="subtitle"] [class*="menu-item"]'))
          .filter(visible);
        if (mode === 'close') {
          if (items().length && button) { button.click(); await sleep(200); }
          return {state: 'closed'};
        }
        if (!items().length) {
          if (!button) return {state: 'notfound', tracks: []};
          button.click();
          await sleep(500);
        }
        const list = items();
        if (!list.length) return {state: 'notfound', tracks: []};
        if (mode === 'list') {
          return {state: 'ok', tracks: list.map(el => ({
            label: textOf(el),
            selected: /active|selected|checked/.test(el.className || '')
              || el.getAttribute('aria-checked') === 'true'
          }))};
        }
        const pick = label === '__off__'
          ? list.find(el => /^(关闭|off|无)/i.test(textOf(el)))
          : list.find(el => textOf(el) === label) || list.find(el => textOf(el).includes(label));
        if (!pick) return {state: 'notfound'};
        pick.click();
        await sleep(300);
        return {state: label === '__off__' ? 'off' : 'on', label: textOf(pick)};
        """

    /// YouTube watch-page captions live in the settings menu:
    /// gear -> 字幕/Captions -> track list. List / select / close.
    private static let youtubeCaptionMenuScript = """
        const sleep = ms => new Promise(r => setTimeout(r, ms));
        const visible = el => {
          if (!el) return false;
          const r = el.getBoundingClientRect(), s = getComputedStyle(el);
          return r.width > 0 && r.height > 0 && s.display !== 'none' && s.visibility !== 'hidden';
        };
        const textOf = el => (el.innerText || el.textContent || '').trim();
        const firstVisible = selectors => {
          for (const selector of selectors) {
            const found = Array.from(document.querySelectorAll(selector)).find(visible);
            if (found) return found;
          }
          return null;
        };
        const menuItems = () => Array.from(document.querySelectorAll(
          '.ytp-menuitem, ytm-menu-item, [role="menuitem"], [role="option"], tp-yt-paper-item, .menu-item'))
          .filter(visible);
        const isOff = text => /^(关闭|off|无)$/i.test(text.trim());
        const captionOptions = () => {
          const options = menuItems();
          const looksLikeCaptions = options.some(el => isOff(textOf(el)))
            && !options.some(el => /播放速度|画质|quality|playback speed/i.test(textOf(el)));
          return looksLikeCaptions ? options : [];
        };
        const gear = () => firstVisible(['.ytp-settings-button',
          'button[aria-label*="设置"]', 'button[aria-label*="Settings"]']);
        if (mode === 'close') {
          document.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', bubbles: true}));
          await sleep(200);
          if (menuItems().length) { const g = gear(); if (g) g.click(); await sleep(200); }
          return {state: 'closed'};
        }
        let options = captionOptions();
        if (!options.length) {
          const g = gear();
          if (!g) return {state: 'notfound', tracks: []};
          if (!menuItems().length) { g.click(); await sleep(550); }
          const captionItem = menuItems().find(el => /字幕|Captions|Subtitles/i.test(textOf(el)));
          if (!captionItem) return {state: 'notfound', tracks: []};
          captionItem.click();
          await sleep(550);
          options = captionOptions().length ? captionOptions() : menuItems();
        }
        if (!options.length) return {state: 'notfound', tracks: []};
        if (mode === 'list') {
          return {state: 'ok', tracks: options.map(el => ({
            label: textOf(el),
            selected: el.getAttribute('aria-checked') === 'true'
              || /selected|active|checked/.test(el.className || '')
              || !!el.querySelector('[aria-checked="true"]')
          }))};
        }
        const pick = label === '__off__'
          ? options.find(el => isOff(textOf(el)))
          : options.find(el => textOf(el) === label) || options.find(el => textOf(el).includes(label));
        if (!pick) return {state: 'notfound'};
        pick.click();
        await sleep(300);
        return {state: label === '__off__' ? 'off' : 'on', label: textOf(pick)};
        """

    fileprivate func pauseUncoveredPlayerForDock() {
        guard usesUncoveredPlayer else { return }
        playIntent = false
        Task { _ = await run(bili: "v.pause(); return true", yt: "p.pauseVideo(); return true") }
    }

    func setRate(_ speed: Double) {
        guard [0.5, 0.75, 1, 1.25, 1.5, 2].contains(speed) else { return }
        rate = speed
        if isWeb {
            Task { _ = await run(bili: "v.playbackRate = \(speed); return true",
                                 yt: "p.setPlaybackRate(\(speed)); return true") }
        } else if playing {
            localPlayer.rate = Float(speed)
        }
    }

    /// 0...1, for the right-edge vertical swipe.
    @Published private(set) var volume: Double = 1

    func setVolume(_ value: Double) {
        // The web bridge should not queue one JavaScript call per display
        // frame for tiny unobservable changes during a long swipe.
        guard value.isFinite else { return }
        let rounded = (min(max(value, 0), 1) * 100).rounded() / 100
        guard rounded != volume else { return }
        volume = rounded
        applyVolume(rounded)
    }

    private func applyVolume(_ value: Double) {
        if isWeb {
            let token = loadToken
            Task { [weak self] in
                guard let self, self.volume == value, self.loadToken == token else { return }
                _ = await self.run(
                    bili: "v.volume = \(value); v.muted = \(value == 0); return true",
                    yt: "p.setVolume(\(Int((value * 100).rounded()))); if (\(value == 0)) p.mute(); else p.unMute(); return true")
            }
        } else {
            localPlayer.volume = Float(value)
        }
    }

    func jump(by delta: Double) {
        guard delta.isFinite, isOpen else { return }
        seek(to: (pendingSeek ?? position) + delta)
    }

    func seek(to seconds: Double, confirmedOutOfRange: Bool = false) {
        guard isOpen, seconds.isFinite else { return }
        resumePlaylistSource = nil
        // F07 片尾/超范围: keep the original target and ask, instead
        // of silently clamping to a different moment.
        if !confirmedOutOfRange, let duration, duration > 0,
           seconds > duration + 0.5 {
            outOfRangeTarget = seconds
            return
        }
        outOfRangeTarget = nil
        seekFailure = nil
        seekGeneration += 1
        let clamped = min(max(seconds, 0), duration ?? 315_360_000)
        pendingSeek = clamped
        seekApplied = false
        seekRequestedAt = .now
        seekReadySince = nil
        seekRetried = false
        isSeeking = true
        position = clamped
        updateNativeCaption()
        Task { await applyPendingSeek() }
    }

    /// F06 跳转失败重试: same target, fresh generation.
    fileprivate func retrySeek() {
        guard let target = seekFailure else { return }
        seekFailure = nil
        playIntent = true
        seek(to: target, confirmedOutOfRange: true)
    }

    /// A requested seek target is not a measured time.
    func currentTime() async -> Double? {
        guard isOpen, pendingSeek == nil, !isSeeking, !isScrubbing else { return nil }
        if showsBilibiliOriginal || showsBilibiliEmbed {
            guard let view = webView, matchesBiliPlayer(view), pendingSeek == nil else { return nil }
            // Never stamp a previous poll or requested position on the new
            // watch-page playback session.
            return await run(bili: "return v.readyState >= 1 && !v.seeking && Number.isFinite(v.currentTime) ? v.currentTime : null",
                             yt: "return null") as? Double
        }
        if isYouTube {
            guard pendingSeek == nil, !youtubeDirect else { return nil }
            let expected = noteClock
            let sample: [String: Any]?
            if youtubeRoute == .iframe {
                sample = await youtubeJS("return s.snapshot ? s.snapshot() : null") as? [String: Any]
            } else {
                sample = await run(bili: "return null", yt: """
                    const query = new URLSearchParams(location.search);
                    return {ready:v.readyState >= 1 && !v.seeking, time:v.currentTime,
                            videoID:query.get('v'), index:Number(query.get('index')) - 1};
                    """) as? [String: Any]
            }
            guard isOpen, noteClock == expected, pendingSeek == nil,
                  let sample, sample["ready"] as? Bool == true,
                  let seconds = sample["time"] as? Double, seconds.isFinite, seconds >= 0 else { return nil }
            if let index = (sample["index"] as? NSNumber)?.intValue, episode != nil,
               (0..<10_000).contains(index), index + 1 != episode { episode = index + 1 }
            if let id = sample["videoID"] as? String, OwlVideoSource.validYouTubeID(id) {
                if webVideoID != id {
                    acceptYouTubeID(id)
                    position = seconds
                }
            } else if episode != nil {
                // Never stamp a playlist time against an unidentified lesson.
                return nil
            }
            return seconds
        }
        if isWebCard {
            // Only a plain <video> the page itself exposes counts as
            // a clock; otherwise nil -> 手工输入 (F08/F09).
            guard pendingSeek == nil else { return nil }
            return await genericVideoTime()
        }
        if isWeb {
            if let seconds = await run(
                bili: "return v.readyState >= 1 && !v.seeking && Number.isFinite(v.currentTime) ? v.currentTime : null",
                yt: "const t = p.getCurrentTime(); return p.getDuration() > 0 && Number.isFinite(t) ? t : null") as? Double,
               seconds.isFinite, seconds >= 0 {
                return seconds
            }
            return nil
        }
        guard localPlayer.currentItem?.status == .readyToPlay else { return nil }
        if let segmented = segmentedPosition() { return segmented }
        let seconds = localPlayer.currentTime().seconds
        return seconds.isFinite && seconds >= 0 ? seconds : nil
    }

    /// Pause point + rate to restore when this source is reopened after
    /// the floating window closes (F05). Nil at the very start or once
    /// the part has finished, so a finished video restarts cleanly.
    func resumeSnapshot() -> (seconds: Double, rate: Double)? {
        guard isOpen, ready, pendingSeek == nil, !isScrubbing, !isSeeking, seekFailure == nil else { return nil }
        let seconds = immediateTime() ?? position
        guard seconds.isFinite, seconds > 1 else { return nil }
        if let duration, duration > 0, seconds >= duration - 0.5 { return nil }
        return (seconds, rate)
    }

    /// Synchronous media time for the native player, read in the button
    /// action itself so 记时间点/截图 freeze the click instant instead of
    /// whenever the async work happens to run (F06/F07). Web players have
    /// no synchronous clock; nil there means "ask via currentTime()".
    /// Generic <video> clock for the official embed / web card.
    private func genericVideoTime() async -> Double? {
        guard let view = webView, isWeb else { return nil }
        let token = loadToken
        let value = try? await view.evaluateJavaScript("""
        (() => { const v = document.querySelector('video');
          return v && v.readyState >= 1 && !v.seeking && Number.isFinite(v.currentTime)
            ? v.currentTime : null; })()
        """) as? Double
        guard token == loadToken, let value, value.isFinite, value >= 0
        else { return nil }
        return value
    }

    /// F07: the raw CMTime behind the frozen click, for local media.
    func immediateCMTime() -> CMTime? {
        guard isOpen, !isWeb, !isSeeking,
              localPlayer.currentItem?.status == .readyToPlay else { return nil }
        // A segment-local CMTime is not the clock of the full lesson.
        guard segments.isEmpty else { return nil }
        let time = localPlayer.currentTime()
        return time.isValid && time.seconds.isFinite && time.seconds >= 0 ? time : nil
    }

    func immediateTime() -> Double? {
        guard isOpen, !isWeb, !isSeeking,
              localPlayer.currentItem?.status == .readyToPlay else { return nil }
        if let segmented = segmentedPosition() { return segmented }
        let seconds = localPlayer.currentTime().seconds
        return seconds.isFinite && seconds >= 0 ? seconds : nil
    }

    // MARK: Screenshot

    struct CapturedFrame {
        let image: UIImage
        /// Moment the user asked for (the frozen click time).
        let seconds: Double
        /// Actual frame the image came from, when the source reports it
        /// (local decode, canvas sample). Stored beside the click ms;
        /// the jump target stays `seconds` (F07).
        let frameSeconds: Double?
    }

    /// Capture the frame at the frozen click moment `targetSeconds`
    /// (nil = read the clock now, legacy callers) and the captions for
    /// that moment, then draw only those captions onto the still (no
    /// player chrome). The returned click time is the frozen one even
    /// when extraction finishes seconds later at 2x (F06/F07).
    func captureFrame(at targetSeconds: Double? = nil) async -> CapturedFrame? {
        let token = loadToken
        guard isOpen else { return nil }
        lastCaptureDiagnostic = nil
        guard !isSeeking else {
            lastCaptureDiagnostic = "正在定位，等画面跳转后再截图"
            return nil
        }
        if isWeb, isYouTube {
            // #10: on YouTube watch route the <video> is same-origin, so try
            // canvas frame + visible caption extraction first (like Bilibili),
            // then fall back to cropping the visible player snapshot.
            if youtubeRoute == .watch, let sample = await webCaptureSample(), token == loadToken {
                if let raw = sample.image, !Self.isMostlyBlack(raw) {
                    let caption = (captureWithCaptions && !burnedInCaptions) ? sample.caption : nil
                    let frozen = targetSeconds ?? sample.seconds
                    return CapturedFrame(image: Self.renderCaption(caption, on: raw),
                                         seconds: frozen,
                                         frameSeconds: sample.seconds)
                }
            }
            if let shot = await webSnapshotCapture(), token == loadToken {
                return CapturedFrame(image: shot.image,
                                     seconds: targetSeconds ?? shot.seconds,
                                     frameSeconds: shot.frameSeconds ?? shot.seconds)
            }
            lastCaptureDiagnostic = "暂时截不到 YouTube 画面（可能是平台黑屏保护），时间点仍可记录"
            return nil
        }
        if let target, case .bilibili(let bvid, let episode) = target, isWeb {
            guard let view = webView, matchesBiliPlayer(view) else { return nil }
            // Bilibili watch page and official embed. takeSnapshot returns the video
            // layer black with only the subtitle DOM on top, so never
            // trust the snapshot first: composite a real decoded frame
            // (canvas draw, else the playurl MP4 segment) with the
            // caption text read in the same sample.
            let sample = await webCaptureSample()
            guard token == loadToken, matchesBiliPlayer(view) else { return nil }
            if let frozen = targetSeconds ?? sample?.seconds, frozen.isFinite, frozen >= 0 {
                let caption = (captureWithCaptions && !burnedInCaptions)
                    ? (captionTimeline?.text(at: frozen) ?? sample?.caption)
                    : nil
                if let sample, let raw = sample.image, !Self.isMostlyBlack(raw) {
                    return CapturedFrame(image: Self.renderCaption(caption, on: raw),
                                         seconds: frozen, frameSeconds: sample.seconds)
                }
                // Canvas was tainted (cross-origin) or drew the protected
                // black layer. The MP4 segment is a decoded file frame,
                // so accept it even if the scene itself is dark.
                if let raw = await bilibiliMP4Frame(bvid: bvid, episode: episode,
                                                    seconds: frozen),
                   token == loadToken, matchesBiliPlayer(view) {
                    return CapturedFrame(image: Self.renderCaption(caption, on: raw.image),
                                         seconds: frozen,
                                         frameSeconds: raw.frameSeconds ?? frozen)
                }
                guard token == loadToken else { return nil }
            }
            // Last resort: the visible surface, strict black check only.
            guard token == loadToken, matchesBiliPlayer(view) else { return nil }
            if let shot = await webSnapshotCapture(), token == loadToken, matchesBiliPlayer(view) {
                return CapturedFrame(image: shot.image,
                                     seconds: targetSeconds ?? shot.seconds,
                                     frameSeconds: shot.frameSeconds ?? shot.seconds)
            }
            if token == loadToken {
                lastCaptureDiagnostic = "暂时截不到 B 站画面（视频层黑屏且 MP4 抽帧失败），时间点仍可记录"
            }
            return nil
        }

        if isWebCard {
            if let shot = await webSnapshotCapture(), token == loadToken {
                return CapturedFrame(image: shot.image,
                                     seconds: targetSeconds ?? shot.seconds,
                                     frameSeconds: shot.frameSeconds ?? shot.seconds)
            }
            lastCaptureDiagnostic = "这个网页截不到画面（可能是黑屏保护），只记录时间文字"
            return nil
        }
        guard let item = localPlayer.currentItem, item.status == .readyToPlay else { return nil }
        let index = segmentItems.firstIndex(where: { $0 === item })
        // Frozen click moment mapped into the current segment; without
        // one, the item clock now. Never the completion-time clock.
        let seconds: Double
        let within: Double
        if let targetSeconds, targetSeconds.isFinite, targetSeconds >= 0 {
            seconds = targetSeconds
            within = max(0, targetSeconds - (index.map(segmentStart) ?? 0))
        } else {
            within = item.currentTime().seconds
            guard within.isFinite, within >= 0 else { return nil }
            seconds = within + (index.map(segmentStart) ?? 0)
        }
        // F07: synthesise only when 字幕开 + 截图带字幕 and the frame
        // is not already burned-in; local SRT/VTT counts the same.
        let caption = (captureWithCaptions && !burnedInCaptions
                       && captionOn != false)
            ? (captionTimeline?.text(at: seconds)
               ?? localCaptionTimeline?.text(at: seconds)
               ?? embeddedCaptionText)
            : nil
        // A decoded AVAsset frame is real even when the scene is dark,
        // so no black check here; only fall back when extraction fails.
        // Local files extract exact-frame; streamed segments get the
        // one-frame tolerance (see assetFrame).
        let exact: Bool
        if let target, case .local = target { exact = true } else { exact = false }
        // If playback crossed a segment boundary after the click, the
        // current item no longer holds the frozen frame; the MP4
        // segment fallback below maps the frozen time correctly.
        let frozenInCurrentSegment = segments.isEmpty || index.map {
            seconds >= segmentStart($0)
                && (segments[$0].seconds <= 0 || seconds < segmentStart($0) + segments[$0].seconds)
        } ?? true
        if frozenInCurrentSegment,
           let frame = await assetFrame(item.asset, at: within, exact: exact), token == loadToken {
            return CapturedFrame(image: Self.renderCaption(caption, on: frame.image),
                                 seconds: seconds,
                                 frameSeconds: (frame.frameSeconds ?? within)
                                     + (index.map(segmentStart) ?? 0))
        }
        if let target, case .bilibili(let bvid, let episode) = target,
           let frame = await bilibiliMP4Frame(bvid: bvid, episode: episode, seconds: seconds),
           token == loadToken {
            return CapturedFrame(image: Self.renderCaption(caption, on: frame.image),
                                 seconds: seconds,
                                 frameSeconds: frame.frameSeconds ?? seconds)
        }
        if token == loadToken { lastCaptureDiagnostic = "没能从当前视频帧截图" }
        return nil
    }

    /// Crop a WKWebView snapshot to the <video> rect so burned-in subtitle
    /// overlays are captured with the frame. Returns nil on black frames.
    private func webSnapshotCapture() async -> CapturedFrame? {
        guard let view = webView else { return nil }
        let info = try? await view.evaluateJavaScript("""
        (() => {
          const v = document.querySelector('#bilibili-player video, .bpx-player-container video, #movie_player video, .html5-main-video, video, #movie_player, iframe');
          if (!v) return null;
          if (v.tagName === 'VIDEO' && (v.readyState < 2 || !Number.isFinite(v.currentTime))) return null;
          const r = v.getBoundingClientRect();
          if (r.width < 40 || r.height < 40) return null;
          return {x:r.left, y:r.top, w:r.width, h:r.height,
                  seconds: v.tagName === 'VIDEO' ? v.currentTime : -1,
                  vw: window.innerWidth, vh: window.innerHeight};
        })()
        """) as? [String: Any]
        guard let info, let x = info["x"] as? Double, let y = info["y"] as? Double,
              let w = info["w"] as? Double, let h = info["h"] as? Double,
              let rawSeconds = info["seconds"] as? Double,
              let vw = info["vw"] as? Double, let vh = info["vh"] as? Double, vw > 0, vh > 0
        else { return nil }
        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = true
        guard let full = try? await view.takeSnapshot(configuration: config) else { return nil }
        // Map CSS pixels to snapshot pixels.
        let sx = full.size.width / vw, sy = full.size.height / vh
        let crop = CGRect(x: x * sx, y: y * sy, width: w * sx, height: h * sy)
            .intersection(CGRect(origin: .zero, size: full.size))
        guard crop.width > 40, crop.height > 40,
              let cg = full.cgImage?.cropping(to: crop.applying(
                CGAffineTransform(scaleX: full.scale, y: full.scale)))
        else { return nil }
        let image = UIImage(cgImage: cg, scale: full.scale, orientation: .up)
        guard !Self.isMostlyBlack(image) else { return nil }
        // IFrame route: the <video> is cross-origin, so the timestamp
        // comes from the API poll instead of the element.
        let sampled = rawSeconds >= 0 ? rawSeconds : position
        return CapturedFrame(image: image, seconds: sampled, frameSeconds: sampled)
    }

    /// Is this web-layer image just the protected black video layer?
    /// The bottom 30% (subtitle band) is excluded: white caption text
    /// there used to fool the old whole-frame 2% test into returning a
    /// black picture with only subtitles. Above the band, a protected
    /// layer is essentially pure black, so require both a meaningful
    /// bright-pixel share and mean luminance to call it a real frame.
    private static func isMostlyBlack(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return true }
        let cropHeight = max(1, Int(Double(cg.height) * 0.70))
        let top = cg.cropping(to: CGRect(x: 0, y: 0, width: cg.width, height: cropHeight)) ?? cg
        let w = 48, h = 27
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        ctx.draw(top, in: CGRect(x: 0, y: 0, width: w, height: h))
        var bright = 0
        var lumaTotal = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]), g = Double(pixels[i + 1]), b = Double(pixels[i + 2])
            if r > 28 || g > 28 || b > 28 { bright += 1 }
            lumaTotal += (r + g + b) / 3
        }
        let count = Double(w * h)
        return Double(bright) / count < 0.06 && lumaTotal / count < 10
    }

    /// Frame from the plain-MP4 (playurl) form at `seconds`, for when
    /// the web video layer cannot be captured. Reuses the native
    /// player's already-fetched segments when they are loaded.
    private func bilibiliMP4Frame(bvid: String, episode: Int, seconds: Double) async -> (image: UIImage, frameSeconds: Double?)? {
        let segment: (url: URL, offset: Double)?
        if !segments.isEmpty {
            var start = 0.0
            var found: (url: URL, offset: Double)?
            for part in segments {
                if part.seconds <= 0 || seconds < start + part.seconds {
                    found = (part.url, max(0, seconds - start))
                    break
                }
                start += part.seconds
            }
            segment = found ?? segments.last.map {
                (url: $0.url, offset: max(0, min(seconds - (start - $0.seconds), $0.seconds)))
            }
        } else if let cid = try? await OwlVideoNet.bilibiliCID(bvid: bvid, episode: episode),
                  let play = try? await OwlVideoNet.bilibiliPlayURL(bvid: bvid, cid: cid) {
            segment = play.segment(at: seconds)
        } else {
            segment = nil
        }
        guard let segment else { return nil }
        let asset = AVURLAsset(url: segment.url, options: [
            Self.httpHeaderFieldsKey: [
                "Referer": "https://www.bilibili.com/",
                "User-Agent": Self.safariUA
            ]
        ])
        guard let frame = await assetFrame(asset, at: segment.offset, exact: false) else { return nil }
        // Map the in-segment actual frame back to whole-part time.
        let frameSeconds = frame.frameSeconds.map { seconds - segment.offset + $0 }
        return (frame.image, frameSeconds)
    }

    private struct WebCaptureSample {
        let seconds: Double
        let caption: String?
        let image: UIImage?
    }

    private func webCaptureSample() async -> WebCaptureSample? {
        // In the public player only, sample the video time, active text tracks
        // and the visible player caption layer in one synchronous evaluation.
        // Never read hidden captions, account data or browser storage.
        let data = await run(bili: """
            if (v.readyState < 2 || !Number.isFinite(v.currentTime)) return null;
            const seconds = v.currentTime;
            const lines = [];
            if (v.textTracks) for (const track of Array.from(v.textTracks)) {
              if (track.mode !== 'showing') continue;
              for (const cue of Array.from(track.activeCues || [])) {
                const text = typeof cue.getCueAsHTML === 'function' ? cue.getCueAsHTML().textContent : cue.text;
                if (text && !lines.includes(text)) lines.push(text);
              }
            }
            if (!lines.length) {
              const r = v.getBoundingClientRect();
              const selectors = '.ytp-caption-segment, .captions-text span, .bpx-player-subtitle-panel-text, .bpx-player-subtitle-panel, [class*="subtitle-panel"], .bilibili-player-video-subtitle span, .squirtle-subtitle-item, [class*=\"subtitle\"] span, [class*=\"Subtitle\"] span';
              for (const element of document.querySelectorAll(selectors)) {
                const b = element.getBoundingClientRect();
                let node = element, visible = true;
                while (node && node !== document.documentElement) {
                  const style = getComputedStyle(node);
                  if (style.visibility === 'hidden' || style.display === 'none' || Number(style.opacity) === 0) {
                    visible = false; break;
                  }
                  node = node.parentElement;
                }
                if (!visible || b.width <= 0 || b.height <= 0 ||
                    b.right <= r.left || b.left >= r.right || b.bottom <= r.top || b.top >= r.bottom) continue;
                const text = (element.innerText || '').trim();
                // Parent panel and child span report the same line;
                // keep only the longest form of each.
                if (text && text.length <= 300 && !lines.some(line => line.includes(text))) {
                  for (let i = lines.length - 1; i >= 0; i--) {
                    if (text.includes(lines[i])) lines.splice(i, 1);
                  }
                  lines.push(text);
                }
              }
            }
            let image = null;
            try {
              if (v.videoWidth && v.videoHeight) {
                const scale = Math.min(1, 1280 / Math.max(v.videoWidth, v.videoHeight));
                const c = document.createElement('canvas');
                c.width = Math.round(v.videoWidth * scale);
                c.height = Math.round(v.videoHeight * scale);
                c.getContext('2d').drawImage(v, 0, 0, c.width, c.height);
                image = c.toDataURL('image/jpeg', 0.90);
              }
            } catch (_) { /* Normal for cross-origin media. */ }
            return { seconds, caption: lines.join(String.fromCharCode(10)).slice(0,1200), image };
            """, yt: "return null") as? [String: Any]
        guard let data, let seconds = data["seconds"] as? Double, seconds.isFinite, seconds >= 0 else { return nil }
        let cleaned = (data["caption"] as? String).map { OwlBilibiliCaptionTimeline.clean($0) }
        let caption = (cleaned?.isEmpty == false) ? cleaned : nil
        var frame: UIImage?
        if let image = data["image"] as? String, let comma = image.firstIndex(of: ","),
           let bytes = Data(base64Encoded: String(image[image.index(after: comma)...])) {
            frame = UIImage(data: bytes)
        }
        return WebCaptureSample(seconds: seconds, caption: caption, image: frame)
    }

    private static func renderCaption(_ caption: String?, on image: UIImage) -> UIImage {
        guard let caption, !caption.isEmpty else { return image }
        let size = image.size
        guard size.width > 10, size.height > 10 else { return image }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        var fontSize = max(8, size.height * 0.049)
        var bounds: CGRect = .zero
        var text = NSAttributedString(string: "")
        repeat {
            text = NSAttributedString(string: caption, attributes: [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph
            ])
            bounds = text.boundingRect(with: CGSize(width: size.width * 0.86, height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            if bounds.height <= size.height * 0.45 || fontSize <= 7 { break }
            fontSize *= 0.85
        } while true
        let textHeight = min(ceil(bounds.height), size.height * 0.60)
        let width = min(ceil(bounds.width) + fontSize, size.width * 0.94)
        let textRect = CGRect(x: size.width * 0.07, y: size.height * 0.94 - textHeight,
                              width: size.width * 0.86, height: textHeight)
        let bg = CGRect(x: (size.width - width) / 2, y: textRect.minY - 0.18 * fontSize,
                        width: width, height: textHeight + 0.36 * fontSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
            UIColor.black.withAlphaComponent(0.76).setFill()
            UIBezierPath(roundedRect: bg, cornerRadius: fontSize * 0.18).fill()
            text.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                      context: nil)
        }
    }

    /// Frame-extract at `seconds`, reporting the actual frame time the
    /// generator landed on (F07). Local files (`exact`) ask for the
    /// exact frame first (zero tolerance), then one 30 fps frame of
    /// slack; streamed segments start at that one-frame slack. The old
    /// +-0.3 s window could land nine frames away from the click.
    /// A timeout keeps a stuck CDN request from hanging 截图 forever.
    private func assetFrame(_ asset: AVAsset, at seconds: Double,
                            exact: Bool) async -> (image: UIImage, frameSeconds: Double?)? {
        let tolerances: [Double] = exact ? [0, 1.0 / 30.0] : [1.0 / 30.0, 0.1]
        for tolerance in tolerances {
            if let frame = await assetFrameOnce(asset, at: seconds, tolerance: tolerance) {
                return frame
            }
        }
        return nil
    }

    private func assetFrameOnce(_ asset: AVAsset, at seconds: Double,
                                tolerance: Double) async -> (image: UIImage, frameSeconds: Double?)? {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1600, height: 1600)
        gen.requestedTimeToleranceBefore = CMTime(seconds: tolerance, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = gen.requestedTimeToleranceBefore
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        return await withCheckedContinuation { cont in
            let gate = CaptureGate(cont)
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 25) {
                gen.cancelAllCGImageGeneration()
                gate.resume(nil)
            }
            gen.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, cg, actual, result, _ in
                guard result == .succeeded, let cg else { gate.resume(nil); return }
                let frameSeconds = actual.seconds.isFinite && actual.seconds >= 0
                    ? actual.seconds : nil
                gate.resume((UIImage(cgImage: cg), frameSeconds))
            }
        }
    }

    /// One-shot continuation guard for the timeout race above.
    private final class CaptureGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<(image: UIImage, frameSeconds: Double?)?, Never>?
        init(_ continuation: CheckedContinuation<(image: UIImage, frameSeconds: Double?)?, Never>) {
            self.continuation = continuation
        }
        func resume(_ frame: (image: UIImage, frameSeconds: Double?)?) {
            lock.lock()
            let cont = continuation
            continuation = nil
            lock.unlock()
            cont?.resume(returning: frame)
        }
    }

    // MARK: JS bridge

    /// Bilibili's official watch page uses a visible player video element. YouTube uses
    /// only its official IFrame Player methods. Statements return a value.
    private func run(bili: String, yt: String, observingLesson: Bool = false) async -> Any? {
        guard let view = webView, isWeb else { return nil }
        let token = loadToken
        if isYouTube {
            if youtubeRoute == .direct { return nil }
            if youtubeRoute == .iframe {
                // IFrame API bridge: p is the YT.Player.
                return await youtubeJS("if (!p) return null; \(yt)")
            }
            // A navigation can leave the old document live while the next
            // video loads. Never deliver a pending seek to a different ID.
            let pinned = (!everReady || (pendingSeek != nil && !observingLesson)) ? (markVideoID ?? youtubeListedID) : nil
            let requiredVideo = pinned.flatMap { OwlVideoSource.validYouTubeID($0) ? $0 : nil } ?? ""
            let script = """
            (() => {
              if (location.pathname !== '/watch' || !location.hostname.endsWith('.youtube.com')
                  && location.hostname !== 'youtube.com') return null;
              const watchID = new URLSearchParams(location.search).get('v');
              const requiredID = "\(requiredVideo)";
              if (!/^[a-zA-Z0-9_-]{11}$/.test(watchID || '') || (requiredID && requiredID !== watchID)) return null;
              const v = document.querySelector('#movie_player video, #player video') || document.querySelector('video');
              if (!v || document.querySelector('#movie_player.ad-showing')) return null;
              // During a watch-page transition the address can switch before
              // the player. Reject a clock if the two identities disagree.
              try {
                const player = document.querySelector('#movie_player');
                const loaded = player && player.getVideoData && player.getVideoData().video_id;
                if (loaded && loaded !== watchID) return null;
              } catch (_) { return null; }
              v.setAttribute('playsinline', '');
              v.setAttribute('webkit-playsinline', '');
              const p = {
                pauseVideo: () => v.pause(),
                playVideo: () => { const r = v.play(); if (r) r.catch(() => {}); },
                seekTo: (t) => { v.currentTime = t; },
                getCurrentTime: () => v.currentTime,
                getDuration: () => Number.isFinite(v.duration) ? v.duration : 0,
                setPlaybackRate: (r) => { v.playbackRate = r; },
                setVolume: (n) => { v.volume = Math.min(1, Math.max(0, n / 100)); },
                mute: () => { v.muted = true; },
                unMute: () => { v.muted = false; }
              };
              try { \(yt) } catch (e) { return null; }
            })()
            """
            let page = youtubePageToken
            let result = try? await view.evaluateJavaScript(script)
            guard token == loadToken, page == youtubePageToken, isOpen, youtubeRoute == .watch else { return nil }
            return result
        }
        guard matchesBiliPlayer(view) else { return nil }
        let script = """
        (() => {
          const selector = location.hostname === 'player.bilibili.com' ? 'video'
            : '#bilibili-player video, .bpx-player-container video, .bilibili-player-video video';
          const nodes = Array.from(document.querySelectorAll(selector)).map(v => {
            const r = v.getBoundingClientRect(), s = getComputedStyle(v);
            return [v, s.visibility === 'hidden' || s.display === 'none' ? 0 : r.width * r.height];
          }).filter(x => x[1] > 0).sort((a, b) => b[1] - a[1]);
          const v = nodes[0] && nodes[0][0]; if (!v) return null;
          v.setAttribute('playsinline', '');
          v.setAttribute('webkit-playsinline', '');
          try { \(bili) } catch (e) { return null; }
        })()
        """
        let output = try? await view.evaluateJavaScript(script)
        guard token == loadToken, isOpen, matchesBiliPlayer(view) else { return nil }
        return output
    }

    private func youtubeJS(_ body: String) async -> Any? {
        guard isOpen, isYouTube, !youtubeDirect, let view = webView else { return nil }
        let expected = youtubePageToken
        let script = """
        (() => {
          const s = window.owlYT;
          if (!s || s.token !== "\(expected.uuidString)") return null;
          const p = s.player;
          try { \(body) } catch (_) { return null; }
        })()
        """
        let value = try? await view.evaluateJavaScript(script)
        guard isOpen, isYouTube, expected == youtubePageToken, webView === view else { return nil }
        return value
    }

    // MARK: Polling / seek / autoplay upkeep (driven by the view's task)

    private func publishIfDifferent<T: Equatable>(_ key: ReferenceWritableKeyPath<OwlVideoPlayback, T>, _ value: T) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }

    fileprivate func refresh() async {
        guard isOpen else { return }
        if isWeb {
            await refreshWeb()
        } else if let item = localPlayer.currentItem {
            publishIfDifferent(\.ready, item.status == .readyToPlay)
            if ready { everReady = true }
            if item.status == .failed {
                let message = kind == .av
                    ? "无法播放此视频。请检查格式或文件是否仍在。"
                    : "这个视频没法用软件自带的播放器播放，可能是需要登录、地区或版权限制的视频，或网络不通。"
                publishIfDifferent(\.error, message)
            } else if kind == .bilibili, !ready, !everReady, Date().timeIntervalSince(openDate) > 12, error == nil {
                error = "自带播放器 12 秒内没有就绪。可切换到 B 站官方外链/原网页播放器，或打开原视频。"
            } else if ready, error?.hasPrefix("自带播放器 12 秒") == true {
                error = nil
            }
            if (segments.isEmpty || duration == nil), item.duration.seconds.isFinite, item.duration.seconds > 0 {
                publishIfDifferent(\.duration, item.duration.seconds)
            }
            if pendingSeek == nil {
                if let segmented = segmentedPosition() {
                    publishIfDifferent(\.position, segmented)
                } else if localPlayer.currentTime().seconds.isFinite {
                    publishIfDifferent(\.position, max(0, localPlayer.currentTime().seconds))
                }
            }
            publishIfDifferent(\.playing, localPlayer.rate != 0)
            if playing { publishIfDifferent(\.needsTapToPlay, false) }
            if playIntent, ready, !playing, pendingSeek == nil, !ended,
               let duration, position < duration - 0.5 {
                localPlayer.playImmediately(atRate: Float(rate))
            }
        } else if !isWeb, everReady, !segments.isEmpty {
            // Queue drained: the part finished.
            ended = true
            publishIfDifferent(\.playing, false)
            if let duration { publishIfDifferent(\.position, duration) }
        }
        guard !Task.isCancelled else { return }
        await applyPendingSeek()
        updateNativeCaption()
        upkeepPlayIntent()
    }

    private func acceptYouTubeID(_ id: String) {
        if let previous = markVideoID, previous != id {
            if let playlistSource {
                playlistCheckpoint.leave(source: playlistSource, videoID: previous)
            }
            // The user changed lessons inside the player. A retry or a
            // delayed acknowledgement still belongs to the old clock.
            seekGeneration += 1
            pendingSeek = nil
            seekApplied = false
            isSeeking = false
            seekReadySince = nil
            seekFailure = nil
            outOfRangeTarget = nil
            if error?.hasPrefix("没能定位到") == true { error = nil }
            position = 0
            duration = nil
            youtubeRequestedStart = 0
            resumePlaylistSource = playlistSource
            ready = false
            ended = false
        }
        webVideoID = id
    }

    private func refreshWeb() async {
        if youtubeDirect { return }
        let expectedLoad = loadToken
        let generation = seekGeneration
        let sampled = seekApplied ? generation : nil
        if kind == .web {
            await refreshGenericWeb(expectedLoad: expectedLoad, generation: generation, sampled: sampled)
            return
        }
        let object: [String: Any]?
        switch kind {
        case .bilibili:
            if let page = webView?.url, case .bilibili(let bvid, let part)? = target,
               OwlBilibiliEmbed.isOfficialWatch(page),
               !OwlBilibiliEmbed.isOfficialWatch(page, expectedVideoID: bvid, expectedEpisode: part) {
                publishIfDifferent(\.ready, false)
                publishIfDifferent(\.error, "B 站页面已切换视频或分集。请在 OwlLuna 的分集中重新选择，避免时间点记错。")
                return
            }
            object = await run(bili: """
                const ccButton = document.querySelector('.bpx-player-ctrl-subtitle, .bilibili-player-video-btn-subtitle');
                const panel = Array.from(document.querySelectorAll(
                  '.bpx-player-subtitle-panel-text, .bpx-player-subtitle-panel span'))
                  .some(el => (el.innerText || '').trim());
                const caption = panel || (ccButton && ccButton.getAttribute('aria-pressed') === 'true')
                  ? 1 : (ccButton && ccButton.getAttribute('aria-pressed') === 'false' ? 0 : -1);
                return { time: Number.isFinite(v.currentTime) ? v.currentTime : null, seeking: v.seeking,
                  duration: Number.isFinite(v.duration) ? v.duration : 0,
                  playing: !v.paused && !v.ended, ended: v.ended,
                  rate: v.playbackRate, ready: v.readyState >= 1, caption: caption,
                  mediaError: v.error ? v.error.code : 0 };
                """, yt: "return null") as? [String: Any]
        case .youtube:
            if youtubeRoute == .iframe {
                let pageToken = youtubePageToken
                object = await youtubeJS("""
                    return s.snapshot ? s.snapshot() :
                      {ready:false, error:s.error || 0, playing:false, state:-1, duration:0};
                    """) as? [String: Any]
                guard isOpen, loadToken == expectedLoad, generation == seekGeneration, youtubeRoute == .iframe,
                      youtubePageToken == pageToken else { return }
                if markVideoID == nil {
                    youtubeListedID = (object?["listedID"] as? String).flatMap {
                        OwlVideoSource.validYouTubeID($0) ? $0 : nil
                    }
                }
                if let total = (object?["total"] as? NSNumber)?.intValue, (1...10_000).contains(total),
                   total != playlistTotal { playlistTotal = total }
                if let id = object?["videoID"] as? String, OwlVideoSource.validYouTubeID(id),
                   id != webVideoID { acceptYouTubeID(id) }
                if episode != nil, let index = (object?["index"] as? NSNumber)?.intValue, (0..<10_000).contains(index),
                   index + 1 != episode { episode = index + 1 }
                if let code = (object?["error"] as? NSNumber)?.intValue, code != 0 {
                    if code == 101 || code == 150 {
                        embedRestricted = true
                        tryWatchYouTube(reason: "作者禁止内嵌播放（\(code)），卡片与笔记已保留；已切到 YouTube 原网页试播，也可点顶区「在 YouTube 打开」去原站，或手工记录时间。")
                        return
                    }
                    if code == 153 {
                        // A missing referrer is an integration failure, not a content ban.
                        youtubeCanTryDirect = true
                        tryDirectYouTube()
                        if youtubeDirect {
                            setCaptionHint("内嵌身份校验失败（153），已切换官方播放器。可手工记时间。")
                            return
                        }
                    }
                    if code == 5 || code == -1 {
                        tryWatchYouTube(reason: "内嵌播放失败（\(code)），已转到原网页并保留时间点")
                        return
                    }
                    publishIfDifferent(\.youtubeCanTryDirect, OwlYouTubeEmbed.allowsIdentityRetry(code))
                    publishIfDifferent(\.ready, false)
                    publishIfDifferent(\.isSeeking, false)
                    playIntent = false
                    publishIfDifferent(\.playing, false)
                    publishIfDifferent(\.error, OwlYouTubeEmbed.errorText(code))
                    return
                }
                if (object?["playing"] as? Bool) == true { youtubeEverPlayed = true }
                // A sign-in / bot wall inside the embed reports no
                // error code and its sign-in button cannot complete
                // in a framed page, so waiting (or tapping) never
                // fixes it. Degrade once to the watch page: same
                // persistent cookie jar, top-level sign-in, and the
                // time-point / caption bridges keep working there.
                if object?["tapRequired"] as? Bool == true {
                    // The player is waiting for a real gesture. Do not reload it
                    // or fight it with periodic scripted play requests.
                    playIntent = false
                    publishIfDifferent(\.needsTapToPlay, true)
                }
                if OwlYouTubeEmbed.shouldDegradeToWatch(
                    elapsed: Date().timeIntervalSince(youtubeRouteSince),
                    ready: (object?["ready"] as? Bool) == true,
                    everPlayed: youtubeEverPlayed,
                    playing: (object?["playing"] as? Bool) == true,
                    playIntent: playIntent,
                    playerState: (object?["state"] as? NSNumber)?.intValue ?? -1,
                    duration: object?["duration"] as? Double ?? 0,
                    alreadyDegraded: youtubeAutoDegraded) {
                    youtubeAutoDegraded = true
                    tryWatchYouTube(reason: "内嵌播放器一直没开始播放（可能是登录墙），已切到 YouTube 原网页试播；可点画面内「登录」登录一次，或用 Safari 打开。")
                    return
                }
                break
            }
            // Consent / sign-in interstitial: navigation policy lets it
            // load, but only the user can confirm it. Say so instead of
            // the generic not-ready error, and don't offer the embed
            // retry for what is not a player failure.
            if let host = webView?.url?.host?.lowercased(),
               host.hasPrefix("consent.") || host == "accounts.google.com" {
                publishIfDifferent(\.ready, false)
                publishIfDifferent(\.needsTapToPlay, false)
                publishIfDifferent(\.error, "YouTube 需要先在画面内确认同意或登录，确认后会自动继续播放。也可以用「Safari 打开」登录播放（不能记录时间点）。")
                publishIfDifferent(\.youtubeNeedsSafari, true)
                playIntent = true
                playAttempts = 0
                return
            }
            if !ready, let view = webView,
               let wall = try? await view.evaluateJavaScript(
                   "/sign in to confirm|登录以确认|not a bot|不是机器人/i.test((document.body && document.body.innerText || '').slice(0, 4000))") as? Bool,
               wall {
                publishIfDifferent(\.youtubeNeedsSafari, true)
                publishIfDifferent(\.ready, false)
                publishIfDifferent(\.needsTapToPlay, false)
                // Keep playIntent: after an in-page login the page
                // returns here and should start on its own.
                publishIfDifferent(\.error, "YouTube 要求验证。可点「原站播放」完成验证，返回笔记后可重试。")
                return
            }
            let watchPage = youtubePageToken
            object = await run(bili: "return null", yt: """
                const cc = document.querySelector('.ytp-subtitles-button');
                const segment = document.querySelector('.ytp-caption-segment, .caption-window');
                const caption = cc ? (cc.getAttribute('aria-pressed') === 'true' ? 1 : 0)
                  : (segment && (segment.textContent || '').trim() ? 1 : -1);
                const wallText = (document.body && document.body.innerText || '').slice(0, 4000);
                const wall = /sign in to confirm|登录以确认|not a bot|不是机器人/i.test(wallText) ? 1 : 0;
                return {time: Number.isFinite(v.currentTime) ? v.currentTime : null, seeking: v.seeking,
                  duration: Number.isFinite(v.duration) ? v.duration : 0,
                  playing: !v.paused && !v.ended, ended: v.ended, wall: wall,
                  rate: v.playbackRate || 1, ready: v.readyState >= 1,
                  total: 0, index: Number(new URLSearchParams(location.search).get('index')) - 1, caption: caption,
                  videoID: new URLSearchParams(location.search).get('v'),
                  tapRequired: v.paused && v.readyState >= 1};
                """, observingLesson: true) as? [String: Any]
            guard isOpen, loadToken == expectedLoad, generation == seekGeneration, youtubeRoute == .watch,
                  youtubePageToken == watchPage else { return }
            if (object?["wall"] as? NSNumber)?.intValue == 1, !ready {
                publishIfDifferent(\.youtubeNeedsSafari, true)
                publishIfDifferent(\.ready, false)
                publishIfDifferent(\.needsTapToPlay, false)
                // Keep playIntent: after an in-page login the page
                // returns here and should start on its own.
                publishIfDifferent(\.error, "YouTube 要求验证。可点「原站播放」完成验证，返回笔记后可重试。")
                return
            }
            if (object?["tapRequired"] as? Bool) == true, !playIntent || playAttempts >= 6 {
                publishIfDifferent(\.needsTapToPlay, true)
            }
            if let total = object?["total"] as? Int, total > 0, total != playlistTotal { playlistTotal = total }
            if object?["ready"] as? Bool == true, episode != nil, let index = object?["index"] as? Int,
               (0..<10_000).contains(index), index + 1 != episode { episode = index + 1 }
            if object?["ready"] as? Bool == true, let id = object?["videoID"] as? String,
               OwlVideoSource.validYouTubeID(id), id != webVideoID {
                acceptYouTubeID(id)
            }
        case .av, .web:
            object = nil
        }

        guard isOpen, loadToken == expectedLoad, generation == seekGeneration else { return }
        if let caption = (object?["caption"] as? NSNumber)?.intValue, caption >= 0 {
            publishIfDifferent(\.captionOn, caption == 1)
        }
        if kind == .bilibili, let code = object?["mediaError"] as? Int, code != 0 {
            publishIfDifferent(\.error, "B 站播放器不能读取这段视频（\(code)）。可重试或在 B 站打开。")
            publishIfDifferent(\.ready, false)
            return
        }
        if let object, (object["ready"] as? Bool) == true {
            let firstReady = !everReady
            publishIfDifferent(\.ready, true)
            everReady = true
            // A fresh page starts at 1x; restore the chosen speed after an
            // episode switch.
            if firstReady, rate != 1 { setRate(rate) }
            if firstReady, volume != 1 { applyVolume(volume) }
            if canRestorePrevious {
                canRestorePrevious = false
                if error?.hasPrefix("切换后的播放器") == true { error = nil }
            }
            if error?.hasPrefix("B 站播放器还未就绪") == true
                || error?.hasPrefix("B 站页面已切换") == true || (isYouTube && firstReady) {
                publishIfDifferent(\.error, nil)
            }
            if isYouTube {
                publishIfDifferent(\.youtubeCanTryDirect, false)
                publishIfDifferent(\.youtubeNeedsSafari, false)
                if object["playing"] as? Bool == true { publishIfDifferent(\.error, nil) }
            }
            acceptWebTime(object, sampled: sampled)
            if let length = object["duration"] as? Double, length > 0 { publishIfDifferent(\.duration, length) }
            if let speed = object["rate"] as? Double, speed > 0 { publishIfDifferent(\.rate, speed) }
            publishIfDifferent(\.playing, object["playing"] as? Bool ?? false)
            ended = object["ended"] as? Bool ?? false
            if isYouTube, let source = resumePlaylistSource, let id = webVideoID {
                resumePlaylistSource = nil
                if pendingSeek == nil, !isScrubbing,
                   let lesson = OwlPlaylistProgress.lesson(source, videoID: id),
                   duration.map({ lesson.seconds < $0 - 0.5 }) ?? true {
                    seek(to: lesson.seconds)
                }
            }
            if playlistSource != nil, let id = webVideoID, let episode, pendingSeek == nil,
               !isSeeking, !isScrubbing, seekFailure == nil, object["seeking"] as? Bool != true,
               let measured = object["time"] as? Double {
                playlistCheckpoint.measure(videoID: id, episode: episode, seconds: measured,
                                           rate: rate, duration: duration, ended: ended)
            }
            if playing {
                publishIfDifferent(\.needsTapToPlay, false)
                // Autoplay intent is satisfied; never fight a later
                // in-page pause by restarting playback from upkeep.
                if pendingSeek == nil { playIntent = false }
            }
        } else {
            publishIfDifferent(\.ready, false)
            if !everReady {
                let waited = Date().timeIntervalSince(openDate)
                if waited > 15, error == nil {
                    if isYouTube, youtubeRoute == .iframe {
                        publishIfDifferent(\.youtubeCanTryDirect, true)
                    }
                    error = kind == .bilibili
                        ? "B 站播放器还未就绪。可直接点画面播放，或在 B 站打开。"
                        : youtubeRoute == .watch
                            ? "YouTube 原网页还未就绪（可能是登录墙或网络）。可点画面内「登录」登录一次，或用 Safari 打开（不能记录时间点）。"
                            : "YouTube 内嵌播放器还未就绪（可能是登录墙或网络）。可点画面播放、切到原网页试播，或用 Safari 打开。"
                }
            }
        }
    }

    /// Official embed / web card: the page is ready once loaded; a
    /// plain <video> (when the site exposes one) supplies position,
    /// duration and play state, otherwise this stays a manual-time
    /// card and no clock is invented (F08/F09).
    private func refreshGenericWeb(expectedLoad: UUID, generation: Int, sampled: Int?) async {
        guard let view = webView else { return }
        let object = try? await view.evaluateJavaScript("""
        (() => { const v = document.querySelector('video');
          if (!v) return {hasVideo:false, ready:document.readyState !== 'loading'};
          return {hasVideo:true, ready:v.readyState >= 1,
            time:Number.isFinite(v.currentTime) ? v.currentTime : null, seeking:v.seeking,
            duration:Number.isFinite(v.duration) ? v.duration : 0,
            playing:!v.paused && !v.ended, ended:v.ended,
            rate:v.playbackRate || 1}; })()
        """) as? [String: Any]
        guard isOpen, loadToken == expectedLoad, generation == seekGeneration, let object else { return }
        if (object["ready"] as? Bool) == true {
            publishIfDifferent(\.ready, true)
            everReady = true
            if error?.contains("没有就绪") == true { error = nil }
        } else if !everReady, Date().timeIntervalSince(openDate) > 12,
                  error == nil {
            error = "网页 12 秒内没有载入。可检查网络后重试，或在浏览器打开原站。"
        }
        if (object["hasVideo"] as? Bool) == true {
            if ready { acceptWebTime(object, sampled: sampled) }
            if let length = object["duration"] as? Double, length > 0 {
                publishIfDifferent(\.duration, length)
            }
            publishIfDifferent(\.playing,
                               object["playing"] as? Bool ?? false)
            ended = object["ended"] as? Bool ?? false
            if playing { playIntent = false }
        }
    }

    private func acceptWebTime(_ sample: [String: Any], sampled: Int?) {
        guard let time = sample["time"] as? Double, time.isFinite, time >= 0,
              (sample["seeking"] as? Bool) != true else { return }
        guard let requested = pendingSeek else {
            publishIfDifferent(\.position, time)
            return
        }
        // The iframe may have honored the initial start parameter itself.
        let initialSample = isYouTube && !seekApplied && !applyingSeek && !seekRetried
        guard OwlWebSeek.confirmed(target: requested, measured: time,
            requestedGeneration: seekGeneration,
            sampledGeneration: initialSample ? seekGeneration : sampled, seeking: false) else { return }
        position = time
        finishSeek()
    }

    private func applyPendingSeek() async {
        guard let requested = pendingSeek, isOpen, !applyingSeek else { return }
        let generation = seekGeneration
        if ready, seekReadySince == nil { seekReadySince = .now }
        // F06/F07 定位超时 5 秒 (counted from ready, so a slow page
        // load is not a seek failure): retry the seek once halfway,
        // then fail keeping the target for 重试/换源. The card and
        // the note are never touched by a failed jump.
        if let since = seekReadySince {
            let waited = Date().timeIntervalSince(since)
            if waited > 2.5, !seekRetried, seekApplied {
                seekRetried = true
                seekApplied = false
            } else if waited > 5 {
                pendingSeek = nil
                isSeeking = false
                seekApplied = false
                seekReadySince = nil
                seekFailure = requested
                if error == nil {
                    error = "没能定位到 \(OwlVideoTime.preciseLabel(milliseconds: OwlVideoTime.milliseconds(seconds: requested)))。可点「重试定位」，或换一种播放方式/打开原站；笔记和时间标签都在。"
                }
                return
            }
        }
        // Do not re-issue seekTo on each tick. Let the clock converge before
        // the single timed retry above, especially on slow web players.
        guard ready, !seekApplied else { return }
        applyingSeek = true
        defer { applyingSeek = false }
        let token = loadToken
        let value = min(requested, duration ?? requested)
        if isWeb {
            let done: Bool?
            if isWebCard {
                done = try? await webView?.evaluateJavaScript("""
                (() => { const v = document.querySelector('video');
                  if (!v || v.readyState < 1) return false;
                  v.currentTime = \(value); return true; })()
                """) as? Bool
            } else if isYouTube, youtubeRoute == .iframe {
                let expected = markVideoID.flatMap { OwlVideoSource.validYouTubeID($0) ? $0 : nil } ?? ""
                done = await youtubeJS("""
                    return s.seekVideo ? s.seekVideo("\(expected)", \(value)) : false;
                    """) as? Bool
            } else {
                done = await run(
                    bili: """
                    if (v.readyState < 1) return false;
                    if (Math.abs(v.currentTime - \(value)) > 0.3) v.currentTime = \(value);
                    return true;
                    """,
                    yt: "p.seekTo(\(value), true); return true") as? Bool
            }
            guard token == loadToken, pendingSeek == requested,
                  generation == seekGeneration else { return }
            if done == true {
                // Don't claim the requested time until the player reports
                // the real position; screenshots/bookmarks use that sample.
                seekApplied = true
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
            guard token == loadToken, pendingSeek == requested,
                  generation == seekGeneration, finished else { return }
            seekApplied = true
            position = value
            finishSeek()
        }
    }

    private func finishSeek() {
        pendingSeek = nil
        seekApplied = false
        isSeeking = false
        updateNativeCaption()
        seekReadySince = nil
        seekFailure = nil
        if error?.hasPrefix("没能定位到") == true { error = nil }
        if playIntent, !playing {
            playAttempts = 0
            lastPlayAttempt = nil
            if isWeb { Task { await attemptPlay() } }
            else { localPlayer.playImmediately(atRate: Float(rate)) }
        }
    }

    private func upkeepPlayIntent() {
        // YouTube included: its watch page often needs a few tries while
        // the player boots. Once playback is observed, refreshWeb clears
        // playIntent, so a later in-page pause is never fought.
        guard isWeb, playIntent, !youtubeDirect, !playing, !ended, pendingSeek == nil else { return }
        // Before the video element reports ready, only YouTube gets early
        // tries (its big play button exists before readyState does), and
        // only after the page has had a few seconds to load.
        guard ready || (isYouTube && Date().timeIntervalSince(openDate) > 4) else { return }
        if let duration, position >= duration - 0.5 { return }
        let maxAttempts = isYouTube ? 10 : 4
        let sinceAttempt = lastPlayAttempt.map { Date().timeIntervalSince($0) } ?? .infinity
        if playAttempts < maxAttempts, sinceAttempt > 1.5 {
            Task { await attemptPlay() }
        } else if playAttempts >= maxAttempts, sinceAttempt > 2 {
            publishIfDifferent(\.needsTapToPlay, true)
        }
    }

    // MARK: Navigation policy

    nonisolated func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Subframes load normally. Only vetted official Watch links may
        // get as far as WKUIDelegate; no secondary WKWebView is created.
        guard action.targetFrame?.isMainFrame == true else {
            if action.targetFrame != nil { decisionHandler(.allow); return }
            decisionHandler(action.request.url.map {
                OwlBilibiliEmbed.isWatchHandoff($0) || OwlYouTubeEmbed.isWatchHandoff($0)
            } == true ? .allow : .cancel)
            return
        }
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.scheme == "about" || url.absoluteString == "about:blank" {
            decisionHandler(.allow)
            return
        }
        // State-aware from here (which player is loaded decides what may
        // navigate). decisionHandler may be called asynchronously.
        let navigationType = action.navigationType
        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView, webView === self.webView else {
                decisionHandler(.cancel)
                return
            }
            // Bilibili original page: a tapped watch link still hands off
            // to the official page so episode/time sync is never lost.
            if navigationType == .linkActivated, self.showsBilibiliOriginal,
               OwlBilibiliEmbed.isWatchHandoff(url) {
                decisionHandler(.cancel)
                if let watch = self.bilibiliLink {
                    self.openOfficialPage(OwlBilibiliEmbed.isOfficialWatch(url) ? url : watch)
                }
                return
            }
            // YouTube embed fallback only: tapped watch links hand off.
            // On the watch page itself, in-domain navigation (related
            // videos, playlist next, consent round-trip) must load here;
            // cancelling it was why m.youtube.com/watch never played:
            // the first load itself fell through to the Bilibili check.
            if navigationType == .linkActivated, self.isYouTube, self.youtubeDirect,
               OwlYouTubeEmbed.isWatchHandoff(url) {
                decisionHandler(.cancel)
                if let watch = self.youTubeLink { self.openOfficialPage(watch) }
                return
            }
            guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
                decisionHandler(.cancel)
                return
            }
            if self.isWebCard {
                // The card is the page itself; ordinary https
                // navigation inside it is the user's browsing.
                decisionHandler(.allow)
                return
            }
            if self.showsBilibiliEmbed {
                decisionHandler(host == "player.bilibili.com"
                    || host.hasSuffix(".bilibili.com") ? .allow : .cancel)
                return
            }
            if self.isYouTube {
                // YouTube plus the consent / sign-in round-trip; the
                // user confirms those in the picture. The local
                // IFrame page's bundle-ID origin root is allowed so
                // loadHTMLString itself is not cancelled.
                let appOriginHost = OwlYouTubeEmbed
                    .origin(bundleID: Bundle.main.bundleIdentifier)?.host
                decisionHandler(OwlYouTubeEmbed.allowsMainFrame(
                    host: host, appOriginHost: appOriginHost, path: url.path)
                    ? .allow : .cancel)
                return
            }
            // Bilibili login may round-trip through passport; the watch
            // page itself must stay on the chosen video/episode.
            if host == "passport.bilibili.com" {
                decisionHandler(.allow)
                return
            }
            guard case .bilibili(let bvid, let part)? = self.target,
                  OwlBilibiliEmbed.isOfficialWatch(url, expectedVideoID: bvid, expectedEpisode: part)
            else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if webView === self.webView, showsBilibiliOriginal, action.targetFrame == nil,
           let destination = action.request.url, OwlBilibiliEmbed.isWatchHandoff(destination),
           let watch = bilibiliLink {
            openOfficialPage(OwlBilibiliEmbed.isOfficialWatch(destination) ? destination : watch)
        }
        if webView === self.webView, isYouTube, action.targetFrame == nil,
           let destination = action.request.url, OwlYouTubeEmbed.isWatchHandoff(destination),
           let watch = youTubeLink {
            openOfficialPage(watch)
        }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView, isOpen else { return }
        loadToken = UUID()
        youtubePageToken = UUID()
        ready = false
        playing = false
        playIntent = false
        isSeeking = false
        error = "网页播放器已停止。位置已保留，请重试播放或在原站打开。"
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        if isYouTube {
            if youtubeRoute == .watch {
                applyYouTubeViewportFraming(in: webView)
            }
            // Page finished: try play (and the page's big play button)
            // right away instead of waiting for the next upkeep poll.
            if navigation === youtubeNavigation, youtubeRoute == .watch, playIntent, !playing {
                let token = youtubePageToken
                Task { [weak self] in
                    guard let self, token == self.youtubePageToken else { return }
                    await self.attemptPlay()
                }
            }
            return
        }
        if showsBilibiliEmbed { return } // page load alone is not a usable video clock
        if isWebCard {
            ready = true
            everReady = true
            return
        }
        guard showsBilibiliOriginal else { return }
        if let title = webView.title, title.contains("验证码") {
            error = "B 站要求验证。请在官方页面完成验证后重试。"
            wantsBiliFocus = false
            webView.scrollView.isScrollEnabled = true
        } else {
            requestBiliFocus(wantsBiliFocus)
        }
    }

    /// Compliant viewport framing for YouTube watch pages (#8): pins the
    /// official YouTube player container to fill the floating window cleanly,
    /// hiding surrounding comments/recommendations. If YouTube presents a
    /// sign-in or bot-verification gate, framing is immediately removed and
    /// the user is informed honestly (no CAPTCHA bypass).
    private func applyYouTubeViewportFraming(in webView: WKWebView) {
        let script = """
        (() => {
          const href = (location.href || '').toLowerCase();
          const bodyText = (document.body && document.body.innerText ? document.body.innerText : '').toLowerCase();
          const gated = href.includes('accounts.google.') || href.includes('consent.youtube.')
            || bodyText.includes('confirm you’re not a bot') || bodyText.includes("confirm you're not a bot")
            || bodyText.includes('sign in to confirm') || bodyText.includes('登录以确认');
          const old = document.getElementById('owlluna-yt-fill');
          if (gated) {
            if (old) old.remove();
            return 'gated';
          }
          if (!document.querySelector('#movie_player, .html5-video-player, ytm-player')) return 'no_player';
          const style = old || document.createElement('style');
          style.id = 'owlluna-yt-fill';
          style.textContent = `
            html, body { overflow: hidden !important; background: #000 !important; margin: 0 !important; padding: 0 !important; }
            ytm-mobile-topbar-renderer, ytm-single-column-watch-next-results-renderer, ytm-pivot-bar-renderer,
            #masthead-container, #below, #secondary, #comments, ytd-merch-shelf-renderer { display: none !important; }
            #player-container-id, #player, #movie_player, .html5-video-player, ytm-player {
              position: fixed !important; inset: 0 !important; width: 100vw !important; height: 100vh !important;
              max-width: 100vw !important; max-height: 100vh !important; z-index: 99999 !important; background: #000 !important;
            }
            #movie_player video, .html5-main-video {
              width: 100% !important; height: 100% !important; object-fit: contain !important; left: 0 !important; top: 0 !important;
            }
          `;
          if (!old && document.head) document.head.appendChild(style);
          window.scrollTo(0, 0);
          return 'framed';
        })()
        """
        webView.evaluateJavaScript(script) { [weak self] result, _ in
            guard let self, let status = result as? String, status == "gated" else { return }
            Task { @MainActor in
                self.youtubeNeedsSafari = true
                if self.error == nil {
                    self.error = "YouTube 要求登录或人机验证，请点「Safari 打开」或「在 YouTube 打开」完成验证。"
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError failure: Error) {
        guard !isYouTube || (navigation != nil && navigation === youtubeNavigation) else { return }
        handleNavigationFailure(webView, failure: failure)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError failure: Error) {
        guard !isYouTube || (navigation != nil && navigation === youtubeNavigation) else { return }
        handleNavigationFailure(webView, failure: failure)
    }

    private func handleNavigationFailure(_ webView: WKWebView, failure: Error) {
        guard webView === self.webView, (failure as NSError).code != NSURLErrorCancelled else { return }
        if isYouTube, youtubeDirect, (failure as? URLError)?.code != .notConnectedToInternet {
            tryWatchYouTube(reason: "官方内嵌播放器载入失败，已尝试原网页。")
            return
        }
        if error == nil {
            error = kind == .youtube ? "YouTube 页面加载失败。可以检查网络后重开。"
                : kind == .web ? "网页加载失败。卡片已保留，可检查网络后重试，或在浏览器打开原站。"
                : "B 站播放器加载失败。可恢复切换前的播放，或在 B 站打开。"
            if isYouTube, !youtubeDirect { youtubeCanTryDirect = true }
        }
    }
}


extension OwlVideoPlayback: AVPlayerItemLegibleOutputPushDelegate {
    nonisolated func legibleOutput(_ output: AVPlayerItemLegibleOutput,
                                   didOutputAttributedStrings strings: [NSAttributedString],
                                   nativeSampleBuffers: [Any],
                                   forItemTime itemTime: CMTime) {
        let text = strings.map(\.string)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            self.embeddedCaptionText = text.isEmpty ? nil : text
            self.updateNativeCaption()
        }
    }
}

/// Only the site's visible public UI is used. The script never reads or
/// writes authentication, requests, media settings, access checks, or ads.
private enum OwlBiliWatchScript {
    static func focus(wanted: Bool) -> String {
        """
        const root = document.querySelector('.bpx-player-container, #bilibili-player, .bilibili-player');
        if (!root) return "pending";
        const control = document.querySelector('.bpx-player-ctrl-web, .bilibili-player-video-btn-web-fullscreen, .squirtle-webfullscreen-wrap');
        const knownState = root.getAttribute('data-screen') === 'web'
            || root.classList.contains('bpx-state-webscreen')
            || document.body.classList.contains('bili-web-fullscreen')
            || !!document.querySelector('.bilibili-player-area.video-state-web-fullscreen');
        const r = root.getBoundingClientRect(), w = innerWidth, h = innerHeight;
        const fitted = Math.abs(r.left) < 5 && Math.abs(r.top) < 5
            && Math.abs(r.width - w) < 5 && Math.abs(r.height - h) < 5;
        const active = knownState || fitted;
        const wanted = \(wanted ? "true" : "false");
        if (active === wanted) return "matched";
        if (!mayClick || !control || typeof control.click !== 'function') return "pending";
        // This setting fills the existing web viewport; it is not the
        // browser's Fullscreen API, and none of its unrelated buttons run.
        control.click();
        return "clicked";
        """
    }
}

// MARK: - Picture gestures

/// Gesture recognizers attached to the actual video host.
///
/// Matrix (all modes: native, Bilibili original, YouTube):
/// - single tap (middle band on official players): toggles our chrome,
///   never cancels the web touch, so official controls still get taps.
/// - double tap (centre on official players): play/pause.
/// - one-finger pan, controls hidden: moves the window. Controls
///   shown: horizontal seek, right-half volume, left-half brightness.
///   A recognised pan cancels the web touch so the page cannot also
///   scrub/scroll/click underneath it.
/// - pinch: resizes the window, official players included.
/// - corner handles are SwiftUI drags above the picture (see
///   OwlVideoCorners), so they never reach these recognizers.
/// - progress slider and bottom buttons live outside the picture host,
///   so nothing here can block them.
private struct OwlVideoPictureGestures {
    enum PanPhase: Equatable { case began, changed, ended, cancelled }

    let official: Bool
    let onTap: () -> Void
    let onDoubleTap: () -> Void
    let onPan: (CGSize, CGPoint, PanPhase, Bool) -> Void
    let onPinch: (CGFloat, Bool) -> Void
    let browsingBiliPage: Bool
    let controlsVisible: Bool
    let fullscreen: Bool
    let ready: Bool

    final class Driver: NSObject, UIGestureRecognizerDelegate {
        var gestures: OwlVideoPictureGestures?
        private var panStart: CGPoint = .zero
        private var trackingPan = false
        private var armedAtTouchDown = false
        private var panRecognizer: UIPanGestureRecognizer?
        private var pinchRecognizer: UIPinchGestureRecognizer?
        private weak var configuredScrollView: UIScrollView?

        func attach(to view: UIView) {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
            double.numberOfTapsRequired = 2
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
            pan.maximumNumberOfTouches = 1
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
            panRecognizer = pan
            pinchRecognizer = pinch
            for recognizer in [tap, double, pan, pinch] {
                recognizer.delegate = self
                recognizer.delaysTouchesBegan = false
                recognizer.delaysTouchesEnded = false
                view.addGestureRecognizer(recognizer)
            }
            // Taps pass through to the official player's own controls.
            // A pan/pinch that has been judged a move/swipe/resize
            // cancels the underlying web touch instead of letting the
            // page scrub, scroll, or click at the same time.
            tap.cancelsTouchesInView = false
            double.cancelsTouchesInView = false
            pan.delaysTouchesBegan = true
            pan.cancelsTouchesInView = true
            pinch.cancelsTouchesInView = true
            tap.require(toFail: double)
            tap.require(toFail: pan)
            double.require(toFail: pan)
        }

        /// The web view's own scroll pan used to win the drag on
        /// official pages, which is why moving the window felt dead
        /// there. It now waits for our pan/pinch to fail; when our pan
        /// is not receiving the touch (page-scroll cases) it fails at
        /// once and the page scrolls as before.
        func configureScroll(of webView: WKWebView) {
            let scroll = webView.scrollView
            guard configuredScrollView !== scroll else { return }
            configuredScrollView = scroll
            if let panRecognizer { scroll.panGestureRecognizer.require(toFail: panRecognizer) }
            if let pinchRecognizer { scroll.pinchGestureRecognizer?.require(toFail: pinchRecognizer) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let gestures, let view = gestureRecognizer.view else { return false }
            if !gestures.fullscreen, !(gestureRecognizer is UIPinchGestureRecognizer),
               OwlVideoCorner.contains(touch.location(in: view), in: view.bounds.size) {
                return false
            }
            if gestureRecognizer is UIPinchGestureRecognizer {
                // Resize in every mode, official players included;
                // fullscreen has nothing to resize.
                return !gestures.fullscreen
            }
            if gestureRecognizer is UIPanGestureRecognizer {
                // No middle-band limit: a drag starting anywhere on the
                // picture moves/swipes, and cancels the web touch.
                armedAtTouchDown = gestures.controlsVisible
                return OwlVideoGestureRules.panActs(
                    controlsVisible: gestures.controlsVisible,
                    fullscreen: gestures.fullscreen,
                    ready: gestures.ready,
                    browsingPage: gestures.browsingBiliPage)
            }
            guard gestures.official else { return true }
            let point = touch.location(in: view)
            // A tap on the official player's own bars still reaches
            // them, but should not also toggle our chrome.
            guard OwlVideoGestureRules.acceptsPictureGesture(y: Double(point.y), height: Double(view.bounds.height))
            else { return false }
            if let tap = gestureRecognizer as? UITapGestureRecognizer, tap.numberOfTapsRequired == 2 {
                if gestures.browsingBiliPage { return false }
                // Side double-taps and the seekbar belong to the official player.
                return (view.bounds.width * 0.30...view.bounds.width * 0.70).contains(point.x)
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            if gestureRecognizer.view !== other.view {
                // Taps coexist with WebKit; pan/pinch are exclusive so
                // the page cannot scroll/scrub under a window move.
                return gestureRecognizer is UITapGestureRecognizer
            }
            return gestureRecognizer is UIPanGestureRecognizer && other is UIPinchGestureRecognizer
                || gestureRecognizer is UIPinchGestureRecognizer && other is UIPanGestureRecognizer
        }

        @objc private func tapped() { gestures?.onTap() }
        @objc private func doubleTapped() { gestures?.onDoubleTap() }

        @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            // Window coordinates do not move underneath a touch while this
            // panel follows the finger. Local translations do, causing jitter.
            let coordinateView: UIView = view.window.map { $0 as UIView } ?? view
            let delta = recognizer.translation(in: coordinateView)
            let translation = CGSize(width: delta.x, height: delta.y)
            switch recognizer.state {
            case .began:
                panStart = recognizer.location(in: view)
                trackingPan = true
                gestures?.onPan(translation, panStart, .began, armedAtTouchDown)
            case .changed:
                if trackingPan { gestures?.onPan(translation, panStart, .changed, armedAtTouchDown) }
            case .ended:
                if trackingPan { gestures?.onPan(translation, panStart, .ended, armedAtTouchDown) }
                trackingPan = false
            case .cancelled, .failed:
                if trackingPan { gestures?.onPan(translation, panStart, .cancelled, armedAtTouchDown) }
                trackingPan = false
            default:
                break
            }
        }

        @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed:
                gestures?.onPinch(recognizer.scale, false)
            case .ended, .cancelled, .failed:
                gestures?.onPinch(recognizer.scale, true)
            default:
                break
            }
        }
    }
}

// MARK: - Floating window chrome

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
    var onHeading: () -> Void
    /// Long-press 记时间点: 手工输入时间点 (F08).
    var onManualMark: () -> Void = {}
    var onDismiss: () -> Void
    /// Panels anchored directly under their header buttons.
    var showingEpisodes: Binding<Bool> = .constant(false)
    var showingList: Binding<Bool> = .constant(false)
    var episodesPanel: () -> AnyView = { AnyView(EmptyView()) }
    var listPanel: () -> AnyView = { AnyView(EmptyView()) }

    @AppStorage private var storedX: Double
    @AppStorage private var storedY: Double
    @AppStorage private var storedWidth: Double
    @AppStorage private var collapsed: Bool

    @Binding var fullscreen: Bool
    @State private var dragStart: CGPoint?
    /// Live position/width while dragging; persisted to AppStorage only on
    /// release. Writing UserDefaults on every drag frame made dragging lag.
    @State private var liveOrigin: CGPoint?
    @State private var liveWidth: CGFloat?
    @State private var sliderPosition: Double?
    @State private var showStatus = true
    // Only an explicit tap may enable dragging to seek or adjust levels.
    @State private var controlsVisible = false
    @State private var barAction: OwlVideoGestureRules.Pan?
    @GestureState private var barDragging = false
    @State private var picturePan: OwlVideoGestureRules.Pan?
    @State private var panStartState: PanStartState?
    @State private var pinchStartWidth: CGFloat?
    @State private var swipe: SwipeState?
    @State private var swipeIndicator: String?
    @State private var showingCaptions = false
    @State private var importingCaptions = false
    /// The docked chrome's bottom edge (window Y) and this container's
    /// top in the window: the float lives in the middle area under both.
    @Environment(\.panelTopInset) private var dockedFloor
    @State private var containerTop: CGFloat = 0
    private var topLimit: CGFloat { fullscreen ? 0 : max(0, dockedFloor - containerTop) }
    @State private var showingSafari = false
    @State private var cornerStart: CornerStart?
    @State private var controlsHideTask: Task<Void, Never>?
    /// Screen brightness before the first left-half swipe changed it;
    /// restored when the player closes / leaves fullscreen (F05).
    @State private var brightnessBeforeSwipe: Double?

    private struct CornerStart {
        var corner: OwlVideoCorner
        var width: CGFloat
        var origin: CGPoint
        var chromeHeight: CGFloat
    }

    private struct SwipeState {
        enum Kind { case seek, volume, brightness }
        var kind: Kind
        var startPosition: Double
        var startVolume: Double
        var startBrightness: Double
    }

    private struct PanStartState {
        var controlsVisible: Bool
        var fullscreen: Bool
        var ready: Bool
        var position: Double
        var volume: Double
        var brightness: Double
    }

    init(playback: OwlVideoPlayback, episodeLabel: String, dockText: String,
         hasEpisodes: Bool, canPrev: Bool, canNext: Bool,
         onPrev: @escaping () -> Void, onNext: @escaping () -> Void,
         onShowEpisodes: @escaping () -> Void, onShowList: @escaping () -> Void,
         onMark: @escaping () -> Void, onCapture: @escaping () -> Void,
         onHeading: @escaping () -> Void,
         onDismiss: @escaping () -> Void, storageKey: String,
         onManualMark: @escaping () -> Void = {},
         fullscreen: Binding<Bool>,
         showingEpisodes: Binding<Bool> = .constant(false),
         showingList: Binding<Bool> = .constant(false),
         episodesPanel: @escaping () -> AnyView = { AnyView(EmptyView()) },
         listPanel: @escaping () -> AnyView = { AnyView(EmptyView()) }) {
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
        self.onHeading = onHeading
        self.onManualMark = onManualMark
        self.onDismiss = onDismiss
        self.showingEpisodes = showingEpisodes
        self.showingList = showingList
        self.episodesPanel = episodesPanel
        self.listPanel = listPanel
        _storedX = AppStorage(wrappedValue: -1, "owlVideo.x.\(storageKey)")
        _storedY = AppStorage(wrappedValue: 56, "owlVideo.y.\(storageKey)")
        _storedWidth = AppStorage(wrappedValue: 448, "owlVideo.width.\(storageKey)")
        _collapsed = AppStorage(wrappedValue: false, "owlVideo.collapsed.\(storageKey)")
    }

    var body: some View {
        GeometryReader { proxy in
            if playback.isOpen {
                panel(container: proxy.size)
            }
            // No full-screen background or touch surface in floating mode;
            // handwriting continues outside the actual panel.
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { containerTop = $0 }
        .task(id: playback.refreshID) {
            if !playback.isOpen {
                fullscreen = false
                cancelPictureInteraction()
            }
            if !playback.isSeeking {
                showStatus = true
                controlsVisible = false
            }
            while !Task.isCancelled, playback.isOpen {
                await playback.refresh()
                try? await Task.sleep(nanoseconds: collapsed && !playback.isSeeking ? 1_000_000_000 : playback.pollingInterval)
            }
        }
        .onChange(of: playback.gestureSession) { _ in
            cancelPictureInteraction()
            showStatus = true
            controlsVisible = false
        }
        .onChange(of: playback.error) { error in
            showStatus = true
            if error != nil {
                controlsVisible = false
                cancelPictureInteraction()
            }
            scheduleControlsHide()
        }
        .onChange(of: controlsVisible) { _ in scheduleControlsHide() }
        .onChange(of: playback.isOpen) { open in
            if !open { restoreBrightness() }
            // F05: no left-edge minimised dock any more.
            if open { collapsed = false }
        }
        .alert("目标时间超出视频时长", isPresented: Binding(
            get: { playback.outOfRangeTarget != nil },
            set: { if !$0 { playback.outOfRangeTarget = nil } })) {
            Button("修正到片尾") {
                if let duration = playback.duration {
                    playback.seek(to: max(0, duration - 0.5),
                                  confirmedOutOfRange: true)
                }
                playback.outOfRangeTarget = nil
            }
            Button("保留原目标") {
                if let target = playback.outOfRangeTarget {
                    playback.seek(to: target, confirmedOutOfRange: true)
                }
            }
            Button("取消", role: .cancel) { playback.outOfRangeTarget = nil }
        } message: {
            Text("要跳到的时间比现在这条视频的时长还长（可能是换了分集或时长变了）。原目标会保留在时间标签里，不会被悄悄改掉。")
        }
        .fileImporter(isPresented: $importingCaptions,
                      allowedContentTypes: [.plainText, .text, .data]) { result in
            if case .success(let url) = result {
                playback.onCaptionImported?(url)
            }
        }
        .onChange(of: fullscreen) { value in
            if !value { restoreBrightness() }
            controlsVisible = false
            cancelPictureInteraction()
            scheduleControlsHide()
        }
        .onDisappear {
            controlsHideTask?.cancel()
            restoreBrightness()
        }
        .onChange(of: collapsed) { value in
            controlsVisible = false
            cancelPictureInteraction()
            if value { playback.pauseUncoveredPlayerForDock() }
        }
        .onChange(of: showingCaptions) { value in
            if !value { playback.closeWebCaptionMenuIfNeeded() }
            scheduleControlsHide()
        }
        .onChange(of: showingEpisodes.wrappedValue) { _ in scheduleControlsHide() }
        .onChange(of: showingList.wrappedValue) { _ in scheduleControlsHide() }
        .sheet(isPresented: $showingSafari) {
            if let url = playback.youTubeLink {
                OwlSafariSheet(url: url).ignoresSafeArea()
            }
        }
    }

    private func openSafariSheet() {
        playback.pauseForSafariSheet()
        showingSafari = true
    }

    /// Top strip + centre controls show on tap and收起 after 2.5 s with
    /// no operation (F05). The bottom row (progress, time, transport)
    /// is resident and never part of this. Errors and open panels keep
    /// the strip up so their buttons stay reachable.
    private func scheduleControlsHide() {
        controlsHideTask?.cancel()
        guard controlsVisible, playback.error == nil, !showingCaptions,
              !showingEpisodes.wrappedValue, !showingList.wrappedValue else { return }
        controlsHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, panStartState == nil, barAction == nil,
                  playback.error == nil, !showingCaptions,
                  !showingEpisodes.wrappedValue, !showingList.wrappedValue else { return }
            controlsVisible = false
        }
    }

    private func restoreBrightness() {
        guard let brightness = brightnessBeforeSwipe else { return }
        brightnessBeforeSwipe = nil
        UIScreen.main.brightness = CGFloat(min(max(brightness, 0), 1))
    }

    private var hasStatus: Bool {
        playback.seekFailure != nil || playback.canRestorePrevious
            || ((playback.error != nil || playback.biliFocusHint != nil) && showStatus)
            || playback.captionHint != nil || playback.youtubeDirect
            || (playback.isYouTube && playback.needsTapToPlay) || (controlsVisible && playback.isSeeking)
    }

    private var statusText: String {
        if let error = playback.error, showStatus { return error }
        if let hint = playback.biliFocusHint, showStatus { return hint }
        if let hint = playback.captionHint { return hint }
        if playback.youtubeDirect { return "用画面内的 YouTube 控件播放。可手工记录时间点。" }
        if playback.isYouTube, playback.needsTapToPlay {
            return "自动播放没开始，点画面内的播放键即可。"
        }
        return "正在定位…"
    }

    private struct PanelLayout {
        var width: CGFloat
        var videoHeight: CGFloat
        var origin: CGPoint
        var chromeHeight: CGFloat
        var headerVisible: Bool
        var progressVisible: Bool
        var statusVisible: Bool
    }

    private func layout(container: CGSize) -> PanelLayout {
        // Optional rows give way in a short iPad split so revealing controls
        // does not replace and remount an already-playing official video.
        // #2: allow smaller Bilibili/YouTube floating windows without blocking playback.
        let minimum: CGFloat = playback.usesUncoveredPlayer ? 120 : 1
        var room = max(0, container.height - 44 - minimum)
        let statusVisible = hasStatus && room >= 31
        if statusVisible { room -= 31 }
        // #7: never show the bottom progress bar before tapping into control mode;
        // #4: avoid duplicating Bilibili native/embed player's own progress bar.
        let progressVisible = controlsVisible && !playback.youtubeDirect
            && !playback.showsBilibiliOriginal && !playback.showsBilibiliEmbed
            && room >= 32
        if progressVisible { room -= 32 }
        let headerVisible = (controlsVisible || playback.error != nil) && room >= 38
        let chromeHeight: CGFloat = 44 + (headerVisible ? 38 : 0) + (progressVisible ? 32 : 0) + (statusVisible ? 31 : 0)
        let availableHeight = max(0, container.height - chromeHeight)
        if fullscreen {
            return PanelLayout(width: container.width, videoHeight: availableHeight, origin: .zero, chromeHeight: chromeHeight,
                               headerVisible: headerVisible, progressVisible: progressVisible, statusVisible: statusVisible)
        }
        if collapsed {
            let y = min(max(topLimit, liveOrigin?.y ?? CGFloat(storedY)), max(topLimit, container.height - dockHeight))
            return PanelLayout(width: min(54, container.width), videoHeight: 96, origin: CGPoint(x: 0, y: y), chromeHeight: chromeHeight,
                               headerVisible: false, progressVisible: false, statusVisible: false)
        }
        let width = playback.presentation == .inline && !fullscreen
            ? min(340, container.width)
            : min(max(liveWidth ?? CGFloat(storedWidth), 286), container.width)
        let videoHeight = min(availableHeight, max(playback.usesUncoveredPlayer ? 120 : 1, width * 9 / 16))
        let defaultX = playback.presentation == .inline
            ? (playback.inlineAnchorRect?.minX ?? container.width - width - 12)
            : (storedX < 0 ? container.width - width - 12 : CGFloat(storedX))
        let defaultY = playback.presentation == .inline
            ? (playback.inlineAnchorRect?.minY ?? CGFloat(storedY))
            : CGFloat(storedY)
        let origin = CGPoint(
            x: min(max(0, liveOrigin?.x ?? defaultX), max(0, container.width - width)),
            y: min(max(topLimit, liveOrigin?.y ?? defaultY),
                   max(topLimit, container.height - videoHeight - chromeHeight)))
        return PanelLayout(width: width, videoHeight: videoHeight, origin: origin, chromeHeight: chromeHeight,
                           headerVisible: headerVisible, progressVisible: progressVisible, statusVisible: statusVisible)
    }

    private var dockHeight: CGFloat { playback.usesUncoveredPlayer ? 214 : 316 }

    private func panel(container: CGSize) -> some View {
        let frame = layout(container: container)
        return Group {
            if collapsed && !fullscreen {
                VStack(spacing: 0) {
                    if playback.usesUncoveredPlayer {
                        compact("chevron.right", "展开视频浮窗") { collapsed = false }
                        compact("xmark", "关闭浮窗", action: onDismiss)
                    } else {
                        dockTop
                        videoArea(height: frame.videoHeight, showsCaption: false)
                    }
                    dockBottom(container: container)
                }
            } else {
                VStack(spacing: 0) {
                    if frame.headerVisible { header(container: container, width: frame.width) }
                    let minimumWidth: CGFloat = playback.usesUncoveredPlayer ? 180 : 1
                    let minimumHeight: CGFloat = playback.usesUncoveredPlayer ? 120 : 1
                    if frame.width >= minimumWidth, frame.videoHeight >= minimumHeight {
                        playerContent(container: container, frame: frame)
                    } else if frame.videoHeight > 0 {
                        Text("窗口太小，放大后可播放。")
                            .multilineTextAlignment(.center)
                            .font(.caption)
                            .frame(maxWidth: .infinity)
                            .frame(height: frame.videoHeight)
                    }
                    bottomChrome(frame, container: container)
                }
            }
        }
        .frame(width: frame.width)
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
        .background(Color.board, in: RoundedRectangle(cornerRadius: fullscreen ? 0 : 13))
        .clipShape(RoundedRectangle(cornerRadius: fullscreen ? 0 : 13))
        .shadow(color: .black.opacity(fullscreen ? 0 : 0.24), radius: 10, y: 4)
        .offset(x: frame.origin.x, y: frame.origin.y)
    }

    private func playerContent(container: CGSize, frame: PanelLayout) -> some View {
        let width = frame.width
        let height = frame.videoHeight
        return ZStack {
            videoArea(height: height, showsCaption: true, gestures: OwlVideoPictureGestures(
                official: playback.usesUncoveredPlayer,
                onTap: { controlsVisible.toggle() }, // 2.5 s auto-hide armed in onChange
                onDoubleTap: {
                    guard playback.ready, playback.error == nil else { return }
                    playback.togglePlay()
                },
                onPan: { translation, start, phase, armed in
                    handlePicturePan(translation, start: start, phase: phase, armed: armed, size: CGSize(width: width, height: height),
                                     container: container)
                },
                onPinch: { scale, ended in handlePinch(scale: scale, ended: ended, container: container) },
                browsingBiliPage: playback.showsBilibiliOriginal && !playback.wantsBiliFocus,
                controlsVisible: controlsVisible,
                fullscreen: fullscreen,
                ready: playback.ready && playback.error == nil))
            if controlsVisible, let swipeIndicator {
                // Seek/volume/brightness feedback in every mode,
                // official players included; never blocks touches.
                Text(swipeIndicator)
                    .font(.headline.monospacedDigit())
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.black.opacity(0.56), in: Capsule())
                    .allowsHitTesting(false)
            }
            if !playback.usesUncoveredPlayer, controlsVisible, playback.ready,
               !playback.playing || playback.needsTapToPlay {
                    Button(action: playback.togglePlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 26, weight: .semibold)).frame(width: 56, height: 56)
                            .background(.black.opacity(0.52), in: Circle()).contentShape(Circle())
                    }
                    .accessibilityLabel("播放")
            }
            if controlsVisible, !playback.usesUncoveredPlayer, !playback.ready, playback.error == nil {
                ProgressView().tint(.white).allowsHitTesting(false)
            }
            if !fullscreen {
                // Four corner resize handles, usable whether or not
                // the controls are showing. High-priority gesture + hit
                // backing ensures WKWebView never steals corner drags (#5).
                ForEach(OwlVideoCorner.allCases, id: \.self) { corner in
                    OwlVideoCornerHandle(corner: corner)
                        .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { value in
                                handleCornerDrag(corner, translation: value.translation,
                                                 frame: frame, container: container, finished: false)
                            }
                            .onEnded { value in
                                handleCornerDrag(corner, translation: value.translation,
                                                 frame: frame, container: container, finished: true)
                            })
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner.alignment)
                }
            }
        }
        .foregroundStyle(.white)
        .frame(width: width, height: height)
        .clipped()
    }

    private func header(container: CGSize, width: CGFloat) -> some View {
        HStack(spacing: 3) {
            compact("xmark", "关闭浮窗（回封面，保留暂停点）", action: onDismiss)
            if playback.presentation == .inline, !fullscreen {
                compact("rectangle.expand.diagonal", "弹出为浮动播放器") {
                    playback.presentation = .floating
                }
            }
            if let url = playback.bilibiliLink {
                // #2: keep only one clean "网页打开" icon on Bilibili top-left
                // (player switch lives on the bottom bar right side).
                externalPlayerLink(url, title: "在 B 站打开", width: 32)
            } else if let url = playback.youTubeLink {
                externalPlayerLink(url, title: "在 YouTube 打开", width: 32)
                compact("safari", "在 Safari 浮层打开（可登录播放，不能记录时间点）", width: 32,
                        action: openSafariSheet)
                if playback.youtubeRoute != .watch {
                    compact("play.rectangle", "切到 YouTube 原网页试播", width: 32) {
                        playback.tryWatchYouTube()
                    }
                }
                if playback.youtubeRoute != .iframe {
                    compact("arrow.counterclockwise", "返回内嵌播放器（可记录时间点）", width: 32) {
                        playback.retryPublicPlayer()
                    }
                }
                if playback.youtubeCanTryDirect, playback.youtubeRoute == .iframe {
                    compact("rectangle.on.rectangle", "直接载入官方播放器", width: 32) {
                        playback.tryDirectYouTube()
                    }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(playback.title).font(.footnote).lineLimit(1)
                Text(playback.modeLabel)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { value in
                    guard !fullscreen else { return }
                    movePanel(value.translation, container: container, finished: false)
                }
                .onEnded { value in
                    guard !fullscreen else { return }
                    movePanel(value.translation, container: container, finished: true)
                })
            .accessibilityHint(fullscreen ? "" : "直接拖动此处移动视频浮窗")
            if hasEpisodes {
                if width >= 360, canPrev { compact("chevron.left", "上一集", action: onPrev) }
                Button(action: onShowEpisodes) {
                    Text(episodeLabel.isEmpty ? "分集" : episodeLabel)
                        .font(.footnote.weight(.semibold)).monospacedDigit().lineLimit(1)
                        .padding(.horizontal, 4).frame(minHeight: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("打开分集列表，当前 \(episodeLabel)")
                .dockedPopover(isPresented: showingEpisodes) { episodesPanel() }
                if width >= 360, canNext { compact("chevron.right", "下一集", action: onNext) }
            }
            compact("list.bullet", "全部已添加视频", action: onShowList)
                .dockedPopover(isPresented: showingList) { listPanel() }
        }
        .padding(.horizontal, 6)
        .frame(height: 38)
    }

    private func movePanel(_ translation: CGSize, container: CGSize, finished: Bool) {
        let frame = layout(container: container)
        if dragStart == nil { dragStart = frame.origin }
        guard let origin = dragStart else { return }
        let clamped = CGPoint(
            x: min(max(0, origin.x + translation.width), max(0, container.width - frame.width)),
            y: min(max(topLimit, origin.y + translation.height),
                   max(topLimit, container.height - frame.videoHeight - frame.chromeHeight)))
        if finished {
            // Release snaps flush to the nearest edge of the middle
            // area, along-edge place kept, like every other floating
            // panel; the drag itself stays direct (header title, or
            // the picture with controls hidden) so seek/volume/
            // brightness pans keep their meaning.
            let bar = CGSize(width: frame.width, height: frame.videoHeight + frame.chromeHeight)
            let room = CGSize(width: container.width, height: max(0, container.height - topLimit))
            let centre = CGPoint(x: clamped.x + bar.width / 2, y: clamped.y - topLimit + bar.height / 2)
            let snapped = OwlTrayPlacement.snappedCentre(movingCentre: centre, room: room, bar: bar)
            storedX = Double(snapped.x - bar.width / 2)
            storedY = Double(snapped.y - bar.height / 2 + topLimit)
            dragStart = nil
            liveOrigin = nil
        } else {
            liveOrigin = clamped
        }
    }

    private func handlePicturePan(_ translation: CGSize, start: CGPoint, phase: OwlVideoPictureGestures.PanPhase, armed: Bool,
                                  size: CGSize, container: CGSize) {
        guard phase != .cancelled else {
            endPicturePan()
            scheduleControlsHide()
            if pinchStartWidth == nil {
                dragStart = nil
                liveOrigin = nil
            }
            return
        }
        guard pinchStartWidth == nil, barAction == nil else { return }

        if phase == .began {
            controlsHideTask?.cancel()
            panStartState = PanStartState(controlsVisible: armed && controlsVisible, fullscreen: fullscreen,
                                         ready: playback.ready && playback.error == nil,
                                         position: playback.position, volume: playback.volume,
                                         brightness: Double(UIScreen.main.brightness))
        }
        if picturePan == nil, let panStartState {
            if panStartState.controlsVisible, max(abs(translation.width), abs(translation.height)) < 4 {
                if phase == .ended { endPicturePan(); scheduleControlsHide() }
                return
            }
            picturePan = OwlVideoGestureRules.pan(
                controlsVisible: panStartState.controlsVisible, fullscreen: panStartState.fullscreen, ready: panStartState.ready,
                originX: Double(start.x), width: Double(size.width),
                dx: Double(translation.width), dy: Double(translation.height))
            let kind: SwipeState.Kind?
            switch picturePan {
            case .some(.seek): kind = .seek
            case .some(.volume): kind = .volume
            case .some(.brightness): kind = .brightness
            default: kind = nil
            }
            if let kind {
                swipe = SwipeState(kind: kind, startPosition: panStartState.position,
                                   startVolume: panStartState.volume, startBrightness: panStartState.brightness)
            }
        }

        if picturePan == .some(.move) {
            movePanel(translation, container: container, finished: phase == .ended)
        } else if let swipe {
            let nativeBiliHUD = playback.showsBilibiliOriginal || playback.showsBilibiliEmbed
            switch swipe.kind {
            case .seek:
                guard !nativeBiliHUD else { break }
                playback.isScrubbing = true
                let target = OwlVideoGestureRules.seekTarget(start: swipe.startPosition, dx: Double(translation.width),
                                                             width: Double(size.width), duration: playback.duration)
                sliderPosition = target
                let delta = Int((target - swipe.startPosition).rounded())
                swipeIndicator = "\(Self.clock(target))  \(delta >= 0 ? "+" : "")\(delta)s"
                if phase == .ended { playback.seek(to: target) }
            case .volume:
                guard !nativeBiliHUD else { break }
                // Full picture height of travel = full range (F05).
                let value = min(max(swipe.startVolume
                    - Double(translation.height) / Double(max(size.height, 1)), 0), 1)
                playback.setVolume(value)
                swipeIndicator = "音量 \(Int((value * 100).rounded()))%"
            case .brightness:
                if brightnessBeforeSwipe == nil {
                    brightnessBeforeSwipe = swipe.startBrightness
                }
                let value = min(max(swipe.startBrightness
                    - Double(translation.height) / Double(max(size.height, 1)), 0.05), 1)
                UIScreen.main.brightness = CGFloat(value)
                swipeIndicator = "亮度 \(Int((value * 100).rounded()))%"
            }
        }
        if phase == .ended {
            endPicturePan()
            scheduleControlsHide()
        }
    }

    private func endPicturePan() {
        playback.isScrubbing = false
        picturePan = nil
        panStartState = nil
        swipe = nil
        sliderPosition = nil
        swipeIndicator = nil
    }

    private func cancelPictureInteraction() {
        barAction = nil
        endPicturePan()
        dragStart = nil
        liveOrigin = nil
        pinchStartWidth = nil
        liveWidth = nil
        cornerStart = nil
        showingCaptions = false
    }

    private func handleCornerDrag(_ corner: OwlVideoCorner, translation: CGSize,
                                  frame: PanelLayout, container: CGSize, finished: Bool) {
        guard !fullscreen, !collapsed else { return }
        if cornerStart == nil {
            endPicturePan()
            dragStart = nil
            cornerStart = CornerStart(corner: corner, width: frame.width,
                                      origin: frame.origin, chromeHeight: frame.chromeHeight)
        }
        guard let start = cornerStart, start.corner == corner else { return }
        let minimumHeight: CGFloat = playback.usesUncoveredPlayer ? 200 : 1
        var result = OwlVideoCorner.resize(
            corner: corner, translation: translation,
            startWidth: start.width, startOrigin: start.origin,
            chromeHeight: start.chromeHeight, container: container,
            videoHeight: { width in
                min(max(0, container.height - start.chromeHeight),
                    max(minimumHeight, width * 9 / 16))
            })
        // A top corner dragged up stops at the docked chrome, not in it.
        result.origin.y = max(topLimit, result.origin.y)
        if finished {
            storedWidth = Double(result.width)
            storedX = Double(result.origin.x)
            storedY = Double(result.origin.y)
            cornerStart = nil
            liveWidth = nil
            liveOrigin = nil
        } else {
            liveWidth = result.width
            liveOrigin = result.origin
        }
    }

    private func handlePinch(scale: CGFloat, ended: Bool, container: CGSize) {
        guard !fullscreen, !collapsed else { return }
        if pinchStartWidth == nil {
            endPicturePan()
            dragStart = nil
            liveOrigin = nil
            pinchStartWidth = liveWidth ?? CGFloat(storedWidth)
        }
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
                    y: min(max(topLimit, start.y + value.translation.height),
                           max(topLimit, container.height - dockHeight)))
            }
            .onEnded { _ in
                if let liveOrigin { storedY = Double(liveOrigin.y) }
                dragStart = nil
                liveOrigin = nil
            })
        .accessibilityLabel("视频已收起，\(text)，点按展开")
    }

    // MARK: Video surface

    private func videoArea(height: CGFloat, showsCaption: Bool, gestures: OwlVideoPictureGestures? = nil) -> some View {
        ZStack {
            Color.black
            if playback.isWeb, let view = playback.webView {
                HostedPublicPlayer(view: view, gestures: gestures)
            } else {
                LocalMovieSurface(player: playback.localPlayer, gestures: gestures)
            }
            if showsCaption, let text = playback.nativeCaption {
                VStack {
                    Spacer(minLength: 0)
                    Text(text)
                        .font(.system(size: max(10, height * 0.049), weight: .semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 2))
                        .padding(.horizontal, 12)
                        .padding(.bottom, playback.showsBilibiliOriginal ? min(48, height * 0.19) : height * 0.06)
                }
                .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .clipped()
    }

    // MARK: Status / progress / bottom controls

    private func bottomChrome(_ frame: PanelLayout, container: CGSize) -> some View {
        VStack(spacing: 0) {
            if frame.statusVisible {
                HStack(spacing: 4) {
                    Text(statusText)
                        .font(.caption2).lineLimit(2)
                    Spacer(minLength: 2)
                    if let url = playback.youTubeLink,
                       playback.youtubeNeedsSafari || playback.error != nil || playback.embedRestricted || playback.youtubeDirect {
                        Button("原站播放") { playback.openOfficialPage(url) }
                            .font(.caption.weight(.semibold))
                            .accessibilityIdentifier("editor.youtube.openAtTime")
                    }
                    if playback.isYouTube, playback.error != nil, playback.seekFailure == nil {
                        Button("重试播放") { playback.retryPublicPlayer() }
                            .font(.caption2.weight(.semibold))
                            .accessibilityIdentifier("editor.youtube.retry")
                    }
                    if playback.seekFailure != nil {
                        Button("重试定位") { playback.retrySeek() }
                            .font(.caption2.weight(.semibold))
                    }
                    if playback.canRestorePrevious {
                        Button("恢复切换前播放") {
                            playback.restorePreviousSession()
                        }
                        .font(.caption2.weight(.semibold))
                    }
                    if (playback.error != nil || playback.biliFocusHint != nil), showStatus {
                        compact("xmark", "收起提示") { showStatus = false }
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 31)
            }
            if frame.progressVisible {
                HStack(spacing: 6) {
                    progressSlider(container: container)
                    Text(swipeIndicator ?? clockText).monospacedDigit().font(.caption2)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 8)
                .frame(height: 32)
            }
            transportButtons(width: frame.width, smallWindowMenu: controlsVisible && !frame.headerVisible)
        }
        .background(Color.board)
    }

    private var speedMenu: some View {
        Menu {
            ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { speed in
                if speed == playback.rate {
                    Button { playback.setRate(speed) } label: {
                        Label(Self.rateLabel(speed), systemImage: "checkmark")
                    }
                } else {
                    Button(Self.rateLabel(speed)) { playback.setRate(speed) }
                }
            }
        } label: {
            Text(Self.rateLabel(playback.rate))
                .font(.footnote.weight(.semibold)).monospacedDigit()
                .frame(minWidth: 33, minHeight: 30)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("播放倍速，当前 \(Self.rateLabel(playback.rate))")
    }

    private func changeBilibiliPlayer(width: CGFloat) -> some View {
        compact(playback.showsBilibiliOriginal ? "film" : "play.rectangle",
                playback.showsBilibiliOriginal ? "切回自带播放器" : "切到 B 站官方网页播放器", width: width) {
            showStatus = true
            playback.toggleBilibiliOriginal()
            controlsVisible = false
        }
    }

    /// Tap opens the caption track panel (关闭字幕 + the showing
    /// player's tracks, current one checked); long-press keeps the
    /// quick toggle and older choices. Accent colour + underline mark
    /// the on state.
    private func captionButton(iconWidth: CGFloat) -> some View {
        let on = playback.captionOn == true
        return Button {
            showingCaptions = true
            playback.loadWebCaptionTracks()
        } label: {
            Text("字幕")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(on ? Color.accentColor : Color.primary)
                .overlay(alignment: .bottom) {
                    if on {
                        Capsule().fill(Color.accentColor)
                            .frame(width: 22, height: 2).offset(y: 3)
                    }
                }
                .frame(width: max(36, iconWidth), height: 36).contentShape(Rectangle())
        }
        .dockedPopover(isPresented: $showingCaptions, arrowEdge: .bottom) { captionPanel }
        .contextMenu { captionChoices }
        .accessibilityLabel(playback.isYouTube ? "YouTube 字幕" : playback.bilibiliLink != nil ? "B 站字幕" : "本地字幕")
        .accessibilityValue(playback.captionLoading || playback.webCaptionLoading ? "读取中" :
            (on ? "已开" : playback.captionOn == false ? "已关" : "状态未知"))
        .accessibilityHint("点按选择字幕轨，长按快速开关")
    }

    private var captionPanel: some View {
        PanelChrome(fill: .board) {
            Text("字幕")
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !playback.isWeb && playback.bilibiliLink == nil {
                        // F07 本地字幕轨: imported SRT/VTT or embedded.
                        captionRow(label: "关闭字幕",
                                   selected: playback.captionOn == false) {
                            playback.toggleCaptions()
                            showingCaptions = false
                        }
                        if let name = playback.localCaptionName {
                            captionRow(label: name,
                                       selected: playback.captionOn == true) {
                                if playback.captionOn != true {
                                    playback.toggleCaptions()
                                }
                                showingCaptions = false
                            }
                        }
                        if playback.hasEmbeddedCaptions {
                            captionRow(label: "视频内嵌字幕轨",
                                       selected: playback.captionOn == true
                                           && playback.localCaptionName == nil) {
                                if playback.captionOn != true {
                                    playback.toggleCaptions()
                                }
                                showingCaptions = false
                            }
                        }
                        Button {
                            importingCaptions = true
                        } label: {
                            Label("导入 SRT / VTT 字幕文件…",
                                  systemImage: "captions.bubble")
                                .font(.footnote)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .contentShape(Rectangle())
                        }
                        captionPanelNote("字幕文件会存进这本笔记，下次打开这个视频自动带上。")
                    } else if playback.youtubeDirect {
                        captionPanelNote("此模式请点画面内 YouTube 的 CC 字幕按钮；返回内嵌播放器后可在这里选字幕轨。")
                    } else if playback.isWeb {
                        captionRow(label: "关闭字幕", selected: playback.captionOn == false) {
                            playback.selectWebCaption(nil)
                            showingCaptions = false
                        }
                        if playback.webCaptionLoading {
                            captionPanelNote("正在读取字幕列表…")
                        }
                        ForEach(playback.webCaptionTracks.filter {
                            !OwlVideoPlayback.isCaptionOffLabel($0.label)
                        }) { track in
                            captionRow(label: track.label, selected: track.selected) {
                                playback.selectWebCaption(track)
                                showingCaptions = false
                            }
                        }
                        if let status = playback.webCaptionStatus {
                            captionPanelNote(status)
                        }
                        captionPanelNote(playback.isYouTube
                            ? "含自动生成字幕；点选后在画面内生效。"
                            : "含 B 站 AI 字幕与上传字幕；点选后在画面内生效。")
                    } else {
                        captionRow(label: "关闭字幕", selected: playback.selectedCaptionID == nil) {
                            playback.setCaption(nil)
                            showingCaptions = false
                        }
                        if playback.captionLoading {
                            captionPanelNote("正在读取 B 站字幕…")
                        }
                        ForEach(playback.captionTracks) { track in
                            captionRow(label: track.isAI ? "\(track.displayName)（AI）" : track.displayName,
                                       selected: playback.selectedCaptionID == track.id) {
                                playback.setCaption(track)
                                showingCaptions = false
                            }
                        }
                        if let status = playback.captionStatus {
                            captionPanelNote(status)
                        }
                    }
                    Divider().padding(.vertical, 4)
                    Toggle("截图带字幕", isOn: $playback.captureWithCaptions)
                        .font(.footnote)
                        .padding(.horizontal, 12)
                    Toggle("画面已有烧录字幕（截图不再叠加）",
                           isOn: $playback.burnedInCaptions)
                        .font(.footnote)
                        .padding(.horizontal, 12)
                    captionPanelNote("只有能读到、且允许合成的字幕轨才会烧进截图（自带播放器的 B 站字幕、导入的 SRT/VTT、本地内嵌轨）。官方播放器里的字幕由平台显示，截不到时只存时间文字，不会冒充。")
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 320)
        }
        .frame(width: 264)
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
    }

    private func captionRow(label: String, selected: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(selected ? 1 : 0)
                    .frame(width: 16)
                Text(label).font(.footnote.weight(selected ? .semibold : .regular))
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityValue(selected ? "当前字幕" : "")
    }

    private func captionPanelNote(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var captionChoices: some View {
        let ai = playback.captionTracks.filter(\.isAI)
        let standard = playback.captionTracks.filter { !$0.isAI }
        if playback.isYouTube {
            Button(playback.captionOn == true ? "关闭字幕" : "开启字幕") { playback.toggleCaptions() }
            Text("点按字幕按钮可选字幕轨（含自动字幕）；语言也可在画面内设置里选。")
        } else if playback.showsBilibiliOriginal {
            Button(playback.captionOn == true ? "关闭字幕" : "开启字幕") { playback.toggleCaptions() }
            Text("点按字幕按钮可选字幕轨（含 AI 字幕）；也可用画面内菜单选 CC/AI 字幕。")
            Button(playback.wantsBiliFocus ? "显示 B 站页面（用于登录等）" : "仅显示 B 站播放器") {
                playback.toggleBiliFocus()
            }
        } else {
            if playback.captionLoading { Text("正在读取 B 站字幕…") }
            if let status = playback.captionStatus { Text(status) }
            Button { playback.setCaption(nil) } label: {
                if playback.selectedCaptionID == nil { Label("关闭应用内字幕", systemImage: "checkmark") }
                else { Text("关闭应用内字幕") }
            }
            Section("B 站 AI 字幕") {
                if ai.isEmpty, !playback.captionLoading { Text("此视频未向应用提供 AI 字幕") }
                ForEach(ai) { track in captionChoice(track) }
            }
            if !standard.isEmpty {
                Section("普通字幕") {
                    ForEach(standard) { track in captionChoice(track) }
                }
            }
        }
        if !playback.isYouTube, (playback.showsBilibiliOriginal || ai.isEmpty),
           !playback.captionLoading, let url = playback.bilibiliLink {
            Button("到 B 站原视频查看字幕") { playback.openOfficialPage(url) }
        }
    }

    private func captionChoice(_ track: OwlBilibiliCaptionTrack) -> some View {
        Button { playback.setCaption(track) } label: {
            if playback.selectedCaptionID == track.id { Label(track.displayName, systemImage: "checkmark") }
            else { Text(track.displayName) }
        }
    }

    private func transportButtons(width: CGFloat, smallWindowMenu: Bool) -> some View {
        let narrow = width < 376 || smallWindowMenu || playback.youtubeCanTryDirect || playback.error != nil
        let iconWidth: CGFloat = width < 268 ? 20 : (narrow ? 26 : 32)
        return HStack(spacing: narrow ? 0 : 2) {
            if !playback.youtubeDirect { speedMenu }
            if narrow {
                Menu {
                    Button { playback.jump(by: -10) } label: { Label("后退 10 秒", systemImage: "gobackward.10") }
                        .disabled(!playback.ready)
                    Button { playback.jump(by: 10) } label: { Label("前进 10 秒", systemImage: "goforward.10") }
                        .disabled(!playback.ready)
                    if playback.isWeb || playback.bilibiliLink != nil {
                        Button("重新载入播放器") { playback.retryPublicPlayer() }
                    }
                    if smallWindowMenu {
                        if let url = playback.bilibiliLink {
                            Button("在 B 站打开") { playback.openOfficialPage(url) }
                            Button(playback.showsBilibiliOriginal ? "切回自带播放器" : "切换到 B 站播放器") {
                                playback.toggleBilibiliOriginal()
                            }
                            if playback.showsBilibiliOriginal {
                                Button(playback.wantsBiliFocus ? "显示 B 站页面（用于登录等）" : "仅显示 B 站播放器") {
                                    playback.toggleBiliFocus()
                                }
                            }
                        }
                        if let url = playback.youTubeLink {
                            Button("在 YouTube 打开") { playback.openOfficialPage(url) }
                            Button("Safari 打开（可登录，不能记录时间点）", action: openSafariSheet)
                            if playback.youtubeRoute != .watch {
                                Button("切到 YouTube 原网页试播") { playback.tryWatchYouTube() }
                            }
                            if playback.youtubeRoute != .iframe {
                                Button("返回内嵌播放器（可记录时间点）") { playback.retryPublicPlayer() }
                            }
                            if playback.youtubeCanTryDirect, playback.youtubeRoute == .iframe {
                                Button("直接载入官方播放器") { playback.tryDirectYouTube() }
                            }
                        }
                        if hasEpisodes { Button("分集", action: onShowEpisodes) }
                        Button("全部已添加视频", action: onShowList)
                        Button("关闭浮窗", action: onDismiss)
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                        .frame(width: iconWidth, height: 36).contentShape(Rectangle())
                }
                .disabled(!playback.ready && !smallWindowMenu && !playback.isWeb && playback.bilibiliLink == nil)
                .accessibilityLabel("播放选项")
            } else if !playback.youtubeDirect {
                compact("gobackward.10", "后退 10 秒") { playback.jump(by: -10) }.disabled(!playback.ready)
            }
            if !playback.youtubeDirect {
                compact(playback.playing ? "pause.fill" : "play.fill",
                        playback.playing ? "暂停" : "播放", width: iconWidth, action: playback.togglePlay)
                    .disabled(!playback.ready || playback.error != nil)
            }
            if !narrow && !playback.youtubeDirect {
                compact("goforward.10", "前进 10 秒") { playback.jump(by: 10) }.disabled(!playback.ready)
            }
            Spacer(minLength: 2)
            if playback.bilibiliLink != nil {
                // #2: replace the ineffective Bilibili caption button on the bottom-right
                // with a direct player-switcher icon accessible even in small windows.
                changeBilibiliPlayer(width: iconWidth)
            } else if playback.isYouTube || !playback.isWeb {
                captionButton(iconWidth: iconWidth)
            }
            if !playback.youtubeDirect {
                // YouTube included: captureFrame snapshots the visible
                // player surface (iframe or watch) and refuses a
                // protected black frame, keeping the time point.
                // Enabled before ready too: with no readable clock the
                // tap opens 手工输入时间点 instead of doing nothing (F08).
                compact("camera", "截图到笔记页", width: iconWidth,
                        action: onCapture).disabled(playback.isSeeking || playback.isScrubbing)
            }
            Button(action: onHeading) {
                Image(systemName: "textformat.size").font(.system(size: 15, weight: .semibold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
                .accessibilityLabel("插入当前小节标题到笔记目录")
                .accessibilityIdentifier("video.insertHeading")
            // Bottom row, right side: 点按记时间点, 长按手工输入 (F08).
            // In YouTube direct mode there is no clock at all, so the
            // tap itself is the manual entry.
            compact("bookmark.fill", "记时间点（长按手工输入）", width: iconWidth,
                    action: playback.youtubeDirect ? onManualMark : onMark)
                .disabled(playback.isSeeking || playback.isScrubbing)
                .contextMenu {
                    Button { onManualMark() } label: {
                        Label("手工输入时间点…", systemImage: "keyboard")
                    }
                }
            compact(fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    fullscreen ? "退出全屏" : "全屏", width: iconWidth) {
                cancelPictureInteraction()
                fullscreen.toggle()
            }
        }
        .padding(.horizontal, narrow ? 2 : 6)
        .frame(height: 44)
    }

    private func externalPlayerLink(_ url: URL, title: String, width: CGFloat) -> some View {
        Button { playback.openOfficialPage(url) } label: {
            Image(systemName: "arrow.up.right.square").font(.system(size: 14, weight: .semibold))
                .frame(width: width, height: 36).contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }

    private func finishBarDrag() {
        guard barAction != nil else { return }
        barAction = nil
        sliderPosition = nil
        playback.isScrubbing = false
        dragStart = nil
        liveOrigin = nil
        scheduleControlsHide()
    }

    private func progressSlider(container: CGSize) -> some View {
        GeometryReader { geo in
            let length = playback.duration ?? 0
            let fraction = length > 0
                ? min(max((sliderPosition ?? playback.position) / length, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.18)).frame(height: 3)
                Capsule().fill(Color.accentColor)
                    .frame(width: max(geo.size.width * fraction, 0), height: 3)
                Circle().fill(Color.accentColor)
                    .frame(width: 10, height: 10)
                    .opacity(controlsVisible ? 1 : 0)
                    .offset(x: min(max(geo.size.width * fraction - 5, 0), max(0, geo.size.width - 10)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($barDragging) { _, active, _ in active = true }
                .onChanged { value in
                    guard panStartState == nil, pinchStartWidth == nil else { return }
                    if barAction == nil {
                        controlsHideTask?.cancel()
                        barAction = OwlVideoGestureRules.barAction(armed: controlsVisible,
                            fullscreen: fullscreen, ready: playback.ready, duration: length)
                    }
                    if barAction == .move {
                        if max(abs(value.translation.width), abs(value.translation.height)) > 4 {
                            movePanel(value.translation, container: container, finished: false)
                        }
                    } else if barAction == .seek {
                        playback.isScrubbing = true
                        let x = value.location.x - geo.frame(in: .global).minX
                        sliderPosition = Double(min(max(x / max(geo.size.width, 1), 0), 1)) * length
                    }
                }
                .onEnded { value in
                    defer { finishBarDrag() }
                    if barAction == .seek, let position = sliderPosition, playback.ready {
                        playback.seek(to: position)
                    } else if barAction == .move, dragStart != nil {
                        movePanel(value.translation, container: container, finished: true)
                    } else if barAction != nil, !controlsVisible,
                              max(abs(value.translation.width), abs(value.translation.height)) <= 4 {
                        controlsVisible = true
                    }
                })
            .onChange(of: barDragging) { active in
                if !active { finishBarDrag() }
            }
            .accessibilityLabel(controlsVisible ? "拖动调整进度" : "播放进度，轻点启用调整")
        }
        .padding(.horizontal, 2)
        .frame(height: 30)
    }

    private var clockText: String {
        if let duration = playback.duration, duration > 0 {
            return "\(Self.clock(playback.position)) / \(Self.clock(duration))"
        }
        return Self.clock(playback.position)
    }

    private func compact(_ icon: String, _ label: String, width: CGFloat = 32,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                .frame(width: width, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    static func rateLabel(_ rate: Double) -> String { String(format: "%g×", rate) }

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
    var gestures: OwlVideoPictureGestures?

    func makeCoordinator() -> OwlVideoPictureGestures.Driver { .init() }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        install(in: container)
        context.coordinator.gestures = gestures
        context.coordinator.attach(to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        context.coordinator.gestures = gestures
        if container.subviews.first !== view {
            container.subviews.forEach { $0.removeFromSuperview() }
            install(in: container)
        }
        if let gestures {
            context.coordinator.configureScroll(of: view)
            // #3: before tapping into control mode, disable WKWebView touch
            // delivery completely so dragging anywhere on the floating window
            // ONLY moves the window and never triggers web volume/seek/episode swaps.
            view.isUserInteractionEnabled = gestures.controlsVisible
            // Page scrolling only when the pan is not ours: browsing
            // the Bilibili page, or a not-yet-ready official page
            // (consent/login), with controls showing. Otherwise the
            // drag moves/swipes the window and must not scroll the page.
            view.scrollView.isScrollEnabled = gestures.controlsVisible
                && (gestures.browsingBiliPage || (gestures.official && !gestures.ready))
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
    var gestures: OwlVideoPictureGestures?
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeCoordinator() -> OwlVideoPictureGestures.Driver { .init() }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.playerLayer.player = player
        surface.playerLayer.videoGravity = .resizeAspect
        context.coordinator.gestures = gestures
        context.coordinator.attach(to: surface)
        return surface
    }
    func updateUIView(_ view: Surface, context: Context) {
        view.playerLayer.player = player
        context.coordinator.gestures = gestures
    }
}


/// System browser sheet for the YouTube login-wall / 101-150 escape:
/// Google sign-in works here and its cookie jar persists in-app, but
/// no playback position comes back, so time points cannot be recorded
/// in this mode (the button copy says so).
private struct OwlSafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.modalPresentationStyle = .fullScreen
        return controller
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
