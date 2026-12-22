import UIKit
import PDFKit

private final class MarkedPDF: @unchecked Sendable {
    let document: PDFDocument
    let lock = NSLock()

    init(_ document: PDFDocument) { self.document = document }
}

/// What another app left on a PDF's pages: highlights, comments, shapes, stamps and filled-in forms. Links aren't drawn:
/// an imported PDF's links are items on its pages. Thread-safe.
enum PDFMarks {
    /// Where a page's marks are read from: its file, by whichever thread draws, or a page already open on this one.
    enum Source {
        case file(URL, index: Int)
        case page(PDFPage)
    }

    private static let documents = LRUCache<MarkedPDF>(capacity: 4)
    private static let undrawn: Set<String> = ["Link", "Popup"]
    /// Hidden or NoView.
    private static let unseen: CGPDFInteger = 2 | 32

    /// Each annotation's subtype and flags, read from the page's own dictionary.
    static func annotations(of page: CGPDFPage) -> [(subtype: String, flags: CGPDFInteger)] {
        guard let dictionary = page.dictionary else { return [] }
        var list: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &list), let list else { return [] }
        return (0..<CGPDFArrayGetCount(list)).compactMap { index in
            var annotation: CGPDFDictionaryRef?
            var subtype: UnsafePointer<CChar>?
            guard CGPDFArrayGetDictionary(list, index, &annotation), let annotation,
                  CGPDFDictionaryGetName(annotation, "Subtype", &subtype), let subtype else { return nil }
            var flags: CGPDFInteger = 0
            _ = CGPDFDictionaryGetInteger(annotation, "F", &flags)
            return (String(cString: subtype), flags)
        }
    }

    /// Whether a page has marks to draw, so a page with none never opens PDFKit.
    static func has(_ page: CGPDFPage) -> Bool {
        annotations(of: page).contains { !undrawn.contains($0.subtype) && $0.flags & unseen == 0 }
    }

    /// Draws the marks in a context that runs up the page as it is shown, clipped to it.
    static func draw(_ source: Source, in ctx: CGContext) {
        switch source {
        case .page(let page):
            draw(page, in: ctx)
        case .file(let url, let index):
            guard let marked = documents.value(url.path(percentEncoded: false), create: { PDFDocument(url: url).map(MarkedPDF.init) }) else { return }
            marked.lock.withLock {
                guard let page = marked.document.page(at: index) else { return }
                draw(page, in: ctx)
            }
        }
    }

    private static func draw(_ page: PDFPage, in ctx: CGContext) {
        let shown = page.transform(for: .cropBox), reach = ctx.boundingBoxOfClipPath
        for annotation in page.annotations where annotation.shouldDisplay && !undrawn.contains(annotation.type ?? "") {
            // Some marks reach a little past their bounds: a note's icon, a thick border.
            guard annotation.bounds.applying(shown).insetBy(dx: -24, dy: -24).intersects(reach) else { continue }
            ctx.saveGState()
            annotation.draw(with: .cropBox, in: ctx)
            ctx.restoreGState()
        }
    }
}

extension NotebookPage {
    /// Whether the links of its PDF page have been read onto it, so they come once and one taken off stays off.
    var hasPDFLinksRead: Bool {
        get { extra["pdfLinks"]?.boolValue == true }
        set { extra["pdfLinks"] = newValue ? .bool(true) : nil }
    }

    /// An imported PDF page whose links haven't been read yet. Your own paper has none.
    var needsPDFLinks: Bool {
        guard case .pdf = background, paperID == nil else { return false }
        return !hasPDFLinksRead
    }
}

extension PageItem {
    /// A link the imported PDF had: it lies over the words it was on and shows as a wash, not a tab.
    var isPDFLink: Bool {
        get { raw["pdf"]?.boolValue == true }
        set { raw["pdf"] = newValue ? .bool(true) : nil }
    }
}

extension PageLink {
    /// A PDF link whose target page was not imported (B03 选页: source
    /// page 3 linking to the unselected source page 2). Kept on the page
    /// and marked, instead of dropped or left pointing at a page that
    /// does not exist; following it says the target is missing.
    private static let duplicateHost = "owl-repeated-page.invalid"

    static func repeatedPage(_ number: Int, label: String = "") -> PageLink {
        let note = "原 PDF 第 \(number) 页有多个副本，请重新指定目标页"
        return PageLink(.web(URL(string: "https://\(duplicateHost)/\(number)")!),
                        label: label.isEmpty ? note : "\(label)（\(note)）")
    }

    var repeatedSourcePage: Int? {
        guard case .web(let url) = destination, url.host?.lowercased() == Self.duplicateHost else { return nil }
        return Int(url.lastPathComponent)
    }

    static let owlMissingHost = "owl-missing-page.invalid"

    static func owlMissingPage(sourcePage: Int, label: String) -> PageLink {
        let note = String(localized: "目标缺失：原第 \(sourcePage) 页未导入")
        return PageLink(.web(URL(string: "https://\(owlMissingHost)/\(sourcePage)")!),
                        label: label.isEmpty ? note : "\(label)（\(note)）")
    }

    /// The 1-based source page this link meant to open, when that page
    /// was not imported.
    var owlMissingSourcePage: Int? {
        guard case .web(let url) = destination, url.host?.lowercased() == Self.owlMissingHost else { return nil }
        return Int(url.lastPathComponent)
    }
}

extension OwlPDFPageMap {
    init(pages: [NotebookPage], file: String) {
        self.init()
        for page in pages where page.paperID == nil {
            if case .pdf(file, let index) = page.background { add(page.id, sheet: index) }
        }
    }
}

extension PDFImport {
    /// Adds the links of the PDF at `url`, kept as `file`, to those of `pages` standing on it that haven't had them read.
    /// A link to another page of the PDF requires a unique target among `pages` standing on that page — with a selected-pages
    /// import that is the target's new position (source 1 -> 3 becomes new 1 -> new 2). A link to a page of the
    /// PDF that isn't among `pages` is kept marked as a missing target (B03); one to anything but a web address
    /// or a page of this PDF is left out. They go behind what is on the page already.
    static func addLinks(to pages: inout [NotebookPage], from url: URL, file: String, progress: Progress? = nil) {
        let shown = OwlPDFPageMap(pages: pages, file: file)
        let document = CGPDFDocument(url as CFURL)
        var kit: PDFDocument?
        for position in pages.indices {
            report(position, of: pages.count, to: progress)
            guard pages[position].needsPDFLinks, case .pdf(file, let index) = pages[position].background else { continue }
            guard let sheet = document?.page(at: index + 1) else { continue }
            guard PDFMarks.annotations(of: sheet).contains(where: { $0.subtype == "Link" }) else {
                pages[position].hasPDFLinksRead = true
                continue
            }
            if kit == nil { kit = PDFDocument(url: url) }
            guard let kit, let page = kit.page(at: index) else { continue }
            let display = PageRenderer.displaySize(of: sheet), size = pages[position].size
            guard display.width > 0, display.height > 0 else { continue }
            let toPage = page.transform(for: .cropBox)
                .concatenating(CGAffineTransform(a: size.width / display.width, b: 0, c: 0, d: -size.height / display.height, tx: 0, ty: size.height))
            // A link annotation is kept even when it is hidden: ZoomNotes' polygon links are often
            // invisible on the page (no fill, no border, sometimes the Hidden flag), and dropping them
            // would lose the navigation the export was made for. Identical repeats — a hidden copy
            // under a shown one — come in once.
            var seen: Set<String> = []
            let sourceID = pages[position].id
            let links = page.annotations.compactMap { annotation -> PageItem? in
                guard annotation.type == "Link", let link = link(of: annotation, in: kit, shown: shown, source: index, id: sourceID) else { return nil }
                let area = annotation.bounds.applying(toPage).intersection(CGRect(origin: .zero, size: size))
                guard !area.isNull, area.width >= 1, area.height >= 1 else { return nil }
                let key = "\(Int(area.minX.rounded()))/\(Int(area.minY.rounded()))/\(Int(area.width.rounded()))/\(Int(area.height.rounded()))/\(link.destination)"
                guard seen.insert(key).inserted else { return nil }
                let label = annotation.contents?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let placed = link.owlMissingSourcePage.map { PageLink.owlMissingPage(sourcePage: $0, label: label) }
                    ?? link.repeatedSourcePage.map { PageLink.repeatedPage($0, label: label) }
                    ?? PageLink(link.destination, label: label)
                var item = PageItem(content: .link(placed),
                                    center: CGPoint(x: area.midX, y: area.midY), size: area.size)
                item.isPDFLink = true
                return item
            }
            if !links.isEmpty { pages[position].items = links + pages[position].items }
            pages[position].hasPDFLinksRead = true
        }
    }

    private static func link(of link: PDFAnnotation, in document: PDFDocument, shown: OwlPDFPageMap, source: Int, id: UUID) -> PageLink? {
        if let url = (link.action as? PDFActionURL)?.url, let web = webDestination(url) { return PageLink(web) }
        // A link into another file: a web address still opens; a file on disk isn't in this notebook.
        if let url = (link.action as? PDFActionRemoteGoTo)?.url, let web = webDestination(url) { return PageLink(web) }
        guard let page = (link.destination ?? (link.action as? PDFActionGoTo)?.destination)?.page, page.document === document else { return nil }
        let sourceIndex = document.index(for: page)
        guard (0..<document.pageCount).contains(sourceIndex) else { return nil }
        switch shown.resolve(sourceIndex, from: source, pageID: id) {
        case .page(let target): return PageLink(.page(target))
        case .ambiguous: return PageLink.repeatedPage(sourceIndex + 1)
        case .missing: break
        }
        // The target page exists in the PDF but was not imported (选页
        // left it out): keep the link, marked with where it meant to go.
        return PageLink.owlMissingPage(sourcePage: sourceIndex + 1, label: "")
    }

    /// A web address, or a mail/phone address a ZoomNotes link may carry.
    private static func webDestination(_ url: URL) -> PageLink.Destination? {
        if let web = WebAddress.url(from: url.absoluteString) { return .web(web) }
        guard let scheme = url.scheme?.lowercased(), ["mailto", "tel", "sms"].contains(scheme) else { return nil }
        return .web(url)
    }

    /// The PDF's outline as page bookmarks, first entry per page: a ZoomNotes document's headings and
    /// bookmarks arrive in the outline, and stay navigable. Pages already bookmarked keep theirs.
    static func addOutline(to pages: inout [NotebookPage], from url: URL, file: String) {
        guard let document = PDFDocument(url: url), let root = document.outlineRoot else { return }
        var shown: [Int: Int] = [:]
        for (position, page) in pages.enumerated() where page.paperID == nil {
            if case .pdf(file, let index) = page.background, shown[index] == nil { shown[index] = position }
        }
        func walk(_ outline: PDFOutline) {
            if let label = outline.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty,
               let page = (outline.destination ?? (outline.action as? PDFActionGoTo)?.destination)?.page,
               page.document === document, let position = shown[document.index(for: page)],
               pages[position].bookmark == nil {
                pages[position].bookmark = label
            }
            for index in 0..<outline.numberOfChildren {
                if let child = outline.child(at: index) { walk(child) }
            }
        }
        walk(root)
    }

    /// The pages of a notebook opened from before links were read on import, with them read now. Only once: each page
    /// is marked as read, links or none.
    static func linking(_ load: ManifestLoad, in package: NotebookPackage) async -> ManifestLoad {
        guard load.manifest.pages.contains(where: \.needsPDFLinks) else { return load }
        return await Task.detached(priority: .userInitiated) {
            var load = load, pages = load.manifest.pages
            var files: [String] = []
            for page in pages where page.needsPDFLinks {
                if case .pdf(let file, _) = page.background, !files.contains(file) { files.append(file) }
            }
            for file in files { addLinks(to: &pages, from: package.assetURL(file), file: file) }
            if pages != load.manifest.pages {
                load.manifest.pages = pages
                if !load.isReadOnly { load.needsSave = true }
            }
            return load
        }.value
    }
}

extension PDFMarks {
    /// Write reader-made marks back as real PDF annotations (spec G02):
    /// highlight/underline/strikethrough with quad points per line, and
    /// comment notes carrying excerpt + comment, so an external reader can
    /// select/edit them instead of only seeing baked pixels. `pageSize` is
    /// the notebook page the marks were made on; coordinates flip to PDF
    /// space (and honour the page rotation via the same transform search
    /// uses, inverted).
    static func writeBack(_ notes: [OwlPDFNote], onto page: PDFPage, pageSize: CGSize) {
        let toPDF = NotebookFind.transform(of: page, to: pageSize).inverted()
        for note in notes {
            let color = UIColor(red: CGFloat((note.tint >> 16) & 0xFF) / 255,
                                green: CGFloat((note.tint >> 8) & 0xFF) / 255,
                                blue: CGFloat(note.tint & 0xFF) / 255, alpha: 1)
            let subtype: PDFAnnotationSubtype
            switch note.kind {
            case .highlight: subtype = .highlight
            case .underline: subtype = .underline
            case .strikethrough: subtype = .strikeOut
            case .comment: subtype = .text
            }
            for line in note.lines {
                let box = line.applying(toPDF).standardized
                guard box.width > 0, box.height > 0 else { continue }
                let annotation = PDFAnnotation(bounds: box, forType: subtype, withProperties: nil)
                annotation.color = color
                annotation.contents = note.comment.isEmpty ? note.excerpt
                    : "\(note.excerpt)\n\(note.comment)"
                if note.kind != .comment {
                    // Quad points: top-left, top-right, bottom-left, bottom-right.
                    annotation.quadrilateralPoints = [
                        NSValue(cgPoint: CGPoint(x: 0, y: box.height)),
                        NSValue(cgPoint: CGPoint(x: box.width, y: box.height)),
                        NSValue(cgPoint: CGPoint(x: 0, y: 0)),
                        NSValue(cgPoint: CGPoint(x: box.width, y: 0)),
                    ]
                }
                page.addAnnotation(annotation)
            }
        }
    }

    /// Whether a PDF forbids copying its text (permissions), so the UI can
    /// say why instead of faking an empty clipboard.
    static func copyRestricted(_ document: PDFDocument) -> Bool {
        document.isLocked || !document.allowsCopying
    }
}
