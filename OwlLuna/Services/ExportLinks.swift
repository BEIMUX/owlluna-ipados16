import Foundation
import CoreGraphics
import PencilKit

/// Export destinations shared by PDF and HTML. Notebook-only identifiers must never
/// become browser URLs; only the owning file can resolve a same-notebook page.
struct ExportLinks {
    enum Destination {
        case page(UUID)
        case web(URL)
        case recording(RecordingEntry)
        case video(OwlVideoSource, OwlVideoBookmark)
        case unavailable(String)
    }

    let input: NotebookExporter.Input
    private let pageIDs: Set<UUID>
    private let marks: [UUID: OwlVideoBookmark]
    private let sources: [UUID: OwlVideoSource]
    private let recordings: [UUID: RecordingEntry]

    init(_ input: NotebookExporter.Input) {
        self.input = input
        pageIDs = Set(input.pages.map(\.id))
        marks = Dictionary((input.videos?.bookmarks ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        sources = Dictionary((input.videos?.sources ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        recordings = Dictionary(input.recordings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func destination(_ link: PageLink) -> Destination {
        switch link.destination {
        case .page(let id): return page(id)
        case .notebook(let id, let target, _):
            guard id == input.package.id else { return .unavailable("链接指向另一份笔记，未包含在这个文件里。") }
            guard let target = target ?? input.allPages.first?.id else { return .unavailable("找不到链接所指的页面。") }
            return page(target)
        case .web(let url):
            if link.owlRecordingLink {
                guard let id = link.owlRecordingID, let recording = recordings[id] else { return .unavailable("找不到这段录音。") }
                return .recording(recording)
            }
            if link.owlVideoLink {
                guard let id = link.owlVideoID, let mark = marks[id], let source = sources[mark.sourceID] else { return .unavailable("找不到这个视频时间点的来源。") }
                return .video(source, mark)
            }
            guard Self.isWebURL(url) else { return .unavailable("无法打开这个网址。") }
            return .web(url)
        }
    }

    private func page(_ id: UUID) -> Destination {
        pageIDs.contains(id) ? .page(id) : .unavailable("链接所指的页面未包含在本次导出里。")
    }

    /// The link a tap on this object follows in the editor: a link tab's own,
    /// a link attached to any other object, or a sub-page preview's entrance.
    /// Exports must hotspot all three, or attached links silently stop being
    /// tappable in the PDF/HTML even though they work on the page.
    func hotspotLink(for item: PageItem) -> PageLink? {
        item.tapLink ?? item.subpageID.map { PageLink(target: $0, label: item.subpageTitle) }
    }

    /// The same-notebook page this link opens, if that is what it opens.
    func pageTarget(of link: PageLink) -> UUID? {
        switch link.destination {
        case .page(let id): id
        case .notebook(let id, let target, _) where id == input.package.id:
            target ?? input.allPages.first?.id
        case .notebook, .web: nil
        }
    }

    /// Hotspots on the exported pages whose target page is not in this export.
    /// Those degrade to their drawn appearance with no jump (never a jump to
    /// the first/last exported page, which would land on the wrong page);
    /// the count lets the export sheet warn before and after generating.
    /// Hidden-layer objects are excluded exactly as the export excludes them.
    var outsideLinkCount: Int {
        var count = 0
        for page in input.pages {
            let (exported, ink) = input.exportContent(for: page)
            let size = Whiteboard.whole(exported, ink: ink).size
            for item in exported.items {
                guard let link = hotspotLink(for: item), let target = pageTarget(of: link),
                      !pageIDs.contains(target),
                      Self.rect(item, link: link, pageSize: size, title: link.label) != nil else { continue }
                count += 1
            }
        }
        return count
    }

    static func isWebURL(_ url: URL) -> Bool {
        guard let info = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = info.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = info.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
              host.contains("."), !host.hasSuffix(".invalid"),
              info.user == nil, info.password == nil else { return false }
        return true
    }

    static func webVideo(_ source: OwlVideoSource, mark: OwlVideoBookmark?) -> URL? {
        guard let share = source.shareURL(episode: mark?.episode),
              var info = URLComponents(url: share, resolvingAgainstBaseURL: false) else { return nil }
        let seconds = mark?.seconds ?? source.initialSeconds ?? 0
        guard seconds.isFinite, seconds >= 0 else { return nil }
        let time = Int64(min(seconds.rounded(.down), 315_360_000))
        var items = info.queryItems ?? []
        switch source.location {
        case .local:
            return nil
        case .direct:
            if seconds > 0 { info.fragment = "t=\(min(seconds, 315_360_000))" }
        case .bilibili:
            // Same time syntax the Bilibili watch page emits for “从当前时间开始分享”.
            if time > 0 { items.append(URLQueryItem(name: "t", value: "\(time / 3_600)h\(time / 60 % 60)m\(time % 60)s")) }
            info.queryItems = items
        case .youtube(let sourceID, let playlistID, let initial):
            if let videoID = mark?.videoID, OwlVideoSource.validYouTubeID(videoID) {
                items.removeAll { $0.name == "v" }
                items.insert(URLQueryItem(name: "v", value: videoID), at: 0)
            } else if playlistID != nil, let mark, mark.episode != initial {
                // The old bookmark recorded playlist index but not the actual video ID.
                // A watch URL with a different video's ID would jump to the wrong lesson.
                return nil
            } else if !OwlVideoSource.validYouTubeID(sourceID) {
                return nil
            }
            if time > 0 { items.append(URLQueryItem(name: "t", value: "\(time)s")) }
            info.queryItems = items
        }
        guard let url = info.url, isWebURL(url) else { return nil }
        return url
    }

    static func bilibiliEmbed(_ source: OwlVideoSource, mark: OwlVideoBookmark?) -> URL? {
        guard case .bilibili(let videoID, let initial) = source.location,
              OwlVideoSource.validVideoID(videoID), OwlVideoSource.validEpisode(mark?.episode ?? initial) else { return nil }
        var info = URLComponents()
        info.scheme = "https"
        info.host = "player.bilibili.com"
        info.path = "/player.html"
        let seconds = mark?.seconds ?? source.initialSeconds ?? 0
        guard seconds.isFinite, seconds >= 0 else { return nil }
        // isOutside=true is part of Bilibili's own share/embed code; without
        // it the outside-site player can come up blank.
        info.queryItems = [
            URLQueryItem(name: "isOutside", value: "true"),
            URLQueryItem(name: "bvid", value: videoID), URLQueryItem(name: "p", value: String(mark?.episode ?? initial)),
            URLQueryItem(name: "t", value: String(Int64(min(seconds.rounded(.down), 315_360_000)))),
            URLQueryItem(name: "autoplay", value: "1"), URLQueryItem(name: "danmaku", value: "0"),
        ]
        return info.url
    }

    static func youtubeEmbed(_ source: OwlVideoSource, mark: OwlVideoBookmark?) -> URL? {
        guard case .youtube(let sourceID, let playlistID, _) = source.location else { return nil }
        let videoID = mark?.videoID ?? sourceID
        guard OwlVideoSource.validYouTubeID(videoID) else { return nil }
        var info = URLComponents()
        info.scheme = "https"
        info.host = "www.youtube-nocookie.com"
        info.path = "/embed/\(videoID)"
        let seconds = mark?.seconds ?? source.initialSeconds ?? 0
        var items = [URLQueryItem(name: "autoplay", value: "1"),
                     URLQueryItem(name: "playsinline", value: "1"),
                     URLQueryItem(name: "cc_load_policy", value: "1")]
        if seconds.isFinite, seconds > 0 {
            items.append(URLQueryItem(name: "start", value: String(Int64(min(seconds.rounded(.down), 315_360_000)))))
        }
        if let playlistID, OwlVideoSource.validPlaylistID(playlistID) {
            items.append(URLQueryItem(name: "list", value: playlistID))
        }
        info.queryItems = items
        return info.url
    }

    /// The renderer's compact recording/time chips hug their title; their original
    /// selection frames can be wider. Keep click areas aligned with what is shown.
    static func rect(_ item: PageItem, link: PageLink, pageSize: CGSize, title: String) -> CGRect? {
        let box: CGRect
        if !item.isPDFLink && (link.owlVideoLink || link.owlRecordingLink) {
            let natural = PageLinkArt.compactSize(for: title, recording: link.owlRecordingLink)
            let scale = min(1, item.size.height / natural.height)
            let compact = CGRect(x: 0, y: (item.size.height - natural.height * scale) / 2,
                                 width: min(item.size.width, natural.width * scale), height: natural.height * scale)
            box = compact.applying(item.placement)
        } else {
            box = item.boundingBox
        }
        let clipped = box.intersection(CGRect(origin: .zero, size: pageSize))
        return clipped.isNull || clipped.isEmpty || ![clipped.minX, clipped.minY, clipped.width, clipped.height].allSatisfy(\.isFinite) ? nil : clipped
    }
}
