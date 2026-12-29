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
    /// J05/J09: buttons light from measured session capability only.
    var capabilities: OwlMediaCapabilities {
        guard let source = currentSource, playback.isOpen else { return .none }
        let kind: OwlMediaSourceKind = source.isWebCard == true ? .webPage
            : source.isBilibili ? .bilibili
            : source.isYouTube ? .youtube : .localFile
        return OwlMediaCapabilityEngine.capabilities(for: OwlMediaSessionState(
            kind: kind, playerReady: playback.ready,
            localCopyComplete: kind == .localFile,
            progressCallback: playback.ready && kind == .bilibili,
            embedErrorCode: playback.embedRestricted && !playback.ready ? 101 : nil))
    }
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
    private var manualTimeContext: OwlVideoNoteRequest?
    /// True fullscreen: the editor presents the player over everything.
    @Published var fullscreen = false

    /// F06 落点: screenshots land at the next drop point when one is
    /// armed (long-press blank -> 设为截图落点), else in the current
    /// viewport when `placeInViewport` is on, else appended below
    /// the page's existing content as before.
    @Published var nextDropPoint: (pageID: UUID, point: CGPoint)?
    @Published var placeInViewport = false
    private var cancellables: Set<AnyCancellable> = []
    private var fetchedYouTubeTitleFor: String?

    private var watchedClock: OwlVideoClockID?
    private var lastSavedPosition = 0.0

    init() {
        // Combine delivers before the property changes. Read the settled
        // player on the main actor, never carry a sample into another load.
        playback.$position.combineLatest(playback.$playing)
            .dropFirst()
            .sink { [weak self] _, _ in
                guard let self else { return }
                let token = self.playback.noteClock.load
                Task { @MainActor [weak self] in
                    guard let self, self.playback.noteClock.load == token else { return }
                    self.checkpoint(force: !self.playback.playing)
                }
            }
            .store(in: &cancellables)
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
        if sourceID == source.id, requested == nil || requested == episode,
           time == nil, !startAtLinkOffset, actualYouTubeVideoID == nil, playback.isOpen, playback.error == nil {
            if !playback.playing && playback.ready { playback.togglePlay() }
            return
        }
        let lastLesson: OwlYouTubeResume?
        if case .youtube(_, .some, _) = source.location, requested == nil, time == nil,
           actualYouTubeVideoID == nil, !startAtLinkOffset {
            lastLesson = OwlYouTubeResume.read(UserDefaults.standard.data(forKey: Self.lessonKey(source.id)))
        } else {
            lastLesson = nil
        }
        let plainOpen = requested == nil && time == nil && !startAtLinkOffset && actualYouTubeVideoID == nil
        let previous = plainOpen ? OwlWatchHistory.read(source.id).last : nil
        let lastPart = (previous?.episode).flatMap { part -> Int? in
            guard source.isBilibili, (1...10_000).contains(part),
                  source.episodeTotal.map({ part <= $0 }) ?? true else { return nil }
            return part
        }
        let selected = requested ?? lastLesson?.episode ?? lastPart ?? source.initialEpisode
        let target: OwlPlaybackTarget
        switch source.location {
        case .direct(let url) where source.isWebCard == true:
            target = .web(url)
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
        case .youtube(_, let playlistID, _):
            guard let choice = source.youtubeSelection(requested: requested ?? lastLesson?.episode,
                                                        savedID: actualYouTubeVideoID ?? lastLesson?.videoID,
                                                        timed: time != nil) else {
                issue = "无法确认 YouTube 视频或分集，请检查课程链接。"
                return
            }
            target = .youtube(videoID: choice.videoID, playlistID: playlistID,
                              index: choice.index, byIndex: choice.byIndex)
        }
        if sourceID != source.id {
            metadataError = nil
            fetchedYouTubeTitleFor = nil
        }
        // Leaving a source/episode keeps its pause point + rate (F05).
        if sourceID != source.id || episode != target.episode ||
            (source.isYouTube && actualYouTubeVideoID != nil && actualYouTubeVideoID != playback.markVideoID) {
            checkpoint(force: true)
        }
        watchedClock = nil
        sourceID = source.id
        currentSource = source
        episode = target.episode
        episodes = source.episodes ?? []
        // An explicit jump (chip, link offset) wins; a plain reopen of
        // the same source/episode resumes where 关闭浮窗 left it.
        // Old per-ordinal values have no video identity. Never send these
        // offsets to loadPlaylist, which might now contain a different video.
        let playlist = source.isYouTube && target.episode != nil
        let resume = (!playlist && time == nil && !startAtLinkOffset)
            ? Self.resumePoint(sourceID: source.id, episode: target.episode) : nil
        let start = time ?? (startAtLinkOffset ? source.initialSeconds : (lastLesson?.seconds ?? resume?.seconds))
        playback.presentation = .floating
        playback.open(target: target, title: source.displayTitle, at: start,
                      initialRate: lastLesson?.rate ?? resume?.rate,
                      resumePlaylist: playlist && start == nil && !startAtLinkOffset ? source.id : nil,
                      playlistSource: playlist ? source.id : nil)
        wireCaptions(source: source, document: document)
        if fetchMetadata, needsMetadata(source) {
            Task { await self.fetchMetadata(for: source, document: document) }
        }
    }

    func closePlayer() {
        fullscreen = false
        // 关闭浮窗回到封面，保留暂停点和倍率，再点封面/列表续播 (F05).
        checkpoint(force: true)
        watchedClock = nil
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

    private static func lessonKey(_ sourceID: UUID) -> String {
        "owlVideo.lastLesson.\(sourceID.uuidString)"
    }

    func checkpoint(force: Bool) {
        let clock = playback.noteClock
        guard let sourceID, let source = currentSource, playback.isOpen, playback.ready,
              playback.error == nil, !playback.isSeeking, !playback.isScrubbing, playback.seekFailure == nil,
              clock.episode == episode, playback.position.isFinite, playback.position >= 0 else { return }
        if let ids = source.youtubeIDs {
            guard let id = clock.videoID, ids.playlistID != nil || id == ids.videoID else { return }
        }
        let same = watchedClock?.load == clock.load && watchedClock?.episode == episode &&
            watchedClock?.videoID == clock.videoID && watchedClock?.navigation == clock.navigation
        guard same || (playback.playing && playback.position > 0) else { return }
        let seconds = playback.immediateTime() ?? playback.position
        guard seconds.isFinite, seconds >= 0 else { return }
        let finishing = playback.duration.map { $0 > 0 && seconds >= $0 - 0.5 } ?? false
        guard force || !same || finishing || abs(seconds - lastSavedPosition) >= 10 else { return }
        if same && seconds == lastSavedPosition { return }
        if seconds > 0, OwlWatchHistory.record(sourceID, episode: episode, videoID: clock.videoID,
                                               seconds: seconds, duration: playback.duration) {
            watchedClock = clock
            lastSavedPosition = seconds
            if !same || finishing { objectWillChange.send() }
        }
        saveResumePoint()
    }

    private func saveResumePoint() {
        guard let sourceID, playback.ready, !playback.isSeeking, !playback.isScrubbing,
              playback.seekFailure == nil else { return }
        // A related video reached on the watch page must not overwrite
        // the single original video's pause point.
        if let youtube = currentSource?.youtubeIDs, youtube.playlistID == nil,
           playback.markVideoID != youtube.videoID { return }
        let key = Self.resumeKey(sourceID: sourceID, episode: episode)
        let snapshot = playback.resumeSnapshot()
        if currentSource?.isYouTube == true, let episode {
            let lessonKey = Self.lessonKey(sourceID)
            guard let id = playback.markVideoID else { return }
            if let snapshot {
                let lesson = OwlYouTubeResume(videoID: id, episode: episode, seconds: snapshot.seconds, rate: snapshot.rate)
                OwlPlaylistProgress.update(sourceID, videoID: id, lesson: lesson)
                if let data = try? JSONEncoder().encode(lesson) { UserDefaults.standard.set(data, forKey: lessonKey) }
            } else {
                OwlPlaylistProgress.update(sourceID, videoID: id, lesson: nil)
                UserDefaults.standard.removeObject(forKey: lessonKey)
            }
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        if let snapshot {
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
    /// F07: load the source's imported caption file (if any) and let
    /// the player's 字幕 panel import a new SRT/VTT into the package.
    private func wireCaptions(source: OwlVideoSource, document: NotebookDocument) {
        if let file = source.captionFilename {
            let url = document.package.assetURL(file)
            if let data = try? Data(contentsOf: url),
               let timeline = OwlCaptionFile.parse(
                   data, name: source.captionName ?? file) {
                playback.setLocalCaptions(timeline)
            }
        }
        playback.prepareEmbeddedCaptions()
        let sourceID = source.id
        playback.onCaptionImported = { [weak self] url in
            guard let self else { return }
            Task { await self.importCaptionFile(url, sourceID: sourceID,
                                                document: document) }
        }
    }

    func importCaptionFile(_ url: URL, sourceID: UUID,
                           document: NotebookDocument) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        guard OwlCaptionFile.extensions.contains(ext),
              let data = try? Data(contentsOf: url),
              let timeline = OwlCaptionFile.parse(
                  data, name: url.deletingPathExtension().lastPathComponent)
        else {
            issue = "这个字幕文件读不了。请选择 SRT 或 VTT 字幕文件。"
            return
        }
        do {
            let file = try await document.package.writeAsset(data, ext: ext)
            _ = change(document) { library in
                if let index = library.sources.firstIndex(
                    where: { $0.id == sourceID }) {
                    library.sources[index].captionFilename = file
                    library.sources[index].captionName = timeline.name
                }
            }
            if self.sourceID == sourceID {
                playback.setLocalCaptions(timeline)
                issue = "字幕已导入（\(timeline.count) 条），截图带字幕可在「字幕」面板开关。"
            }
        } catch {
            issue = "字幕文件没能存进笔记：\(error.localizedDescription)"
        }
    }

    /// F09 网页课程卡 edits: title / note / hand-typed time stay on
    /// the card even when the site cannot be embedded or read.
    func updateWebCard(_ source: OwlVideoSource, title: String,
                       note: String, manualText: String,
                       document: NotebookDocument) {
        let manual = manualText.trimmingCharacters(in: .whitespaces).isEmpty
            ? nil : OwlVideoTime.parseManualTime(manualText)
        if !manualText.trimmingCharacters(in: .whitespaces).isEmpty,
           manual == nil {
            issue = "手工时间格式不对。请按 03:21.800 或 3:21 输入。"
            return
        }
        _ = change(document) { library in
            if let index = library.sources.firstIndex(
                where: { $0.id == source.id }) {
                let name = title.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty {
                    library.sources[index].title = String(name.prefix(256))
                    library.sources[index].customTitle = true
                }
                let noteText = note.trimmingCharacters(in: .whitespaces)
                library.sources[index].webNote =
                    noteText.isEmpty ? nil : String(noteText.prefix(1000))
                library.sources[index].manualMilliseconds = manual
            }
        }
    }

    func openLocalVideo(_ item: PageItem, document: NotebookDocument) {
        guard let file = item.localVideoFile else { return }
        let library = document.manifest.owlVideoLibrary
        if let source = library?.sources.first(where: { $0.id == item.localVideoSourceID })
            ?? library?.sources.first(where: { if case .local(let name) = $0.location { return name == file }; return false }) {
            open(source, document: document)
            // F05 点封面就地播放;顶区「弹出」变浮窗,关闭回封面。
            playback.presentation = .inline
            return
        }
        let source = OwlVideoSource(id: item.localVideoSourceID ?? UUID(),
                                    title: item.localVideoTitle ?? "相册视频",
                                    location: .local(filename: file), customTitle: true)
        _ = change(document) { $0.sources.append(source) }
        open(source, document: document)
        playback.presentation = .inline
    }

    // MARK: Metadata (real title + full part list)

    private func needsMetadata(_ source: OwlVideoSource) -> Bool {
        switch source.location {
        case .bilibili: return source.episodes == nil || source.remoteTitle == nil
        case .youtube(let id, _, _):
            return source.remoteTitle == nil && OwlVideoSource.validYouTubeID(id)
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
                guard OwlVideoSource.validYouTubeID(videoID) else { return }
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
        if sourceID == updated.id, var live = currentSource {
            // Do not undo a rename or replace the current episode's title
            // with a late metadata response for the first video.
            live.remoteTitle = updated.remoteTitle
            live.episodes = updated.episodes ?? live.episodes
            currentSource = live
            episodes = live.episodes ?? episodes
            metadataError = nil
            if live.customTitle != true && (!live.isYouTube || playback.markVideoID == live.youtubeIDs?.videoID) {
                playback.updateTitle(live.displayTitle)
            }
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
        let panel = panelIndex(document: document)
        guard !document.isReadOnly, !document.isSetAside, panel.canRemoveSource(source) else {
            issue = "该视频有关联内容受保护，或页面已变化。未删除视频。"
            return
        }
        guard change(document, { library in
            library.sources.removeAll { $0.id == source.id }
            library.bookmarks.removeAll { $0.sourceID == source.id }
        }) else { return }
        let wasCurrent = sourceID == source.id
        let wasEpisode = episode
        if wasCurrent { closePlayer() } // saves a resume point; removed next
        for part in OwlWatchHistory.read(source.id).visits.keys {
            UserDefaults.standard.removeObject(forKey: Self.resumeKey(sourceID: source.id, episode: part))
        }
        OwlWatchHistory.clear(source.id)
        OwlPlaylistProgress.clear(source.id)
        UserDefaults.standard.removeObject(forKey: Self.lessonKey(source.id))
        UserDefaults.standard.removeObject(
            forKey: Self.resumeKey(sourceID: source.id, episode: wasEpisode))
    }

    func panelIndex(document: NotebookDocument) -> OwlVideoPanelIndex {
        let library = document.manifest.owlVideoLibrary
        var panel = OwlVideoPanelIndex(library: library ?? OwlVideoLibrary(),
            complete: library != nil && document.manifest.opaquePages.isEmpty)
        for (offset, page) in document.pages.enumerated() {
            let items = page.items
            let count = page.extra["items"].map { $0.arrayValue?.count ?? -1 } ?? 0
            panel.append(page: page.id, number: offset + 1, items: items, rawCount: count) {
                PageItem.owlPageEditIDs(items, layers: OwlLayers.layers(forPage: page, notebook: document.id))
            }
        }
        return panel
    }

    /// A copied label can still use the same immutable playback record.
    /// Removing just the placement keeps the other copies and restores
    /// playback immediately on undo. Never remove the underlying picture.
    @discardableResult
    func removeTime(_ row: OwlVideoPanelIndex.Row, document: NotebookDocument) -> Bool {
        guard !document.isReadOnly, !document.isSetAside,
              let offset = document.index(of: row.id.page) else { return false }
        let page = document.pages[offset], items = page.items
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let panel = panelIndex(document: document)
        guard let updated = panel.removing(row, from: page.id, items: items,
                                          editable: PageItem.owlPageEditIDs(items, layers: layers))
        else { return false }
        let name = row.chip == nil ? "解除一个视频时间关联" : "移除一张时间卡"
        return document.updateLasso(ink: [:], items: [page.id: updated], actionName: name)
    }

    func locateTime(_ row: OwlVideoPanelIndex.Row, session: EditorSession) {
        let document = session.document
        guard let offset = document.index(of: row.id.page),
              let library = document.manifest.owlVideoLibrary else {
            session.owlNotice("没有找到原页面")
            return
        }
        let page = document.pages[offset], items = page.items
        let lookup = OwlVideoPanelIndex(library: library, complete: true)
        guard let index = lookup.current(row, in: items) else {
            session.owlNotice("时间点已变化，请重新打开视频列表")
            return
        }
        let item = items[index]
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        guard !OwlLayerLogic.isHidden(tagged: item.raw["layer"]?.stringValue, in: layers) else {
            session.owlNotice("时间点在隐藏图层中，请先显示该图层")
            return
        }
        session.showVideoNote(on: page, at: item.center)
    }

    // MARK: Adding videos

    func addLink(_ input: String, document: NotebookDocument) async {
        busy = true
        defer { busy = false }
        do {
            var source = try await resolve(try OwlVideoSource.parseLink(input))
            // Save and open YouTube before requesting its optional oEmbed
            // title. A stalled metadata endpoint must not block playback.
            if source.isYouTube {
                guard change(document, { $0.sources.append(source) }) else { return }
                open(source, document: document, startAtLinkOffset: true)
                return
            }
            var metadataNote: String?
            if needsMetadata(source) {
                do {
                    switch source.location {
                    case .bilibili(let videoID, _):
                        let info = try await OwlVideoNet.bilibiliInfo(bvid: videoID)
                        source.remoteTitle = info.title
                        source.episodes = info.episodes
                    case .youtube, .local, .direct:
                        break
                    }
                } catch {
                    metadataNote = (error as? OwlVideoInputError)?.errorDescription
                        ?? error.localizedDescription
                }
            }
            guard change(document, { $0.sources.append(source) }) else { return }
            open(source, document: document, fetchMetadata: false, startAtLinkOffset: true)
            if source.isWebCard == true {
                issue = "已保存为网页课程卡。这个站点没有可靠的进度接口，时间点请手工输入（长按记时间点）；卡片、备注和笔记离线都在。"
            }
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

    /// F01 文件来源的视频落当前页: same poster-object placement as
    /// a Photos movie, page frozen at selection time.
    func importFileOnPage(_ incoming: URL, pageID: UUID,
                          session: EditorSession) async {
        let document = session.document
        guard !document.isReadOnly, document.index(of: pageID) != nil else {
            issue = "这页已关闭或不可编辑，没有导入视频。"
            return
        }
        let ext = incoming.pathExtension.lowercased()
        guard ["mp4", "mov", "m4v"].contains(ext) else {
            issue = "请选择 MP4、MOV 或 M4V 视频。"
            return
        }
        guard !busy else { issue = "正在处理另一个视频，请稍后再试。"; return }
        busy = true
        defer { busy = false }
        do {
            let file = try await document.package.importAsset(from: incoming, ext: ext)
            var keepFile = false
            defer {
                if !keepFile { try? FileManager.default.removeItem(at: document.package.assetURL(file)) }
            }
            let asset = AVURLAsset(url: document.package.assetURL(file))
            let playable = try await asset.load(.isPlayable)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard playable, !tracks.isEmpty else {
                issue = "这段影片无法在本机播放，未导入。"
                return
            }
            let duration = try? await asset.load(.duration).seconds
            let poster = await Self.posterFrame(of: asset, duration: duration)
            let source = try OwlVideoSource.local(
                filename: file,
                title: incoming.deletingPathExtension().lastPathComponent)
            guard !document.isSetAside, document.index(of: pageID) != nil,
                  change(document, { $0.sources.append(source) }) else {
                issue = "原页面已不可写，没有导入视频。"
                return
            }
            keepFile = true
            let placed = (try? await session.addLocalVideoItem(
                poster: poster, videoFile: file, sourceID: source.id,
                title: source.displayTitle, duration: duration,
                pageID: pageID)) ?? false
            if !placed {
                keepFile = !change(document) {
                    $0.sources.removeAll { $0.id == source.id }
                }
                issue = "未能在原页面插入视频。"
            }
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

    func insertHeading(_ session: EditorSession) {
        guard playback.isOpen, let source = currentSource,
              let page = session.shownPage, !session.document.isReadOnly, !session.document.isSetAside else {
            issue = "请先打开可编辑的笔记页。"
            return
        }
        let title = OwlWatchHistory.heading(source: source, episode: episode, playerTitle: playback.title)
        let drop = nextDropPoint.flatMap { $0.pageID == page.id ? $0.point : nil }
        if session.insertVideoHeading(title, on: page, drop: drop) {
            if drop != nil { nextDropPoint = nil }
            session.owlNotice("已加入标题目录：" + String(title.prefix(32)))
        }
    }

    // MARK: 记时间点 / screenshot

    // Capture the destination and the native clock before the first task hop.
    func queueMark(_ session: EditorSession, capture: Bool, manual: Bool = false) {
        let pages = session.document.pages
        guard pages.indices.contains(session.currentPage) else { return }
        requestTime(session, pageID: pages[session.currentPage].id,
                    destination: .insert(capture: capture), manual: manual)
    }

    func requestManualTime(_ session: EditorSession) {
        queueMark(session, capture: false, manual: true)
    }

    private func requestTime(_ session: EditorSession, pageID: UUID,
                             destination: OwlVideoNoteRequest.Destination, manual: Bool = false) {
        let document = session.document
        guard !document.isReadOnly, !busy, !manualTimePrompt else { return }
        guard let sourceID, playback.isOpen else {
            issue = "请先打开要关联的视频。"
            return
        }
        guard !playback.isSeeking, !playback.isScrubbing else {
            issue = "请等画面跳转完成后再记时间点。"
            return
        }
        let request = OwlVideoNoteRequest(documentID: document.id, sourceID: sourceID,
            pageID: pageID, clock: playback.noteClock, destination: destination)
        guard valid(request, document) else { return }
        guard !manual, capabilities.contains(.readTime) else {
            manualTimeContext = request
            manualTimePrompt = true
            return
        }
        let frozenCM = playback.immediateCMTime()
        let frozen = frozenCM?.seconds ?? playback.immediateTime()
        busy = true
        document.perform { [self] in
            defer { busy = false }
            guard valid(request, document) else { return }
            let measured: Double?
            if let frozen { measured = frozen }
            else { measured = await playback.currentTime() }
            guard valid(request, document) else { return }
            guard let current = measured, current.isFinite, (0...315_360_000).contains(current) else {
                manualTimeContext = request
                manualTimePrompt = true
                return
            }
            var picture: UIImage?
            var frameMilliseconds: Int64?
            var failure: String?
            if case .insert(capture: true) = destination {
                if !capabilities.contains(.capture) {
                    failure = capabilities.disabledReason(for: .capture)
                } else if let captured = await playback.captureFrame(at: current) {
                    picture = captured.image
                    if let frame = captured.frameSeconds, frame.isFinite, frame >= 0 {
                        frameMilliseconds = OwlVideoTime.milliseconds(seconds: frame)
                    }
                } else {
                    failure = playback.lastCaptureDiagnostic ?? "截图未成功。"
                }
            }
            await saveTime(request, session: session, milliseconds: OwlVideoTime.milliseconds(seconds: current),
                           origin: "auto", picture: picture, frameMilliseconds: frameMilliseconds,
                           cmTime: frozenCM, failure: failure)
        }
    }

    private func valid(_ request: OwlVideoNoteRequest, _ document: NotebookDocument) -> Bool {
        guard request.matches(document: document.id, source: sourceID, clock: playback.noteClock,
                              open: playback.isOpen, seeking: playback.isSeeking, scrubbing: playback.isScrubbing),
              !document.isReadOnly, document.index(of: request.pageID) != nil,
              document.manifest.owlVideoLibrary?.sources.contains(where: { $0.id == request.sourceID }) == true else {
            issue = "原页面、视频或播放位置已变化，请重新记录。"
            return false
        }
        return true
    }

    func cancelManualTime() {
        manualTimePrompt = false
        manualTimeContext = nil
    }

    func recordManualTime(_ text: String, lessonURL: String = "", session: EditorSession) {
        guard let request = manualTimeContext else { return }
        cancelManualTime()
        guard let milliseconds = OwlVideoTime.parseManualTime(text) else {
            issue = "时间格式不对。请输入 03:21.800 或 3:21 这样的时间。"
            return
        }
        let link = lessonURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let lesson = link.isEmpty ? nil : currentSource?.manualYouTubeLesson(link)
        guard link.isEmpty || lesson != nil else {
            issue = "未保存。请粘贴当前播放列表里某一集的 YouTube 链接，或将单集链接留空。"
            return
        }
        busy = true
        session.document.perform { [self] in
            defer { busy = false }
            let message = request.destination == .insert(capture: true) ? "手工输入的时间点没有截图。" : nil
            await saveTime(request, session: session, milliseconds: milliseconds, origin: "manual",
                           manualVideoID: lesson, failure: message)
        }
    }

    private func saveTime(_ request: OwlVideoNoteRequest, session: EditorSession,
                          milliseconds: Int64, origin: String, picture: UIImage? = nil,
                          frameMilliseconds: Int64? = nil, cmTime: CMTime? = nil,
                          manualVideoID: String? = nil, failure: String? = nil) async {
        let document = session.document
        let (episode, videoID) = request.clock.markLesson(manualVideoID: manualVideoID)
        guard valid(request, document) else { return }
        switch request.destination {
        case .insert:
            let placed = await placeBookmark(session: session, sourceID: request.sourceID,
                episode: episode, pageID: request.pageID, milliseconds: milliseconds,
                frameMilliseconds: frameMilliseconds, origin: origin, picture: picture,
                videoID: videoID, cmTime: cmTime)
            if placed, let failure { issue = failure + " 已保留时间点。" }
        case .bind(let ids):
            guard editable(ids, pageID: request.pageID, document: document, removing: false) else { return }
            let anchor = TimeAnchor(sourceID: request.sourceID, episode: episode,
                                    milliseconds: milliseconds, origin: origin, videoID: videoID)
            appendAnchor(anchor, itemIDs: ids, pageID: request.pageID, document: document)
            session.owlNotice("已关联 " + OwlVideoTime.preciseLabel(milliseconds: milliseconds))
        }
    }

    /// Shared chip placement for auto and manual marks.
    private func placeBookmark(session: EditorSession, sourceID: UUID, episode: Int?,
                               pageID: UUID, milliseconds: Int64,
                               frameMilliseconds: Int64?, origin: String,
                               picture: UIImage?, videoID: String?, cmTime: CMTime? = nil) async -> Bool {
        let document = session.document
        guard document.index(of: pageID) != nil else {
            issue = "原页面已不在笔记里，没能保存这个时间点。"
            return false
        }
        let time = OwlVideoBookmark(
            sourceID: sourceID, episode: episode, milliseconds: milliseconds,
            pageID: pageID,
            videoID: videoID,
            frameMilliseconds: frameMilliseconds, origin: origin,
            cmValue: cmTime.map { Int64($0.value) },
            cmTimescale: cmTime.map { Int32($0.timescale) })
        guard change(document, { $0.bookmarks.append(time) }) else { return false }
        let link = PageLink.owlVideo(time.id, label: time.chipLabel)
        let drop = nextDropPoint.flatMap { $0.pageID == pageID ? $0.point : nil }
        let placed: Bool
        do {
            placed = try await session.addVideoMark(picture: picture, link: link, pageID: pageID, drop: drop, inViewport: placeInViewport)
        } catch {
            placed = (try? await session.addVideoMark(picture: nil, link: link, pageID: pageID, drop: drop, inViewport: placeInViewport)) ?? false
            if placed { issue = "没能插入截图：\(error.localizedDescription)。时间点已记录。" }
        }
        guard placed else {
            _ = change(document) { $0.bookmarks.removeAll { $0.id == time.id } }
            issue = "原页面已不可写，没能保存这个时间点。"
            return false
        }
        if drop != nil { nextDropPoint = nil }
        return true
    }

    // MARK: F06 bind existing notes to a time

    /// One bound moment on a handwriting/text/image object. Several
    /// may stack on the same object (multi time points).
    struct TimeAnchor: Equatable, Sendable {
        var sourceID: UUID
        var episode: Int?
        var milliseconds: Int64
        var origin: String
        var videoID: String? = nil
    }

    nonisolated static func anchors(of item: PageItem) -> [TimeAnchor] {
        (item.raw["owlTimeAnchors"]?.arrayValue ?? []).compactMap { anchor(from: $0) }
    }

    nonisolated static func anchor(from value: JSONValue) -> TimeAnchor? {
        guard let object = value.objectValue,
              let source = object["source"]?.stringValue
                  .flatMap(UUID.init(uuidString:)),
              let ms = object["ms"]?.doubleValue, ms.isFinite, (0...315_360_000_000).contains(ms) else { return nil }
        var part: Int?
        if let field = object["episode"] {
            guard let value = field.doubleValue, (1...10_000).contains(value),
                  let number = Int(exactly: value) else { return nil }
            part = number
        }
        guard let milliseconds = Int64(exactly: ms) else { return nil }
        let videoID = object["videoID"]?.stringValue
        if object["videoID"] != nil {
            guard let videoID, OwlVideoSource.readableStoredYouTubeID(videoID) else { return nil }
        }
        return TimeAnchor(sourceID: source, episode: part, milliseconds: milliseconds,
            origin: object["origin"]?.stringValue ?? "auto", videoID: videoID)
    }

    func anchorLabel(_ anchor: TimeAnchor, document: NotebookDocument) -> String {
        let source = document.manifest.owlVideoLibrary?.sources.first { $0.id == anchor.sourceID }
        let title = source?.displayTitle ?? "原视频已移除"
        let lesson = source?.youtubeIDs?.playlistID != nil ? anchor.videoID : nil
        let part = anchor.episode.map { "第\($0)集 · " } ?? lesson.map { $0 + " · " } ?? ""
        let origin = anchor.origin == "manual" ? "手工" : "自动"
        return part + OwlVideoTime.preciseLabel(milliseconds: anchor.milliseconds) + "（" + origin + "）" + title
    }

    func editAnchors(session: EditorSession, remove: Bool) {
        guard session.inkSelectionCount == 0, let target = session.owlTargets() else {
            issue = "请在同一页选择文字、图片或形状等对象。暂不支持直接关联手写笔画。"
            return
        }
        let ids = Set(target.items.map(\.id))
        guard editable(ids, pageID: target.pageID, document: session.document, removing: remove) else { return }
        if remove {
            unbindAnchors(itemIDs: ids, pageID: target.pageID, document: session.document)
            session.owlNotice("已解除所选对象的全部视频时间关联")
        } else {
            requestTime(session, pageID: target.pageID, destination: .bind(ids))
        }
    }

    private func editable(_ ids: Set<UUID>, pageID: UUID, document: NotebookDocument, removing: Bool) -> Bool {
        guard !document.isReadOnly, !ids.isEmpty, let index = document.index(of: pageID) else { return false }
        let page = document.pages[index]
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        guard ids.isSubset(of: PageItem.owlPageEditIDs(page.items, layers: layers)),
              page.items.filter({ ids.contains($0.id) }).allSatisfy({
                  removing || (!$0.isLocalVideo && $0.link == nil && $0.attachedLink == nil && $0.tape == nil)
              }) else {
            issue = "所选对象已变化、受保护或有其他点击操作。未更改任何关联。"
            return false
        }
        return true
    }

    private func appendAnchor(_ anchor: TimeAnchor, itemIDs: Set<UUID>,
                      pageID: UUID, document: NotebookDocument) {
        var entry: [String: JSONValue] = [
            "source": .string(anchor.sourceID.uuidString),
            "ms": .number(Double(anchor.milliseconds)),
            "origin": .string(anchor.origin),
        ]
        if let videoID = anchor.videoID { entry["videoID"] = .string(videoID) }
        if let episode = anchor.episode {
            entry["episode"] = .number(Double(episode))
        }
        document.updateItems(onPage: pageID, actionName: "关联视频时间") { items in
            for i in items.indices where itemIDs.contains(items[i].id) {
                var anchors = items[i].raw["owlTimeAnchors"]?.arrayValue ?? []
                anchors.append(.object(entry))
                items[i].raw["owlTimeAnchors"] = .array(anchors)
            }
        }
    }

    /// 解除绑定保留截图/笔迹: only the anchors go.
    private func unbindAnchors(itemIDs: Set<UUID>, pageID: UUID,
                       document: NotebookDocument) {
        document.updateItems(onPage: pageID, actionName: "解除时间关联") { items in
            for i in items.indices where itemIDs.contains(items[i].id) {
                items[i].raw["owlTimeAnchors"] = nil
            }
        }
    }

    /// 播放此处: one anchor jumps directly; several return the list
    /// for the caller to present (浏览点按/书写长按共用).
    @discardableResult
    func playAnchor(_ anchor: TimeAnchor, document: NotebookDocument) -> Bool {
        guard let library = document.manifest.owlVideoLibrary,
              let source = library.sources.first(
                  where: { $0.id == anchor.sourceID }) else {
            issue = "这个时间点找不到原视频。视频可能已被删除，可重新关联来源。"
            return false
        }
        open(source, document: document, episode: anchor.episode,
             time: Double(anchor.milliseconds) / 1_000, actualYouTubeVideoID: anchor.videoID)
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

/// A timestamp describes playback. Its placements are independent objects,
/// including when a page or layer was duplicated in an older version.
struct OwlVideoPanelIndex {
    struct Row: Identifiable, Equatable {
        struct ID: Hashable {
            let page: UUID
            let item: UUID
            // Original JSON offset. A malformed neighbour must not shift it.
            let anchorSlot: Int?
        }
        let id: ID
        let pageNumber: Int
        let numberOnPage: Int
        let moment: OwlNotebookVideo.TimeAnchor
        let chip: OwlVideoBookmark?
        let anchors: [JSONValue]?
        let protected: Bool

        var label: String {
            chip?.chipLabel ?? OwlVideoTime.preciseLabel(milliseconds: moment.milliseconds)
        }

        var location: String {
            let kind = chip == nil ? "对象关联" : "时间卡"
            return "第\(pageNumber)页 · \(kind) · \(numberOnPage)"
        }
    }

    let library: OwlVideoLibrary
    private let marks: [UUID: OwlVideoBookmark]
    private(set) var rows: [Row] = []
    private(set) var complete: Bool
    private var pages = Set<UUID>()

    init(library: OwlVideoLibrary, complete: Bool) {
        let grouped = Dictionary(grouping: library.bookmarks, by: \.id)
        self.library = library
        marks = grouped.compactMapValues { $0.count == 1 ? $0.first : nil }
        self.complete = complete && marks.count == library.bookmarks.count
            && Set(library.sources.map(\.id)).count == library.sources.count
    }

    mutating func append(page: UUID, number: Int, items: [PageItem], rawCount: Int,
                         editable: () -> Set<UUID>) {
        guard pages.insert(page).inserted, items.count == rawCount,
              Set(items.map(\.id)).count == items.count else {
            complete = false
            return
        }
        var ordinal = 0
        var writable: Set<UUID>?
        for item in items {
            let chip = item.link?.owlVideoID.flatMap { marks[$0] }
            let stored = item.raw["owlTimeAnchors"]?.arrayValue
            guard chip != nil || stored != nil else { continue }
            if writable == nil { writable = editable() }
            let blocked = writable?.contains(item.id) != true
            if let chip {
                ordinal += 1
                let point = OwlNotebookVideo.TimeAnchor(sourceID: chip.sourceID, episode: chip.episode,
                    milliseconds: chip.milliseconds, origin: chip.origin ?? "auto", videoID: chip.videoID)
                rows.append(Row(id: .init(page: page, item: item.id, anchorSlot: nil),
                    pageNumber: number, numberOnPage: ordinal, moment: point, chip: chip,
                    anchors: stored, protected: blocked || stored != nil))
            }
            for (slot, raw) in (stored ?? []).enumerated() {
                guard let point = OwlNotebookVideo.anchor(from: raw) else { continue }
                ordinal += 1
                rows.append(Row(id: .init(page: page, item: item.id, anchorSlot: slot),
                    pageNumber: number, numberOnPage: ordinal, moment: point, chip: nil,
                    anchors: stored, protected: blocked))
            }
        }
    }

    func canRemoveSource(_ source: OwlVideoSource) -> Bool {
        complete && library.source(source.id) == source
            && !rows.contains { $0.moment.sourceID == source.id && $0.protected }
    }

    /// Re-resolve against the latest page. Never use the mark's creation
    /// page or a list offset as a deletion target.
    func current(_ row: Row, in items: [PageItem]) -> Int? {
        guard let index = items.firstIndex(where: { $0.id == row.id.item }),
              !items[(index + 1)...].contains(where: { $0.id == row.id.item }) else { return nil }
        let item = items[index]
        if let chip = row.chip {
            guard item.link?.owlVideoID == chip.id, marks[chip.id] == chip else { return nil }
        } else {
            guard let slot = row.id.anchorSlot, let values = row.anchors,
                  values.indices.contains(slot), item.raw["owlTimeAnchors"]?.arrayValue == values,
                  OwlNotebookVideo.anchor(from: values[slot]) == row.moment else { return nil }
        }
        return index
    }

    func removing(_ row: Row, from page: UUID, items: [PageItem], editable: Set<UUID>) -> [PageItem]? {
        guard complete, row.id.page == page, !row.protected, editable.contains(row.id.item),
              let index = current(row, in: items) else { return nil }
        var result = items
        if let slot = row.id.anchorSlot, var values = row.anchors {
            values.remove(at: slot)
            result[index].raw["owlTimeAnchors"] = values.isEmpty ? nil : .array(values)
        } else {
            guard row.chip != nil, result[index].raw["owlTimeAnchors"] == nil else { return nil }
            result.remove(at: index)
        }
        return result
    }
}

// MARK: - Video panel (all added videos)

struct OwlNotebookVideoList: View {
    let panel: OwlVideoPanelIndex
    private var library: OwlVideoLibrary { panel.library }
    let canEdit: Bool
    let currentSourceID: UUID?
    var anchored = false
    let onOpen: (OwlVideoSource) -> Void
    let onFollow: (OwlVideoPanelIndex.Row) -> Void
    let onLocate: (OwlVideoPanelIndex.Row) -> Void
    let onImport: () -> Void
    let onLink: () -> Void
    let onDone: () -> Void
    let onToggleFavorite: (OwlVideoSource) -> Void
    let onRename: (OwlVideoSource, String) -> Void
    let onDeleteSource: (OwlVideoSource) -> Void
    let onRemoveTime: (OwlVideoPanelIndex.Row) -> Bool
    /// F09 网页卡编辑 (title/note/manual time); nil hides the row.
    var onUpdateWebCard: ((OwlVideoSource, String, String, String) -> Void)?

    @State private var renameTarget: OwlVideoSource?
    @State private var renameText = ""
    @State private var deleteTarget: OwlVideoSource?
    @State private var removeTarget: OwlVideoPanelIndex.Row?
    @State private var failedRemoval = false
    @State private var webEditTarget: OwlVideoSource?
    @State private var webTitle = ""
    @State private var webNote = ""
    @State private var webManual = ""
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
    private func episodeTitle(for mark: OwlNotebookVideo.TimeAnchor) -> String {
        guard let source = library.sources.first(where: { $0.id == mark.sourceID }) else { return "视频" }
        if let episode = mark.episode {
            if let title = source.episodeTitle(episode), !title.isEmpty { return title }
            return String(format: "P%02d", episode)
        }
        if source.youtubeIDs?.playlistID != nil, let id = mark.videoID { return id }
        return source.displayTitle
    }

    private func timeRow(_ row: OwlVideoPanelIndex.Row) -> some View {
        HStack(spacing: 8) {
            Button { onFollow(row) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(row.label).monospacedDigit().lineLimit(1)
                        if row.moment.origin == "manual" {
                            Text("手工").font(.caption2).foregroundStyle(.secondary)
                        }
                        Text(episodeTitle(for: row.moment)).lineLimit(1).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 4) {
                        if row.protected { Image(systemName: "lock.fill").accessibilityLabel("已保护") }
                        Text(row.location)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("从这个时间播放")
            Button { onLocate(row) } label: {
                Image(systemName: "scope").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("在笔记中定位，" + row.location)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canEdit && panel.complete && !row.protected {
                Button(role: .destructive) { removeTarget = row } label: {
                    Label(row.chip == nil ? "解除关联" : "移除时间卡", systemImage: "trash")
                }
            }
        }
        .contextMenu {
            Button { onFollow(row) } label: { Label("从这里播放", systemImage: "play") }
            Button { onLocate(row) } label: { Label("在笔记中定位", systemImage: "scope") }
            if canEdit && panel.complete && !row.protected {
                Button(role: .destructive) { removeTarget = row } label: {
                    Label(row.chip == nil ? "解除这一条关联" : "移除这一张时间卡", systemImage: "trash")
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if !panel.complete {
                    Text("部分页面或时间点无法辨认，仅列出可读取的记录。已暂停删除。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if canEdit {
                    Section {
                        Button(action: onLink) { Label("添加链接（B 站 / YouTube / 网页课程）", systemImage: "plus.circle") }
                        Button(action: onImport) { Label("从文件导入视频", systemImage: "folder") }
                    }
                }
                Section("本笔记的视频") {
                    if library.sources.isEmpty {
                        Text("还没有视频。点上面的「添加链接」，粘贴 B 站、YouTube 视频或播放列表、普通网页课程链接即可。")
                            .foregroundStyle(.secondary)
                    }
                    let visits = library.sources.reduce(into: [UUID: OwlWatchHistory.Visit]()) { result, source in
                        result[source.id] = OwlWatchHistory.read(source.id).last
                    }
                    let latest = visits.max { $0.value.date < $1.value.date }?.key
                    ForEach(sortedSources) { source in
                        sourceRow(source, visit: visits[source.id], latest: latest == source.id)
                            .deleteDisabled(!canEdit || !panel.canRemoveSource(source))
                    }
                    .onDelete { offsets in
                        let sources = sortedSources
                        guard canEdit, offsets.count == 1, let offset = offsets.first,
                              sources.indices.contains(offset), panel.canRemoveSource(sources[offset]) else { return }
                        deleteTarget = sources[offset]
                    }
                }
                if !panel.rows.isEmpty {
                    Section("时间点") {
                        ForEach(panel.rows) { row in
                            timeRow(row)
                                .deleteDisabled(!canEdit || !panel.complete || row.protected)
                        }
                        .onDelete { offsets in
                            guard canEdit, panel.complete, offsets.count == 1, let offset = offsets.first,
                                  panel.rows.indices.contains(offset), !panel.rows[offset].protected else { return }
                            removeTarget = panel.rows[offset]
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
            .alert("网页课程卡", isPresented: Binding(
                get: { webEditTarget != nil },
                set: { if !$0 { webEditTarget = nil } })) {
                TextField("标题", text: $webTitle)
                TextField("备注（选填）", text: $webNote)
                TextField("手工时间，如 03:21.800（选填）", text: $webManual)
                Button("取消", role: .cancel) { webEditTarget = nil }
                Button("保存") {
                    if let target = webEditTarget {
                        onUpdateWebCard?(target, webTitle, webNote, webManual)
                    }
                    webEditTarget = nil
                }
            } message: {
                Text("普通网页没有可靠进度接口，时间按你填的保存；原站入口和笔记一直保留。")
            }
            .alert("移除这个时间点？", isPresented: Binding(
                get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }),
                presenting: removeTarget) { row in
                Button("取消", role: .cancel) {}
                Button(row.chip == nil ? "解除关联" : "移除时间卡", role: .destructive) {
                    failedRemoval = !onRemoveTime(row)
                }
            } message: { row in
                Text(row.location + " · " + row.label + (row.chip == nil
                    ? "。仅解除这一条时间关联，保留原对象和其他时间点。"
                    : "。仅移除这张时间卡，保留截图、视频和其他副本。"))
            }
            .alert("未移除时间点", isPresented: $failedRemoval) {
                Button("好", role: .cancel) {}
            } message: {
                Text("对象已变化或受保护。请重新打开视频面板查看。")
            }
            .alert("删除这个视频？", isPresented: Binding(
                get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })) {
                Button("取消", role: .cancel) { deleteTarget = nil }
                Button("删除", role: .destructive) {
                    if let target = deleteTarget { onDeleteSource(target) }
                    deleteTarget = nil
                }
                .disabled(deleteTarget.map { !panel.canRemoveSource($0) } ?? true)
            } message: {
                if let source = deleteTarget, !panel.canRemoveSource(source) {
                    Text("有时间点受保护或页面无法读取。请先检查关联对象和图层。")
                } else {
                    Text("这个视频在所有页面上的时间卡和对象关联都将无法播放。仅移除一张卡，请在「时间点」中左滑。")
                }
            }
        }
    }

    private func sourceRow(_ source: OwlVideoSource, visit: OwlWatchHistory.Visit?, latest: Bool) -> some View {
        HStack(spacing: 10) {
            Button { onOpen(source) } label: {
                HStack(spacing: 10) {
                    Image(systemName: source.id == currentSourceID ? "play.circle.fill" : "play.circle")
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.displayTitle).lineLimit(2)
                        if let visit {
                            let part = visit.episode.map { " · 第 \($0) 集" } ?? ""
                            let status = visit.finished ? "已看完" : "已播 " + OwlVideoFloatingPlayer.clock(visit.seconds)
                            Text((latest ? "上次播放 · " : "") + status + part)
                                .font(.caption).foregroundStyle(latest ? Color.accentColor : Color.secondary)
                        } else {
                            Text("未播放").font(.caption).foregroundStyle(.secondary)
                        }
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
                if source.isWebCard == true, onUpdateWebCard != nil {
                    Button {
                        webTitle = source.displayTitle
                        webNote = source.webNote ?? ""
                        webManual = source.manualMilliseconds.map {
                            OwlVideoTime.preciseLabel(milliseconds: $0)
                        } ?? ""
                        webEditTarget = source
                    } label: {
                        Label("编辑网页卡（标题/备注/手工时间）",
                              systemImage: "globe")
                    }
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
                let history = video.sourceID.map { OwlWatchHistory.read($0) } ?? OwlWatchHistory()
                if let last = history.last, let part = last.episode, rows.contains(where: { $0.page == part }) {
                    Button { select(part) } label: {
                        Label("上次播放 · 第 \(part) 集 · " + (last.finished ? "已看完" : OwlVideoFloatingPlayer.clock(last.seconds)),
                              systemImage: "play.circle.fill")
                    }
                }
                ForEach(rows) { row in
                    Button { select(row.page) } label: {
                        HStack(spacing: 10) {
                            Text("\(row.page)").monospacedDigit()
                                .frame(minWidth: 34, alignment: .trailing)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.title.isEmpty ? "第 \(row.page) 集" : row.title)
                                    .lineLimit(2)
                                    .fontWeight(video.episode == row.page ? .semibold : .regular)
                                if let visit = history.visits[row.page] {
                                    Text(visit.finished ? "已看完" : "已播 " + OwlVideoFloatingPlayer.clock(visit.seconds))
                                        .font(.caption).foregroundStyle(Color.accentColor)
                                } else {
                                    Text("未播放").font(.caption).foregroundStyle(.secondary)
                                }
                            }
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
