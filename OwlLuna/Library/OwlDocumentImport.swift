import Foundation
import UIKit
import PDFKit
import CoreText
import WebKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct OwlDocumentError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum OwlDocumentImport {
    static let legacy: Set<String> = ["doc", "ppt", "xls"]
    static let formats = legacy.union(["docx", "pptx", "xlsx", "md", "markdown", "csv", "tsv"])
    static func accepts(_ url: URL) -> Bool { url.isFileURL && formats.contains(url.pathExtension.lowercased()) }
    static func isWord(_ url: URL) -> Bool {
        url.isFileURL && ["docx", "doc"].contains(url.pathExtension.lowercased())
    }

    static let types: [UTType] = {
        let known = formats.sorted().compactMap { UTType(filenameExtension: $0) }
        var seen = Set<String>()
        return (known + wordTypes + [.commaSeparatedText, .tabSeparatedText])
            .filter { seen.insert($0.identifier).inserted }
    }()

    static let wordTypes: [UTType] = {
        // Look up system types once. importedAs: is for types the application
        // declares in UTImportedTypeDeclarations, not these system identifiers.
        var types = ["org.openxmlformats.wordprocessingml.document", "com.microsoft.word.doc"]
            .compactMap { UTType($0) }
        for ext in ["docx", "doc"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) { types.append(type) }
            for type in UTType.types(tag: ext, tagClass: .filenameExtension, conformingTo: .data)
                where !types.contains(type) { types.append(type) }
        }
        return types
    }()

    struct Rendered {
        let pdf: Data
        let titles: [String]
        let notes: String
    }

    private static func read(_ url: URL, kind: String) throws -> [String: String] {
        let length = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard length > 0, length <= 64 * 1024 * 1024 else { throw OwlDocumentError("文档为空或超过 64 MB，请拆分后导入") }
        if kind == "doc" {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            if data.starts(with: [0x50, 0x4b, 3, 4]) { return try read(url, kind: "docx") }
            // Some note exporters write an HTML document under the .doc extension.
            if let prefix = String(data: data.prefix(1024), encoding: .isoLatin1)?.lowercased(),
               prefix.contains("<html") || prefix.contains("<!doctype html") {
                let text = HTMLImportReader.read(data).pages.flatMap(\.blocks).compactMap { block -> String? in
                    switch block {
                    case .text(let value, _), .link(_, let value, _): return value
                    default: return nil
                    }
                }.joined(separator: "\n")
                return ["text": text]
            }
            return ["text": try OwlWordBody.binary(data)]
        }
        if ["md", "markdown", "csv", "tsv"].contains(kind) {
            guard length <= 2_000_000 else { throw OwlDocumentError("文本超过 2 MB，请拆分后导入") }
            let data = try Data(contentsOf: url)
            let utf16 = data.starts(with: [255,254]) || data.starts(with: [254,255])
            guard var text = String(data: data, encoding: utf16 ? .utf16 : .utf8), !text.contains("\0") else {
                throw OwlDocumentError("请将文本保存为 UTF-8 或带字节序标记的 UTF-16")
            }
            if text.first == "\u{feff}" { text.removeFirst() }
            return ["text": text]
        }
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let entries: [String]
        do {
            entries = try ZipArchive.extract(url, to: folder, office: true)
        } catch is CancellationError {
            throw CancellationError()
        } catch ZoomNotesImportError.encryptedZip {
            throw OwlWordBody.Failure.encrypted
        } catch ZoomNotesImportError.zipTooLarge {
            throw OwlDocumentError("解压后的文档过大，请分卷或改用 PDF")
        } catch {
            throw OwlDocumentError("无法读取 Office 结构，请检查格式、加密状态和文件完整性")
        }
        let root = kind == "docx" ? "word/" : kind == "pptx" ? "ppt/" : "xl/"
        var parts: [String: String] = [:], total = 0
        // Read the main story first, so oversized pictures can be represented
        // by placeholders without dropping the rest of a Word notebook.
        let ordered = kind == "docx" ? entries.sorted() : entries
        for name in ordered where name.hasPrefix(root) {
            try Task.checkCancellation()
            let file = folder.appending(path: name), ext = file.pathExtension.lowercased()
            if kind == "docx", !["word/document.xml", "word/_rels/document.xml.rels"].contains(name),
               !name.hasPrefix("word/media/") { continue }
            let media = ["png","jpg","jpeg","gif","webp"].contains(ext)
            guard name.hasSuffix(".xml") || name.hasSuffix(".rels") || (media && name.hasPrefix(root + "media/") && kind != "xlsx") else { continue }
            let data = try Data(contentsOf: file)
            if kind == "docx", media, data.count > 10_000_000 || total + data.count > 24_000_000 { continue }
            total += data.count
            guard total <= 24_000_000, data.count <= 10_000_000 else {
                throw OwlDocumentError("图片或正文超过本机排版上限，请拆分文档或改用 PDF")
            }
            if media {
                let mime = ext == "jpg" ? "jpeg" : ext
                parts[name] = "data:image/\(mime);base64," + data.base64EncodedString()
            } else if let text = String(data: data, encoding: data.starts(with: [255,254]) || data.starts(with: [254,255]) ? .utf16 : .utf8) {
                parts[name] = text
            } else {
                throw OwlDocumentError("Office 内部 XML 编码无法识别")
            }
        }
        return parts
    }

    @MainActor
    static func convert(_ url: URL, title: String, progress: PDFImport.Progress?) async throws -> Rendered {
        let kind = url.pathExtension.lowercased()
        guard accepts(url) else { throw OwlDocumentError("请选择 Word、PPT、Excel、Markdown、CSV 或 TSV 文档") }
        if legacy.contains(kind) && kind != "doc" {
            guard QLPreviewController.canPreview(url as NSURL) else { throw OwlDocumentError("系统无法预览此旧版文件。请另存为新版 Office 或 PDF 后导入") }
            let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 768, height: 1024)).pdfData { context in
                context.beginPage()
                (title as NSString).draw(in: CGRect(x: 50, y: 72, width: 668, height: 128), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 26)])
                let message = "旧版 \(kind.uppercased()) 原件已附在此笔记中。\n\n打开「文档属性」→「预览原件」阅读。\n本页可手写记录。若要逐页批注，请先另存为新版 Office 或 PDF。"
                (message as NSString).draw(in: CGRect(x: 50, y: 220, width: 668, height: 360), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
            }
            return Rendered(pdf: pdf, titles: ["原件与笔记"], notes: "旧版文档仅附原件，未转换正文。")
        }
        let reading = Task.detached(priority: .userInitiated) { try read(url, kind: kind) }
        let parts = try await withTaskCancellationHandler {
            try await reading.value
        } onCancel: { reading.cancel() }
        try Task.checkCancellation()
        progress?(0.12)
        if kind == "doc", let text = parts["text"] {
            return try plainWord(text, progress: progress)
        }
        let format = kind == "doc" ? "docx" : kind
        do {
            return try await layout(parts, kind: format, title: title, progress: progress)
        } catch {
            try Task.checkCancellation()
            guard format == "docx", let body = parts["word/document.xml"] else { throw error }
            // Preserve a readable copy even if WebKit cannot lay out a large
            // table or inline image. The original is retained by both callers.
            let text = try await Task.detached(priority: .userInitiated) { try OwlWordBody.xml(body) }.value
            return try plainWord(text, progress: progress)
        }
    }

    @MainActor
    private static func plainWord(_ text: String, progress: PDFImport.Progress?) throws -> Rendered {
        try Task.checkCancellation()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw OwlWordBody.Failure.invalid }
        guard text.utf16.count <= 2_000_000 else { throw OwlWordBody.Failure.oversized }
        let note = "正文重排版，图片、表格及原始格式请在「文档属性」中查看原件。"
        let string = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 18), .foregroundColor: UIColor.black])
        let framesetter = CTFramesetterCreateWithAttributedString(string)
        let bounds = CGRect(x: 0, y: 0, width: 768, height: 1024)
        let path = CGPath(rect: bounds.insetBy(dx: 48, dy: 58), transform: nil)
        var cursor = 0, titles = [String]()
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            while cursor < string.length && titles.count < 400 && !Task.isCancelled {
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: cursor, length: 0), path, nil)
                let count = CTFrameGetVisibleStringRange(frame).length
                guard count > 0 else { break }
                context.beginPage()
                (note as NSString).draw(at: CGPoint(x: 48, y: 986),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.darkGray])
                let cg = context.cgContext
                cg.saveGState()
                cg.textMatrix = .identity
                cg.translateBy(x: 0, y: bounds.height)
                cg.scaleBy(x: 1, y: -1)
                CTFrameDraw(frame, cg)
                cg.restoreGState()
                titles.append("")
                cursor += count
                progress?(0.15 + 0.65 * Double(cursor) / Double(string.length))
            }
        }
        try Task.checkCancellation()
        guard cursor == string.length, PDFDocument(data: data)?.pageCount == titles.count else { throw OwlWordBody.Failure.oversized }
        return Rendered(pdf: data, titles: titles, notes: note)
    }

    @MainActor
    private static func layout(_ parts: [String:String], kind: String, title: String, progress: PDFImport.Progress?) async throws -> Rendered {
        guard let asset = Bundle.main.url(forResource: "OwlDocumentReader", withExtension: "html") else {
            throw OwlDocumentError("未找到内置的文档排版器")
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let canvas = ["xlsx", "csv", "tsv"].contains(kind) ? CGSize(width: 1056, height: 792)
            : kind == "pptx" ? CGSize(width: 1024, height: 768) : CGSize(width: 768, height: 1024)
        let web = WKWebView(frame: CGRect(origin: .zero, size: canvas), configuration: config)
        defer { web.stopLoading() }
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.loadHTMLString(try String(contentsOf: asset, encoding: .utf8), baseURL: nil)
        var ready = false
        for _ in 0..<120 {
            try await Task.sleep(nanoseconds: 50_000_000)
            if !web.isLoading, let response = try? await web.evaluateJavaScript("typeof prepare === 'function'"),
               response as? Bool == true {
                ready = true
                break
            }
        }
        guard ready else { throw OwlDocumentError("本机排版器启动失败，请重试") }
        @MainActor
        func run(_ script: String, _ args: [String: Any]) async throws -> [String: Any] {
            // 明确接收 WebKit 回调，避免无返回值重载。跨异步边界只传递可发送的数据。
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                web.callAsyncJavaScript(script, arguments: args, in: nil, in: .page) { result in
                    do {
                        let value = try result.get()
                        guard JSONSerialization.isValidJSONObject(value) else {
                            throw OwlDocumentError("文档排版器没有返回有效的页面信息")
                        }
                        continuation.resume(returning: try JSONSerialization.data(withJSONObject: value))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
            try Task.checkCancellation()
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw OwlDocumentError("未能完成文档排版")
            }
            if let message = object["error"] as? String { throw OwlDocumentError(message) }
            return object
        }
        let payload: [String: Any] = ["title": title, "kind": kind, "parts": parts]
        let layout = try await run("return await prepare(payload)", ["payload": payload])
        guard let count = layout["count"] as? Int, (1...400).contains(count),
              let width = layout["width"] as? NSNumber, let height = layout["height"] as? NSNumber else {
            throw OwlDocumentError("没有可读取的文档页")
        }
        let size = CGSize(width: CGFloat(width.doubleValue), height: CGFloat(height.doubleValue))
        web.frame = CGRect(origin: .zero, size: size)
        web.layoutIfNeeded()
        let book = PDFDocument()
        var titles: [String] = [], links: [[[String: Any]]] = []
        var bytes = 0
        for i in 0..<count {
            try Task.checkCancellation()
            let info = try await run("return await showPage(index)", ["index": i])
            titles.append(info["title"] as? String ?? "")
            links.append(info["links"] as? [[String: Any]] ?? [])
            let capture = WKPDFConfiguration()
            capture.rect = web.bounds
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                web.createPDF(configuration: capture) { result in continuation.resume(with: result) }
            }
            bytes += data.count
            guard bytes <= 100_000_000 else { throw OwlDocumentError("转换结果过大，请拆分后导入") }
            guard let single = PDFDocument(data: data), single.pageCount == 1, let page = single.page(at: 0) else {
                throw OwlDocumentError("无法生成第 \(i + 1) 页")
            }
            guard page.bounds(for: .mediaBox).width > 0, page.bounds(for: .mediaBox).height > 0 else {
                throw OwlDocumentError("导入页面尺寸无效")
            }
            single.removePage(at: 0)
            book.insert(page, at: i)
            progress?(0.15 + Double(i + 1) / Double(count) * 0.65)
        }
        for (i, list) in links.enumerated() {
            guard let page = book.page(at: i) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let sx = bounds.width / size.width, sy = bounds.height / size.height
            for link in list {
                func n(_ key: String) -> CGFloat { CGFloat((link[key] as? NSNumber)?.doubleValue ?? 0) }
                let rect = CGRect(x: n("x") * sx, y: bounds.height - (n("y") + n("h")) * sy,
                                  width: n("w") * sx, height: n("h") * sy).intersection(bounds)
                guard !rect.isEmpty else { continue }
                let annotation = PDFAnnotation(bounds: rect, forType: .link, withProperties: nil)
                let border = PDFBorder()
                border.lineWidth = 0
                annotation.border = border
                if let index = link["to"] as? Int, (0..<count).contains(index), let target = book.page(at: index) {
                    annotation.destination = PDFDestination(page: target, at: CGPoint(x: 0, y: target.bounds(for: .mediaBox).maxY))
                } else if let address = link["to"] as? String, let url = URL(string: address),
                          ["https","http","mailto"].contains(url.scheme?.lowercased() ?? "") {
                    annotation.url = url
                } else { continue }
                page.addAnnotation(annotation)
            }
        }
        guard let data = book.dataRepresentation(), PDFDocument(data: data)?.pageCount == count else {
            throw OwlDocumentError("笔记分页未通过完整性检查")
        }
        return Rendered(pdf: data, titles: titles, notes: layout["notes"] as? String ?? "")
    }
}

struct OwlDocumentSourceSection: View {
    @ObservedObject var document: NotebookDocument
    @State private var preview: URL?

    private struct Source: Identifiable {
        let id: String
        let title: String
        let note: String?
    }

    private var sources: [Source] {
        var seen = Set<String>()
        return ([document.manifest.extra] + document.pages.map(\.extra)).compactMap { extra in
            guard let name = extra["owlSourceDocument"]?.stringValue,
                  name == (name as NSString).lastPathComponent,
                  UUID(uuidString: (name as NSString).deletingPathExtension) != nil,
                  OwlDocumentImport.accepts(document.package.assetURL(name)),
                  seen.insert(name).inserted else { return nil }
            return Source(id: name, title: extra["owlSourceName"]?.stringValue ?? name,
                          note: extra["owlSourceNotes"]?.stringValue)
        }
    }

    var body: some View {
        ForEach(sources) { source in
            let file = document.package.assetURL(source.id)
            Section("导入原件") {
                Text(source.title)
                if let note = source.note, !note.isEmpty {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                if QLPreviewController.canPreview(file as NSURL) {
                    Button("预览原件") { preview = file }
                }
                ShareLink(item: file) { Label("导出原件", systemImage: "square.and.arrow.up") }
                Text("手写批注保存在笔记页。原件为导入时的副本，随笔记一起备份和共享。").font(.footnote)
            }
        }
        .quickLookPreview($preview)
    }
}

enum OwlPageFile {
    case pdf, office, image, video, goodNotes, unsupported

    static func classify(_ url: URL) -> Self {
        guard url.isFileURL else { return .unsupported }
        let ext = url.pathExtension.lowercased()
        if ext == "goodnotes" { return .goodNotes }
        if ext == "pdf" { return .pdf }
        if OwlDocumentImport.accepts(url) { return .office }
        if ["mp4", "mov", "m4v"].contains(ext) { return .video }
        if UTType(filenameExtension: ext)?.conforms(to: .image) == true { return .image }
        return .unsupported
    }
}

extension EditorSession {
    /// Coordinate the provider read once. Until the page edit commits, the
    /// only assets we may remove are the fresh UUIDs created by this call.
    @MainActor
    func insertPageFile(_ url: URL, kind: OwlPageFile, pageID: UUID, password: @escaping PDFImport.Password,
                        progress: @escaping PDFImport.Progress) async throws {
        let package = document.package
        @MainActor func position() throws -> Int {
            try Task.checkCancellation()
            guard !document.isReadOnly, !document.isSetAside, let index = document.index(of: pageID) else {
                throw OwlDocumentError("原页面已移除或不可编辑，已取消导入")
            }
            return index
        }
        _ = try position()
        let file = try await package.importAsset(from: url, ext: url.pathExtension.lowercased())
        var staged = [file]
        defer {
            for name in staged { try? FileManager.default.removeItem(at: package.assetURL(name)) }
        }
        try Task.checkCancellation()
        var pages: [NotebookPage]
        switch kind {
        case .image:
            let local = package.assetURL(file)
            let image = try await Task.detached(priority: .userInitiated) {
                try PhotoImport.decoded(local)
            }.value
            try await addPicture(image, onPage: position())
            return // addPicture wrote its own scaled asset
        case .pdf:
            pages = try await PDFImport.pages(in: package, file: file, password: password, progress: progress)
        case .goodNotes:
            let imported = try await OwlGoodNotesImport.pages(source: file, package: package, password: password, progress: progress)
            pages = imported.0
            staged += imported.1
            for index in pages.indices {
                pages[index].extra["owlSourceDocument"] = .string(file)
                pages[index].extra["owlSourceName"] = .string(url.lastPathComponent)
                pages[index].extra["owlSourceNotes"] = .string(OwlGoodNotesImport.note)
            }
        case .office:
            let imported = try await LibraryStore.officePages(source: file, title: url.deletingPathExtension().lastPathComponent,
                                                              in: package, progress: progress)
            staged.append(imported.pdf)
            pages = imported.pages
            for i in pages.indices {
                pages[i].extra["owlSourceDocument"] = .string(file)
                pages[i].extra["owlSourceName"] = .string(url.lastPathComponent)
                pages[i].extra["owlSourceNotes"] = .string(imported.notes)
            }
        default:
            throw ImportError.unreadable
        }
        guard !pages.isEmpty else { throw ImportError.empty }
        insert(pages, at: try position() + 1, actionName: kind == .pdf ? String(localized: "Insert PDF") : "导入文件")
        staged.removeAll()
    }
}
