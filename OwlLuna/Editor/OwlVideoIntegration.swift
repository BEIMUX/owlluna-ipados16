import SwiftUI
import UIKit
import Combine
import UniformTypeIdentifiers
import CoreTransferable
import AVFoundation
import PhotosUI

extension NotebookManifest {
    static let owlVideoKey = "owlVideoLibraryV1"

    /// nil means the data is present but unreadable, and must never be overwritten.
    var owlVideoLibrary: OwlVideoLibrary? {
        guard let value = extra[Self.owlVideoKey] else { return OwlVideoLibrary() }
        guard let bytes = try? value.serialized(pretty: false) else { return nil }
        return try? JSONDecoder().decode(OwlVideoLibrary.self, from: bytes)
    }
}

extension PageLink {
    static let owlVideoHost = "video-bookmark.owlluna.invalid"

    static func owlVideo(_ id: UUID, label: String) -> PageLink {
        let url = URL(string: "https://\(owlVideoHost)/\(id.uuidString)")!
        return PageLink(.web(url), label: label)
    }

    var owlVideoLink: Bool {
        guard case .web(let url) = destination else { return false }
        return url.host?.lowercased() == Self.owlVideoHost
    }

    var owlVideoID: UUID? {
        guard owlVideoLink, case .web(let url) = destination else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }
}

/// Per-notebook video controller: owns the player, the current source/episode,
/// metadata fetching (Bilibili part list + real titles), and library edits.
@MainActor
final class OwlNotebookVideo: ObservableObject {
    let playback = OwlVideoPlayback()
    @Published private(set) var sourceID: UUID?
    @Published private(set) var currentSource: OwlVideoSource?
    @Published private(set) var episode: Int?
    @Published private(set) var episodes: [OwlEpisodeInfo] = []
    @Published private(set) var loadingEpisodes = false
    @Published private(set) var metadataError: String?
    @Published var issue: String?
    @Published var busy = false
    /// True while the 手工输入时间点 alert should show (F08): either the
    /// player clock could not be read, or the user long-pressed 记时间点.
    @Published var manualTimePrompt = false
    private var manualTimeContext: (sourceID: UUID, episode: Int?, pageID: UUID, capture: Bool)?
    /// True fullscreen: the editor presents the player over everything.
    @Published var fullscreen = false

    private var cancellables: Set<AnyCancellable> = []
    private var fetchedYouTubeTitleFor: String?

    init() {
        // YouTube playlists advance on their own; keep our episode in sync.
        playback.$episode
            .sink { [weak self] value in
                guard let self, let value, self.currentSource?.isYouTube == true,
                      self.episode != value else { return }
                self.episode = value
            }
            .store(in: &cancellables)
        playback.$webVideoID
            .sink { [weak self] videoID in
                guard let self, let videoID, self.currentSource?.isYouTube == true,
                      self.fetchedYouTubeTitleFor != videoID else { return }
                self.fetchedYouTubeTitleFor = videoID
                Task { await self.fetchYouTubeCurrentTitle(videoID) }
            }
            .store(in: &cancellables)
        // The floating player observes its own progress. Forward only the
        // playlist count used by editor controls, not every playback poll.
        playback.$playlistTotal
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    // MARK: Labels for the floating window

    var episodeTotal: Int? {
        if currentSource?.isBilibili == true, !episodes.isEmpty { return episodes.count }
        if currentSource?.isYouTube == true { return playback.playlistTotal }
        return nil
    }

    var episodeLabel: String {
        guard let episode else { return "" }
        if let total = episodeTotal, total > 0 { return "\(episode)/\(total)" }
        return "第\(episode)集"
    }

    var dockText: String {
        guard let episode else { return "" }
        return currentSource?.isYouTube == true ? "第\(episode)个" : "第\(episode)集"
    }

    var hasEpisodes: Bool {
        guard let currentSource else { return false }
        if currentSource.isBilibili { return episodes.count > 1 || currentSource.episodes == nil }
        return currentSource.hasEpisodes
    }

    var canPrev: Bool { (episode ?? 1) > 1 }
    var canNext: Bool {
        guard let episode else { return false }
        if let total = episodeTotal { return episode < total }
        return true
    }

    // MARK: Open / close / step

    func open(_ source: OwlVideoSource, document: NotebookDocument,
              episode requested: Int? = nil, time: Double? = nil, fetchMetadata: Bool = true,
              startAtLinkOffset: Bool = false, actualYouTubeVideoID: String? = nil) {
        let selected = requested ?? source.initialEpisode
        let target: OwlPlaybackTarget
        switch source.location {
        case .local:
            guard let url = source.url(in: document.package.assetsDirectory) else {
                issue = "这个视频链接无法打开。"
                return
            }
            guard FileManager.default.fileExists(atPath: url.path) else {
                issue = "视频文件不在这本笔记里。请检查原笔记包或重新导入。"
                return
            }
            target = .local(url)
        case .direct(let url):
            target = .direct(url)
        case .bilibili(let videoID, _):
            target = .bilibili(bvid: videoID, episode: selected ?? 1)
        case .youtube(let videoID, let playlistID, let initial):
            target = .youtube(videoID: actualYouTubeVideoID.flatMap { OwlVideoSource.validYouTubeID($0) ? $0 : nil } ?? videoID, playlistID: playlistID,
                              index: selected ?? initial)
        }
        if sourceID != source.id {
            metadataError = nil
            fetchedYouTubeTitleFor = nil
        }
        // Leaving a source/episode keeps its pause point + rate (F05).
        if sourceID != source.id || episode != target.episode { saveResumePoint() }
        sourceID = source.id
        currentSource = source
        episode = target.episode
        episodes = source.episodes ?? []
        // An explicit jump (chip, link offset) wins; a plain reopen of
        // the same source/episode resumes where 关闭浮窗 left it.
        let resume = (time == nil && !startAtLinkOffset)
            ? Self.resumePoint(sourceID: source.id, episode: target.episode) : nil
        let start = time ?? (startAtLinkOffset ? source.initialSeconds : resume?.seconds)
        playback.open(target: target, title: source.displayTitle, at: start,
                      initialRate: resume?.rate)
        if fetchMetadata, needsMetadata(source) {
            Task { await self.fetchMetadata(for: source, document: document) }
        }
    }

    func closePlayer() {
        fullscreen = false
        // 关闭浮窗回到封面，保留暂停点和倍率，再点封面/列表续播 (F05).
        saveResumePoint()
        playback.close()
        sourceID = nil
        currentSource = nil
        episode = nil
        episodes = []
    }

    // MARK: Resume points (pause point + rate per source/episode)

    private static func resumeKey(sourceID: UUID, episode: Int?) -> String {
        "owlVideo.resume.\(sourceID.uuidString).\(episode ?? 0)"
    }

    private func saveResumePoint() {
        guard let sourceID else { return }
        let key = Self.resumeKey(sourceID: sourceID, episode: episode)
        if let snapshot = playback.resumeSnapshot() {
            UserDefaults.standard.set([snapshot.seconds, snapshot.rate], forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private static func resumePoint(sourceID: UUID, episode: Int?) -> (seconds: Double, rate: Double)? {
        guard let values = UserDefaults.standard.array(
            forKey: resumeKey(sourceID: sourceID, episode: episode)) as? [Double],
              values.count == 2, values[0].isFinite, values[0] > 1 else { return nil }
        return (values[0], values[1])
    }

    func stepEpisode(_ delta: Int, document: NotebookDocument) {
        guard let source = currentSource, let episode else { return }
        let next = episode + delta
        guard next >= 1, episodeTotal.map({ next <= $0 }) ?? true else { return }
        open(source, document: document, episode: next)
    }

    func follow(_ id: UUID, document: NotebookDocument) {
        guard let library = document.manifest.owlVideoLibrary,
              let mark = library.bookmarks.first(where: { $0.id == id }),
              let source = library.sources.first(where: { $0.id == mark.sourceID }) else {
            issue = "这个时间点找不到原视频。视频可能已被删除。"
            return
        }
        open(source, document: document, episode: mark.episode, time: mark.seconds,
             actualYouTubeVideoID: mark.videoID)
    }

    /// Plays a local video object placed on a page, in the floating player. The library source is reused when
    /// it is still there; if it was deleted from the video list, the object still carries the movie's file, so
    /// the source is put back (same id) rather than the tap doing nothing.
    func openLocalVideo(_ item: PageItem, document: NotebookDocument) {
        guard let file = item.localVideoFile else { return }
        let library = document.manifest.owlVideoLibrary
        if let source = library?.sources.first(where: { $0.id == item.localVideoSourceID })
            ?? library?.sources.first(where: { if case .local(let name) = $0.location { return name == file }; return false }) {
            open(source, document: document)
            return
        }
        let source = OwlVideoSource(id: item.localVideoSourceID ?? UUID(),
                                    title: item.localVideoTitle ?? "相册视频",
                                    location: .local(filename: file), customTitle: true)
        _ = change(document) { $0.sources.append(source) }
        open(source, document: document)
    }

    // MARK: Metadata (real title + full part list)

    private func needsMetadata(_ source: OwlVideoSource) -> Bool {
        switch source.location {
        case .bilibili: return source.episodes == nil || source.remoteTitle == nil
        case .youtube: return source.remoteTitle == nil
        case .local, .direct: return false
        }
    }

    func retryMetadata(document: NotebookDocument) {
        guard let source = currentSource else { return }
        metadataError = nil
        Task { await fetchMetadata(for: source, document: document) }
    }

    private func fetchMetadata(for source: OwlVideoSource, document: NotebookDocument) async {
        loadingEpisodes = true
        defer { loadingEpisodes = false }
        do {
            var updated = source
            switch source.location {
            case .bilibili(let videoID, _):
                let info = try await OwlVideoNet.bilibiliInfo(bvid: videoID)
                updated.remoteTitle = info.title
                updated.episodes = info.episodes
            case .youtube(let videoID, _, _):
                updated.remoteTitle = try await OwlVideoNet.youtubeTitle(videoID: videoID)
            case .local, .direct:
                return
            }
            applyMetadata(updated, document: document)
        } catch {
            if sourceID == source.id {
                metadataError = (error as? OwlVideoInputError)?.errorDescription
                    ?? "没能获取分集列表：\(error.localizedDescription)"
            }
        }
    }

    private func fetchYouTubeCurrentTitle(_ videoID: String) async {
        guard let title = try? await OwlVideoNet.youtubeTitle(videoID: videoID),
              currentSource?.isYouTube == true, playback.webVideoID == videoID,
              currentSource?.customTitle != true else { return }
        playback.updateTitle(title)
    }

    private func applyMetadata(_ updated: OwlVideoSource, document: NotebookDocument) {
        if !document.isReadOnly { _ = change(document) { library in
            if let index = library.sources.firstIndex(where: { $0.id == updated.id }) {
                library.sources[index].remoteTitle = updated.remoteTitle
                if updated.episodes != nil { library.sources[index].episodes = updated.episodes }
            }
        } }
        if sourceID == updated.id {
            currentSource = updated
            episodes = updated.episodes ?? episodes
            metadataError = nil
            if updated.customTitle != true { playback.updateTitle(updated.displayTitle) }
        }
    }

    // MARK: Library edits

    @discardableResult
    func change(_ document: NotebookDocument, _ edit: (inout OwlVideoLibrary) -> Void) -> Bool {
        guard !document.isReadOnly, var library = document.manifest.owlVideoLibrary else {
            issue = "视频列表无法写入。原有笔记和视频数据未覆盖。"
            return false
        }
        edit(&library)
        do {
            // Store actual nested JSON, not a base64 string: OwlLuna's asset cleaner sees each file name.
            let value = try JSONValue.parse(JSONEncoder().encode(library))
            document.applyLibraryChange { $0.extra[NotebookManifest.owlVideoKey] = value }
            return true
        } catch {
            issue = "没能保存视频资料：\(error.localizedDescription)"
            return false
        }
    }

    func toggleFavorite(_ source: OwlVideoSource, document: NotebookDocument) {
        _ = change(document) { library in
            if let index = library.sources.firstIndex(where: { $0.id == source.id }) {
                library.sources[index].favorite = !(library.sources[index].favorite ?? false)
            }
        }
    }

    func rename(_ source: OwlVideoSource, to name: String, document: NotebookDocument) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = change(document) { library in
            if let index = library.sources.firstIndex(where: { $0.id == source.id }) {
                library.sources[index].title = String(trimmed.prefix(256))
                library.sources[index].customTitle = true
            }
        }
        if sourceID == source.id {
            currentSource?.title = String(trimmed.prefix(256))
            currentSource?.customTitle = true
            playback.updateTitle(String(trimmed.prefix(256)))
        }
    }

    func deleteSource(_ source: OwlVideoSource, document: NotebookDocument) {
        guard change(document, { library in
            library.sources.removeAll { $0.id == source.id }
            library.bookmarks.removeAll { $0.sourceID == source.id }
        }) else { return }
        let wasCurrent = sourceID == source.id
        let wasEpisode = episode
        if wasCurrent { closePlayer() } // saves a resume point; removed next
        UserDefaults.standard.removeObject(
            forKey: Self.resumeKey(sourceID: source.id, episode: wasEpisode))
    }

    func deleteBookmark(_ id: UUID, document: NotebookDocument) {
        guard !document.isReadOnly, let references = Self.chipReferences(in: document) else {
            issue = "部分页面无法读取，未删除视频时间点。"
            return
        }
        // A library deletion removes the timestamp(s), not the images. The
        // nested library record is retained to make the page undo seek again.
        var items: [UUID: [PageItem]] = [:]
        for page in document.pages where references[id]?.contains(page.id) == true {
            items[page.id] = page.items.filter { $0.link?.owlVideoID != id }
        }
        if !items.isEmpty { _ = document.updateLasso(ink: [:], items: items, actionName: "删除视频时间点") }
    }

    /// Opening a panel must not erase a bookmark the user can still restore
    /// with Undo. Hide unreferenced entries in the panel only. Do not guess
    /// when the document has unknown page or item data.
    func libraryForPanel(document: NotebookDocument) -> OwlVideoLibrary {
        guard var library = document.manifest.owlVideoLibrary else { return OwlVideoLibrary() }
        guard !library.bookmarks.isEmpty, let references = Self.chipReferences(in: document) else { return library }
        library.bookmarks.removeAll { references[$0.id] == nil }
        return library
    }

    private static func chipReferences(in document: NotebookDocument) -> [UUID: Set<UUID>]? {
        guard document.manifest.opaquePages.isEmpty else { return nil }
        var result: [UUID: Set<UUID>] = [:]
        for page in document.pages {
            let rawCount = page.extra["items"]?.arrayValue?.count ?? 0
            let items = page.items
            guard items.count == rawCount else { return nil }
            for item in items {
                if let id = item.link?.owlVideoID { result[id, default: []].insert(page.id) }
            }
        }
        return result
    }

    // MARK: Adding videos

    func addLink(_ input: String, document: NotebookDocument) async {
        busy = true
        defer { busy = false }
        do {
            var source = try await resolve(try OwlVideoSource.parseLink(input))
            var metadataNote: String?
            if needsMetadata(source) {
                do {
                    switch source.location {
                    case .bilibili(let videoID, _):
                        let info = try await OwlVideoNet.bilibiliInfo(bvid: videoID)
                        source.remoteTitle = info.title
                        source.episodes = info.episodes
                    case .youtube(let videoID, _, _):
                        source.remoteTitle = try await OwlVideoNet.youtubeTitle(videoID: videoID)
                    case .local, .direct:
                        break
                    }
                } catch {
                    metadataNote = (error as? OwlVideoInputError)?.errorDescription
                        ?? error.localizedDescription
                }
            }
            guard change(document, { $0.sources.append(source) }) else { return }
            open(source, document: document, fetchMetadata: false, startAtLinkOffset: true)
            if let metadataNote {
                metadataError = metadataNote
                issue = "视频已添加并开始播放，但\(metadataNote)分集列表可以稍后点「分集」重试获取。"
            }
        } catch let error as OwlVideoInputError {
            issue = error.errorDescription
        } catch {
            issue = "添加失败：\(error.localizedDescription)"
        }
    }

    /// Turn short links / av… links into a canonical BV source.
    private func resolve(_ parse: OwlVideoLinkParse) async throws -> OwlVideoSource {
        switch parse {
        case .source(let source):
            return source
        case .shortLink(let url):
            let resolved = try await OwlVideoNet.resolveShortLink(url)
            switch try OwlVideoSource.parseLink(resolved.absoluteString) {
            case .source(var source):
                source.originalURL = url.absoluteString
                return source
            case .bilibiliAID(let aid, let episode, let seconds, _):
                return try await resolveAID(aid, episode: episode, seconds: seconds,
                                            originalURL: url.absoluteString)
            case .shortLink:
                throw OwlVideoInputError.shortLinkFailed("短链接跳转到了另一个短链接，没能找到视频。")
            }
        case .bilibiliAID(let aid, let episode, let seconds, let original):
            return try await resolveAID(aid, episode: episode, seconds: seconds, originalURL: original)
        }
    }

    private func resolveAID(_ aid: Int64, episode: Int, seconds: Double?,
                            originalURL: String) async throws -> OwlVideoSource {
        let info = try await OwlVideoNet.bilibiliInfo(aid: aid)
        guard let bvid = info.bvid, OwlVideoSource.validVideoID(bvid) else {
            throw OwlVideoInputError.metadataFailed("B 站没返回这个 av 号对应的 BV 号。")
        }
        var source = OwlVideoSource.bilibili(videoID: bvid, episode: episode,
                                             seconds: seconds, originalURL: originalURL)
        source.remoteTitle = info.title
        source.episodes = info.episodes
        return source
    }

    func importFile(_ incoming: URL, document: NotebookDocument) async {
        guard !document.isReadOnly, document.manifest.owlVideoLibrary != nil else {
            issue = "这本笔记暂时不能添加视频。"
            return
        }
        busy = true
        defer { busy = false }
        let ext = incoming.pathExtension.lowercased()
        guard ["mp4", "mov", "m4v"].contains(ext) else {
            issue = "请选择 MP4、MOV 或 M4V 视频。"
            return
        }
        do {
            let filename = try await document.package.importAsset(from: incoming, ext: ext)
            let source = try OwlVideoSource.local(
                filename: filename, title: incoming.deletingPathExtension().lastPathComponent)
            guard change(document, { $0.sources.append(source) }) else { return }
            open(source, document: document)
        } catch {
            issue = "导入视频失败：\(error.localizedDescription)"
        }
    }

    /// Load a movie the reader picked in Photos, showing the busy plate from
    /// the tap itself: a large or iCloud-only video can take a long time to
    /// arrive, and with no indicator that reads as "tapping did nothing".
    func importPickedMovie(_ item: PhotosPickerItem, on pageID: UUID, session: EditorSession) async {
        guard !busy else { issue = "正在处理另一个视频，请稍后再试。"; return }
        busy = true
        defer { busy = false }
        let started = Date()
        do {
            guard let movie = try await item.loadTransferable(type: OwlPickedMovie.self) else {
                throw OwlVideoInputError.metadataFailed("没有读到视频，可能还未从 iCloud 下载。")
            }
            await importPhotoMovie(movie, on: pageID, session: session, alreadyBusy: true)
        } catch {
            // An instant failure would raise the alert while the picker is
            // still dismissing, and SwiftUI drops it; wait out the dismissal.
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < 0.45 {
                try? await Task.sleep(nanoseconds: UInt64((0.45 - elapsed) * 1_000_000_000))
            }
            issue = "无法打开相册视频：\(error.localizedDescription)"
        }
    }

    /// Import a movie from the system's Photos picker by file, never by loading
    /// the whole movie into RAM. The same video library/link format backs
    /// playback, reopen, and export. The chosen page is captured at selection.
    func importPhotoMovie(_ movie: OwlPickedMovie, on pageID: UUID, session: EditorSession,
                          alreadyBusy: Bool = false) async {
        defer { try? FileManager.default.removeItem(at: movie.url.deletingLastPathComponent()) }
        let document = session.document
        guard !document.isReadOnly, document.manifest.owlVideoLibrary != nil,
              document.index(of: pageID) != nil else {
            issue = "这页已关闭或不可编辑，没有导入视频。"
            return
        }
        if !alreadyBusy {
            guard !busy else { issue = "正在处理另一个视频，请稍后再试。"; return }
            busy = true
        }
        defer { if !alreadyBusy { busy = false } }
        do {
            let asset = AVURLAsset(url: movie.url)
            let playable = try await asset.load(.isPlayable)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard playable, !tracks.isEmpty else {
                issue = "这段影片无法在本机播放，未导入。"
                return
            }
            guard !document.isReadOnly, document.index(of: pageID) != nil else {
                issue = "选择视频时所在的页面已不能编辑。"
                return
            }
            // A Photos movie lands on the page as a video object, like a
            // picture: poster thumbnail with a play badge, draggable and
            // resizable, tap to play. It is not a timestamp chip and not a
            // link — those stay for Bilibili/YouTube and 记时间点. The
            // library source is kept so the floating player and 记时间点
            // file against the same video.
            let duration = try? await asset.load(.duration).seconds
            let poster = await Self.posterFrame(of: asset, duration: duration)
            let file = try await document.package.importAsset(from: movie.url, ext: movie.url.pathExtension)
            let source = try OwlVideoSource.local(filename: file, title: movie.title)
            guard document.index(of: pageID) != nil,
                  change(document, { $0.sources.append(source) }) else {
                issue = "原页面已不可写，没有导入视频。"
                return
            }
            let placed = (try? await session.addLocalVideoItem(
                poster: poster, videoFile: file, sourceID: source.id,
                title: source.displayTitle, duration: duration, pageID: pageID)) ?? false
            if !placed {
                _ = change(document) { $0.sources.removeAll { $0.id == source.id } }
                issue = "未能在原页面插入视频。"
            } else {
                LegacyAccessibility.Announcement("相册视频已添加到页面，点它播放").post()
            }
        } catch {
            issue = "导入相册视频失败：\(error.localizedDescription)"
        }
    }

    /// The poster's frame for a placed video object: a moment in, so a black
    /// opening frame doesn't become the thumbnail. A plain dark plate when
    /// no frame can be read — the object still plays.
    private static func posterFrame(of asset: AVURLAsset, duration: Double?) async -> UIImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        let at = CMTime(seconds: min(0.5, max((duration ?? 1) / 2, 0)), preferredTimescale: 600)
        let image: CGImage? = await withCheckedContinuation { continuation in
            generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: at)]) { [generator] _, image, _, _, _ in
                _ = generator
                continuation.resume(returning: image)
            }
        }
        if let image { return UIImage(cgImage: image) }
        return UIGraphicsImageRenderer(size: CGSize(width: 1280, height: 720)).image { context in
            UIColor(white: 0.12, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        }
    }

    // MARK: 记时间点 / screenshot

    /// 记时间点 / 截图到笔记. `frozen` is the media time read in the
    /// button action itself (native player); web players read their
    /// clock first thing here. Either way the stored ms are the click
    /// moment — screenshot extraction finishing later (2x drift) never
    /// overwrites them; the actual frame time is stored beside them.
    func mark(_ session: EditorSession, capture: Bool, frozen: Double? = nil) async {
        let document = session.document
        guard !document.isReadOnly, document.pages.indices.contains(session.currentPage), !busy,
              let source = sourceID else { return }
        let page = document.pages[session.currentPage].id
        let selected = episode
        // F07: while a seek is still landing, marking is disabled —
        // the target is not yet the picture on screen.
        guard !playback.isSeeking else {
            issue = "正在定位到目标时间，等画面跳转完成后再记时间点。"
            return
        }
        busy = true
        defer { busy = false }
        let current: Double?
        if let frozen, frozen.isFinite, frozen >= 0 {
            current = frozen
        } else {
            current = await playback.currentTime()
        }
        guard let current, current.isFinite, current >= 0,
              current < 100_000_000, sourceID == source, episode == selected else {
            // No readable clock (Bilibili original page not ready,
            // direct/Safari-style modes, ...): open 手工输入 instead of
            // failing or inventing a time (F08/F09).
            if sourceID == source, episode == selected {
                manualTimeContext = (source, selected, page, capture)
                manualTimePrompt = true
            }
            return
        }
        // A failed screenshot must not lose the moment: record the timestamp
        // chip either way, then explain the screenshot part.
        var captureFailure: String?
        var picture: UIImage?
        var frameMilliseconds: Int64?
        if capture {
            if let captured = await playback.captureFrame(at: current) {
                picture = captured.image
                if let frame = captured.frameSeconds, frame.isFinite, frame >= 0 {
                    frameMilliseconds = OwlVideoTime.milliseconds(seconds: frame)
                }
            } else {
                let detail = playback.lastCaptureDiagnostic.map { "（\($0)）" } ?? ""
                captureFailure = "截图没成功\(detail)。"
            }
        }
        guard sourceID == source, episode == selected else { return }
        let placed = await placeBookmark(
            session: session, sourceID: source, episode: selected, pageID: page,
            milliseconds: OwlVideoTime.milliseconds(seconds: current),
            frameMilliseconds: frameMilliseconds, origin: "auto", picture: picture)
        if placed, let captureFailure {
            issue = captureFailure + "时间点已记录在页面上，点它可以跳回这一刻。"
        }
    }

    /// Long-press 记时间点 (bottom row) → 手工输入时间点, any time.
    func requestManualTime(_ session: EditorSession, capture: Bool = false) {
        let document = session.document
        guard !document.isReadOnly, document.pages.indices.contains(session.currentPage),
              let source = sourceID else { return }
        manualTimeContext = (source, episode, document.pages[session.currentPage].id, capture)
        manualTimePrompt = true
    }

    /// Confirm the 手工输入 alert: "03:21.800" stores 201800 ms exactly;
    /// reopening floors the request to t=201 (F08). Time-only, no frame.
    func recordManualTime(_ text: String, session: EditorSession) async {
        manualTimePrompt = false
        guard let context = manualTimeContext else { return }
        manualTimeContext = nil
        guard let milliseconds = OwlVideoTime.parseManualTime(text) else {
            issue = "时间格式不对。请按播放器显示的时间输入，例如 03:21.800 或 3:21。"
            return
        }
        let placed = await placeBookmark(
            session: session, sourceID: context.sourceID, episode: context.episode,
            pageID: context.pageID, milliseconds: milliseconds,
            frameMilliseconds: nil, origin: "manual", picture: nil)
        if placed, context.capture {
            issue = "已按手工输入的时间记录时间点（没有截图）。点页面上的时间标签可以跳回这一刻。"
        }
    }

    /// Shared chip placement for auto and manual marks.
    private func placeBookmark(session: EditorSession, sourceID: UUID, episode: Int?,
                               pageID: UUID, milliseconds: Int64,
                               frameMilliseconds: Int64?, origin: String,
                               picture: UIImage?) async -> Bool {
        let document = session.document
        guard document.index(of: pageID) != nil else {
            issue = "原页面已不在笔记里，没能保存这个时间点。"
            return false
        }
        let time = OwlVideoBookmark(
            sourceID: sourceID, episode: episode, milliseconds: milliseconds,
            pageID: pageID,
            videoID: self.sourceID == sourceID
                ? playback.webVideoID ?? (currentSource?.hasEpisodes == false ? currentSource?.youtubeIDs?.videoID : nil)
                : nil,
            frameMilliseconds: frameMilliseconds, origin: origin)
        guard change(document, { $0.bookmarks.append(time) }) else { return false }
        let link = PageLink.owlVideo(time.id, label: time.chipLabel)
        let placed: Bool
        do {
            placed = try await session.addVideoMark(picture: picture, link: link, pageID: pageID)
        } catch {
            placed = (try? await session.addVideoMark(picture: nil, link: link, pageID: pageID)) ?? false
            if placed { issue = "没能插入截图：\(error.localizedDescription)。时间点已记录。" }
        }
        guard placed else {
            _ = change(document) { $0.bookmarks.removeAll { $0.id == time.id } }
            issue = "原页面已不可写，没能保存这个时间点。"
            return false
        }
        return true
    }

}

/// FileRepresentation copies immediately while Photos still owns the temporary
/// file. Its UUID directory is removed by the importer on success or failure.
struct OwlPickedMovie: Transferable {
    let url: URL
    let title: String

    /// Whether a Photos pick is a movie. A video can also advertise an image
    /// (poster) type, so an image type must not veto the movie; a Live Photo
    /// advertises both too, but it is picked as a photo, so it stays one.
    static func isMovie(supportedContentTypes types: [UTType]) -> Bool {
        if types.contains(where: { $0.conforms(to: .livePhoto) }) { return false }
        return types.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
    }

    // Offer the concrete types as well as the abstract .movie: a provider
    // that only registers e.g. QuickTime/MPEG-4 must still match, or
    // loadTransferable quietly returns nil and the tap looks dead.
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try copy($0) }
        FileRepresentation(importedContentType: .quickTimeMovie) { try copy($0) }
        FileRepresentation(importedContentType: .mpeg4Movie) { try copy($0) }
        FileRepresentation(importedContentType: .video) { try copy($0) }
    }

    private static func copy(_ movie: ReceivedTransferredFile) throws -> OwlPickedMovie {
        let ext = movie.file.pathExtension.lowercased()
        let normalized: String
        switch ext {
        case "mp4", "mov", "m4v": normalized = ext
        case "3gp", "3gpp": normalized = "mp4" // same container family
        case "": normalized = "mov"
        default: throw OwlVideoInputError.invalidLocalFilename
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OwlPhotoMovie-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let copy = directory.appendingPathComponent("movie").appendingPathExtension(normalized)
            try FileManager.default.copyItem(at: movie.file, to: copy)
            let base = movie.file.deletingPathExtension().lastPathComponent
            let readable = base.isEmpty || UUID(uuidString: base) != nil ? "相册视频" : base
            return OwlPickedMovie(url: copy, title: readable)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}

// MARK: - Video panel (all added videos)

struct OwlNotebookVideoList: View {
    let library: OwlVideoLibrary
    let canEdit: Bool
    let currentSourceID: UUID?
    var anchored = false
    let onOpen: (OwlVideoSource) -> Void
    let onFollow: (UUID) -> Void
    let onImport: () -> Void
    let onLink: () -> Void
    let onDone: () -> Void
    let onToggleFavorite: (OwlVideoSource) -> Void
    let onRename: (OwlVideoSource, String) -> Void
    let onDeleteSource: (OwlVideoSource) -> Void
    let onDeleteBookmark: (UUID) -> Void

    @State private var renameTarget: OwlVideoSource?
    @State private var renameText = ""
    @State private var deleteTarget: OwlVideoSource?
    @State private var copied = false

    private var sortedSources: [OwlVideoSource] {
        library.sources.enumerated()
            .sorted { a, b in
                if a.element.isFavorite != b.element.isFavorite { return a.element.isFavorite }
                return a.offset < b.offset
            }
            .map(\.element)
    }

    /// The name of the part the mark is in, not the whole video's title.
    private func episodeTitle(for mark: OwlVideoBookmark) -> String {
        guard let source = library.sources.first(where: { $0.id == mark.sourceID }) else { return "视频" }
        if let episode = mark.episode {
            if let title = source.episodeTitle(episode), !title.isEmpty { return title }
            return String(format: "P%02d", episode)
        }
        return source.displayTitle
    }

    var body: some View {
        NavigationStack {
            List {
                if canEdit {
                    Section {
                        Button(action: onLink) { Label("添加链接（B 站 / YouTube）", systemImage: "plus.circle") }
                        Button(action: onImport) { Label("从文件导入视频", systemImage: "folder") }
                    }
                }
                Section("本笔记的视频") {
                    if library.sources.isEmpty {
                        Text("还没有视频。点上面的「添加链接」，粘贴 B 站或 YouTube 链接即可。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(sortedSources) { source in
                        sourceRow(source)
                    }
                    .onDelete { offsets in
                        for offset in offsets { onDeleteSource(sortedSources[offset]) }
                    }
                }
                if !library.bookmarks.isEmpty {
                    Section("时间点") {
                        ForEach(library.bookmarks) { mark in
                            Button { onFollow(mark.id) } label: {
                                HStack(spacing: 8) {
                                    Text(mark.chipLabel).monospacedDigit()
                                    if mark.isManual {
                                        Text("手工").font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(episodeTitle(for: mark))
                                        .lineLimit(1).foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                if canEdit {
                                    Button(role: .destructive) { onDeleteBookmark(mark.id) } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .onDelete { offsets in
                            for offset in offsets { onDeleteBookmark(library.bookmarks[offset].id) }
                        }
                    }
                }
            }
            .navigationTitle("视频")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(anchored ? .hidden : .automatic, for: .navigationBar)
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.board)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onDone) }
                if canEdit { ToolbarItem(placement: .primaryAction) { EditButton() } }
            }
            .overlay(alignment: .bottom) {
                if copied {
                    Text("链接已复制")
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.thinMaterial, in: Capsule())
                        .padding(.bottom, 18)
                        .transition(.opacity)
                }
            }
            .alert("重命名视频", isPresented: Binding(
                get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
                TextField("名称", text: $renameText)
                Button("取消", role: .cancel) { renameTarget = nil }
                Button("保存") {
                    if let target = renameTarget { onRename(target, renameText) }
                    renameTarget = nil
                }
            }
            .alert("删除这个视频？", isPresented: Binding(
                get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })) {
                Button("取消", role: .cancel) { deleteTarget = nil }
                Button("删除", role: .destructive) {
                    if let target = deleteTarget { onDeleteSource(target) }
                    deleteTarget = nil
                }
            } message: {
                Text("它记下的时间点会一起删除，页面上的时间标签将失效。")
            }
        }
    }

    private func sourceRow(_ source: OwlVideoSource) -> some View {
        HStack(spacing: 10) {
            Button { onOpen(source) } label: {
                HStack(spacing: 10) {
                    Image(systemName: source.id == currentSourceID ? "play.circle.fill" : "play.circle")
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.displayTitle).lineLimit(2)
                        Text(source.panelSubtitle)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if canEdit {
                Button { onToggleFavorite(source) } label: {
                    Image(systemName: source.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(source.isFavorite ? Color.yellow : Color.secondary)
                        .frame(width: 34, height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(source.isFavorite ? "取消收藏" : "收藏")
            }
        }
        .swipeActions(edge: .leading) {
            if canEdit {
                Button { onToggleFavorite(source) } label: {
                    Label(source.isFavorite ? "取消收藏" : "收藏",
                          systemImage: source.isFavorite ? "star.slash" : "star")
                }
                .tint(.yellow)
            }
        }
        .swipeActions(edge: .trailing) {
            if canEdit {
                Button(role: .destructive) { deleteTarget = source } label: {
                    Label("删除", systemImage: "trash")
                }
                Button {
                    renameText = source.displayTitle
                    renameTarget = source
                } label: { Label("重命名", systemImage: "pencil") }
                .tint(.blue)
            }
            if let url = source.shareURL() {
                Button { copy(url) } label: { Label("复制链接", systemImage: "doc.on.doc") }
                    .tint(.gray)
            }
        }
        .contextMenu {
            Button { onOpen(source) } label: { Label("播放", systemImage: "play") }
            if let url = source.shareURL() {
                Button { copy(url) } label: { Label("复制链接", systemImage: "doc.on.doc") }
            }
            if canEdit {
                Button { onToggleFavorite(source) } label: {
                    Label(source.isFavorite ? "取消收藏" : "收藏",
                          systemImage: source.isFavorite ? "star.slash" : "star")
                }
                Button {
                    renameText = source.displayTitle
                    renameTarget = source
                } label: { Label("重命名", systemImage: "pencil") }
                Button(role: .destructive) { deleteTarget = source } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        }
    }

    private func copy(_ url: URL) {
        UIPasteboard.general.string = url.absoluteString
        withAnimation { copied = true }
        Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            withAnimation { copied = false }
        }
    }
}

// MARK: - Episode / playlist list

struct OwlVideoEpisodeList: View {
    @ObservedObject var video: OwlNotebookVideo
    @State private var number = ""
    var anchored = false
    let select: (Int) -> Void
    let close: () -> Void
    let onRetry: () -> Void

    private var rows: [OwlEpisodeInfo] {
        if !video.episodes.isEmpty { return video.episodes }
        if video.currentSource?.isYouTube == true, let total = video.playback.playlistTotal, total > 0 {
            return (1...total).map { OwlEpisodeInfo(page: $0, title: "播放列表第 \($0) 个", duration: nil) }
        }
        return []
    }

    var body: some View {
        NavigationStack {
            List {
                if video.loadingEpisodes {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在获取分集列表…").foregroundStyle(.secondary)
                    }
                } else if let error = video.metadataError, rows.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).font(.callout).foregroundStyle(.secondary)
                        Button("重新获取分集列表", action: onRetry)
                    }
                } else if rows.isEmpty {
                    Text("还没有分集列表。可以先输入集数打开，列表会在联网后自动补齐。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    Button { select(row.page) } label: {
                        HStack(spacing: 10) {
                            Text("\(row.page)").monospacedDigit()
                                .frame(minWidth: 34, alignment: .trailing)
                                .foregroundStyle(.secondary)
                            Text(row.title.isEmpty ? "第 \(row.page) 集" : row.title)
                                .lineLimit(2)
                                .fontWeight(video.episode == row.page ? .semibold : .regular)
                            Spacer()
                            if let duration = row.duration, duration > 0 {
                                Text(OwlVideoFloatingPlayer.clock(Double(duration)))
                                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                            if video.episode == row.page {
                                Image(systemName: "checkmark").fontWeight(.semibold)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(video.episode == row.page
                                       ? Color.accentColor.opacity(0.14) : nil)
                }
                Section("打开指定分集") {
                    TextField("集数，例如 7", text: $number).keyboardType(.numberPad)
                    Button("打开") {
                        if let n = Int(number), (1...10_000).contains(n) { select(n) }
                    }
                    .disabled(!(Int(number).map { (1...10_000).contains($0) } ?? false))
                }
            }
            .navigationTitle(video.currentSource?.isYouTube == true ? "播放列表" : "分集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(anchored ? .hidden : .automatic, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消", action: close) } }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.board)
        }
    }
}
