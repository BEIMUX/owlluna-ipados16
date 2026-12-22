import Foundation
import CoreGraphics
import ImageIO
import SQLite3

/// Recovering what can be recovered from a ZoomNotes `.znd` file.
///
/// `.znd` is ZoomNotes' private format with no public specification. A zip
/// container that is a document package (`.zndpz` shape) is parsed to its real
/// structure by `OwlZNDPackage`; this reader is the fallback for a bare `.znd`
/// whose container is something else. It sniffs the file head and does the
/// most each container allows:
///
/// - a zip container is unpacked by the caller (`ZipArchive`) and its PDFs / HTML / nested `.znd`
///   files and loose media are imported by the normal paths, media attached back onto PDF pages;
/// - a binary (or XML) property list — the shape an `NSKeyedArchiver` document takes — is walked as
///   an object graph (`$objects` / `$top`, `$UID` references resolved), and every URL, picture,
///   video, recording and piece of text found becomes a page item, grouped into pages where the
///   graph carries page-shaped structure;
/// - a SQLite database is read table by table the same way, blobs classified or carved;
/// - anything else is carved: embedded JPEG / PNG / GIF / MP4-family / PDF / zip fragments and
///   plain-text URLs and strings are lifted out in file order.
///
/// What this cannot recover, whatever the container: ink strokes, layers, sub-document hierarchy,
/// exact positions and sizes, and link shapes (polygon links arrive as link chips). The imported
/// notebook says so in its first text box, with the counts of what was recovered. Only when nothing
/// at all can be lifted out does the import fail, and then it asks for the sample file so the
/// reader can be adapted to the real container — it no longer turns the user away to PDF.
enum OwlZNDContainer: String, Sendable {
    case zip, bplist, xmlPlist, sqlite, unknown

    var label: String {
        switch self {
        case .zip: "zip 容器"
        case .bplist: "二进制 plist（NSKeyedArchiver 式对象图）"
        case .xmlPlist: "XML plist"
        case .sqlite: "SQLite 数据库"
        case .unknown: "未知二进制"
        }
    }
}

/// A `.znd` (or SVG-adjacent recovery) turned into blocks the notebook builder can lay out, plus any
/// whole documents lifted out of it, which the caller imports as notebooks of their own. Extracted
/// media sits in `staging` under the relative names the blocks reference; the caller deletes it.
struct OwlRecoveredImport: Sendable {
    var title: String
    var document: HTMLImport
    var staging: URL
    var files: [String]
    /// Whole PDFs / zips found inside, as files in `staging`.
    var pdfs: [URL] = []
    var zips: [URL] = []
    var summary: String
}

enum OwlZNDImport {
    /// The container a file's head declares. Reads only the first bytes.
    static func sniff(_ url: URL) -> OwlZNDContainer {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let handle = try? FileHandle(forReadingFrom: url),
              let head = try? handle.read(upToCount: 64) else { return .unknown }
        try? handle.close()
        return sniff(head)
    }

    static func sniff(_ head: Data) -> OwlZNDContainer {
        let bytes = [UInt8](head.prefix(64))
        func has(_ magic: [UInt8], at offset: Int = 0) -> Bool {
            bytes.count >= offset + magic.count && Array(bytes[offset..<(offset + magic.count)]) == magic
        }
        if has([0x50, 0x4B, 0x03, 0x04]) || has([0x50, 0x4B, 0x05, 0x06]) || has([0x50, 0x4B, 0x07, 0x08]) { return .zip }
        if has(Array("bplist00".utf8)) { return .bplist }
        if has(Array("SQLite format 3\0".utf8)) { return .sqlite }
        let text = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<?xml") || text.hasPrefix("<plist") || text.hasPrefix("<!DOCTYPE plist") { return .xmlPlist }
        return .unknown
    }

    /// Recovers a non-zip `.znd`. A zip container belongs to the caller's zip path, which also
    /// recurses into nested `.znd` files; asking here for one is a programming error, reported as
    /// unrecoverable rather than silently producing an empty notebook.
    static func recover(from url: URL, title: String) throws -> OwlRecoveredImport {
        let container = sniff(url)
        let staging = FileManager.default.temporaryDirectory
            .appending(path: "OwlZNDImport-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let collector = Collector(staging: staging)
            switch container {
            case .zip:
                throw ZoomNotesImportError.zndUnrecoverable(container.label)
            case .bplist, .xmlPlist:
                if !collector.walkPlist(data) || !collector.hasContent { collector.carve(data) }
            case .sqlite:
                // SQLite wants a plain file it can lock; work on a copy in staging.
                let copy = staging.appending(path: "container.sqlite")
                try data.write(to: copy)
                if !collector.walkSQLite(copy) || !collector.hasContent { collector.carve(data) }
                try? FileManager.default.removeItem(at: copy)
            case .unknown:
                // An embedded plist or zip sometimes sits behind a private header.
                if let at = data.range(of: Data("bplist00".utf8))?.lowerBound, at > 0,
                   collector.walkPlist(data.subdata(in: at..<data.count)), collector.hasContent {
                    // walked
                } else {
                    collector.carve(data)
                }
            }
            return try collector.finish(title: title, container: container)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }
}

// MARK: - Collecting recovered content

/// Gathers blocks into page buckets, writing recovered media into staging as it goes. Every kind of
/// source (plist graph, SQLite rows, carved fragments, plain strings) feeds the same collector, so
/// de-duplication, link handling and the honesty summary live in one place.
private final class Collector {
    let staging: URL
    private(set) var files: [String] = []
    private(set) var pdfs: [URL] = []
    private(set) var zips: [URL] = []

    private var buckets: [[HTMLImport.Block]] = [[]]
    private var bucketStack: [Int] = []
    private var counts = (links: 0, images: 0, videos: 0, audios: 0, texts: 0)
    private var seenText: Set<String> = []
    private var seenLink: Set<String> = []
    private var seenMedia: Set<String> = []
    private var mediaSerial = 0
    private var nodes = 0
    private static let mostNodes = 400_000
    private static let mostTextBlocks = 600

    init(staging: URL) { self.staging = staging }

    private var bucket: Int { bucketStack.last ?? 0 }

    private func add(_ block: HTMLImport.Block) {
        buckets[bucket].append(block)
        switch block {
        case .link, .embed: counts.links += 1
        case .image: counts.images += 1
        case .video: counts.videos += 1
        case .audio: counts.audios += 1
        case .text: counts.texts += 1
        case .embedded: break
        }
    }

    /// Runs `body` with a fresh page bucket current, when the source structure says a page begins.
    /// Empty buckets are dropped at the end, so an over-eager guess costs nothing.
    func pageBucket(_ body: () -> Void) {
        buckets.append([])
        bucketStack.append(buckets.count - 1)
        body()
        bucketStack.removeLast()
    }

    // MARK: Strings and links

    private static let urlPattern = try! NSRegularExpression(
        pattern: #"(?:https?://|mailto:|tel:|sms:|zoomnotes(?:-lite)?://)[^\s"'<>\]\)]+"#, options: [.caseInsensitive])

    /// A string found in the source: URLs inside it become link items, the rest (when it reads as
    /// words, not as an identifier) becomes a text box. `hint` is the key or column it sat under.
    func string(_ raw: String, hint: String = "") {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2, text.count <= 20_000 else { return }
        let lowerHint = hint.lowercased()
        if ["$classname", "$classes", "$archiver", "ns.uuidbytes"].contains(lowerHint) { return }

        var rest = text
        let matches = Self.urlPattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: text) else { continue }
            let found = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?，。；："))
            link(found, label: "")
            if let restRange = Range(match.range, in: rest) { rest.removeSubrange(restRange) }
        }
        rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rest.isEmpty, rest != text || matches.isEmpty else { return }
        if Self.isMediaFileName(rest) {
            note("引用了外部媒体文件：\(rest)（文件本身不在这个包里，未能恢复）")
            return
        }
        guard Self.readsAsWords(rest, hint: lowerHint) else { return }
        textBlock(rest, heading: Self.isTitleHint(lowerHint) && rest.count <= 80 ? 2 : nil)
    }

    /// One address as a link item. Web and mail/phone addresses link directly; a ZoomNotes
    /// x-callback address becomes a page link when it names a page or bookmark of this document
    /// (resolved once every page is known), and is otherwise kept as written text — a custom
    /// scheme stored as a web link would not survive being read back.
    func link(_ address: String, label: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let key = trimmed + "\u{1}" + label
        guard seenLink.insert(key).inserted else { return }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:")
            || lower.hasPrefix("tel:") || lower.hasPrefix("sms:") {
            add(.link(href: trimmed, label: label, rect: nil))
            return
        }
        if lower.contains("zoomnotes") || lower.contains("x-callback") {
            let query = URLComponents(string: trimmed)?.queryItems ?? []
            func param(_ names: [String]) -> String? {
                query.first { names.contains($0.name.lowercased()) }?.value
            }
            if let page = param(["page", "p", "pagenumber", "pageindex"]).flatMap({ Int($0) }) {
                add(.link(href: "#owlznd-page-\(page)", label: label.isEmpty ? "ZoomNotes 页链接（第 \(page) 页）" : label, rect: nil))
                return
            }
            if let bookmark = param(["bookmark", "anchor", "title"]), !bookmark.isEmpty {
                add(.link(href: "#owlznd-bookmark-\(bookmark)", label: label.isEmpty ? bookmark : label, rect: nil))
                return
            }
            note("ZoomNotes 链接（未能定位到本档页，已按原文保留）：\(trimmed)")
            return
        }
        if trimmed.contains("://") {
            note("外部链接（已按原文保留）：\(trimmed)")
        } else if Self.readsAsWords(trimmed, hint: "") {
            textBlock(trimmed, heading: nil)
        }
    }

    func textBlock(_ text: String, heading: Int?) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2, counts.texts < Self.mostTextBlocks, seenText.insert(clean).inserted else { return }
        add(.text(String(clean.prefix(4_000)), heading: heading))
    }

    func note(_ text: String) { textBlock(text, heading: nil) }

    private static func isTitleHint(_ hint: String) -> Bool {
        ["title", "name", "bookmark", "pagetitle", "heading", "caption"].contains(hint)
    }

    private static func isMediaFileName(_ text: String) -> Bool {
        guard !text.contains(" "), text.count <= 200 else { return false }
        let ext = (text as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "heic", "mp4", "mov", "m4v", "m4a", "mp3", "wav", "pdf"].contains(ext)
            && text.contains(".")
    }

    /// Whether a string is words a reader wrote, rather than a class name, identifier or blob.
    static func readsAsWords(_ text: String, hint: String) -> Bool {
        if isTitleHint(hint) || ["text", "string", "ns.string", "content", "body", "note", "label"].contains(hint) {
            return text.count >= 1 && !text.hasPrefix("$")
        }
        guard text.count >= 3, !text.hasPrefix("$") else { return false }
        if text.range(of: #"^[0-9a-fA-F-]{32,}$"#, options: .regularExpression) != nil { return false } // UUID / hex
        if text.range(of: #"^[A-Za-z0-9+/=]{40,}$"#, options: .regularExpression) != nil { return false } // base64-ish
        if text.range(of: #"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$"#, options: .regularExpression) != nil { return false } // bundle / class path
        let hasCJK = text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }
        if hasCJK { return true }
        let letters = text.filter(\.isLetter).count
        guard letters >= 3, Double(letters) / Double(text.count) > 0.5 else { return false }
        // A single CamelCase word is a class or key name far more often than it is writing.
        if !text.contains(" "), text.range(of: #"^[A-Z][a-z]+([A-Z][a-z]+)+$"#, options: .regularExpression) != nil { return false }
        return text.contains(" ") || text.count >= 8 || text.contains(where: { ".!?。！？,，、:：;；".contains($0) })
    }

    // MARK: Media data

    enum MediaKind { case image, video, audio, pdf, zip }

    /// Stores one recovered blob and puts it on the current page, or files it as a whole document
    /// to import separately. Returns false when the bytes are none of the kinds recognised.
    @discardableResult
    func media(_ data: Data, nameHint: String = "") -> Bool {
        guard data.count >= 64, let (kind, ext) = Self.classify(data) else { return false }
        let fingerprint = "\(data.count):\(data.prefix(64).hashValue):\(data.suffix(64).hashValue)"
        guard seenMedia.insert(fingerprint).inserted else { return true }
        mediaSerial += 1
        let stem = nameHint.isEmpty ? "media-\(mediaSerial)" : "media-\(mediaSerial)-\((nameHint as NSString).lastPathComponent)"
        let file = (stem as NSString).deletingPathExtension + "." + ext
        let url = staging.appending(path: file)
        guard (try? data.write(to: url)) != nil else { return false }
        files.append(file)
        let title = (nameHint as NSString).lastPathComponent
        switch kind {
        case .image: add(.image(source: file, alt: title))
        case .video: add(.video(sources: [file], poster: nil, title: title))
        case .audio: add(.audio(sources: [file], title: title))
        case .pdf: pdfs.append(url)
        case .zip: zips.append(url)
        }
        return true
    }

    /// What a blob is, from its head — pictures are also asked to decode, so a signature that
    /// merely occurs inside other data does not become a broken picture item.
    static func classify(_ data: Data) -> (MediaKind, String)? {
        let head = [UInt8](data.prefix(16))
        func has(_ magic: [UInt8], at offset: Int = 0) -> Bool {
            head.count >= offset + magic.count && Array(head[offset..<(offset + magic.count)]) == magic
        }
        if has([0xFF, 0xD8, 0xFF]) { return decodesAsImage(data) ? (.image, "jpg") : nil }
        if has([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return decodesAsImage(data) ? (.image, "png") : nil }
        if has(Array("GIF8".utf8)) { return decodesAsImage(data) ? (.image, "gif") : nil }
        if has(Array("RIFF".utf8)), has(Array("WEBP".utf8), at: 8) { return decodesAsImage(data) ? (.image, "webp") : nil }
        if has(Array("RIFF".utf8)), has(Array("WAVE".utf8), at: 8) { return (.audio, "wav") }
        if has([0x49, 0x49, 0x2A, 0x00]) || has([0x4D, 0x4D, 0x00, 0x2A]) { return decodesAsImage(data) ? (.image, "tiff") : nil }
        if has(Array("%PDF-".utf8)) { return (.pdf, "pdf") }
        if has([0x50, 0x4B, 0x03, 0x04]) { return (.zip, "zip") }
        if has(Array("ID3".utf8)) || has([0xFF, 0xFB]) || has([0xFF, 0xF3]) || has([0xFF, 0xF2]) { return (.audio, "mp3") }
        if has(Array("fLaC".utf8)) { return (.audio, "flac") }
        if has(Array("OggS".utf8)) { return (.audio, "ogg") }
        if has(Array("ftyp".utf8), at: 4) {
            let brand = String(decoding: head[8..<min(head.count, 12)], as: UTF8.self)
            switch brand {
            case "M4A ", "M4B ", "mp4a": return (.audio, "m4a")
            case "M4V ": return (.video, "m4v")
            case "qt  ": return (.video, "mov")
            case "heic", "heix", "mif1", "msf1": return decodesAsImage(data) ? (.image, "heic") : nil
            default: return (.video, "mp4")
            }
        }
        return nil
    }

    static func decodesAsImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber, width.intValue > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber, height.intValue > 0
        else { return false }
        return true
    }

    // MARK: Finishing

    func finish(title: String, container: OwlZNDContainer) throws -> OwlRecoveredImport {
        var pages = buckets.filter { !$0.isEmpty }
        let recovered = counts.links + counts.images + counts.videos + counts.audios + counts.texts
        guard recovered > 0 || !pdfs.isEmpty || !zips.isEmpty else {
            throw ZoomNotesImportError.zndUnrecoverable(container.label)
        }
        if pages.isEmpty { pages = [[]] }
        let pageCount = pages.count
        let summary = """
        由 ZoomNotes .znd 文件恢复导入（容器：\(container.label)。.znd 是 ZoomNotes 私有格式、无公开规范，本次是按容器结构提取恢复，不是无损转换。
        恢复了：\(pageCount) 页、\(counts.links) 个链接、\(counts.images) 张图片、\(counts.videos) 个视频、\(counts.audios) 个录音、\(counts.texts) 段文字\(pdfs.isEmpty ? "" : "，另有 \(pdfs.count) 个内嵌 PDF 单独导入")\(zips.isEmpty ? "" : "，另有 \(zips.count) 个内嵌压缩包单独导入")。
        未能恢复：手写笔迹、图层、子文档层级、对象的原始位置与大小、链接的原始形状（链接以链接项形式保留，可点）。媒体与文字按提取顺序排版，可自行拖动调整。
        """
        pages[0].insert(.text(summary, heading: nil), at: 0)
        resolvePageLinks(&pages)
        var document = HTMLImport()
        document.title = title
        document.pages = pages.map { blocks in
            var page = HTMLImport.Page(blocks: blocks)
            page.sectioned = true // each recovered page starts a notebook page of its own
            return page
        }
        document.anchors = anchors(for: pages)
        return OwlRecoveredImport(title: title + " · ZND 恢复", document: document, staging: staging,
                                  files: files, pdfs: pdfs, zips: zips, summary: summary)
    }

    /// `#owlznd-page-N` links point at the first block of page N (the number ZoomNotes wrote may be
    /// 0- or 1-based; either reading that lands inside the document is taken). One that lands
    /// outside, or names a bookmark no recovered heading carries, is kept as written text instead
    /// of a dead link.
    private func resolvePageLinks(_ pages: inout [[HTMLImport.Block]]) {
        for pageIndex in pages.indices {
            for blockIndex in pages[pageIndex].indices {
                guard case .link(let href, let label, _) = pages[pageIndex][blockIndex] else { continue }
                if href.hasPrefix("#owlznd-page-"), let number = Int(href.dropFirst("#owlznd-page-".count)) {
                    let target = (1...pages.count).contains(number) ? number - 1 : (number == 0 ? 0 : nil)
                    if let target {
                        pages[pageIndex][blockIndex] = .link(href: "#owlznd-target-\(target)", label: label, rect: nil)
                    } else {
                        pages[pageIndex][blockIndex] = .text("ZoomNotes 页链接指向第 \(number) 页，但本次只恢复了 \(pages.count) 页，未能定位。", heading: nil)
                    }
                } else if href.hasPrefix("#owlznd-bookmark-") {
                    let name = String(href.dropFirst("#owlznd-bookmark-".count))
                    if let target = pages.firstIndex(where: { blocks in
                        blocks.contains { if case .text(let text, _) = $0 { return text == name }; return false }
                    }) {
                        pages[pageIndex][blockIndex] = .link(href: "#owlznd-target-\(target)", label: label, rect: nil)
                    } else {
                        pages[pageIndex][blockIndex] = .text("ZoomNotes 书签链接「\(name)」：本次恢复未找到同名书签，未能定位。", heading: nil)
                    }
                }
            }
        }
    }

    /// Block ordinal of each page's first block, which is how the builder resolves `#anchor` links.
    private func anchors(for pages: [[HTMLImport.Block]]) -> [String: Int] {
        var anchors: [String: Int] = [:]
        var ordinal = 0
        for (index, blocks) in pages.enumerated() {
            anchors["owlznd-target-\(index)"] = ordinal
            ordinal += blocks.count
        }
        return anchors
    }

    var hasContent: Bool {
        counts.links + counts.images + counts.videos + counts.audios + counts.texts > 0
            || !pdfs.isEmpty || !zips.isEmpty
    }

    fileprivate func countNode() -> Bool {
        nodes += 1
        return nodes <= Self.mostNodes
    }
}

// MARK: - Property-list object graphs

extension Collector {
    /// Walks a plist, keyed-archiver or plain. False when the bytes are not a plist at all, so the
    /// caller can fall back to carving.
    func walkPlist(_ data: Data) -> Bool {
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format) else {
            return false
        }
        if let dict = root as? [String: Any], let objects = dict["$objects"] as? [Any] {
            // NSKeyedArchiver: follow references from $top, then sweep whatever the graph did not
            // reach (shared or orphaned objects still carry recoverable content).
            let walker = PlistWalker(collector: self, objects: objects)
            if let top = dict["$top"] as? [String: Any] {
                for key in top.keys.sorted() { walker.walk(top[key]!, hint: key, depth: 0) }
            }
            for (index, object) in objects.enumerated() where !walker.visited.contains(index) {
                walker.walk(object, hint: "", depth: 0)
            }
        } else {
            let walker = PlistWalker(collector: self, objects: [])
            walker.walk(root, hint: "", depth: 0)
        }
        return true
    }
}

/// One pass over a plist object graph. `$UID` references (a `CFKeyedArchiverUID` value in a binary
/// plist, a `{"CF$UID": n}` dictionary in an XML one) are resolved against `$objects`; each object
/// is walked once, so reference cycles end.
private final class PlistWalker {
    let collector: Collector
    let objects: [Any]
    var visited: Set<Int> = []

    init(collector: Collector, objects: [Any]) {
        self.collector = collector
        self.objects = objects
    }

    func walk(_ value: Any, hint: String, depth: Int) {
        guard depth <= 64, collector.countNode() else { return }
        if let uid = Self.uid(of: value) {
            guard objects.indices.contains(uid), visited.insert(uid).inserted else { return }
            walk(objects[uid], hint: hint, depth: depth + 1)
            return
        }
        switch value {
        case let string as String:
            if string != "$null" { collector.string(string, hint: hint) }
        case let data as Data:
            collector.blob(data, hint: hint, depth: depth)
        case let array as [Any]:
            walkArray(array, hint: hint, depth: depth)
        case let dict as [String: Any]:
            walkDictionary(dict, hint: hint, depth: depth)
        case let url as URL:
            collector.link(url.absoluteString, label: "")
        default:
            break // numbers, booleans and dates carry no recoverable content on their own
        }
    }

    private func walkArray(_ array: [Any], hint: String, depth: Int) {
        let lower = hint.lowercased()
        let pageLike = lower.contains("page") || lower.contains("subdocument") || lower.contains("subdoc")
        for element in array {
            if pageLike, Self.isDictionary(element, objects: objects) {
                collector.pageBucket { walk(element, hint: hint, depth: depth + 1) }
            } else {
                walk(element, hint: hint, depth: depth + 1)
            }
        }
    }

    private func walkDictionary(_ dict: [String: Any], hint: String, depth: Int) {
        let className = className(of: dict)
        // The shapes Foundation itself archives: unwrap them to what they hold.
        if let relative = dict["NS.relative"] {
            let base = (dict["NS.base"] as? String) ?? ""
            if let relative = relative as? String {
                collector.link(base.isEmpty ? relative : (URL(string: relative, relativeTo: URL(string: base))?.absoluteString ?? relative), label: "")
            } else {
                walk(relative, hint: hint, depth: depth + 1)
            }
            return
        }
        if dict["NS.string"] != nil || dict["NSString"] != nil {
            walk(dict["NS.string"] ?? dict["NSString"]!, hint: hint, depth: depth + 1)
            return
        }
        if let data = dict["NS.data"] ?? dict["NSData"] {
            walk(data, hint: hint, depth: depth + 1)
            return
        }
        if let elements = dict["NS.objects"] as? [Any] {
            walkArray(elements, hint: hint, depth: depth + 1)
            return
        }
        if let keys = dict["NS.keys"] as? [Any], let values = dict["NS.objects"] as? [Any] {
            for (key, value) in zip(keys, values) {
                walk(value, hint: (key as? String) ?? hint, depth: depth + 1)
            }
            return
        }

        let lowerClass = className.lowercased()
        let isPage = (lowerClass.contains("page") && !lowerClass.contains("pages"))
            || lowerClass.contains("subdocument") || lowerClass.contains("subdoc")
        let body = { [self] in
            // Titles and bookmarks first, so a page bucket opens with its name; the rest in a
            // stable order. Class bookkeeping is not content.
            let keys = dict.keys.filter { !["$class", "$classes", "$classname"].contains($0) }
                .sorted { a, b in
                    let rank = { (key: String) in
                        ["title", "name", "bookmark", "pagetitle"].contains(key.lowercased()) ? 0 : 1
                    }
                    return rank(a) != rank(b) ? rank(a) < rank(b) : a < b
                }
            for key in keys {
                walk(dict[key]!, hint: key, depth: depth + 1)
            }
        }
        if isPage {
            collector.pageBucket(body)
        } else {
            body()
        }
    }

    private func className(of dict: [String: Any]) -> String {
        guard let raw = dict["$class"] else { return "" }
        if let name = raw as? String { return name }
        if let uid = Self.uid(of: raw), objects.indices.contains(uid),
           let classDict = objects[uid] as? [String: Any],
           let name = classDict["$classname"] as? String {
            return name
        }
        return ""
    }

    private static func isDictionary(_ value: Any, objects: [Any]) -> Bool {
        if value is [String: Any] { return true }
        if let uid = uid(of: value), objects.indices.contains(uid) { return objects[uid] is [String: Any] }
        return false
    }

    /// The `$objects` index a reference names, in either spelling. A binary plist hands back an
    /// opaque `CFKeyedArchiverUID` value with no public accessor; its description carries the
    /// index (`<CFKeyedArchiverUID …>{value = 12}`), which is the only way to read it without
    /// unarchiving classes this app does not have.
    static func uid(of value: Any) -> Int? {
        if let dict = value as? [String: Any], dict.count == 1,
           let number = (dict["CF$UID"] ?? dict["$UID"]) as? NSNumber {
            return number.intValue
        }
        let description = String(describing: value)
        guard description.contains("CFKeyedArchiverUID"),
              let range = description.range(of: #"value = (\d+)"#, options: .regularExpression)
        else { return nil }
        return Int(description[range].dropFirst("value = ".count))
    }
}

extension Collector {
    /// A blob from a graph or a database row: media as itself, a nested plist walked, anything
    /// else carved for what it embeds.
    func blob(_ data: Data, hint: String, depth: Int) {
        guard data.count >= 16 else { return }
        if media(data, nameHint: hint) { return }
        let container = OwlZNDImport.sniff(data)
        if (container == .bplist || container == .xmlPlist), depth < 8, walkPlist(data) { return }
        if data.count >= 1_024 { carve(data, strings: false) }
    }
}

// MARK: - SQLite containers

extension Collector {
    /// Reads every table of a SQLite container generically — the schema is ZoomNotes', unknown
    /// here, so text columns feed the string path and blob columns the media path, with a row of
    /// a page-shaped table becoming a page bucket. False when the file will not open as SQLite,
    /// so the caller can fall back to carving.
    func walkSQLite(_ url: URL) -> Bool {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path(percentEncoded: false), &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return false
        }
        defer { sqlite3_close(db) }
        var tables: [String] = []
        query(db, "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'") { stmt in
            if let text = sqlite3_column_text(stmt, 0) { tables.append(String(cString: text)) }
        }
        guard !tables.isEmpty else { return false }
        for table in tables {
            let quoted = "\"" + table.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            let pageLike = table.lowercased().contains("page") || table.lowercased().contains("subdoc")
            query(db, "SELECT * FROM \(quoted) LIMIT 20000") { stmt in
                let readRow = {
                    for column in 0..<sqlite3_column_count(stmt) {
                        let name = sqlite3_column_name(stmt, column).map { String(cString: $0) } ?? ""
                        switch sqlite3_column_type(stmt, column) {
                        case SQLITE_TEXT:
                            if let text = sqlite3_column_text(stmt, column) {
                                self.string(String(cString: text), hint: name)
                            }
                        case SQLITE_BLOB:
                            let count = Int(sqlite3_column_bytes(stmt, column))
                            if count > 0, let bytes = sqlite3_column_blob(stmt, column) {
                                self.blob(Data(bytes: bytes, count: count), hint: name, depth: 0)
                            }
                        default:
                            break
                        }
                    }
                }
                if pageLike { self.pageBucket(readRow) } else { readRow() }
            }
        }
        return true
    }

    private func query(_ db: OpaquePointer, _ sql: String, row: (OpaquePointer) -> Void) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard countNode() else { return }
            row(stmt)
        }
    }
}

// MARK: - Carving unknown binaries

extension Collector {
    /// Lifts embedded media, whole documents and plain-text strings out of bytes whose container
    /// is not understood, in file order. Fragments are validated (pictures must decode, an MP4
    /// family file must walk box by box to a `moov` and an `mdat`, a PDF must open), and a
    /// fragment inside an accepted larger one — a poster frame inside a video, a picture inside
    /// a PDF — is not lifted twice.
    func carve(_ data: Data, strings: Bool = true) {
        let fragments = OwlCarve.fragments(in: data)
        for fragment in fragments {
            media(fragment, nameHint: "")
        }
        if strings {
            for run in OwlCarve.textRuns(in: data) {
                string(run)
            }
        }
    }
}

enum OwlCarve {
    private static let mostFragments = 500
    private static let mostFragmentBytes = 512 * 1024 * 1024

    static func fragments(in data: Data) -> [Data] {
        guard data.count >= 64 else { return [] }
        var found: [(offset: Int, end: Int)] = []
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            func has(_ magic: [UInt8], at offset: Int) -> Bool {
                guard offset + magic.count <= count else { return false }
                for i in magic.indices where bytes[offset + i] != magic[i] { return false }
                return true
            }
            var i = 0
            while i < count - 8, found.count < mostFragments * 4 {
                defer { i += 1 }
                if bytes[i] == 0xFF, bytes[i + 1] == 0xD8, bytes[i + 2] == 0xFF {
                    if let end = jpegEnd(bytes, from: i) { found.append((i, end)); i = end - 1 }
                } else if has([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], at: i) {
                    if let end = pngEnd(bytes, from: i) { found.append((i, end)); i = end - 1 }
                } else if has(Array("GIF8".utf8), at: i) {
                    if let end = gifEnd(bytes, from: i) { found.append((i, end)); i = end - 1 }
                } else if has(Array("%PDF-".utf8), at: i) {
                    if let end = pdfEnd(bytes, from: i) { found.append((i, end)); i = end - 1 }
                } else if has(Array("ftyp".utf8), at: i + 4) {
                    if let end = mp4End(bytes, from: i) { found.append((i, end)); i = end - 1 }
                } else if has([0x50, 0x4B, 0x03, 0x04], at: i), i > 0 {
                    if let end = zipEnd(bytes, from: i) { found.append((i, end)); i = end - 1 }
                }
            }
        }
        // Earliest first, longest first at the same offset; drop anything inside an accepted span.
        found.sort { $0.offset != $1.offset ? $0.offset < $1.offset : $0.end > $1.end }
        var accepted: [(offset: Int, end: Int)] = []
        for span in found where span.end - span.offset <= mostFragmentBytes {
            if accepted.contains(where: { span.offset >= $0.offset && span.end <= $0.end }) { continue }
            accepted.append(span)
            if accepted.count >= mostFragments { break }
        }
        return accepted.compactMap { span in
            let fragment = data.subdata(in: span.offset..<span.end)
            return Collector.classify(fragment) != nil ? fragment : nil
        }
    }

    /// The end of the JPEG starting at `start`: an `FFD9` that lets the whole span decode (an
    /// EXIF thumbnail's own end marker comes first and does not).
    private static func jpegEnd(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        var search = start + 4
        let limit = min(bytes.count, start + mostFragmentBytes)
        var tries = 0
        while search < limit - 1, tries < 12 {
            if bytes[search] == 0xFF, bytes[search + 1] == 0xD9 {
                let end = search + 2
                let span = Data(bytes: bytes.baseAddress! + start, count: end - start)
                if Collector.decodesAsImage(span) { return end }
                tries += 1
            }
            search += 1
        }
        return nil
    }

    /// The end of the PNG starting at `start`, walking its chunks to `IEND`.
    private static func pngEnd(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        var at = start + 8
        while at + 12 <= bytes.count {
            let length = Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
            guard length >= 0, length <= mostFragmentBytes else { return nil }
            let type = String(decoding: bytes[(at + 4)..<(at + 8)], as: UTF8.self)
            at += 12 + length
            if type == "IEND" { return at <= bytes.count ? at : nil }
        }
        return nil
    }

    private static func gifEnd(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        // The trailer byte alone is weak evidence; require the span up to it to decode.
        var search = start + 13
        let limit = min(bytes.count, start + 64 * 1024 * 1024)
        var tries = 0
        while search < limit, tries < 8 {
            if bytes[search] == 0x3B {
                let span = Data(bytes: bytes.baseAddress! + start, count: search + 1 - start)
                if Collector.decodesAsImage(span) { return search + 1 }
                tries += 1
            }
            search += 1
        }
        return nil
    }

    /// The end of the PDF starting at `start`: past its last `%%EOF` within reach, and the span
    /// must open as a PDF with pages.
    private static func pdfEnd(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        let marker = Array("%%EOF".utf8)
        var search = start + 8
        let limit = min(bytes.count, start + mostFragmentBytes)
        var last: Int?
        while search + marker.count <= limit {
            if (0..<marker.count).allSatisfy({ bytes[search + $0] == marker[$0] }) {
                last = search + marker.count
                // A linearized or incrementally updated PDF carries several; keep the furthest
                // that still opens, but do not run into a following document's marker forever.
                if search - start > 1024, last != nil, opensAsPDF(bytes, from: start, to: last!) { break }
            }
            search += 1
        }
        guard let last, opensAsPDF(bytes, from: start, to: last) else { return nil }
        return last
    }

    private static func opensAsPDF(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) -> Bool {
        let span = Data(bytes: bytes.baseAddress! + start, count: end - start)
        guard let provider = CGDataProvider(data: span as CFData),
              let document = CGPDFDocument(provider) else { return false }
        return document.numberOfPages > 0
    }

    /// The end of the MP4-family file whose first box starts at `start`, walking top-level boxes.
    /// A `moov` and an `mdat` must both be present; the walk stops at the first box that does
    /// not parse, which is where the file ends and the container's own bytes resume.
    private static func mp4End(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        func u32(_ at: Int) -> Int {
            Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
        }
        var at = start
        var sawMoov = false, sawMdat = false, boxes = 0
        while at + 8 <= bytes.count, boxes < 10_000 {
            var size = u32(at)
            let type = String(decoding: bytes[(at + 4)..<(at + 8)], as: UTF8.self)
            guard type.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " }) else { break }
            var header = 8
            if size == 1 {
                guard at + 16 <= bytes.count else { break }
                let high = u32(at + 8), low = u32(at + 12)
                guard high == 0 else { break } // beyond the fragment cap
                size = low
                header = 16
            } else if size == 0 {
                size = bytes.count - at // a final box running to the end of the container
            }
            guard size >= header, at + size <= bytes.count else { break }
            if type == "moov" { sawMoov = true }
            if type == "mdat" { sawMdat = true }
            at += size
            boxes += 1
            if sawMoov, sawMdat, type == "moov" || type == "mdat" {
                // Both halves are in; a following box that still parses belongs to the file,
                // anything else is the container resuming — the loop decides.
                if at + 8 > bytes.count { break }
            }
        }
        guard sawMoov, sawMdat, at > start else { return nil }
        return at
    }

    /// The end of an embedded zip: its end-of-central-directory record, searched from the tail.
    private static func zipEnd(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        var search = bytes.count - 22
        while search > start {
            if bytes[search] == 0x50, bytes[search + 1] == 0x4B, bytes[search + 2] == 0x05, bytes[search + 3] == 0x06 {
                let comment = Int(bytes[search + 20]) | Int(bytes[search + 21]) << 8
                let end = search + 22 + comment
                if end <= bytes.count { return end }
            }
            search -= 1
        }
        return nil
    }

    /// Plain-text runs worth handing to the string path: UTF-8 runs and UTF-16 runs (both
    /// endiannesses), which is how text sits in most private containers.
    static func textRuns(in data: Data) -> [String] {
        var runs: [String] = []
        let bytes = [UInt8](data.prefix(64 * 1024 * 1024))
        // UTF-8: printable ASCII plus well-formed multi-byte sequences.
        var current: [UInt8] = []
        func flushUTF8() {
            if current.count >= 4, let text = String(bytes: current, encoding: .utf8) { runs.append(text) }
            current = []
        }
        var i = 0
        while i < bytes.count {
            let byte = bytes[i]
            if (0x20...0x7E).contains(byte) || byte == 0x09 {
                current.append(byte)
                i += 1
            } else if byte >= 0xC2, i + 1 < bytes.count, (0x80...0xBF).contains(bytes[i + 1]) {
                let length = byte >= 0xF0 ? 4 : (byte >= 0xE0 ? 3 : 2)
                if i + length <= bytes.count, (1..<length).allSatisfy({ (0x80...0xBF).contains(bytes[i + $0]) }) {
                    current.append(contentsOf: bytes[i..<(i + length)])
                    i += length
                } else {
                    flushUTF8()
                    i += 1
                }
            } else {
                flushUTF8()
                i += 1
            }
            if current.count > 4_096 { flushUTF8() }
        }
        flushUTF8()
        // UTF-16LE / BE: a printable or CJK unit beside a zero byte, or two non-zero bytes that
        // decode to CJK.
        for littleEndian in [true, false] {
            var units: [UInt16] = []
            func flushUTF16() {
                if units.count >= 4 {
                    let text = String(decoding: units, as: UTF16.self)
                    if text.unicodeScalars.allSatisfy({ !$0.properties.isWhitespace || $0 == " " }) { runs.append(text) }
                }
                units = []
            }
            var at = 0
            while at + 1 < bytes.count {
                let unit = littleEndian
                    ? UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8
                    : UInt16(bytes[at]) << 8 | UInt16(bytes[at + 1])
                let printable = (0x20...0x7E).contains(unit)
                let cjk = (0x3400...0x9FFF).contains(unit) || (0xF900...0xFAFF).contains(unit)
                if printable || cjk {
                    units.append(unit)
                    at += 2
                } else {
                    flushUTF16()
                    at += 1
                }
                if units.count > 2_048 { flushUTF16() }
            }
            flushUTF16()
        }
        return runs
    }
}

// MARK: - SVG single pages

/// One SVG page as ZoomNotes shares it (single page only, per the manual): its links, pictures
/// and text, with the geometry the file states. The vector drawing itself is not rendered —
/// OwlLuna's page items hold raster pictures, and there is no SVG renderer in the app — so the
/// builder lays the recovered pieces out and says what was left behind.
struct OwlSVGPage: Sendable {
    enum Element: Sendable {
        case text(String, rect: CGRect?)
        case link(href: String, label: String, rect: CGRect?)
        case image(source: String, rect: CGRect?)
    }

    var title: String?
    /// The coordinate space element rects are stated in (`viewBox`, or width/height).
    var viewBox: CGRect?
    var elements: [Element] = []
}

enum OwlSVGImport {
    static func read(_ url: URL) throws -> OwlSVGPage {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return parse(String(decoding: data, as: UTF8.self))
    }

    static func parse(_ svg: String) -> OwlSVGPage {
        var page = OwlSVGPage()
        if let tag = firstTag("svg", in: svg) {
            let attrs = attributes(of: tag)
            if let viewBox = attrs["viewBox"] {
                let numbers = viewBox.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
                if numbers.count == 4, numbers[2] > 0, numbers[3] > 0 {
                    page.viewBox = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
                }
            }
            if page.viewBox == nil, let width = number(attrs["width"]), let height = number(attrs["height"]),
               width > 0, height > 0 {
                page.viewBox = CGRect(x: 0, y: 0, width: width, height: height)
            }
        }
        page.title = innerText(of: "title", in: svg)

        // Walk the elements that carry content, in file order. A link's inner text is part of
        // the link, not a separate element; its inner picture still counts as a picture.
        var linkSpans: [Range<String.Index>] = []
        var placed: [(offset: Int, element: OwlSVGPage.Element)] = []
        func offset(of match: TagMatch) -> Int { svg.distance(from: svg.startIndex, to: match.span.lowerBound) }
        for match in tags(named: "a", in: svg) {
            let attrs = attributes(of: match.opening)
            guard let href = attrs["href"] ?? attrs["xlink:href"], !href.isEmpty else { continue }
            placed.append((offset(of: match), .link(href: decode(href), label: stripTags(match.inner), rect: rect(in: match))))
            linkSpans.append(match.span)
        }
        for match in tags(named: "image", in: svg) {
            let attrs = attributes(of: match.opening)
            guard let source = attrs["href"] ?? attrs["xlink:href"], !source.isEmpty else { continue }
            placed.append((offset(of: match), .image(source: decode(source), rect: rect(of: attrs))))
        }
        for match in tags(named: "text", in: svg) where !linkSpans.contains(where: { $0.contains(match.span.lowerBound) }) {
            let text = stripTags(match.inner)
            guard !text.isEmpty else { continue }
            let attrs = attributes(of: match.opening)
            var at: CGRect?
            if let x = number(attrs["x"]), let y = number(attrs["y"]) {
                at = CGRect(x: x, y: y - 14, width: max(60, Double(text.count) * 8), height: 18)
            }
            placed.append((offset(of: match), .text(text, rect: at)))
        }
        page.elements = placed.sorted { $0.offset < $1.offset }.map(\.element)
        return page
    }

    private struct TagMatch {
        var opening: String
        var inner: String
        var span: Range<String.Index>
    }

    private static func tags(named name: String, in svg: String) -> [TagMatch] {
        var matches: [TagMatch] = []
        var search = svg.startIndex
        while let open = svg.range(of: "<\(name)", range: search..<svg.endIndex) {
            // The next character must end the name, so `<a` does not match `<animate>`.
            let after = open.upperBound
            guard after < svg.endIndex, " \t\r\n/>".contains(svg[after]) else {
                search = open.upperBound
                continue
            }
            guard let closeBracket = svg.range(of: ">", range: open.lowerBound..<svg.endIndex) else { break }
            let opening = String(svg[open.lowerBound..<closeBracket.upperBound])
            if opening.hasSuffix("/>") {
                matches.append(TagMatch(opening: opening, inner: "", span: open.lowerBound..<closeBracket.upperBound))
                search = closeBracket.upperBound
                continue
            }
            if let close = svg.range(of: "</\(name)>", range: closeBracket.upperBound..<svg.endIndex) {
                matches.append(TagMatch(opening: opening,
                                        inner: String(svg[closeBracket.upperBound..<close.lowerBound]),
                                        span: open.lowerBound..<close.upperBound))
                search = close.upperBound
            } else {
                matches.append(TagMatch(opening: opening, inner: "", span: open.lowerBound..<closeBracket.upperBound))
                search = closeBracket.upperBound
            }
        }
        return matches
    }

    private static func firstTag(_ name: String, in svg: String) -> String? {
        tags(named: name, in: svg).first?.opening
    }

    private static func innerText(of name: String, in svg: String) -> String? {
        let text = tags(named: name, in: svg).first.map { stripTags($0.inner) }
        return text.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func attributes(of tag: String) -> [String: String] {
        var attrs: [String: String] = [:]
        let pattern = try! NSRegularExpression(pattern: #"([\w:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#)
        for match in pattern.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
            guard let keyRange = Range(match.range(at: 1), in: tag) else { continue }
            let valueRange = Range(match.range(at: 2), in: tag) ?? Range(match.range(at: 3), in: tag)
            attrs[String(tag[keyRange])] = valueRange.map { String(tag[$0]) } ?? ""
        }
        return attrs
    }

    /// A link's rect: its own geometry, else the first shaped child inside it.
    private static func rect(in match: TagMatch) -> CGRect? {
        if let own = rect(of: attributes(of: match.opening)) { return own }
        for child in ["rect", "image", "circle", "ellipse"] {
            if let found = tags(named: child, in: match.inner).first,
               let rect = rect(of: attributes(of: found.opening)) {
                return rect
            }
        }
        if let path = tags(named: "path", in: match.inner).first,
           let d = attributes(of: path.opening)["d"] {
            let numbers = d.split(whereSeparator: { !$0.isNumber && $0 != "." && $0 != "-" })
                .compactMap { Double($0) }
            guard numbers.count >= 4 else { return nil }
            let xs = stride(from: 0, to: numbers.count - 1, by: 2).map { numbers[$0] }
            let ys = stride(from: 1, to: numbers.count, by: 2).map { numbers[$0] }
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
                  maxX > minX, maxY > minY else { return nil }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
        return nil
    }

    private static func rect(of attrs: [String: String]) -> CGRect? {
        if let width = number(attrs["width"]), let height = number(attrs["height"]), width > 0, height > 0 {
            return CGRect(x: number(attrs["x"]) ?? 0, y: number(attrs["y"]) ?? 0, width: width, height: height)
        }
        if let cx = number(attrs["cx"]), let cy = number(attrs["cy"]) {
            let rx = number(attrs["rx"]) ?? number(attrs["r"]) ?? 0
            let ry = number(attrs["ry"]) ?? number(attrs["r"]) ?? 0
            if rx > 0, ry > 0 { return CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2) }
        }
        return nil
    }

    private static func number(_ text: String?) -> Double? {
        guard let text else { return nil }
        return Double(text.trimmingCharacters(in: CharacterSet(charactersIn: "pxpt% ")))
    }

    private static func stripTags(_ html: String) -> String {
        var out = ""
        var inTag = false
        for character in html {
            if character == "<" { inTag = true }
            else if character == ">" { inTag = false }
            else if !inTag { out.append(character) }
        }
        return decode(out).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func decode(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
    }
}

// MARK: - PDF link supplement

/// The link shapes `PDFImport.addLinks` (PDFKit) does not reach, read straight from the page
/// dictionaries with CGPDF after it has run: annotations PDFKit leaves out of `page.annotations`
/// (hidden / no-view ones among them — ZoomNotes' polygon links are often invisible), and the
/// action forms PDFKit surfaces as nothing: named destinations, `GoToR` and `Launch` file
/// targets, relative URIs against the catalog base, `Named` page actions, a destination carried
/// in `/Dest` beside (or instead of) `/A`, additional actions in `/PA`, and form widgets with an
/// action. Anything already on the page — same rect, same target — is left as the one copy.
/// A target OwlLuna cannot open (another file on disk, a custom scheme) is kept as a small text
/// item naming it, rather than dropped: the reader can see where the link meant to go.
enum OwlPDFLinkSupplement {
    static func supplement(pages: inout [NotebookPage], pdfURL: URL, file: String) {
        guard let document = CGPDFDocument(pdfURL as CFURL) else { return }
        let shown = OwlPDFPageMap(pages: pages, file: file)
        let reader = Reader(document: document, shown: shown)
        for position in pages.indices {
            guard pages[position].paperID == nil, case .pdf(file, let index) = pages[position].background,
                  (0..<document.numberOfPages).contains(index), let sheet = document.page(at: index + 1),
                  let dictionary = sheet.dictionary else { continue }
            var annots: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dictionary, "Annots", &annots), let annots else { continue }
            reader.source = (index, pages[position].id)
            let display = PageRenderer.displaySize(of: sheet)
            guard display.width > 0, display.height > 0 else { continue }
            let size = pages[position].size
            let transform = sheet.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: display),
                                                      rotate: 0, preserveAspectRatio: false)
            var existing = Set(pages[position].items.compactMap { item -> String? in
                guard let link = item.link else { return nil }
                return key(rect: CGRect(x: item.center.x - item.size.width / 2, y: item.center.y - item.size.height / 2,
                                        width: item.size.width, height: item.size.height),
                           target: String(describing: link.destination))
            })
            var added: [PageItem] = []
            for at in 0..<CGPDFArrayGetCount(annots) {
                var annotation: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(annots, at, &annotation), let annotation,
                      let subtype = reader.name(annotation, "Subtype"),
                      subtype == "Link" || subtype == "Widget",
                      let rect = reader.rect(annotation, transform: transform, display: display, pageSize: size)
                else { continue }
                let label = reader.string(annotation, "Contents")?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard let target = reader.target(of: annotation, currentPage: index) else { continue }
                switch target {
                case .destination(let destination):
                    let itemKey = key(rect: rect, target: String(describing: destination))
                    guard existing.insert(itemKey).inserted else { continue }
                    let link = PageLink(destination, label: label)
                    let placed = link.repeatedSourcePage.map { PageLink.repeatedPage($0, label: label) } ?? link
                    var item = PageItem(content: .link(placed),
                                        center: CGPoint(x: rect.midX, y: rect.midY), size: rect.size)
                    item.isPDFLink = true
                    added.append(item)
                case .unopenable(let description):
                    let itemKey = key(rect: rect, target: "text:" + description)
                    guard existing.insert(itemKey).inserted else { continue }
                    let text = label.isEmpty ? description : "\(label)（\(description)）"
                    var box = TextBox(string: text, fontSize: 11)
                    box.tint = .cobalt
                    let width = min(max(rect.width, 120), max(size.width - 16, 120))
                    added.append(PageItem(content: .text(box),
                                          center: CGPoint(x: min(max(rect.midX, width / 2 + 4), size.width - width / 2 - 4),
                                                          y: rect.midY),
                                          size: CGSize(width: width, height: max(rect.height, box.height(width: width)))))
                }
            }
            if !added.isEmpty { pages[position].items = added + pages[position].items }
        }
    }

    private static func key(rect: CGRect, target: String) -> String {
        "\(Int(rect.minX.rounded()))/\(Int(rect.minY.rounded()))/\(Int(rect.width.rounded()))/\(Int(rect.height.rounded()))/\(target)"
    }

    private enum Target {
        case destination(PageLink.Destination)
        case unopenable(String)
    }

    private final class Reader {
        let document: CGPDFDocument
        let shown: OwlPDFPageMap
        var source: (sheet: Int, id: UUID)?

        private func localPage(_ index: Int) -> Target? {
            guard let source, (0..<document.numberOfPages).contains(index) else { return nil }
            switch shown.resolve(index, from: source.sheet, pageID: source.id) {
            case .page(let id): return .destination(.page(id))
            case .ambiguous: return .destination(PageLink.repeatedPage(index + 1).destination)
            case .missing: return nil
            }
        }
        /// Page dictionary → page index, for destinations that name a page object.
        private var pageIndexByDictionary: [CGPDFDictionaryRef: Int] = [:]
        private var namedDestinations: [String: CGPDFObjectRef]?

        init(document: CGPDFDocument, shown: OwlPDFPageMap) {
            self.document = document
            self.shown = shown
            for index in 0..<document.numberOfPages {
                if let dictionary = document.page(at: index + 1)?.dictionary {
                    pageIndexByDictionary[dictionary] = index
                }
            }
        }

        // MARK: Annotation targets

        func target(of annotation: CGPDFDictionaryRef, currentPage: Int) -> Target? {
            var action: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(annotation, "A", &action), let action,
               let target = actionTarget(action, currentPage: currentPage) {
                return target
            }
            // Additional actions: the one that runs when the annotation is activated.
            var additional: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(annotation, "PA", &additional), let additional {
                for key in ["O", "U", "D"] {
                    var nested: CGPDFDictionaryRef?
                    if CGPDFDictionaryGetDictionary(additional, key, &nested), let nested,
                       let target = actionTarget(nested, currentPage: currentPage) {
                        return target
                    }
                }
            }
            if let destination = destinationTarget(annotation, key: "Dest") { return destination }
            return nil
        }

        private func actionTarget(_ action: CGPDFDictionaryRef, currentPage: Int) -> Target? {
            guard let kind = name(action, "S") else { return nil }
            switch kind {
            case "URI":
                guard let uri = string(action, "URI") else { return nil }
                return uriTarget(uri)
            case "GoTo":
                return destinationTarget(action, key: "D")
            case "GoToR", "GoToE":
                let file = fileName(action)
                if let file, let web = webTarget(file) { return web }
                if file == nil || file?.isEmpty == true {
                    return destinationTarget(action, key: "D")
                }
                let page = destinationPageNumber(action, key: "D").map { "，第 \($0 + 1) 页" } ?? ""
                return .unopenable("链接到文件 \(file!)\(page)")
            case "Launch":
                var file = fileName(action)
                if file == nil {
                    var win: CGPDFDictionaryRef?
                    if CGPDFDictionaryGetDictionary(action, "Win", &win), let win { file = string(win, "F") }
                }
                guard let file, !file.isEmpty else { return nil }
                if let web = webTarget(file) { return web }
                return .unopenable("打开文件 \(file)")
            case "Named":
                guard let named = name(action, "N") else { return nil }
                let page: Int? = switch named {
                case "NextPage": currentPage + 1
                case "PrevPage": currentPage - 1
                case "FirstPage": 0
                case "LastPage": document.numberOfPages - 1
                default: nil
                }
                guard let page else { return nil }
                return localPage(page)
            case "SubmitForm":
                guard let file = fileName(action) else { return nil }
                return webTarget(file) ?? .unopenable("提交到 \(file)")
            case "JavaScript":
                guard let script = string(action, "JS") else { return nil }
                if let range = script.range(of: #"https?://[^\s"'\)]+"#, options: .regularExpression) {
                    return uriTarget(String(script[range]))
                }
                return nil
            default:
                // Sound, Movie, Hide, SetOCGState, Rendition and friends are not navigation.
                return nil
            }
        }

        /// A web address, a mail/phone address, a ZoomNotes callback naming a page of this
        /// document, or — kept as text — anything else.
        private func uriTarget(_ uri: String) -> Target? {
            let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let web = webTarget(trimmed) { return web }
            if trimmed.lowercased().contains("zoomnotes") {
                let query = URLComponents(string: trimmed)?.queryItems ?? []
                if let page = query.first(where: { ["page", "p"].contains($0.name.lowercased()) })?.value.flatMap({ Int($0) }) {
                    let index = (1...document.numberOfPages).contains(page) ? page - 1 : (page == 0 ? 0 : nil)
                    if let index, let target = localPage(index) { return target }
                }
                return .unopenable("ZoomNotes 链接 \(trimmed)")
            }
            // Relative to the catalog's base URI, when the document states one.
            if let base = catalogBaseURI(),
               let resolved = URL(string: trimmed, relativeTo: base)?.absoluteString,
               let web = webTarget(resolved) {
                return web
            }
            if trimmed.contains("://") || trimmed.hasPrefix("/") {
                return .unopenable("链接 \(trimmed)")
            }
            // A bare relative path: another file beside the PDF, which is not in this notebook.
            return .unopenable("链接到文件 \(trimmed)")
        }

        private func webTarget(_ address: String) -> Target? {
            if let url = WebAddress.url(from: address) { return .destination(.web(url)) }
            guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
                  ["mailto", "tel", "sms"].contains(scheme) else { return nil }
            return .destination(.web(url))
        }

        private func catalogBaseURI() -> URL? {
            guard let catalog = document.catalog else { return nil }
            var uri: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(catalog, "URI", &uri), let uri,
                  let base = string(uri, "Base") else { return nil }
            return URL(string: base)
        }

        // MARK: Destinations

        /// The destination under `key`: an explicit array, a name, or a string naming one.
        private func destinationTarget(_ dict: CGPDFDictionaryRef, key: String, depth: Int = 0) -> Target? {
            var object: CGPDFObjectRef?
            guard CGPDFDictionaryGetObject(dict, key, &object), let object else { return nil }
            return destinationTarget(object, depth: depth)
        }

        private func destinationTarget(_ object: CGPDFObjectRef, depth: Int) -> Target? {
            // Named destinations may refer back to themselves in damaged files.
            guard depth < 32 else { return nil }
            switch CGPDFObjectGetType(object) {
            case .array:
                var array: CGPDFArrayRef?
                guard CGPDFObjectGetValue(object, .array, &array), let array,
                      let index = pageIndex(ofDestinationArray: array) else { return nil }
                return localPage(index)
            case .name, .string:
                guard let named = objectNameOrString(object),
                      let resolved = namedDestination(named) else { return nil }
                return destinationTarget(resolved, depth: depth + 1)
            case .dictionary:
                var dict: CGPDFDictionaryRef?
                guard CGPDFObjectGetValue(object, .dictionary, &dict), let dict else { return nil }
                return destinationTarget(dict, key: "D", depth: depth + 1)
            default:
                return nil
            }
        }

        private func destinationPageNumber(_ dict: CGPDFDictionaryRef, key: String) -> Int? {
            var array: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dict, key, &array), let array, CGPDFArrayGetCount(array) > 0 else { return nil }
            var page: CGPDFInteger = 0
            return CGPDFArrayGetInteger(array, 0, &page) ? Int(page) : nil
        }

        /// The page a destination array points at: a page object, or (in a remote destination
        /// read as local) a page number.
        private func pageIndex(ofDestinationArray array: CGPDFArrayRef) -> Int? {
            guard CGPDFArrayGetCount(array) > 0 else { return nil }
            var pageDict: CGPDFDictionaryRef?
            if CGPDFArrayGetDictionary(array, 0, &pageDict), let pageDict {
                return pageIndexByDictionary[pageDict]
            }
            var page: CGPDFInteger = 0
            if CGPDFArrayGetInteger(array, 0, &page), (0..<document.numberOfPages).contains(Int(page)) {
                return Int(page)
            }
            return nil
        }

        /// A named destination from the catalog: the `/Names → /Dests` name tree, or the older
        /// `/Dests` dictionary. Built once, on first use.
        private func namedDestination(_ name: String) -> CGPDFObjectRef? {
            if namedDestinations == nil {
                var found: [String: CGPDFObjectRef] = [:]
                if let catalog = document.catalog {
                    var dests: CGPDFDictionaryRef?
                    if CGPDFDictionaryGetDictionary(catalog, "Dests", &dests), let dests {
                        let box = NamedBox()
                        CGPDFDictionaryApplyFunction(dests, { key, value, info in
                            guard let info else { return }
                            let box = Unmanaged<NamedBox>.fromOpaque(info).takeUnretainedValue()
                            box.values[String(cString: key)] = value
                        }, Unmanaged.passUnretained(box).toOpaque())
                        found = box.values
                    }
                    var names: CGPDFDictionaryRef?
                    if CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names {
                        var tree: CGPDFDictionaryRef?
                        if CGPDFDictionaryGetDictionary(names, "Dests", &tree), let tree {
                            walkNameTree(tree, into: &found, depth: 0)
                        }
                    }
                }
                namedDestinations = found
            }
            return namedDestinations?[name]
        }

        private func walkNameTree(_ node: CGPDFDictionaryRef, into found: inout [String: CGPDFObjectRef], depth: Int) {
            guard depth <= 32 else { return }
            var pairs: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(node, "Names", &pairs), let pairs {
                var at = 0
                while at + 1 < CGPDFArrayGetCount(pairs) {
                    var nameString: CGPDFStringRef?
                    var value: CGPDFObjectRef?
                    if CGPDFArrayGetString(pairs, at, &nameString), let nameString,
                       CGPDFArrayGetObject(pairs, at + 1, &value), let value,
                       let text = CGPDFStringCopyTextString(nameString) as String? {
                        found[text] = value
                    }
                    at += 2
                }
            }
            var kids: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(node, "Kids", &kids), let kids {
                for at in 0..<CGPDFArrayGetCount(kids) {
                    var kid: CGPDFDictionaryRef?
                    if CGPDFArrayGetDictionary(kids, at, &kid), let kid {
                        walkNameTree(kid, into: &found, depth: depth + 1)
                    }
                }
            }
        }

        // MARK: Small readings

        func name(_ dict: CGPDFDictionaryRef, _ key: String) -> String? {
            var value: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dict, key, &value), let value else { return nil }
            return String(cString: value)
        }

        func string(_ dict: CGPDFDictionaryRef, _ key: String) -> String? {
            var value: CGPDFStringRef?
            guard CGPDFDictionaryGetString(dict, key, &value), let value else { return nil }
            return CGPDFStringCopyTextString(value) as String?
        }

        /// A filespec under `/F`: a plain string, or a dictionary's `/UF` / `/F`.
        private func fileName(_ action: CGPDFDictionaryRef) -> String? {
            if let plain = string(action, "F") { return plain }
            var spec: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(action, "F", &spec), let spec else { return nil }
            return string(spec, "UF") ?? string(spec, "F")
        }

        private func objectNameOrString(_ object: CGPDFObjectRef) -> String? {
            switch CGPDFObjectGetType(object) {
            case .name:
                var value: UnsafePointer<CChar>?
                guard CGPDFObjectGetValue(object, .name, &value), let value else { return nil }
                return String(cString: value)
            case .string:
                var value: CGPDFStringRef?
                guard CGPDFObjectGetValue(object, .string, &value), let value else { return nil }
                return CGPDFStringCopyTextString(value) as String?
            default:
                return nil
            }
        }

        /// The annotation's rect in page-item coordinates: `/QuadPoints` when stated (polygon
        /// links), else `/Rect`, carried through the page's drawing transform and flipped to
        /// top-left origin, then scaled to the notebook page's size.
        func rect(_ annotation: CGPDFDictionaryRef, transform: CGAffineTransform,
                  display: CGSize, pageSize: CGSize) -> CGRect? {
            var pdfRect: CGRect?
            var quads: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(annotation, "QuadPoints", &quads), let quads,
               CGPDFArrayGetCount(quads) >= 8 {
                var xs: [CGFloat] = [], ys: [CGFloat] = []
                for at in 0..<CGPDFArrayGetCount(quads) {
                    var number: CGPDFReal = 0
                    guard CGPDFArrayGetNumber(quads, at, &number) else { continue }
                    if at % 2 == 0 { xs.append(number) } else { ys.append(number) }
                }
                if let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() {
                    pdfRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                }
            }
            if pdfRect == nil {
                var rectArray: CGPDFArrayRef?
                guard CGPDFDictionaryGetArray(annotation, "Rect", &rectArray), let rectArray,
                      CGPDFArrayGetCount(rectArray) >= 4 else { return nil }
                var values: [CGFloat] = []
                for at in 0..<4 {
                    var number: CGPDFReal = 0
                    guard CGPDFArrayGetNumber(rectArray, at, &number) else { return nil }
                    values.append(number)
                }
                pdfRect = CGRect(x: min(values[0], values[2]), y: min(values[1], values[3]),
                                 width: abs(values[2] - values[0]), height: abs(values[3] - values[1]))
            }
            guard let pdfRect, pdfRect.width > 0, pdfRect.height > 0 else { return nil }
            let drawn = pdfRect.applying(transform)
            let flipped = CGRect(x: drawn.minX, y: display.height - drawn.maxY,
                                 width: drawn.width, height: drawn.height)
            let scaled = CGRect(x: flipped.minX * pageSize.width / display.width,
                                y: flipped.minY * pageSize.height / display.height,
                                width: flipped.width * pageSize.width / display.width,
                                height: flipped.height * pageSize.height / display.height)
            let clipped = scaled.intersection(CGRect(origin: .zero, size: pageSize))
            guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return nil }
            return clipped
        }
    }

    /// Carries a dictionary through `CGPDFDictionaryApplyFunction`'s C callback.
    private final class NamedBox {
        var values: [String: CGPDFObjectRef] = [:]
    }
}
