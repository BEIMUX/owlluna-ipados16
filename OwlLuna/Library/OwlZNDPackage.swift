import Foundation
import CoreGraphics
import UIKit
import AVFoundation

/// Importing a real ZoomNotes document package (`.zndpz`, and a `.znd` that is
/// the same zip container), reverse-engineered from a real sample and verified
/// by `Verification/ZNDSampleVerify.py`, which mirrors this parser.
///
/// The package is a zip: `Description.plist` (NSKeyedArchiver `{Version, Date}`),
/// `preview.jpg` (PNG data despite the name), `DocTopLevel.doctl` (document
/// title, cover PNG, document UUID, then one page stub per page in document
/// order), `Pages/<uuid>.pge`, `PaperTemplates/<uuid>.pdfpge`,
/// `PDF/<uuid>.pdfdoc`, `MovieData/<uuid>.mvdata`, `Sounds/<uuid>.snd`.
///
/// Every `.doctl`/`.pge`/`.pdfpge`/`.pdfdoc`/`.mvdata`/`.snd` file is the same
/// private object serialization: a node is
/// `[class u32][byteLength u32][layerCount u32][33][189]…` (span =
/// byteLength + 4; 33/189 is the base-class marker), strings are
/// `[u32 byteLen][FF FE][UTF-16LE]`, media blobs sit inside their node as
/// whole PDF/PNG/JPEG/MP4/CAF files, and object coordinates live in a fixed
/// 2732×2048 canvas whatever the paper-size field says. Classes seen in the
/// sample: 106 page, 31 page content, 123/122/109 page furniture, 30 group,
/// 14 text (often carrying a page link), 23 polygon link, 24 small shape,
/// 15 image, 18 video poster, 28 sound, 129 paper template, 131 PDF
/// sub-document, 127 sound file, 222 movie file. A text/link target is either
/// an `x-zoomnotes://open?doc=<uuid>&page=<uuid>` string, a bare page-UUID
/// string, or a web URL. Anything of a class this reader does not know is
/// counted, named in the import report, and kept verbatim (base64) in the
/// page's `zndUnknown` extra so a later reader can still recover it; ink
/// strokes did not occur in the sample, so no stroke class is claimed here.
enum OwlZNDPackage {
    /// Whether an unpacked zip is a ZoomNotes document package.
    static func isPackage(files: [String]) -> Bool {
        let names = Set(files.map { $0.lowercased() })
        return names.contains("doctoplevel.doctl")
            && files.contains { $0.lowercased().hasPrefix("pages/") && $0.lowercased().hasSuffix(".pge") }
    }
}

/// What a package import recovered, for the report page it appends.
struct OwlZNDReport {
    var pages = 0
    var titledPages = 0
    var templatePages = 0
    var templates = 0
    var unreferencedTemplates = 0
    var textItems = 0
    var linkedTextItems = 0
    var polygonLinks = 0
    var pageLinks = 0
    var webLinks = 0
    var unresolvedLinks = 0
    var images = 0
    var videos = 0
    var sounds = 0
    var shapes = 0
    var groups = 0
    var pdfSubdocumentPages = 0
    var unknownObjects: [Int: Int] = [:]

    var summary: String {
        let unknown = unknownObjects.isEmpty ? "无"
            : unknownObjects.sorted { $0.key < $1.key }.map { "类 \($0.key) × \($0.value)" }.joined(separator: "、")
        return """
        由 ZoomNotes 文档包（.znd/.zndpz）按其真实结构导入，不是提取恢复。
        恢复了：\(pages) 页（其中 \(titledPages) 页有标题、\(templatePages) 页带纸张模板背景，共 \(templates) 个模板\(unreferencedTemplates > 0 ? "，另有 \(unreferencedTemplates) 个未被页面引用的模板未导入" : "")）、\(textItems) 个文字对象（\(linkedTextItems) 个带链接）、\(polygonLinks) 个多边形链接、\(pageLinks) 个页内跳转链接、\(webLinks) 个网页链接、\(images) 张图片、\(videos) 个视频、\(sounds) 个录音、\(shapes) 个小形状、\(groups) 个组合\(pdfSubdocumentPages > 0 ? "，内嵌 PDF 子文档 \(pdfSubdocumentPages) 页作为子页面附在第一页下" : "")。
        未能定位的链接：\(unresolvedLinks) 个（目标页不在包内，已按原文保留为文字）。
        未识别的对象类：\(unknown)。未识别对象已原样保存在所在页的附加数据里，画面上不显示。
        样本中没有出现手写笔迹对象类；若原文档有笔迹而本页未显示，请保留原文件反馈。文字颜色与字体未完全还原（字号与位置按原值），链接形状以其外接矩形为可点区域。
        本页是导入报告，可删除。
        """
    }
}

// MARK: - Binary reading

private struct ZNDNode {
    var offset: Int
    var cls: Int
    var length: Int
    var end: Int { offset + length + 4 }
}

private struct ZNDReader {
    let data: Data
    private let bytes: [UInt8]

    init(_ data: Data) {
        self.data = data
        bytes = [UInt8](data)
    }

    var count: Int { bytes.count }

    func u32(_ at: Int) -> Int {
        guard at >= 0, at + 4 <= count else { return 0 }
        return Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24
    }

    func f32(_ at: Int) -> CGFloat {
        guard at >= 0, at + 4 <= count else { return 0 }
        let bits = UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
        let value = Float(bitPattern: bits)
        return value.isFinite ? CGFloat(value) : 0
    }

    func uuid(_ at: Int) -> UUID? {
        guard at >= 0, at + 16 <= count else { return nil }
        let b = Array(bytes[at..<(at + 16)])
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    func find(_ magic: [UInt8], from: Int = 0) -> Int? {
        guard !magic.isEmpty, count >= magic.count else { return nil }
        var i = max(from, 0)
        while i + magic.count <= count {
            if bytes[i] == magic[0], Array(bytes[i..<(i + magic.count)]) == magic { return i }
            i += 1
        }
        return nil
    }

    func rfind(_ magic: [UInt8]) -> Int? {
        guard !magic.isEmpty, count >= magic.count else { return nil }
        var i = count - magic.count
        while i >= 0 {
            if bytes[i] == magic[0], Array(bytes[i..<(i + magic.count)]) == magic { return i }
            i -= 1
        }
        return nil
    }

    /// Object nodes: `[class][byteLength][layers][33][189]`, span byteLength+4.
    func nodes() -> [ZNDNode] {
        var out: [ZNDNode] = []
        var i = 0
        while let at = find([33, 0, 0, 0, 189, 0, 0, 0], from: i) {
            if at >= 12 {
                let cls = u32(at - 12), length = u32(at - 8), layers = u32(at - 4)
                if cls > 0, cls < 600, length > 0, length <= count - (at - 12), layers < 30 {
                    out.append(ZNDNode(offset: at - 12, cls: cls, length: length))
                }
            }
            i = at + 4
        }
        return out.sorted { $0.offset < $1.offset }
    }

    /// Length-prefixed UTF-16LE strings with BOM inside a span, with offsets.
    func strings(from start: Int, to end: Int) -> [(offset: Int, text: String)] {
        var out: [(Int, String)] = []
        var i = start
        while let at = find([0xFF, 0xFE], from: i), at < end {
            let length = at >= 4 ? u32(at - 4) : 0
            if length >= 2, length <= 4000, length % 2 == 0, at + length <= end,
               let text = String(data: data.subdata(in: at..<(at + length)), encoding: .utf16) {
                out.append((at - 4, text))
                i = at + length
            } else {
                i = at + 2
            }
        }
        return out
    }

    func string(at lengthField: Int) -> String? {
        let length = u32(lengthField)
        guard length >= 2, length <= 100_000, length % 2 == 0,
              lengthField + 4 + length <= count,
              bytes[lengthField + 4] == 0xFF, bytes[lengthField + 5] == 0xFE else { return nil }
        return String(data: data.subdata(in: (lengthField + 4)..<(lengthField + 4 + length)), encoding: .utf16)
    }

    // Whole media blobs embedded in a node.

    func pdfSpan() -> Range<Int>? {
        guard let start = find(Array("%PDF-".utf8)), let eof = rfind(Array("%%EOF".utf8)), eof > start else { return nil }
        return start..<min(eof + 5, count)
    }

    func pngSpan(from: Int = 0) -> Range<Int>? {
        guard let start = find([0x89, 0x50, 0x4E, 0x47], from: from),
              let iend = find(Array("IEND".utf8), from: start) else { return nil }
        return start..<min(iend + 8, count)
    }

    func jpegSpans(from: Int = 0, to end: Int? = nil) -> [Range<Int>] {
        let limit = end ?? count
        var out: [Range<Int>] = []
        var i = from
        while let start = find([0xFF, 0xD8, 0xFF], from: i), start < limit {
            guard let eoi = find([0xFF, 0xD9], from: start), eoi + 2 <= limit else { break }
            out.append(start..<(eoi + 2))
            i = eoi + 2
        }
        return out
    }

    /// The MP4-family file in a movie node, walked box by box.
    func mp4Span() -> Range<Int>? {
        guard let ftyp = find(Array("ftyp".utf8)), ftyp >= 4 else { return nil }
        var at = ftyp - 4
        var sawMoov = false, sawMdat = false
        while at + 8 <= count {
            let size = Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
            let kind = String(decoding: bytes[(at + 4)..<(at + 8)], as: UTF8.self)
            guard size >= 8, at + size <= count, kind.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " }) else { break }
            if kind == "moov" { sawMoov = true }
            if kind == "mdat" { sawMdat = true }
            at += size
        }
        return sawMoov && sawMdat ? (ftyp - 4)..<at : nil
    }

    /// The CAF file in a sound node, walked chunk by chunk.
    func cafSpan() -> Range<Int>? {
        guard let start = find(Array("caff".utf8)) else { return nil }
        var at = start + 8
        while at + 12 <= count {
            var size: Int64 = 0
            for k in 0..<8 { size = size << 8 | Int64(bytes[at + 4 + k]) }
            guard size >= 0, at + 12 + Int(size) <= count else { break }
            at += 12 + Int(size)
        }
        return at > start + 8 ? start..<at : nil
    }
}

// MARK: - Building the notebook

@MainActor
final class OwlZNDPackageBuilder {
    private let package: NotebookPackage
    private let base: URL
    private let files: [String]
    private let progress: PDFImport.Progress?

    private static let canvas = CGSize(width: 2732, height: 2048)
    private var report = OwlZNDReport()
    private var recordings: [RecordingEntry] = []
    private var soundFiles: [String] = []
    private var pdfSubdocumentFailed = false
    private var videos = OwlVideoLibrary()

    init(package: NotebookPackage, base: URL, files: [String], progress: PDFImport.Progress? = nil) {
        self.package = package
        self.base = base.standardizedFileURL
        self.files = files
        self.progress = progress
    }

    private func data(_ relative: String) -> Data? {
        try? Data(contentsOf: base.appending(path: relative))
    }

    private func file(_ suffix: String) -> String? {
        files.first { $0.lowercased().hasSuffix(suffix) }
    }

    private func files(withExtension ext: String) -> [String] {
        files.filter { ($0 as NSString).pathExtension.lowercased() == ext }
    }

    private static func stemID(_ relative: String) -> UUID? {
        UUID(uuidString: ((relative as NSString).lastPathComponent as NSString).deletingPathExtension)
    }

    func build(fallbackTitle: String) async throws -> BroughtNotebook {
        guard let doctlName = file("doctoplevel.doctl"), let doctlData = data(doctlName) else {
            throw ZoomNotesImportError.emptyPackage
        }
        let doctl = ZNDReader(doctlData)
        let title = doctl.string(at: 28)?.trimmingCharacters(in: .whitespacesAndNewlines)
        // Cover PNG sits between the title and the document UUID.
        var cover: Data?
        let coverField = 32 + doctl.u32(28)
        let coverLength = doctl.u32(coverField)
        if coverLength > 0, coverField + 4 + coverLength <= doctl.count,
           doctlData.subdata(in: (coverField + 4)..<(coverField + 8)) == Data([0x89, 0x50, 0x4E, 0x47]) {
            cover = doctlData.subdata(in: (coverField + 4)..<(coverField + 4 + coverLength))
        }
        // Page order: one class-106 stub per page, its UUID at stub+61.
        let order = doctl.nodes().filter { $0.cls == 106 }.compactMap { doctl.uuid($0.offset + 61) }
        let pageFiles = files(withExtension: "pge")
        var fileByID: [UUID: String] = [:]
        for relative in pageFiles {
            if let id = Self.stemID(relative) { fileByID[id] = relative }
        }
        let orderedIDs = order.filter { fileByID[$0] != nil }
        let restIDs = pageFiles.compactMap(Self.stemID).filter { !orderedIDs.contains($0) }
        let pageIDs = orderedIDs + restIDs
        guard !pageIDs.isEmpty else { throw ZoomNotesImportError.emptyPackage }
        // Fresh OwlLuna page identities; every link is rewritten through this map.
        var pageMap: [UUID: UUID] = [:]
        for id in pageIDs { pageMap[id] = UUID() }

        // Paper templates, written once each when a page references them.
        var templateBackground: [UUID: PageBackground] = [:]
        var referencedTemplates: Set<UUID> = []
        let pageHeaders = pageIDs.compactMap { fileByID[$0].flatMap { data($0) }?.prefix(600) }
        for relative in files(withExtension: "pdfpge") {
            guard let id = Self.stemID(relative), let raw = data(relative) else { continue }
            let reader = ZNDReader(raw)
            let isReferenced = pageHeaders.contains { $0.range(of: Data(Self.uuidBytes(id))) != nil }
            guard isReferenced else { report.unreferencedTemplates += 1; continue }
            referencedTemplates.insert(id)
            if let span = reader.pdfSpan() {
                let file = try await package.writeAsset(raw.subdata(in: span), ext: "pdf")
                templateBackground[id] = .pdf(file: file, index: 0)
            } else if let span = reader.jpegSpans().max(by: { $0.count < $1.count }) {
                let file = try await package.writeAsset(raw.subdata(in: span), ext: "jpg")
                templateBackground[id] = .image(file: file)
            } else if let span = reader.pngSpan() {
                let file = try await package.writeAsset(raw.subdata(in: span), ext: "png")
                templateBackground[id] = .image(file: file)
            }
        }
        report.templates = referencedTemplates.count

        // Movie and sound bodies, matched to their page objects in order.
        var movieFile: String?
        if let relative = files(withExtension: "mvdata").first, let raw = data(relative),
           let span = ZNDReader(raw).mp4Span() {
            movieFile = try await package.writeAsset(raw.subdata(in: span), ext: "mp4")
        }
        for relative in files(withExtension: "snd") {
            guard let raw = data(relative), let span = ZNDReader(raw).cafSpan() else { continue }
            soundFiles.append(try await package.writeAsset(raw.subdata(in: span), ext: "caf"))
        }

        var pages: [NotebookPage] = []
        for (index, pageID) in pageIDs.enumerated() {
            guard let relative = fileByID[pageID], let raw = data(relative) else { continue }
            pages.append(try await buildPage(raw, id: pageMap[pageID]!, pageMap: pageMap,
                                             templates: templateBackground,
                                             movieFile: movieFile))
            progress?(Double(index + 1) / Double(pageIDs.count) * 0.9)
        }
        report.pages = pages.count

        // The embedded PDF is a sub-document: its pages come in as sub-pages of
        // the first page, with their own links, instead of flattening into the
        // document's page order.
        if let relative = files(withExtension: "pdfdoc").first, let raw = data(relative),
           let span = ZNDReader(raw).pdfSpan(), let first = pages.first {
            let file = try await package.writeAsset(raw.subdata(in: span), ext: "pdf")
            var subpages = (try? await PDFImport.pages(in: package, file: file, password: nil, progress: nil)) ?? []
            if subpages.isEmpty { pdfSubdocumentFailed = true }
            OwlPDFLinkSupplement.supplement(pages: &subpages, pdfURL: package.assetURL(file), file: file)
            for i in subpages.indices {
                subpages[i].owlParentID = first.id
                subpages[i].owlSubTitle = "ZoomNotes 子文档 PDF"
            }
            if !subpages.isEmpty {
                subpages[0].bookmark = "ZoomNotes 子文档 PDF（\(subpages.count) 页）"
                report.pdfSubdocumentPages = subpages.count
                pages.append(contentsOf: subpages)
            }
        }

        // The import report, as a last page the reader can delete.
        var reportPage = NotebookPage(background: .template(.blank), paperColor: .white, size: Self.canvas)
        reportPage.bookmark = "导入报告"
        var reportItems: [PageItem] = []
        var cursor: CGFloat = 80
        if let cover, let image = UIImage(data: cover), image.size.width > 0 {
            let file = try await package.writeAsset(cover, ext: "png")
            let width: CGFloat = 800
            let height = width * image.size.height / image.size.width
            reportItems.append(PageItem(content: .image(file: file),
                                        center: CGPoint(x: 80 + width / 2, y: cursor + height / 2),
                                        size: CGSize(width: width, height: height)))
            cursor += height + 40
        }
        var box = TextBox(string: report.summary + (pdfSubdocumentFailed ? "\n内嵌 PDF 子文档未能打开（可能加密或损坏），其余内容已导入。" : ""), fontSize: 34)
        box.tint = .cobalt
        let reportWidth = Self.canvas.width - 160
        let reportHeight = box.height(width: reportWidth)
        reportItems.append(PageItem(content: .text(box),
                                    center: CGPoint(x: Self.canvas.width / 2, y: cursor + reportHeight / 2),
                                    size: CGSize(width: reportWidth, height: reportHeight)))
        reportPage.items = reportItems
        pages.append(reportPage)
        progress?(1)

        return BroughtNotebook(title: title.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackTitle,
                               pages: pages, recordings: recordings,
                               videos: videos.sources.isEmpty && videos.bookmarks.isEmpty ? nil : videos)
    }

    private static func uuidBytes(_ id: UUID) -> [UInt8] {
        let u = id.uuid
        return [u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15]
    }

    // MARK: One page

    private func buildPage(_ raw: Data, id: UUID, pageMap: [UUID: UUID],
                           templates: [UUID: PageBackground],
                           movieFile: String?) async throws -> NotebookPage {
        let reader = ZNDReader(raw)
        let titleLength = reader.u32(81)
        let title = reader.string(at: 81)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { report.titledPages += 1 }
        let paper = CGSize(width: reader.f32(85 + titleLength + 62),
                           height: reader.f32(85 + titleLength + 66))
        // Which template, if any, this page stands on: its UUID in the header.
        var background: PageBackground = .template(.blank)
        for (templateID, candidate) in templates
        where raw.prefix(600).range(of: Data(Self.uuidBytes(templateID))) != nil {
            background = candidate
            report.templatePages += 1
            break
        }
        // Object coordinates are canvas coordinates; a smaller paper field does
        // not shrink them (verified across the sample's three paper sizes).
        let size = paper.width >= Self.canvas.width && paper.height >= Self.canvas.height ? paper : Self.canvas
        var page = NotebookPage(id: id, background: background, paperColor: .white, size: size)
        if !title.isEmpty { page.bookmark = title }

        let nodes = reader.nodes()
        // Groups first, so their children can carry the group identity.
        var groupOf: [Int: UUID] = [:]
        for node in nodes where node.cls == 30 {
            report.groups += 1
            let group = UUID()
            for child in nodes where child.offset > node.offset && child.end <= node.end {
                groupOf[child.offset] = group
            }
        }

        var items: [PageItem] = []
        var unknown: [JSONValue] = []
        var unknownBytes = 0
        for node in nodes {
            switch node.cls {
            case 106, 31, 123, 122, 109, 30:
                continue // page, content, furniture, group: structure, not items
            case 14:
                if let item = textItem(reader, node: node, pageMap: pageMap) {
                    var item = item
                    item.owlGroupID = groupOf[node.offset]
                    items.append(item)
                }
            case 23:
                if let item = polygonLinkItem(reader, node: node, pageMap: pageMap) {
                    var item = item
                    item.owlGroupID = groupOf[node.offset]
                    items.append(item)
                }
            case 15, 18:
                if let item = try await imageItem(reader, raw: raw, node: node, pageID: id,
                                                  movieFile: node.cls == 18 ? movieFile : nil) {
                    var item = item
                    item.owlGroupID = groupOf[node.offset]
                    items.append(item)
                }
            case 28:
                if let item = await soundItem(reader, node: node) {
                    items.append(item)
                }
            case 24:
                report.shapes += 1
                var spec = OwlShapeSpec()
                spec.kind = .ellipse
                spec.fill = spec.stroke
                let center = CGPoint(x: reader.f32(node.offset + 208), y: reader.f32(node.offset + 212))
                var item = PageItem(content: .shape(spec), center: center, size: CGSize(width: 14, height: 14))
                item.owlGroupID = groupOf[node.offset]
                items.append(item)
            default:
                report.unknownObjects[node.cls, default: 0] += 1
                if unknownBytes < 2_000_000 {
                    let span = node.offset..<min(node.end, raw.count)
                    unknownBytes += span.count
                    unknown.append(.object(["class": .number(Double(node.cls)),
                                            "data": .string(raw.subdata(in: span).base64EncodedString())]))
                }
            }
        }
        page.items = items
        if !unknown.isEmpty { page.extra["zndUnknown"] = .array(unknown) }
        return page
    }

    /// A link target found in an object's strings: a page of this document, a
    /// web address, or an address that could not be located.
    private enum Target {
        case page(UUID)
        case web(URL)
        case unresolved(String)
    }

    private func target(in strings: [(offset: Int, text: String)], pageMap: [UUID: UUID]) -> Target? {
        for entry in strings {
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.contains("://") {
                if text.lowercased().hasPrefix("x-zoomnotes") {
                    let query = URLComponents(string: text)?.queryItems ?? []
                    if let page = query.first(where: { $0.name == "page" })?.value,
                       let targetID = UUID(uuidString: page), let mapped = pageMap[targetID] {
                        return .page(mapped)
                    }
                    return .unresolved(text)
                }
                if let url = WebAddress.url(from: text) { return .web(url) }
                return .unresolved(text)
            }
            if let targetID = UUID(uuidString: text), let mapped = pageMap[targetID] {
                return .page(mapped)
            }
        }
        return nil
    }

    private func link(_ target: Target, label: String) -> PageLink? {
        switch target {
        case .page(let id):
            report.pageLinks += 1
            return PageLink(target: id, label: label)
        case .web(let url):
            report.webLinks += 1
            return PageLink(.web(url), label: label)
        case .unresolved:
            report.unresolvedLinks += 1
            return nil
        }
    }

    /// Class 14: a text object at (184, 188), its words as the first string,
    /// font name and size after them, and a link target among its strings.
    private func textItem(_ reader: ZNDReader, node: ZNDNode, pageMap: [UUID: UUID]) -> PageItem? {
        let strings = reader.strings(from: node.offset, to: node.end)
        guard let words = strings.first?.text, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        report.textItems += 1
        var fontSize: CGFloat = 28
        for entry in strings.dropFirst() where entry.text.count >= 8 && !entry.text.contains("://")
            && UUID(uuidString: entry.text) == nil {
            // The float after the font-name string is its size.
            let candidate = reader.f32(entry.offset + 4 + (entry.text.utf16.count + 1) * 2 + 2)
            if candidate >= 8, candidate <= 200 { fontSize = candidate }
            break
        }
        var box = TextBox(string: words, fontSize: fontSize)
        box.tint = .ink
        let origin = CGPoint(x: reader.f32(node.offset + 184), y: reader.f32(node.offset + 188))
        let width = min(max(box.naturalWidth(limit: Self.canvas.width), 40),
                        max(Self.canvas.width - origin.x, 40))
        let height = box.height(width: width)
        var item = PageItem(content: .text(box),
                            center: CGPoint(x: origin.x + width / 2, y: origin.y + height / 2),
                            size: CGSize(width: width, height: height))
        if let found = target(in: Array(strings.dropFirst()), pageMap: pageMap) {
            if let attached = link(found, label: words) {
                item.attachedLink = attached
                report.linkedTextItems += 1
            } else if case .unresolved(let address) = found {
                box.string = words + "\n" + address
                item.content = .text(box)
                item.size.height = box.height(width: width)
                item.center.y = origin.y + item.size.height / 2
            }
        }
        return item
    }

    /// Class 23: a polygon link. Point count at +184, points at +192 as
    /// (x, y, 1) float triples; the item is the polygon's bounding box, drawn
    /// as a wash like an imported PDF link.
    private func polygonLinkItem(_ reader: ZNDReader, node: ZNDNode, pageMap: [UUID: UUID]) -> PageItem? {
        report.polygonLinks += 1
        let count = min(max(reader.u32(node.offset + 184), 0), 512)
        var points: [CGPoint] = []
        for k in 0..<count {
            let at = node.offset + 192 + k * 12
            guard at + 8 <= node.end else { break }
            points.append(CGPoint(x: reader.f32(at), y: reader.f32(at + 4)))
        }
        guard let first = points.first else { return nil }
        var rect = CGRect(origin: first, size: .zero)
        for point in points.dropFirst() {
            rect = rect.union(CGRect(origin: point, size: .zero))
        }
        rect.size.width = max(rect.width, 24)
        rect.size.height = max(rect.height, 24)
        let strings = reader.strings(from: node.offset, to: node.end)
        let label = strings.first?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let found = target(in: strings, pageMap: pageMap),
              let destination = link(found, label: label) else {
            if case .unresolved(let address)? = target(in: strings, pageMap: pageMap) {
                let box = TextBox(string: address, fontSize: 20)
                return PageItem(content: .text(box),
                                center: CGPoint(x: rect.midX, y: rect.midY),
                                size: CGSize(width: max(rect.width, 200), height: max(rect.height, 30)))
            }
            return nil
        }
        var item = PageItem(content: .link(destination),
                            center: CGPoint(x: rect.midX, y: rect.midY), size: rect.size)
        item.isPDFLink = true
        item.raw["zndPolygon"] = .array(points.map { .array([.number(Double($0.x)), .number(Double($0.y))]) })
        return item
    }

    /// Class 15 image / class 18 video poster: position at +184/+188, size at
    /// +196/+200, JPEG body inside the node.
    private func imageItem(_ reader: ZNDReader, raw: Data, node: ZNDNode, pageID: UUID,
                           movieFile: String?) async throws -> PageItem? {
        guard let span = reader.jpegSpans(from: node.offset, to: node.end).max(by: { $0.count < $1.count }) else {
            return nil
        }
        let file = try await package.writeAsset(raw.subdata(in: span), ext: "jpg")
        let origin = CGPoint(x: reader.f32(node.offset + 184), y: reader.f32(node.offset + 188))
        var size = CGSize(width: reader.f32(node.offset + 196), height: reader.f32(node.offset + 200))
        if size.width < 24 || size.height < 24 || size.width > Self.canvas.width || size.height > Self.canvas.height {
            size = CGSize(width: 480, height: 360)
        }
        var item = PageItem(content: .image(file: file),
                            center: CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2),
                            size: size)
        if node.cls == 18, let movieFile {
            report.videos += 1
            item.localVideoFile = movieFile
            let source = (try? OwlVideoSource.local(filename: movieFile, title: "ZoomNotes 视频"))
                ?? OwlVideoSource(id: UUID(), title: "ZoomNotes 视频", location: .local(filename: movieFile), customTitle: true)
            videos.sources.append(source)
            item.localVideoSourceID = source.id
            item.localVideoTitle = source.title
            let asset = AVURLAsset(url: package.assetURL(movieFile))
            if let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0 {
                item.localVideoDuration = duration.seconds
            }
            videos.bookmarks.append(OwlVideoBookmark(sourceID: source.id, milliseconds: 0,
                                                     pageID: pageID, label: source.title,
                                                     isVideoPlacement: true))
        } else {
            report.images += 1
        }
        return item
    }

    /// Class 28: a sound object; its body is the next `.snd` CAF file.
    private func soundItem(_ reader: ZNDReader, node: ZNDNode) async -> PageItem? {
        guard !soundFiles.isEmpty else { return nil }
        let file = soundFiles.removeFirst()
        report.sounds += 1
        var duration: TimeInterval = 0
        let asset = AVURLAsset(url: package.assetURL(file))
        if let loaded = try? await asset.load(.duration), loaded.seconds.isFinite, loaded.seconds > 0 {
            duration = loaded.seconds
        }
        var entry = RecordingEntry(id: UUID(), file: file, createdAt: .now, duration: duration)
        entry.title = "ZoomNotes 录音"
        recordings.append(entry)
        let origin = CGPoint(x: reader.f32(node.offset + 184), y: reader.f32(node.offset + 188))
        let label = duration > 0 ? String(format: "录音 %d:%02d", Int(duration) / 60, Int(duration) % 60) : "录音"
        return PageItem(content: .link(.owlRecording(id: entry.id, label: label)),
                        center: CGPoint(x: origin.x + 90, y: origin.y + 22),
                        size: CGSize(width: 180, height: 44))
    }
}
