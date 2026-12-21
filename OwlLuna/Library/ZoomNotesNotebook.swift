import UIKit
import AVFoundation

/// Turns a read HTML export package into notebook pages in a package: pictures as picture items, local
/// videos and recordings as the same sources and chips the editor makes, links as link items — laid over
/// the page picture where the export positions them, flowed down A4 pages where it doesn't.
@MainActor
final class ZoomNotesNotebookBuilder {
    private let package: NotebookPackage
    /// The folder relative references resolve against: the zip's unpacked tree, or the HTML file's folder.
    private let base: URL
    /// Every file in the package by lower-cased relative path and by file name, for references whose
    /// case or folder doesn't quite match what was unpacked.
    private let fileIndex: [String: URL]
    private let progress: PDFImport.Progress?

    private var pages: [NotebookPage] = []
    private var recordings: [RecordingEntry] = []
    private var videos = OwlVideoLibrary()
    private var recordingByKey: [String: UUID] = [:]
    private var sourceByKey: [String: UUID] = [:]
    private var imageByKey: [String: (file: String, size: CGSize)] = [:]
    /// Which page each block landed on, by the parser's ordinal, so `#anchor` links can be pointed at it.
    private var ordinalPage: [Int: UUID] = [:]
    private var anchorFixups: [(page: Int, item: UUID, anchor: String, label: String)] = []
    private var ordinal = 0
    private var blocksTotal = 1
    private var blocksDone = 0

    private static let pageSize = PageSize.a4.points
    private static let margin: CGFloat = 44
    private static var contentWidth: CGFloat { pageSize.width - margin * 2 }
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tif", "tiff"]
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
    private static let audioExtensions: Set<String> = ["m4a", "mp3", "wav", "aac", "caf", "aiff", "aif", "flac"]

    init(package: NotebookPackage, base: URL, files: [String] = [], progress: PDFImport.Progress? = nil) {
        self.package = package
        self.base = base.standardizedFileURL
        self.progress = progress
        var index: [String: URL] = [:]
        for relative in files {
            let url = base.appending(path: relative)
            index[relative.lowercased()] = url
            let name = (relative as NSString).lastPathComponent.lowercased()
            if index[name] == nil { index[name] = url }
        }
        fileIndex = index
    }

    /// The notebook an HTML file makes. Its title is the page's own, or `fallbackTitle`.
    func build(htmlAt url: URL, fallbackTitle: String) async throws -> BroughtNotebook {
        let data = try await Task.detached(priority: .userInitiated) { () throws -> Data in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try Data(contentsOf: url)
        }.value
        let document = await Task.detached(priority: .userInitiated) { HTMLImportReader.read(data) }.value
        let title = document.title.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return try await build(document, title: title.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackTitle)
    }

    /// The notebook a folder of loose media makes, one block per file in the order given.
    func build(media relativePaths: [String], title: String) async throws -> BroughtNotebook {
        var blocks: [HTMLImport.Block] = []
        for relative in relativePaths {
            let name = (relative as NSString).lastPathComponent
            let ext = (relative as NSString).pathExtension.lowercased()
            if Self.imageExtensions.contains(ext) {
                blocks.append(.image(source: relative, alt: name))
            } else if Self.videoExtensions.contains(ext) {
                blocks.append(.video(sources: [relative], poster: nil, title: (name as NSString).deletingPathExtension))
            } else if Self.audioExtensions.contains(ext) {
                blocks.append(.audio(sources: [relative], title: (name as NSString).deletingPathExtension))
            }
        }
        var document = HTMLImport()
        document.pages = [HTMLImport.Page(blocks: blocks)]
        return try await build(document, title: title)
    }

    /// The notebook a read document makes — an HTML export, or a recovered `.znd` (whose pages are
    /// sectioned but not overlay pages: their pictures are items, not the page itself).
    func build(_ document: HTMLImport, title: String) async throws -> BroughtNotebook {
        blocksTotal = max(document.pages.reduce(0) { $0 + $1.blocks.count }, 1)
        for page in document.pages {
            if page.overlay, page.blocks.contains(where: { if case .image = $0 { return true }; return false }) {
                try await overlayPage(page, document: document)
            } else {
                if page.sectioned { startFlowPage() }
                for block in page.blocks { try await flow(block, document: document) }
            }
        }
        resolveAnchors(document)
        guard pages.contains(where: { !$0.items.isEmpty }) else { throw ZoomNotesImportError.emptyPackage }
        return BroughtNotebook(title: title, pages: pages, recordings: recordings,
                               videos: videos.sources.isEmpty && videos.bookmarks.isEmpty ? nil : videos)
    }

    // MARK: Pages

    private var flowPage: Int?
    private var cursor: CGFloat = 44 // Self.margin, set again by startFlowPage

    @discardableResult
    private func newPage(size: CGSize? = nil) -> Int {
        pages.append(NotebookPage(background: .template(.blank), paperColor: .white, size: size ?? Self.pageSize))
        return pages.count - 1
    }

    private func startFlowPage() {
        flowPage = newPage()
        cursor = Self.margin
    }

    /// Room for `height` on the flow page, turning to a fresh one when it doesn't fit and this one has anything on it.
    /// The limit is the flow page's own height, so media attached onto a PDF page taller or shorter
    /// than A4 turns over where that page actually ends.
    private func room(for height: CGFloat) -> Int {
        if flowPage == nil { startFlowPage() }
        if cursor + height > pages[flowPage!].size.height - Self.margin, !pages[flowPage!].items.isEmpty {
            startFlowPage()
        }
        return flowPage!
    }

    private func place(_ content: PageItem.Content, size: CGSize, gap: CGFloat = 14, wash: Bool = false) -> (page: Int, item: UUID) {
        let page = room(for: size.height)
        var item = PageItem(content: content,
                            center: CGPoint(x: Self.margin + size.width / 2, y: cursor + size.height / 2), size: size)
        item.isPDFLink = wash
        pages[page].items.append(item)
        ordinalPage[ordinal] = pages[page].id
        cursor += size.height + gap
        return (page, item.id)
    }

    /// A sectioned page: its first picture is the page, positioned links lie over it as washes, and
    /// anything else flows onto a page after it. A heading names the page's bookmark.
    private func overlayPage(_ page: HTMLImport.Page, document: HTMLImport) async throws {
        let startOrdinal = ordinal
        var deferred: [(ordinal: Int, block: HTMLImport.Block)] = []
        var picture: (file: String, size: CGSize)?
        var pictureOrdinal: Int?
        var heading: String?
        var headingOrdinal: Int?
        for block in page.blocks {
            let current = ordinal
            ordinal += 1
            advance()
            if case .image(let source, _) = block, picture == nil {
                picture = try await imageAsset(source)
                if picture != nil { pictureOrdinal = current; continue }
            }
            if case .text(let text, let level) = block, level != nil, heading == nil {
                heading = text
                headingOrdinal = current
                continue
            }
            deferred.append((current, block))
        }
        let size: CGSize
        if let sheet = page.sheet {
            let width = min(max(CGFloat(sheet.width), 320), 900)
            size = CGSize(width: width, height: width / CGFloat(sheet.ratio))
        } else if let picture, picture.size.width > 0 {
            size = CGSize(width: 612, height: 612 * picture.size.height / picture.size.width)
        } else {
            size = Self.pageSize
        }
        let index = newPage(size: size)
        flowPage = nil
        if let pictureOrdinal { ordinalPage[pictureOrdinal] = pages[index].id }
        if let headingOrdinal { ordinalPage[headingOrdinal] = pages[index].id }
        if let heading, heading.range(of: #"^(Page|第)\s*\d+\s*(页)?$"#, options: .regularExpression) == nil {
            pages[index].bookmark = heading
        }
        if let picture {
            pages[index].items.append(PageItem(content: .image(file: picture.file),
                                               center: CGPoint(x: size.width / 2, y: size.height / 2), size: size))
        }
        for entry in deferred {
            ordinal = entry.ordinal
            ordinalPage[ordinal] = pages[index].id
            switch entry.block {
            case .link(let href, let label, let rect) where rect != nil:
                try await overlayLink(href: href, label: label, rect: rect!, page: index, size: size)
            case .embedded(let id, let seconds, let label, let rect) where rect != nil:
                await overlayEmbedded(id: id, seconds: seconds, label: label, rect: rect!, page: index, size: size, document: document)
            case .embed(let source, let seconds, let label, let rect) where rect != nil:
                await overlayEmbed(source: source, seconds: seconds, label: label, rect: rect!, page: index, size: size)
            default:
                try await flow(entry.block, document: document, counted: false)
            }
        }
        ordinal = startOrdinal + page.blocks.count
    }

    private func overlayItem(_ content: PageItem.Content, rect: HTMLImport.PercentRect, page: Int, size: CGSize) -> UUID {
        let frame = CGRect(x: CGFloat(rect.x) / 100 * size.width, y: CGFloat(rect.y) / 100 * size.height,
                           width: max(CGFloat(rect.width) / 100 * size.width, 8),
                           height: max(CGFloat(rect.height) / 100 * size.height, 8))
        var item = PageItem(content: content, center: CGPoint(x: frame.midX, y: frame.midY), size: frame.size)
        item.isPDFLink = true
        pages[page].items.append(item)
        return item.id
    }

    // MARK: Blocks in the flow

    /// `counted` is false for a block the overlay pass already counted.
    private func flow(_ block: HTMLImport.Block, document: HTMLImport, counted: Bool = true) async throws {
        defer { if counted { ordinal += 1; advance() } }
        switch block {
        case .text(let text, let heading):
            textBlock(text, heading: heading)
        case .image(let source, let alt):
            if let picture = try await imageAsset(source) {
                let width = min(Self.contentWidth, max(picture.size.width, 120))
                let height = min(width * picture.size.height / max(picture.size.width, 1), Self.pageSize.height - Self.margin * 2)
                place(.image(file: picture.file), size: CGSize(width: width, height: height))
            } else if isRemote(source) {
                linkChip(href: source, label: alt.isEmpty ? String(localized: "Picture") : alt)
            } else {
                note(String(localized: "Picture not found: \((source as NSString).lastPathComponent)"))
            }
        case .video(let sources, let poster, let title):
            if let poster, let picture = try await imageAsset(poster) {
                let width = min(360, Self.contentWidth)
                place(.image(file: picture.file),
                      size: CGSize(width: width, height: width * picture.size.height / max(picture.size.width, 1)), gap: 6)
            }
            await videoBlock(sources: sources, title: title, seconds: 0, placement: true)
        case .audio(let sources, let title):
            await audioBlock(sources: sources, title: title)
        case .link(let href, let label, _):
            try await linkBlock(href: href, label: label)
        case .embedded(let id, let seconds, let label, _):
            await embeddedBlock(id: id, seconds: seconds, label: label, document: document)
        case .embed(let source, let seconds, let label, _):
            await embedBlock(source: source, seconds: seconds, label: label)
        }
    }

    private func advance() {
        blocksDone += 1
        progress?(Double(blocksDone) / Double(blocksTotal))
    }

    private func textBlock(_ text: String, heading: Int?) {
        let sizes: [CGFloat] = [28, 24, 20, 18, 16, 15]
        let fontSize = heading.map { sizes[min($0, 6) - 1] } ?? 15
        // Split long text at paragraph ends so no box is taller than a page.
        var chunk = ""
        func emit(_ string: String) {
            var box = TextBox(string: string, fontSize: fontSize)
            box.isBold = (heading ?? 7) <= 2
            let height = box.height(width: Self.contentWidth)
            place(.text(box), size: CGSize(width: Self.contentWidth, height: height), gap: heading == nil ? 10 : 14)
        }
        for paragraph in text.components(separatedBy: "\n") {
            let candidate = chunk.isEmpty ? paragraph : chunk + "\n" + paragraph
            var probe = TextBox(string: candidate, fontSize: fontSize)
            probe.isBold = (heading ?? 7) <= 2
            if !chunk.isEmpty, probe.height(width: Self.contentWidth) > Self.pageSize.height - Self.margin * 2 {
                emit(chunk)
                chunk = paragraph
            } else {
                chunk = candidate
            }
        }
        if !chunk.isEmpty { emit(chunk) }
    }

    private func note(_ text: String) {
        var box = TextBox(string: text, fontSize: 13)
        box.tint = .tomato
        place(.text(box), size: CGSize(width: Self.contentWidth, height: box.height(width: Self.contentWidth)), gap: 10)
    }

    private func linkChip(href: String, label: String) {
        guard let url = webURL(href) else { note(label.isEmpty ? href : label); return }
        let link = PageLink(.web(url), label: label)
        let title = label.isEmpty ? WebAddress.display(url) : label
        place(.link(link), size: PageLinkArt.size(for: title))
    }

    private func linkBlock(href: String, label: String) async throws {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("#") {
            anchorChip(anchor: String(trimmed.dropFirst()), label: label)
            return
        }
        let ext = ((trimmed.components(separatedBy: "?").first ?? trimmed) as NSString).pathExtension.lowercased()
        if !isRemote(trimmed), Self.videoExtensions.contains(ext) {
            await videoBlock(sources: [trimmed], title: label, seconds: 0, placement: true)
        } else if !isRemote(trimmed), Self.audioExtensions.contains(ext) {
            await audioBlock(sources: [trimmed], title: label)
        } else if !isRemote(trimmed), Self.imageExtensions.contains(ext) {
            try await flow(.image(source: trimmed, alt: label), document: HTMLImport(), counted: false)
        } else if isRemote(trimmed), Self.videoExtensions.contains(ext) || ext == "m3u8" {
            await embedBlock(source: trimmed, seconds: 0, label: label)
        } else if webURL(trimmed) != nil {
            linkChip(href: trimmed, label: label)
        } else if !label.isEmpty {
            textBlock(label, heading: nil)
        }
    }

    private func anchorChip(anchor: String, label: String) {
        let title = label.isEmpty ? String(localized: "Page link") : label
        let placed = place(.link(PageLink(target: UUID(), label: label)), size: PageLinkArt.size(for: title))
        anchorFixups.append((placed.page, placed.item, anchor, label))
    }

    private func overlayLink(href: String, label: String, rect: HTMLImport.PercentRect, page: Int, size: CGSize) async throws {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("#") {
            let item = overlayItem(.link(PageLink(target: UUID(), label: label)), rect: rect, page: page, size: size)
            anchorFixups.append((page, item, String(trimmed.dropFirst()), label))
        } else if let url = webURL(trimmed) {
            overlayItem(.link(PageLink(.web(url), label: label)), rect: rect, page: page, size: size)
        } else if !label.isEmpty {
            textBlock(label, heading: nil)
        }
    }

    // MARK: Media

    private func videoBlock(sources: [String], title: String, seconds: Double, placement: Bool) async {
        for source in sources {
            if isRemote(source) || source.hasPrefix("data:") && !source.hasPrefix("data:video") {
                if await embedChip(source: source, seconds: seconds, label: title, placement: placement) { return }
                continue
            }
            guard let resolved = resolve(source) else { continue }
            let ext = resolved.ext.lowercased()
            guard Self.videoExtensions.contains(ext) else {
                note(String(localized: "Video in a format OwlLuna can't play: \(resolved.name)"))
                return
            }
            let name = title.isEmpty ? (resolved.name as NSString).deletingPathExtension : title
            guard let sourceID = await localVideoSource(resolved, title: name) else { continue }
            videoChip(sourceID: sourceID, title: name, seconds: seconds, placement: placement)
            return
        }
        note(String(localized: "Video not found: \((sources.first ?? "") as NSString).lastPathComponent)"))
    }

    private func audioBlock(sources: [String], title: String) async {
        for source in sources {
            if isRemote(source) {
                linkChip(href: source, label: title.isEmpty ? String(localized: "Recording") : title)
                return
            }
            guard let resolved = resolve(source) else { continue }
            guard Self.audioExtensions.contains(resolved.ext.lowercased()) else {
                note(String(localized: "Recording in a format OwlLuna can't play: \(resolved.name)"))
                return
            }
            let name = title.isEmpty ? (resolved.name as NSString).deletingPathExtension : title
            guard let entry = await recording(resolved, title: name) else { continue }
            recordingChip(entry)
            return
        }
        note(String(localized: "Recording not found: \((sources.first ?? "") as NSString).lastPathComponent)"))
    }

    private func embeddedBlock(id: String, seconds: Double, label: String, document: HTMLImport) async {
        guard let media = document.embedded[id], let data = Data(base64Encoded: media.base64, options: .ignoreUnknownCharacters) else {
            note(String(localized: "Embedded media not found: \(label.isEmpty ? id : label)"))
            return
        }
        let isVideo = media.mime.hasPrefix("video") || id.hasPrefix("video-")
        let ext = Self.fileExtension(forMIME: media.mime) ?? (isVideo ? "mp4" : "m4a")
        let resolved = Resolved(data: data, ext: ext, name: label.isEmpty ? id : label, key: "embedded:" + id)
        if isVideo {
            guard let sourceID = await localVideoSource(resolved, title: label) else {
                note(String(localized: "Video couldn't be imported: \(label)"))
                return
            }
            videoChip(sourceID: sourceID, title: label, seconds: seconds, placement: seconds == 0)
        } else {
            guard let entry = await recording(resolved, title: label) else {
                note(String(localized: "Recording couldn't be imported: \(label)"))
                return
            }
            recordingChip(entry)
        }
    }

    private func overlayEmbedded(id: String, seconds: Double, label: String, rect: HTMLImport.PercentRect,
                                 page: Int, size: CGSize, document: HTMLImport) async {
        guard let media = document.embedded[id], let data = Data(base64Encoded: media.base64, options: .ignoreUnknownCharacters) else { return }
        let isVideo = media.mime.hasPrefix("video") || id.hasPrefix("video-")
        let ext = Self.fileExtension(forMIME: media.mime) ?? (isVideo ? "mp4" : "m4a")
        let resolved = Resolved(data: data, ext: ext, name: label.isEmpty ? id : label, key: "embedded:" + id)
        if isVideo {
            guard let sourceID = await localVideoSource(resolved, title: label) else { return }
            let mark = OwlVideoBookmark(sourceID: sourceID, milliseconds: Int64(seconds * 1000), pageID: pages[page].id)
            videos.bookmarks.append(mark)
            overlayItem(.link(.owlVideo(mark.id, label: label.isEmpty ? mark.chipLabel : label)), rect: rect, page: page, size: size)
        } else {
            guard let entry = await recording(resolved, title: label) else { return }
            overlayItem(.link(.owlRecording(id: entry.id, label: label.isEmpty ? recordingLabel(entry) : label)),
                        rect: rect, page: page, size: size)
        }
    }

    private func embedBlock(source: String, seconds: Double, label: String) async {
        if await embedChip(source: source, seconds: seconds, label: label, placement: false) { return }
        linkChip(href: source, label: label)
    }

    private func overlayEmbed(source: String, seconds: Double, label: String, rect: HTMLImport.PercentRect, page: Int, size: CGSize) async {
        guard let sourceID = remoteVideoSource(source, title: label) else {
            if let url = webURL(source) { overlayItem(.link(PageLink(.web(url), label: label)), rect: rect, page: page, size: size) }
            return
        }
        let mark = OwlVideoBookmark(sourceID: sourceID, milliseconds: Int64(seconds * 1000), pageID: pages[page].id)
        videos.bookmarks.append(mark)
        overlayItem(.link(.owlVideo(mark.id, label: label.isEmpty ? mark.chipLabel : label)), rect: rect, page: page, size: size)
    }

    /// A chip that opens the floating player at `seconds`. False when the address isn't a video OwlLuna plays.
    private func embedChip(source: String, seconds: Double, label: String, placement: Bool) async -> Bool {
        guard let sourceID = remoteVideoSource(source, title: label) else { return false }
        videoChip(sourceID: sourceID, title: label, seconds: seconds, placement: placement)
        return true
    }

    private func videoChip(sourceID: UUID, title: String, seconds: Double, placement: Bool) {
        let page = room(for: PageLinkArt.compactSize(for: title).height)
        let mark = OwlVideoBookmark(sourceID: sourceID, milliseconds: Int64(max(seconds, 0) * 1000),
                                    pageID: pages[page].id, label: placement ? title : nil,
                                    isVideoPlacement: placement ? true : nil)
        videos.bookmarks.append(mark)
        let link = PageLink.owlVideo(mark.id, label: mark.chipLabel)
        place(.link(link), size: PageLinkArt.compactSize(for: mark.chipLabel))
    }

    private func recordingChip(_ entry: RecordingEntry) {
        let label = recordingLabel(entry)
        place(.link(.owlRecording(id: entry.id, label: label)),
              size: PageLinkArt.compactSize(for: label, recording: true))
    }

    private func recordingLabel(_ entry: RecordingEntry) -> String {
        let total = max(0, Int(entry.duration.rounded()))
        return total > 0 ? String(format: "录音 %d:%02d", total / 60, total % 60) : "录音"
    }

    /// The source for a local video file, made once per file however many chips point at it.
    private func localVideoSource(_ resolved: Resolved, title: String) async -> UUID? {
        if let made = sourceByKey[resolved.key] { return made }
        guard let file = await store(resolved) else { return nil }
        let source = (try? OwlVideoSource.local(filename: file, title: title))
            ?? OwlVideoSource(id: UUID(), title: title, location: .local(filename: file), customTitle: true)
        videos.sources.append(source)
        sourceByKey[resolved.key] = source.id
        return source.id
    }

    /// The source for a web video — Bilibili, YouTube or a direct file — made once per address.
    private func remoteVideoSource(_ address: String, title: String) -> UUID? {
        let watch = Self.watchURL(address)
        if let made = sourceByKey["remote:" + watch] { return made }
        guard case .source(let source)? = try? OwlVideoSource.parseLink(watch, title: title.isEmpty ? nil : title) else { return nil }
        videos.sources.append(source)
        sourceByKey["remote:" + watch] = source.id
        return source.id
    }

    /// An embed address as the watch page it embeds, which is what the player opens.
    private static func watchURL(_ address: String) -> String {
        guard let components = URLComponents(string: address), let host = components.host?.lowercased() else { return address }
        let parts = components.path.split(separator: "/").map(String.init)
        if host.contains("youtube"), parts.count == 2, parts[0] == "embed" {
            return "https://www.youtube.com/watch?v=\(parts[1])"
        }
        if host.contains("bilibili"), let bvid = components.queryItems?.first(where: { $0.name == "bvid" })?.value {
            let page = components.queryItems?.first(where: { $0.name == "page" })?.value
            return "https://www.bilibili.com/video/\(bvid)/" + (page.map { "?p=\($0)" } ?? "")
        }
        return address
    }

    private func recording(_ resolved: Resolved, title: String) async -> RecordingEntry? {
        if let made = recordingByKey[resolved.key], let entry = recordings.first(where: { $0.id == made }) { return entry }
        guard let file = await store(resolved) else { return nil }
        var duration: TimeInterval = 0
        let asset = AVURLAsset(url: package.assetURL(file))
        if let loaded = try? await asset.load(.duration), loaded.seconds.isFinite, loaded.seconds > 0 {
            duration = loaded.seconds
        }
        var entry = RecordingEntry(id: UUID(), file: file, createdAt: .now, duration: duration)
        entry.title = title.isEmpty ? nil : title
        recordings.append(entry)
        recordingByKey[resolved.key] = entry.id
        return entry
    }

    // MARK: Resolving references

    private struct Resolved {
        var data: Data?
        var file: URL?
        var ext: String
        var name: String
        var key: String

        init(data: Data, ext: String, name: String, key: String) {
            self.data = data; self.ext = ext; self.name = name; self.key = key
        }

        init(file: URL, key: String) {
            self.file = file
            ext = file.pathExtension
            name = file.lastPathComponent
            self.key = key
        }
    }

    private func isRemote(_ source: String) -> Bool {
        source.hasPrefix("http://") || source.hasPrefix("https://") || source.hasPrefix("//")
    }

    private func webURL(_ href: String) -> URL? {
        if let url = WebAddress.url(from: href) { return url }
        guard let url = URL(string: href), let scheme = url.scheme?.lowercased(),
              ["mailto", "tel", "sms"].contains(scheme) else { return nil }
        return url
    }

    /// A reference as bytes or a file inside the package. Nothing outside the package folder is read:
    /// a page that points at the rest of the device gets a "not found" note, not the file.
    private func resolve(_ source: String) -> Resolved? {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("data:") {
            guard let comma = trimmed.firstIndex(of: ",") else { return nil }
            let header = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 5)..<comma]
            let mime = header.split(separator: ";").first.map(String.init) ?? ""
            let payload = String(trimmed[trimmed.index(after: comma)...])
            let data = header.contains("base64")
                ? Data(base64Encoded: payload, options: .ignoreUnknownCharacters)
                : payload.removingPercentEncoding.flatMap { Data($0.utf8) }
            guard let data, !data.isEmpty else { return nil }
            return Resolved(data: data, ext: Self.fileExtension(forMIME: mime) ?? "bin",
                            name: "media", key: "data:" + String(data.count) + ":" + String(data.prefix(64).hashValue))
        }
        guard !isRemote(trimmed) else { return nil }
        var path = trimmed.components(separatedBy: "#").first ?? trimmed
        path = path.components(separatedBy: "?").first ?? path
        path = path.removingPercentEncoding ?? path
        if path.hasPrefix("file://"), let url = URL(string: trimmed) {
            let file = url.standardizedFileURL
            guard file.path.hasPrefix(base.path + "/"), FileManager.default.fileExists(atPath: file.path) else { return nil }
            return Resolved(file: file, key: "file:" + file.path)
        }
        let candidate = base.appending(path: path).standardizedFileURL
        if candidate.path.hasPrefix(base.path + "/"), FileManager.default.fileExists(atPath: candidate.path) {
            return Resolved(file: candidate, key: "file:" + candidate.path)
        }
        let relative = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        if let found = fileIndex[relative.lowercased()] ?? fileIndex[(relative as NSString).lastPathComponent.lowercased()] {
            return Resolved(file: found, key: "file:" + found.path)
        }
        return nil
    }

    private func store(_ resolved: Resolved) async -> String? {
        do {
            if let data = resolved.data {
                return try await package.writeAsset(data, ext: resolved.ext.isEmpty ? "bin" : resolved.ext)
            }
            if let file = resolved.file {
                return try await package.importAsset(from: file, ext: resolved.ext.isEmpty ? "bin" : resolved.ext)
            }
        } catch {
            return nil
        }
        return nil
    }

    private func imageAsset(_ source: String) async throws -> (file: String, size: CGSize)? {
        guard let resolved = resolve(source) else { return nil }
        if let made = imageByKey[resolved.key] { return made }
        let data: Data?
        if let bytes = resolved.data {
            data = bytes
        } else if let file = resolved.file {
            data = try? Data(contentsOf: file)
        } else {
            data = nil
        }
        guard let data, data.count <= 64_000_000, let image = UIImage(data: data), image.size.width > 0 else { return nil }
        let ext = Self.imageExtensions.contains(resolved.ext.lowercased()) ? resolved.ext.lowercased() : "png"
        let file: String
        if ext == resolved.ext.lowercased(), let stored = await store(resolved) {
            file = stored
        } else {
            guard let png = image.pngData(), let stored = try? await package.writeAsset(png, ext: "png") else { return nil }
            file = stored
        }
        let made = (file: file, size: image.size)
        imageByKey[resolved.key] = made
        return made
    }

    private static func fileExtension(forMIME mime: String) -> String? {
        switch mime.lowercased() {
        case "image/png": "png"
        case "image/jpeg": "jpg"
        case "image/gif": "gif"
        case "image/heic": "heic"
        case "image/heif": "heif"
        case "image/webp": "webp"
        case "image/bmp": "bmp"
        case "image/tiff": "tiff"
        case "video/mp4": "mp4"
        case "video/quicktime": "mov"
        case "video/x-m4v": "m4v"
        case "audio/mp4", "audio/x-m4a", "audio/m4a": "m4a"
        case "audio/mpeg": "mp3"
        case "audio/wav", "audio/x-wav": "wav"
        case "audio/aac": "aac"
        case "audio/flac": "flac"
        case "audio/aiff", "audio/x-aiff": "aiff"
        default: nil
        }
    }

    // MARK: Anchors

    private func resolveAnchors(_ document: HTMLImport) {
        for fixup in anchorFixups {
            guard pages.indices.contains(fixup.page),
                  let itemIndex = pages[fixup.page].items.firstIndex(where: { $0.id == fixup.item }) else { continue }
            let target = document.anchors[fixup.anchor].flatMap { ordinalPage[$0] }
                ?? document.anchors[fixup.anchor].flatMap { _ in pages.last?.id }
            if let target {
                pages[fixup.page].items[itemIndex].content = .link(PageLink(target: target, label: fixup.label))
            } else {
                // The page it pointed at isn't in the package: keep its words, drop the dead link.
                let label = fixup.label.isEmpty ? fixup.anchor : fixup.label
                let box = TextBox(string: label, fontSize: 15)
                pages[fixup.page].items[itemIndex].content = .text(box)
            }
        }
    }
}

// MARK: - PDF pages with their media attached back

extension ZoomNotesNotebookBuilder {
    /// A PDF's pages with loose media from the same package attached back onto them — the shape a
    /// ZoomNotes document takes when its PDF export (which carries no video or recording bodies)
    /// is zipped together with the media files themselves. A file whose name carries a page clue
    /// (`page-3`, `p3-…`, `第3页`) lands on that PDF page; the rest flow onto new pages after the
    /// last PDF page, under a heading saying so. Every attached file keeps a caption naming it and
    /// where its placement came from, because the position is the importer's, not the original's.
    func build(pdfPages: [NotebookPage], title: String, media relativePaths: [String]) async throws -> BroughtNotebook {
        pages = pdfPages
        recordings = []
        videos = OwlVideoLibrary()
        ordinal = 0
        flowPage = nil
        let pdfCount = pages.count
        var cursors: [Int: CGFloat] = [:]
        var overflow: Int?
        var attached = 0
        var overflowed = 0
        for relative in relativePaths {
            let clue = Self.pageClue(in: (relative as NSString).lastPathComponent)
            let target = clue.flatMap { (1...pdfCount).contains($0) ? $0 - 1 : nil }
            let caption: String
            if let target {
                caption = "\((relative as NSString).lastPathComponent)（按文件名页码线索对应第 \(target + 1) 页，放不下时排在 PDF 页之后；位置可拖动）"
            } else {
                caption = "\((relative as NSString).lastPathComponent)（文件名无页码线索，排在 PDF 页之后）"
            }
            let placed = await attach(relative, caption: caption, target: target,
                                      cursors: &cursors, overflow: &overflow)
            if placed { if target == nil { overflowed += 1 } else { attached += 1 } }
        }
        if !relativePaths.isEmpty, pages.indices.contains(0), pages[0].bookmark == nil {
            pages[0].bookmark = "含合并媒体（贴回 \(attached) 个\(overflowed > 0 ? "，另 \(overflowed) 个在 PDF 页之后" : "")）"
        }
        guard pages.contains(where: { !$0.items.isEmpty }) || pdfCount > 0 else {
            throw ZoomNotesImportError.emptyPackage
        }
        return BroughtNotebook(title: title, pages: pages, recordings: recordings,
                               videos: videos.sources.isEmpty && videos.bookmarks.isEmpty ? nil : videos)
    }

    /// The page a media file name points at, when it carries one: `page-3`, `page_03`, `p3-…`,
    /// `…-p3`, `第3页`. A bare number (`IMG_2041`) is not a clue.
    static func pageClue(in fileName: String) -> Int? {
        let patterns = [#"(?i)page[-_ ]?(\d{1,4})"#, #"第\s*(\d{1,4})\s*页"#,
                        #"(?i)(?:^|[-_ ])p(\d{1,4})(?:[-_ .]|$)"#]
        for pattern in patterns {
            if let match = fileName.range(of: pattern, options: .regularExpression) {
                let digits = fileName[match].filter(\.isNumber)
                if let page = Int(digits), page > 0 { return page }
            }
        }
        return nil
    }

    /// Places one media file and its caption, on `target` when given, else on the overflow pages.
    /// False when the file could not be read as the kind its extension claims.
    private func attach(_ relative: String, caption: String, target: Int?,
                        cursors: inout [Int: CGFloat], overflow: inout Int?) async -> Bool {
        let ext = (relative as NSString).pathExtension.lowercased()
        let name = ((relative as NSString).lastPathComponent as NSString).deletingPathExtension
        // Work out the height first, so the file and its caption land together or turn over together.
        var image: (file: String, size: CGSize)?
        var height: CGFloat = PageLinkArt.compactSize(for: name).height
        if Self.imageExtensions.contains(ext) {
            image = try? await imageAsset(relative)
            guard let image else { return false }
            let pageWidth = pages[target ?? pages.count - 1].size.width
            let width = min(260, max(pageWidth - Self.margin * 2, 80))
            height = min(width * image.size.height / max(image.size.width, 1), 220)
        }
        let captionHeight: CGFloat = 52
        let page = seat(height: height + captionHeight + 8, target: target,
                        cursors: &cursors, overflow: &overflow)
        flowPage = page
        cursor = cursors[page] ?? Self.margin
        if let image {
            let pageWidth = pages[page].size.width
            let width = min(260, max(pageWidth - Self.margin * 2, 80))
            place(.image(file: image.file), size: CGSize(width: width, height: height), gap: 4)
        } else if Self.videoExtensions.contains(ext) {
            guard let resolved = resolve(relative), let sourceID = await localVideoSource(resolved, title: name) else {
                return false
            }
            videoChip(sourceID: sourceID, title: name, seconds: 0, placement: true)
        } else if Self.audioExtensions.contains(ext) {
            guard let resolved = resolve(relative), let entry = await recording(resolved, title: name) else {
                return false
            }
            recordingChip(entry)
        } else {
            return false
        }
        var box = TextBox(string: caption, fontSize: 11)
        box.tint = .cobalt
        let captionWidth = min(Self.contentWidth, max(pages[page].size.width - Self.margin * 2, 80))
        place(.text(box), size: CGSize(width: captionWidth, height: box.height(width: captionWidth)), gap: 12)
        cursors[page] = cursor
        if target == nil { overflow = page }
        return true
    }

    /// Where the next attached file sits: on its target PDF page below whatever was attached
    /// before it (starting partway down, so the page's own content stays readable), turning to
    /// the overflow pages when the target is full; without a target, on the overflow pages.
    private func seat(height: CGFloat, target: Int?, cursors: inout [Int: CGFloat], overflow: inout Int?) -> Int {
        if let target {
            let start = cursors[target] ?? max(Self.margin, pages[target].size.height * 0.58)
            if start + height <= pages[target].size.height - Self.margin || cursors[target] == nil && start + height <= pages[target].size.height {
                cursors[target] = start
                return target
            }
        }
        if let current = overflow {
            let start = cursors[current] ?? Self.margin
            if start + height <= pages[current].size.height - Self.margin {
                cursors[current] = start
                return current
            }
        }
        let size = pages.first?.size ?? Self.pageSize
        let page = newPage(size: size)
        if overflow == nil {
            var box = TextBox(string: "合并导入的媒体：这些文件在压缩包里与 PDF 在一起，但文件名没有页码线索（或对应页已放满），所以排在 PDF 页之后的新页上。视频与录音可点播，图片与位置都可拖动调整。", fontSize: 13)
            box.tint = .cobalt
            let width = min(Self.contentWidth, max(size.width - Self.margin * 2, 80))
            let headingHeight = box.height(width: width)
            pages[page].items.append(PageItem(content: .text(box),
                                              center: CGPoint(x: Self.margin + width / 2, y: Self.margin + headingHeight / 2),
                                              size: CGSize(width: width, height: headingHeight)))
            cursors[page] = Self.margin + headingHeight + 14
            pages[page].bookmark = "合并媒体"
        } else {
            cursors[page] = Self.margin
        }
        overflow = page
        return page
    }
}

// MARK: - SVG single pages

extension ZoomNotesNotebookBuilder {
    /// The notebook one SVG page makes: its links, pictures and text on one page, placed by the
    /// geometry the file states when it states any (scaled from its viewBox onto A4), flowed
    /// otherwise. The vector drawing is not rendered — page items hold raster pictures — and the
    /// first text box says so, with the counts.
    func build(svgAt url: URL, fallbackTitle: String) async throws -> BroughtNotebook {
        let svg = try await Task.detached(priority: .userInitiated) { try OwlSVGImport.read(url) }.value
        pages = []
        recordings = []
        videos = OwlVideoLibrary()
        ordinal = 0
        let size = Self.pageSize
        let index = newPage(size: size)
        flowPage = index
        cursor = Self.margin
        var links = 0, pictures = 0, texts = 0
        let scale: (CGRect) -> CGRect? = { rect in
            guard let viewBox = svg.viewBox, viewBox.width > 0, viewBox.height > 0 else { return nil }
            let factor = min((size.width - Self.margin * 2) / viewBox.width,
                             (size.height - Self.margin * 2) / viewBox.height)
            let placed = CGRect(x: Self.margin + (rect.minX - viewBox.minX) * factor,
                                y: Self.margin + (rect.minY - viewBox.minY) * factor,
                                width: rect.width * factor, height: rect.height * factor)
            let clipped = placed.intersection(CGRect(origin: .zero, size: size))
            return clipped.isNull || clipped.width < 4 || clipped.height < 4 ? nil : clipped
        }
        // The honesty note goes first in the flow; geometry-placed items keep their own places.
        var honesty = TextBox(string: "由 SVG 单页导入。SVG 的矢量线条未能渲染（OwlLuna 页上对象是位图），保留的是文件里的链接、图片与文字，位置按文件标注的坐标缩放；没有坐标的排在下方。", fontSize: 12)
        honesty.tint = .cobalt
        place(.text(honesty), size: CGSize(width: Self.contentWidth, height: honesty.height(width: Self.contentWidth)), gap: 12)
        for element in svg.elements {
            switch element {
            case .link(let href, let label, let rect):
                links += 1
                if let rect, let placed = scale(rect), let url = webURL(href) {
                    var item = PageItem(content: .link(PageLink(.web(url), label: label)),
                                        center: CGPoint(x: placed.midX, y: placed.midY), size: placed.size)
                    item.isPDFLink = true
                    pages[index].items.append(item)
                } else if webURL(href) != nil || href.hasPrefix("#") {
                    try await linkBlock(href: href, label: label)
                } else {
                    note("链接（未能打开，已按原文保留）：\(label.isEmpty ? href : label + " " + href)")
                }
            case .image(let source, let rect):
                if let picture = try await imageAsset(source) {
                    pictures += 1
                    if let rect, let placed = scale(rect) {
                        pages[index].items.append(PageItem(content: .image(file: picture.file),
                                                           center: CGPoint(x: placed.midX, y: placed.midY),
                                                           size: placed.size))
                    } else {
                        let width = min(Self.contentWidth, max(picture.size.width, 120))
                        let height = min(width * picture.size.height / max(picture.size.width, 1),
                                         size.height - Self.margin * 2)
                        place(.image(file: picture.file), size: CGSize(width: width, height: height))
                    }
                } else if isRemote(source) {
                    links += 1
                    linkChip(href: source, label: String(localized: "Picture"))
                } else {
                    note("SVG 引用的图片不在包里，未能恢复：\((source as NSString).lastPathComponent)")
                }
            case .text(let text, let rect):
                texts += 1
                if let rect, let placed = scale(rect) {
                    let box = TextBox(string: text, fontSize: 13)
                    let width = max(placed.width, 60)
                    pages[index].items.append(PageItem(content: .text(box),
                                                       center: CGPoint(x: placed.minX + width / 2, y: placed.midY),
                                                       size: CGSize(width: width, height: max(placed.height, box.height(width: width)))))
                } else {
                    textBlock(text, heading: nil)
                }
            }
        }
        let title = svg.title ?? fallbackTitle
        if pages[index].bookmark == nil { pages[index].bookmark = "SVG 导入（\(links) 链接 · \(pictures) 图 · \(texts) 段文字）" }
        return BroughtNotebook(title: title, pages: pages, recordings: recordings,
                               videos: videos.sources.isEmpty && videos.bookmarks.isEmpty ? nil : videos)
    }

}
