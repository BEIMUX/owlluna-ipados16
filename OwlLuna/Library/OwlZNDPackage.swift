import Foundation
import CoreGraphics
import UIKit
import AVFoundation
import PencilKit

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
/// private object serialization. The document-level 131 stubs name the
/// PDF slots in order. A page references a slot and a zero-based sheet,
/// following the optional variable-length 100 record. A 26 on a page
/// places a template as an object, distinct from a paper background.
/// Known ink layouts are checked against both byte length and point count.
enum OwlZNDPackage {
    /// Whether an unpacked zip is a ZoomNotes document package.
    static func roots(files: [String]) -> [String] {
        let names = Set(files.map { $0.lowercased() })
        return files.compactMap { name -> String? in
            guard (name as NSString).lastPathComponent.lowercased() == "doctoplevel.doctl",
                  !name.hasPrefix("__MACOSX/") else { return nil }
            let prefix = String(name.dropLast("doctoplevel.doctl".count))
            guard names.contains(where: { $0.hasPrefix(prefix.lowercased() + "pages/") && $0.hasSuffix(".pge") }) else { return nil }
            return prefix
        }.sorted()
    }

    static func isPackage(files: [String]) -> Bool { !roots(files: files).isEmpty }
}

/// What a package import recovered, for the report page it appends.
struct OwlZNDReport {
    var pages = 0
    var missingPages = 0
    var repeatedPages = 0
    var repeatedPDFLinks = 0
    var titledPages = 0
    var templatePages = 0
    var templates = 0
    var unreferencedTemplates = 0
    var textItems = 0
    var linkedTextItems = 0
    var polygonLinks = 0
    var pageLinks = 0
    var webLinks = 0
    var missingTargets = 0
    var unresolvedLinks = 0
    var images = 0
    var videos = 0
    var sounds = 0
    var separateVideos = 0
    var separateSounds = 0
    var unreadableMedia = 0
    var unmatchedObjects = 0
    var shapes = 0
    var groups = 0
    var pdfDocuments = 0
    var pdfBackgrounds = 0
    var pdfFailures = 0
    var pdfSubdocumentPages = 0
    var placedTemplates = 0
    var inkStrokes = 0
    var inkPages = 0
    var inkSamples = 0
    var outsideStrokes = 0
    var unknownObjects: [Int: Int] = [:]

    var summary: String {
        let unknown = unknownObjects.isEmpty ? "无"
            : unknownObjects.sorted { $0.key < $1.key }.map { "类 \($0.key) × \($0.value)" }.joined(separator: "、")
        return """
        已按 ZoomNotes 文档包（.znd/.zndpz）的可识别结构导入，请逐项核对。
        原目录中找不到页面文件的条目 \(missingPages) 个，重复标识 \(repeatedPages) 个。请保留原始文件。
        恢复了：\(pages) 页（其中 \(titledPages) 页有标题、\(templatePages) 页带纸张模板背景，共 \(templates) 个模板\(unreferencedTemplates > 0 ? "，另有 \(unreferencedTemplates) 个未被页面引用的模板未导入" : "")）、\(textItems) 个文字对象（\(linkedTextItems) 个带链接）、\(polygonLinks) 个多边形链接、\(pageLinks) 个页内跳转链接、\(webLinks) 个网页链接、\(images) 张图片、\(videos) 个视频、\(sounds) 个录音、\(shapes) 个小形状、\(groups) 个组合\(pdfSubdocumentPages > 0 ? "，内嵌 PDF 子文档 \(pdfSubdocumentPages) 页作为子页面附在第一页下" : "")。
        已读取 \(pdfDocuments) 份 PDF，按原始引用匹配 \(pdfBackgrounds) 个笔记页。底图或文件无法匹配 \(pdfFailures) 处。另有 \(placedTemplates) 个复用图像。
        已生成 \(inkPages) 页手写内容，共 \(inkStrokes) 条轨迹、\(inkSamples) 个采样点。\(outsideStrokes) 条轨迹包含纸外坐标，保留原位置。笔刷、压感和图层叠放可能有差异。
        无法确定对应关系的媒体已独立保留在视频和录音列表中，视频 \(separateVideos) 个，录音 \(separateSounds) 个。未能匹配或显示的媒体位置 \(unmatchedObjects) 个，无法读取的媒体文件 \(unreadableMedia) 个。请对照原件核验，不要删除原件。
        有 \(repeatedPDFLinks) 个 PDF 链接的目标页有多个副本，已保留位置，请编辑链接指定目标页。
        未能定位的链接：\(unresolvedLinks) 个（已保留为文字）。另有 \(missingTargets) 个区域未找到可识别的目标，未生成跳转。
        未识别的对象类：\(unknown)。未识别对象仅在容量限制内保留原始数据，画面上不显示。
        部分手写笔迹可能无法还原，请核对原文件。文字颜色与字体未完全还原（字号与位置按原值），链接形状以其外接矩形为可点区域。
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

    func number64(_ at: Int) -> CGFloat? {
        guard at >= 0, at + 8 <= count else { return nil }
        let bits = UInt64(u32(at)) | (UInt64(u32(at + 4)) << 32)
        let value = Double(bitPattern: bits)
        return value.isFinite && abs(value) < 1_000_000 ? CGFloat(value) : nil
    }

    /// Offsets in the package are not aligned to word boundaries.
    func backgroundReference() -> (slot: Int, sheet: Int)? {
        var at = 87 + u32(81)
        guard at + 12 <= count else { return nil }
        if bytes[at - 1] != 0 {
            guard u32(at) == 100 else { return nil }
            at += 4 + u32(at + 4)
        }
        guard at + 12 <= count, u32(at + 8) == 123 else { return nil }
        let slot = u32(at), sheet = u32(at + 4)
        guard slot != 0xffffffff && sheet != 0xffffffff else { return nil }
        return (slot, sheet)
    }

    /// A stroke contains XY, a time field and pen dynamics for each sample.
    /// Preserve the geometry. The dynamics are not a PencilKit force curve.
    func ink(_ node: ZNDNode) -> PKStroke? {
        let base = node.offset
        let field = node.cls == 10 ? 212 : 208
        guard node.end >= base + field + 14, u32(base + field - 28) == 73,
              u32(base + field - 12) == 73 else { return nil }
        let n = u32(base + field)
        guard (1...100_000).contains(n), node.end - base == field + (node.cls == 10 ? 14 : 6) + n * 28 else { return nil }
        func checked(_ offset: Int) -> CGFloat {
            CGFloat(Float(bitPattern: UInt32(u32(base + offset))))
        }
        let red = checked(61), green = checked(65), blue = checked(69)
        let thickness = checked(73), alpha = checked(127)
        guard [red,green,blue,alpha].allSatisfy({ $0.isFinite && (0...1).contains($0) }),
              thickness.isFinite, thickness > 0, thickness <= 256 else { return nil }
        let pen = PKInk(.pen, color: UIColor(red: red, green: green, blue: blue, alpha: alpha))
        // Preserve sub-point strokes by expanding control space, then applying
        // the reciprocal scale, as in ToolPreset.fineLanded.
        let scale = min(1, max(0.01, thickness / 2))
        let nib = 2 + thickness / (2 * scale)
        let size = CGSize(width: nib, height: nib)
        var points: [PKStrokePoint] = []
        points.reserveCapacity(n)
        var time: TimeInterval = 0
        for j in 0..<n {
            let at = field + 12 + j * 28
            let x = checked(at), y = checked(at + 4)
            guard x.isFinite, y.isFinite, abs(x) < 1_000_000, abs(y) < 1_000_000 else { return nil }
            let elapsed = Double(checked(at + 8))
            if j > 0 { time = elapsed.isFinite && elapsed > time && elapsed < 3600 ? elapsed : time + 0.008 }
            points.append(PKStrokePoint(location: CGPoint(x: x / scale, y: y / scale), timeOffset: time,
                                        size: size, opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2))
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        return PKStroke(ink: pen, path: path, transform: CGAffineTransform(scaleX: scale, y: scale), mask: nil)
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
                if cls > 0, cls < 600, length >= 16, length <= count - (at - 12) - 4, layers < 30 {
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
            guard size >= 0, size <= Int64(count - at - 12) else { break }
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
    private var movieFiles: [String: String] = [:]
    private var soundFiles: [String: String] = [:]
    private var usedMedia: Set<String> = []
    private var movieCount = 0
    private var soundCount = 0

    private func mediaFile(in reader: ZNDReader, node: ZNDNode, movie: Bool) -> String? {
        let files = movie ? movieFiles : soundFiles
        guard !files.isEmpty else { return nil }
        // Single-asset exports sometimes lack a reference in the poster.
        if (movie ? movieCount : soundCount) == 1 { return files.values.first }
        let span = node.offset..<node.end
        let matches = files.compactMap { entry -> String? in
            guard let id = Self.stemID(entry.key) else { return nil }
            let token = id.uuidString
            let candidates: [Data?] = [Data(Self.uuidBytes(id)), Data(token.utf8), Data(token.lowercased().utf8),
                              token.data(using: .utf16LittleEndian), token.lowercased().data(using: .utf16LittleEndian)]
            return candidates.compactMap { $0 }.contains(where: {
                reader.data.range(of: $0, options: [], in: span) != nil
            }) ? entry.value : nil
        }
        return matches.count == 1 ? matches.first : nil
    }
    private struct BackingPDF {
        let file: String
        let document: CGPDFDocument
    }
    private var pdfs: [Int: BackingPDF] = [:]
    private var usedSlots = Set<Int>()
    private var placedFiles: [UUID: String] = [:]
    private var fallbackSize = CGSize(width: 595.276, height: 841.89)
    private var pdfSubdocumentFailed = false
    private var videos = OwlVideoLibrary()

    init(package: NotebookPackage, base: URL, files: [String], progress: PDFImport.Progress? = nil) {
        self.package = package
        self.base = base.standardizedFileURL
        self.files = files
        self.progress = progress
    }

    private func data(_ relative: String) -> Data? {
        try? Data(contentsOf: base.appending(path: relative), options: .mappedIfSafe)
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
        if coverLength >= 4, coverField + 4 + coverLength <= doctl.count,
           doctlData.subdata(in: (coverField + 4)..<(coverField + 8)) == Data([0x89, 0x50, 0x4E, 0x47]) {
            cover = doctlData.subdata(in: (coverField + 4)..<(coverField + 4 + coverLength))
        }
        // Page order: one class-106 stub per page, its UUID at stub+61.
        let directoryNodes = doctl.nodes()
        let order = directoryNodes.filter { $0.cls == 106 }.compactMap { doctl.uuid($0.offset + 61) }
        let pageFiles = files(withExtension: "pge")
        var fileByID: [UUID: String] = [:]
        for relative in pageFiles {
            if let id = Self.stemID(relative) {
                guard fileByID[id] == nil else { throw ZoomNotesImportError.zndUnrecoverable("页面文件标识重复，无法安全匹配") }
                fileByID[id] = relative
            }
        }
        let orderedIDs = order.filter { fileByID[$0] != nil }
        let registered = Set(orderedIDs)
        report.missingPages = order.count - orderedIDs.count
        report.repeatedPages = orderedIDs.count - registered.count
        let restIDs = pageFiles.compactMap(Self.stemID).filter { !registered.contains($0) }
        var seenIDs: Set<UUID> = []
        let pageIDs = (orderedIDs + restIDs).filter { seenIDs.insert($0).inserted }
        guard !pageIDs.isEmpty else { throw ZoomNotesImportError.emptyPackage }
        // Fresh OwlLuna page identities; every link is rewritten through this map.
        var pageMap: [UUID: UUID] = [:]
        for id in pageIDs { pageMap[id] = UUID() }

        // ZIP enumeration is not a page or document order. Preserve missing
        // slots rather than shifting every later page onto the wrong PDF.
        let stubs = directoryNodes.filter { $0.cls == 131 }
        let resources = files(withExtension: "pdfdoc")
        for (slot, stub) in stubs.enumerated() {
            try Task.checkCancellation()
            await Task.yield()
            guard stub.offset + 77 <= stub.end, let key = doctl.uuid(stub.offset + 61),
                  let relative = resources.first(where: { Self.stemID($0) == key }),
                  let raw = data(relative), let span = ZNDReader(raw).pdfSpan() else {
                report.pdfFailures += 1
                continue
            }
            let file = try await package.writeAsset(raw.subdata(in: span), ext: "pdf")
            guard let pdf = CGPDFDocument(package.assetURL(file) as CFURL), pdf.numberOfPages > 0 else {
                report.pdfFailures += 1
                continue
            }
            pdfs[slot] = BackingPDF(file: file, document: pdf)
            report.pdfDocuments += 1
        }
        if resources.count > stubs.count { report.pdfFailures += resources.count - stubs.count }
        // The default paper record lives after the top-level page stubs.
        let lastStub = directoryNodes.last(where: { $0.cls == 106 })?.end ?? 0
        if let offset = doctl.find([100,0,0,0,252,0,0,0], from: lastStub) {
            let w = doctl.f32(offset + 60), h = doctl.f32(offset + 64)
            if (32...32768).contains(w), (32...32768).contains(h) {
                fallbackSize = CGSize(width: w, height: h)
            }
        }

        // A template can also be referenced inside an object, far from the header.

        var templateBackground: [UUID: PageBackground] = [:]
        var referencedTemplates: Set<UUID> = []
        var placedIDs = Set<UUID>()
        var pageHeaders: [Data] = []
        for id in pageIDs {
            try Task.checkCancellation()
            await Task.yield()
            guard let name = fileByID[id], let raw = data(name) else { continue }
            let reader = ZNDReader(raw)
            let nodes = reader.nodes()
            let content = nodes.first(where: { $0.cls == 31 })?.offset ?? 600
            pageHeaders.append(Data(raw.prefix(min(600, content))))
            for node in nodes where node.cls == 26 && node.end - node.offset >= 224 {
                if let key = reader.uuid(node.offset + 208) { placedIDs.insert(key) }
            }
        }
        for relative in files(withExtension: "pdfpge") {
            try Task.checkCancellation()
            await Task.yield()
            guard let id = Self.stemID(relative), let raw = data(relative) else { continue }
            let reader = ZNDReader(raw)
            let marker = Data(Self.uuidBytes(id))
            let isReferenced = pageHeaders.contains { $0.range(of: marker) != nil }
            if placedIDs.contains(id) {
                if let png = reader.pngSpan() {
                    placedFiles[id] = try await package.writeAsset(raw.subdata(in: png), ext: "png")
                } else if let jpg = reader.jpegSpans().max(by: { $0.count < $1.count }) {
                    placedFiles[id] = try await package.writeAsset(raw.subdata(in: jpg), ext: "jpg")
                }
            }
            if !isReferenced && !placedIDs.contains(id) { report.unreferencedTemplates += 1; continue }
            if !isReferenced { referencedTemplates.insert(id); continue }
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

        // Match by the referenced resource, never by ZIP order.
        let movies = files(withExtension: "mvdata"), sounds = files(withExtension: "snd")
        movieCount = movies.count
        soundCount = sounds.count
        for relative in movies {
            try Task.checkCancellation()
            await Task.yield()
            guard let raw = data(relative), let span = ZNDReader(raw).mp4Span() else {
                report.unreadableMedia += 1
                continue
            }
            movieFiles[relative] = try await package.writeAsset(raw.subdata(in: span), ext: "mp4")
        }
        for relative in sounds {
            try Task.checkCancellation()
            await Task.yield()
            guard let raw = data(relative), let span = ZNDReader(raw).cafSpan() else {
                report.unreadableMedia += 1
                continue
            }
            soundFiles[relative] = try await package.writeAsset(raw.subdata(in: span), ext: "caf")
        }

        var pages: [NotebookPage] = []
        for (index, pageID) in pageIDs.enumerated() {
            try Task.checkCancellation()
            await Task.yield()
            guard let relative = fileByID[pageID], let raw = data(relative), let mapped = pageMap[pageID] else {
                throw ZoomNotesImportError.zndUnrecoverable("页面文件无法读取")
            }
            pages.append(try await buildPage(raw, id: mapped, pageMap: pageMap,
                                             templates: templateBackground))
            progress?(Double(index + 1) / Double(pageIDs.count) * 0.9)
        }
        report.pages = pages.count
        for path in movies {
            guard let file = movieFiles[path], !usedMedia.contains(file) else { continue }
            let title = "待核对视频 \(report.separateVideos + 1)"
            videos.sources.append(try OwlVideoSource.local(filename: file, title: title))
            report.separateVideos += 1
        }
        for path in sounds {
            guard let file = soundFiles[path], !usedMedia.contains(file) else { continue }
            var entry = await recording(file)
            entry.title = "待核对录音 \(report.separateSounds + 1)"
            recordings.append(entry)
            report.separateSounds += 1
        }

        // Read links only after the complete source-to-notebook page map
        // exists. Reused sheets must remain separate annotated pages.
        for slot in pdfs.keys.sorted() {
            try Task.checkCancellation()
            await Task.yield()
            guard let source = pdfs[slot] else { continue }
            let file = source.file, url = package.assetURL(file)
            if usedSlots.contains(slot) {
                PDFImport.addLinks(to: &pages, from: url, file: file)
                OwlPDFLinkSupplement.supplement(pages: &pages, pdfURL: url, file: file)
                continue
            }
            // A standalone PDF without a single page reference keeps the
            // older subdocument fallback; never append a used PDF twice.
            guard let first = pages.first,
                  var subpages = try? await PDFImport.pages(in: package, file: file, password: nil, progress: nil),
                  !subpages.isEmpty else {
                pdfSubdocumentFailed = true
                continue
            }
            OwlPDFLinkSupplement.supplement(pages: &subpages, pdfURL: url, file: file)
            for i in subpages.indices {
                subpages[i].owlParentID = first.id
                subpages[i].owlSubTitle = "ZoomNotes 子文档 PDF"
            }
            subpages[0].bookmark = "ZoomNotes 子文档 PDF（\(subpages.count) 页）"
            report.pdfSubdocumentPages += subpages.count
            pages.append(contentsOf: subpages)
        }

        report.repeatedPDFLinks = pages.reduce(0) { total, page in
            total + page.items.filter { $0.link?.repeatedSourcePage != nil }.count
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
                           templates: [UUID: PageBackground]) async throws -> NotebookPage {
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
        var size = (32...32768).contains(paper.width) && (32...32768).contains(paper.height) ? paper : fallbackSize
        if let ref = reader.backgroundReference() {
            if let source = pdfs[ref.slot], ref.sheet < source.document.numberOfPages,
               let sheet = source.document.page(at: ref.sheet + 1) {
                background = .pdf(file: source.file, index: ref.sheet)
                size = PageRenderer.displaySize(of: sheet)
                usedSlots.insert(ref.slot)
                report.pdfBackgrounds += 1
            } else { report.pdfFailures += 1 }
        }
        guard (1...100_000).contains(size.width), (1...100_000).contains(size.height) else {
            throw ZoomNotesImportError.zndUnrecoverable("页面尺寸异常")
        }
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
        var strokes: [PKStroke] = []
        var unknown: [JSONValue] = []
        var unknownBytes = 0
        for (ordinal, node) in nodes.enumerated() {
            if ordinal.isMultiple(of: 128) { try Task.checkCancellation(); await Task.yield() }
            if (node.cls == 10 || node.cls == 12), let stroke = reader.ink(node) {
                strokes.append(stroke)
                report.inkSamples += stroke.path.count
                if stroke.path.contains(where: {
                    let p = $0.location.applying(stroke.transform)
                    return p.x < 0 || p.x > size.width || p.y < 0 || p.y > size.height
                }) { report.outsideStrokes += 1 }
                continue
            }
            if node.cls == 26, node.end - node.offset >= 224, let key = reader.uuid(node.offset + 208),
               let file = placedFiles[key], let x = reader.number64(node.offset + 180),
               let y = reader.number64(node.offset + 188) {
                let w = reader.f32(node.offset + 200), h = reader.f32(node.offset + 204)
                if (0.01...32768).contains(w), (0.01...32768).contains(h) {
                    var item = PageItem(content: .image(file: file), center: CGPoint(x: x, y: y),
                                        size: CGSize(width: w, height: h))
                    item.owlGroupID = groupOf[node.offset]
                    items.append(item)
                    report.placedTemplates += 1
                    continue
                }
            }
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
                                                  movieFile: node.cls == 18 ? mediaFile(in: reader, node: node, movie: true) : nil) {
                    var item = item
                    item.owlGroupID = groupOf[node.offset]
                    items.append(item)
                } else { report.unmatchedObjects += 1 }
            case 28:
                if var item = await soundItem(reader, node: node) {
                    item.owlGroupID = groupOf[node.offset]
                    items.append(item)
                } else { report.unmatchedObjects += 1 }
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
                if node.end - node.offset <= 2_000_000 - unknownBytes {
                    let span = node.offset..<min(node.end, raw.count)
                    unknownBytes += span.count
                    unknown.append(.object(["class": .number(Double(node.cls)),
                                            "data": .string(raw.subdata(in: span).base64EncodedString())]))
                }
            }
        }
        if !strokes.isEmpty {
            let drawing = PKDrawing(strokes: strokes)
            page.inkHash = try await package.stageZoomNotesInk(drawing.dataRepresentation(), pageID: id,
                                                              expectedStrokes: strokes.count)
            report.inkStrokes += strokes.count
            report.inkPages += 1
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
                    if let page = query.first(where: { ["page", "pageid", "pageuuid"].contains($0.name.lowercased()) })?.value,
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
            if candidate >= 3, candidate <= 200 { fontSize = candidate }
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
        if fontSize < 8, let x = reader.number64(node.offset + 83), let y = reader.number64(node.offset + 91),
           let right = reader.number64(node.offset + 99), let bottom = reader.number64(node.offset + 107),
           (1...4096).contains(right - x), (1...4096).contains(bottom - y) {
            item.center = CGPoint(x: (x + right) / 2, y: (y + bottom) / 2)
            item.size = CGSize(width: right - x, height: bottom - y)
        }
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
        guard let first = points.first else { report.missingTargets += 1; return nil }
        var rect = CGRect(origin: first, size: .zero)
        for point in points.dropFirst() {
            rect = rect.union(CGRect(origin: point, size: .zero))
        }
        rect.size.width = max(rect.width, 1)
        rect.size.height = max(rect.height, 1)
        let strings = reader.strings(from: node.offset, to: node.end)
        let label = strings.first?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let found = target(in: strings, pageMap: pageMap) else {
            report.missingTargets += 1
            return nil
        }
        guard let destination = link(found, label: label) else {
            if case .unresolved(let address) = found {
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
    /// +196/+200, length-prefixed JPEG or PNG body.
    private func imageItem(_ reader: ZNDReader, raw: Data, node: ZNDNode, pageID: UUID,
                           movieFile: String?) async throws -> PageItem? {
        let start = node.offset + 208, count = reader.u32(node.offset + 204)
        let file: String
        if count >= 8, start + count <= node.end,
           raw[start..<(start + 4)].elementsEqual([0x89, 0x50, 0x4e, 0x47]) {
            file = try await package.writeAsset(raw.subdata(in: start..<(start + count)), ext: "png")
        } else if count >= 4, start + count <= node.end,
                  raw[start..<(start + 3)].elementsEqual([0xff, 0xd8, 0xff]) {
            file = try await package.writeAsset(raw.subdata(in: start..<(start + count)), ext: "jpg")
        } else if let span = reader.jpegSpans(from: node.offset, to: node.end).max(by: { $0.count < $1.count }) {
            file = try await package.writeAsset(raw.subdata(in: span), ext: "jpg")
        } else { return nil }
        let origin = CGPoint(x: reader.f32(node.offset + 184), y: reader.f32(node.offset + 188))
        var size = CGSize(width: reader.f32(node.offset + 196), height: reader.f32(node.offset + 200))
        if size.width <= 0 || size.height <= 0 || size.width > 32768 || size.height > 32768 {
            size = CGSize(width: 480, height: 360)
        }
        var item = PageItem(content: .image(file: file),
                            center: CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2),
                            size: size)
        if node.cls == 18, let movieFile {
            usedMedia.insert(movieFile)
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
            if node.cls == 18 { report.unmatchedObjects += 1 }
            report.images += 1
        }
        return item
    }

    private func recording(_ file: String) async -> RecordingEntry {
        var duration: TimeInterval = 0
        let asset = AVURLAsset(url: package.assetURL(file))
        if let loaded = try? await asset.load(.duration), loaded.seconds.isFinite, loaded.seconds > 0 {
            duration = loaded.seconds
        }
        var entry = RecordingEntry(id: UUID(), file: file, createdAt: .now, duration: duration)
        entry.title = "ZoomNotes 录音"
        return entry
    }

    private func soundItem(_ reader: ZNDReader, node: ZNDNode) async -> PageItem? {
        guard let file = mediaFile(in: reader, node: node, movie: false) else { return nil }
        usedMedia.insert(file)
        report.sounds += 1
        let entry = await recording(file)
        let duration = entry.duration
        recordings.append(entry)
        let origin = CGPoint(x: reader.f32(node.offset + 184), y: reader.f32(node.offset + 188))
        let label = duration > 0 ? String(format: "录音 %d:%02d", Int(duration) / 60, Int(duration) % 60) : "录音"
        return PageItem(content: .link(.owlRecording(id: entry.id, label: label)),
                        center: CGPoint(x: origin.x + 90, y: origin.y + 22),
                        size: CGSize(width: 180, height: 44))
    }
}
