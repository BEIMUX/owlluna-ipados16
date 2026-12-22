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
            if link.repeatedSourcePage != nil { return .unavailable("原 PDF 目标页有多个副本，请在笔记中重新指定目标。") }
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
        guard input.includeObjectLinks else { return nil }
        return item.tapLink ?? item.subpageID.map { PageLink(target: $0, label: item.subpageTitle) }
    }

    struct TimeTarget {
        let target: Destination
        let title: String
    }

    /// The editor stores these times directly on an object. Read them
    /// without adding synthetic bookmarks to the user's notebook.
    func timeTargets(for item: PageItem, pageID: UUID) -> [TimeTarget] {
        guard input.includeObjectLinks, input.includeObjectMedia,
              item.raw["owlTimeAnchors"] != nil, item.localVideoFile == nil,
              item.tape == nil, hotspotLink(for: item) == nil else { return [] }
        return OwlNotebookVideo.anchors(of: item).map { point in
            let mark = OwlVideoBookmark(sourceID: point.sourceID, episode: point.episode,
                milliseconds: point.milliseconds, pageID: pageID, videoID: point.videoID, origin: point.origin)
            guard let source = sources[point.sourceID] else {
                return TimeTarget(target: .unavailable("原视频已移除。"), title: mark.chipLabel)
            }
            let title = mark.chipLabel + " · " + source.displayTitle
            return TimeTarget(target: .video(source, mark), title: title)
        }
    }

    static func visibleBox(_ item: PageItem, pageSize: CGSize) -> CGRect? {
        let box = item.boundingBox
        guard [box.minX, box.minY, box.width, box.height, pageSize.width, pageSize.height].allSatisfy(\.isFinite),
              pageSize.width > 0, pageSize.height > 0, !box.isEmpty else { return nil }
        let visible = box.intersection(CGRect(origin: .zero, size: pageSize))
        return visible.isNull || visible.isEmpty ? nil : visible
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

    /// Visible links with an omitted, missing or ambiguous target page.
    /// Those degrade to their drawn appearance with no jump (never a jump to
    /// the first/last exported page, which would land on the wrong page);
    /// the count lets the export sheet warn before and after generating.
    /// Hidden-layer objects are excluded exactly as the export excludes them.
    var outsideLinkCount: Int { outsideLinkCount(in: .pageOnly) }

    func outsideLinkCount(in area: NotebookExporter.Options.Area) -> Int {
        var count = 0
        for page in input.pages {
            let (exported, ink) = input.exportContent(for: page)
            let output = Whiteboard.exportPage(exported, ink: ink, includingSurroundings: area == .everything)
            let size = output.size
            for item in output.items {
                guard let link = hotspotLink(for: item),
                      Self.rect(item, link: link, pageSize: size, title: link.label) != nil else { continue }
                if let target = pageTarget(of: link) {
                    if !pageIDs.contains(target) { count += 1 }
                } else if link.repeatedSourcePage != nil || link.owlMissingSourcePage != nil {
                    count += 1
                }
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
            // A web card can have a meaningful fragment of its own.
            if source.isWebCard == true { return isWebURL(share) ? share : nil }
            if seconds > 0 { info.fragment = "t=\(min(seconds, 315_360_000))" }
        case .bilibili:
            // Same time syntax the Bilibili watch page emits for “从当前时间开始分享”.
            if time > 0 { items.append(URLQueryItem(name: "t", value: "\(time / 3_600)h\(time / 60 % 60)m\(time % 60)s")) }
            info.queryItems = items
        case .youtube(let sourceID, let playlistID, let initial):
            if let videoID = mark?.videoID, OwlVideoSource.validYouTubeID(videoID) {
                info.path = "/watch"
                items.removeAll { $0.name == "v" || $0.name == "index" }
                items.insert(URLQueryItem(name: "v", value: videoID), at: 0)
            } else if playlistID != nil && (sourceID.isEmpty || sourceID == "videoseries") {
                // Only the list is known. Never attach a guessed timestamp.
                info.path = "/playlist"
                info.queryItems = items.filter { $0.name == "list" }
                return info.url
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
        guard case .youtube(let sourceID, let playlistID, let initial) = source.location else { return nil }
        if let mark, playlistID != nil, mark.videoID == nil, mark.episode != initial { return nil }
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

// MARK: - H02 hotspot transform, target viewport, original PDF links

import PDFKit

extension ExportLinks {
    /// Hotspot in PDF coordinates for an export crop frame (spec H02 坐标）:
    /// unrotated, paper (cx,cy,w,h) hotspot (x,y,a,b) ->
    /// (x-cx, h-(y-cy)-b, a, b). With rotation/scale the four corners are
    /// projected and the bounding box intersected with the output bounds.
    /// Paper-outside hotspots survive when the crop includes them
    /// (area=.everything), instead of being clipped to the paper.
    static func pdfRect(_ hotspot: CGRect, crop: CGRect, rotationDegrees: Int = 0,
                        scale: CGFloat = 1) -> CGRect? {
        guard [hotspot.minX, hotspot.minY, hotspot.width, hotspot.height, crop.minX, crop.minY,
               crop.width, crop.height, scale].allSatisfy(\.isFinite), !hotspot.isEmpty,
              !crop.isEmpty, scale > 0, rotationDegrees % 90 == 0 else { return nil }
        let local = CGRect(x: (hotspot.minX - crop.minX) * scale,
                           y: (hotspot.minY - crop.minY) * scale,
                           width: hotspot.width * scale, height: hotspot.height * scale)
        let outW = crop.width * scale, outH = crop.height * scale
        guard [outW, outH, local.minX, local.maxX, local.minY, local.maxY].allSatisfy(\.isFinite) else { return nil }
        let corners = [CGPoint(x: local.minX, y: local.minY), CGPoint(x: local.maxX, y: local.minY),
                       CGPoint(x: local.minX, y: local.maxY), CGPoint(x: local.maxX, y: local.maxY)]
        let rotated: [CGPoint]
        switch ((rotationDegrees % 360) + 360) % 360 {
        // Clockwise quarter-turns in top-left-origin paper coordinates.
        case 90: rotated = corners.map { CGPoint(x: outH - $0.y, y: $0.x) }
        case 180: rotated = corners.map { CGPoint(x: outW - $0.x, y: outH - $0.y) }
        case 270: rotated = corners.map { CGPoint(x: $0.y, y: outW - $0.x) }
        default: rotated = corners
        }
        let xs = rotated.map(\.x), ys = rotated.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max()
        else { return nil }
        // Flip to PDF bottom-left origin.
        let bounds = CGRect(x: 0, y: 0, width: rotationDegrees % 180 == 0 ? outW : outH,
                            height: rotationDegrees % 180 == 0 ? outH : outW)
        let flipped = CGRect(x: minX, y: bounds.height - maxY, width: maxX - minX, height: maxY - minY)
        let clipped = flipped.intersection(bounds)
        return clipped.isNull || clipped.isEmpty ? nil : clipped
    }

    /// Destination point for a target viewport (spec H02 目标视野同样变换）:
    /// the viewport's top-left in PDF coordinates, so readers that honour
    /// it land on the saved view; page target stays correct regardless.
    static func pdfDestinationPoint(viewport: CGRect?, targetPageSize: CGSize) -> CGPoint {
        guard let viewport else { return CGPoint(x: 0, y: targetPageSize.height) }
        return CGPoint(x: min(max(viewport.minX, 0), targetPageSize.width),
                       y: min(max(targetPageSize.height - viewport.minY, 0), targetPageSize.height))
    }

    /// Every link annotation on an original PDF page, including hidden and
    /// named-destination ones the importer may not have turned into items,
    /// so export can preserve them all (spec H02 原 PDF 链接全保留）.
    static func originalLinks(on page: PDFPage) -> [(bounds: CGRect, url: URL?, targetIndex: Int?)] {
        page.annotations.compactMap { annotation in
            guard annotation.type == "Link" else { return nil }
            let url = (annotation.action as? PDFActionURL)?.url
                ?? (annotation.action as? PDFActionRemoteGoTo)?.url
            if let url, !isWebURL(url) { return nil }
            let target = (annotation.destination ?? (annotation.action as? PDFActionGoTo)?.destination)?.page
            let index = target.flatMap { page.document?.index(for: $0) }
            return (annotation.bounds, url, index)
        }
    }

    /// Rect without paper clipping, for area=.everything exports.
    static func rectOutsidePaper(_ item: PageItem, link: PageLink, title: String) -> CGRect? {
        let box = item.boundingBox
        return [box.minX, box.minY, box.width, box.height].allSatisfy(\.isFinite)
            && box.width > 0 && box.height > 0 ? box : nil
    }
}
