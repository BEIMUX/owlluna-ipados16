import UIKit
import SwiftUI
import PencilKit
import AVFoundation
import PDFKit
import os

/// Writes a notebook as a PDF: vector backgrounds (templates, the original PDF pages, photos) with the ink
/// on top, clipped to each page. Runs off the main thread and reports progress; cancellable between pages.
enum NotebookExporter {
    private static let signposter = OSSignposter(category: "export")

    /// How a PDF is made: with the paper or without, how finely what can't be drawn as shapes goes in, and whether the words
    /// read from handwriting and pictures lie under them as text. A text export is plain or Markdown.
    struct Options: Sendable, Equatable {
        enum Quality: Sendable, Equatable { case smaller, sharper }

        var paper = true
        var quality = Quality.sharper
        var searchable = true
        var markdown = false
        /// Export area: only inside the paper frame, or everything around it too.
        enum Area: Sendable, Equatable { case pageOnly, everything }
        var area = Area.pageOnly
        /// Highlights as flat shapes that keep one strength where they cross, as the setting was when the export began.
        var evenHighlights = EvenHighlights.isOn

        /// Pixels a point for the inks with a grain and the highlighter.
        var inkScale: CGFloat { quality == .sharper ? 3 : 1.5 }
        /// Photos and scans go in no finer than this, or as they are.
        var pictureLimit: CGFloat? { quality == .sharper ? nil : 1.5 }
    }

    struct Input: Sendable {
        var title: String
        var pages: [NotebookPage]
        var inMemoryInk: [UUID: PKDrawing]
        var package: NotebookPackage
        var recordings: [RecordingEntry] = []
        var videos: OwlVideoLibrary?
        /// The whole notebook when `pages` is some of it, so links and bookmarks keep the numbers their pages have in it.
        var notebook: [NotebookPage]?

        var allPages: [NotebookPage] { notebook ?? pages }
        var numbers: [UUID: Int] { Dictionary(allPages.enumerated().map { ($1.id, $0 + 1) }, uniquingKeysWith: { first, _ in first }) }
    }

    /// The open document, with its unsaved ink, if the notebook is being edited, otherwise its saved pages.
    @MainActor
    static func input(for id: UUID, root: StorageRoot) async throws -> Input {
        if let document = DocumentRegistry.shared.document(for: id) { return Input(document: document) }
        let package = NotebookPackage(root: root, id: id)
        let load = try await package.readManifest()
        let manifest = await PDFImport.linking(load, in: package).manifest
        if let carried = OwlLayers.manifestLayers(in: manifest.extra) {
            OwlLayers.adopt(carried, notebook: id)
        }
        return Input(title: manifest.title, pages: manifest.pages, inMemoryInk: [:], package: package, recordings: manifest.recordings, videos: manifest.owlVideoLibrary)
    }

    /// Streams pages to disk one at a time: each page's ink is read, drawn and released before the next,
    /// so memory stays flat however long the notebook is.
    static func export(_ input: Input, options: Options = Options(), progress: @escaping @Sendable (Double) async -> Void) async throws -> URL {
        let interval = signposter.beginInterval("Export", "\(input.pages.count) pages")
        defer { signposter.endInterval("Export", interval) }
        return try await ExportFolder.make(.export) { directory in
            let url = directory.appending(path: fileName(input.title, extension: "pdf"))
            try Task.checkCancellation()

            try await renderPDF(input, to: url, options: options, progress: progress)
            try Task.checkCancellation()
            await progress(1)
            return url
        }
    }

    /// Vision waits synchronously for its own work. Keep it off Swift's cooperative pool so exports can't
    /// stop the tasks they need to finish, or unrelated work such as saving shelves, on a small pool.
    private static func renderPDF(_ input: Input, to url: URL, options: Options,
                                  progress: @escaping @Sendable (Double) async -> Void) async throws {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
                        try writePDF(input, to: url, options: options, cancelled: cancelled, progress: progress)
                        continuation.resume()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private static func writePDF(_ input: Input, to url: URL, options: Options, cancelled: OSAllocatedUnfairLock<Bool>,
                                 progress: @escaping @Sendable (Double) async -> Void) throws {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: input.title, kCGPDFContextCreator as String: "OwlLuna"]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: input.pages.first?.shownSize ?? PageSize.letter.points), format: format)
        let assets = input.package.assetsDirectory
        let count = Double(max(input.pages.count, 1))
        let outline = outline(for: input.pages, numbers: input.numbers)
        let links = LinkTitles(pages: input.allPages)
        let destinations = ExportLinks(input)
        // UIGraphics writes the notebook's contents first. Web annotations are
        // streamed with it; internal ones are added as direct, real page actions
        // instead of a named destination readers may not resolve.
        var jumps: [(source: Int, box: CGRect, target: UUID)] = []
        try PageRenderer.$pictureLimit.withValue(options.pictureLimit) {
            try renderer.writePDF(to: url) { context in
                if let outline { CGPDFContextSetOutline(context.cgContext, outline as CFDictionary) }
                for (index, page) in input.pages.enumerated() {
                    if cancelled.withLock({ $0 }) { return }
                    autoreleasepool {
                        let unsaved = input.inMemoryInk[page.id]
                        // Hidden layers never reach the file: objects, ink, link
                        // annotations and the searchable text layer all use this copy.
                        let (exported, ink) = input.exportContent(for: page,
                                                                   ink: unsaved ?? savedInk(page, in: input.package))
                        // A whiteboard goes out as one sheet, as large as what is on it.
                        let page = Whiteboard.whole(exported, ink: ink)
                        let bounds = CGRect(origin: .zero, size: page.size)
                        context.beginPage(withBounds: bounds, pageInfo: [:])
                        PageRenderer.drawBackground(page, assets: assets, in: context.cgContext, size: page.size, links: links, paper: options.paper)
                        if page.hasItems {
                            for item in page.items {
                                // Link tabs, links attached to any object, and
                                // sub-page entrances all keep a hotspot.
                                guard let link = destinations.hotspotLink(for: item),
                                      let box = ExportLinks.rect(item, link: link, pageSize: page.size, title: links.title(for: link)) else { continue }
                                let area = CGRect(x: box.minX, y: page.size.height - box.maxY, width: box.width, height: box.height)
                                switch destinations.destination(link) {
                                case .page(let target): jumps.append((index, area, target))
                                case .web(let url): context.setURL(url, for: area)
                                case .video(let source, let mark):
                                    if let url = ExportLinks.webVideo(source, mark: mark) { context.setURL(url, for: area) }
                                // A target outside the exported pages (or a
                                // recording, which a PDF can't carry) degrades
                                // to its drawn appearance with no jump. It must
                                // never fail the whole export or jump to the
                                // first/last page instead; the sheet warns
                                // with `outsideLinkCount`.
                                case .recording, .unavailable: break
                                }
                            }
                        }
                        if options.searchable {
                            PageWords.draw(PageWords.read(page, ink: ink, package: input.package, unsaved: unsaved != nil), in: context.cgContext)
                        }
                        if !ink.strokes.isEmpty {
                            InkVectors.draw(ink, from: page.inkRect, in: context.cgContext, size: page.size, style: inkStyle(for: page, options: options))
                        }
                        PageRenderer.drawOverInk(page, assets: assets, in: context.cgContext, size: page.size)
                    }
                    let fraction = 0.90 * Double(index + 1) / count
                    Task { await progress(fraction) }
                }
            }
        }
        guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
        guard !jumps.isEmpty else { return }
        guard let pdf = PDFDocument(url: url), pdf.pageCount == input.pages.count else { throw ImportError.unreadable }
        let outputIndex = Dictionary(input.pages.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Defence in depth: `destination` already refuses targets outside the
        // exported set, but a jump that somehow points outside it is dropped
        // here too, so one such link can never fail the whole file.
        let keptJumps = jumps.filter { outputIndex[$0.target] != nil && input.pages.indices.contains($0.source) }
        guard !keptJumps.isEmpty else { return }
        for jump in keptJumps {
            guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
            guard let index = outputIndex[jump.target], let targetPage = pdf.page(at: index),
                  let sourcePage = pdf.page(at: jump.source) else { continue }
            let paper = targetPage.bounds(for: .mediaBox)
            let annotation = PDFAnnotation(bounds: jump.box, forType: .link, withProperties: nil)
            let border = PDFBorder()
            border.lineWidth = 0
            annotation.border = border
            annotation.color = .clear
            annotation.action = PDFActionGoTo(destination: PDFDestination(page: targetPage, at: CGPoint(x: paper.minX, y: paper.maxY)))
            sourcePage.addAnnotation(annotation)
        }
        // Never overwrite an open source PDF in place; PDFKit may read lazily
        // while writing. The export folder is discarded if either step fails.
        let linked = url.deletingLastPathComponent().appending(path: "linked-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: linked) }
        guard pdf.write(to: linked), let checked = PDFDocument(url: linked), checked.pageCount == input.pages.count else {
            throw ImportError.unreadable
        }
        // Ensure these annotations survive serialization rather than shipping
        // a file that looks right yet doesn't contain the actual jump actions.
        // Match source position and destination index for all actual jumps.
        let wanted = Dictionary(grouping: keptJumps, by: { $0.source })
        for (source, group) in wanted {
            guard let page = checked.page(at: source) else { throw ImportError.unreadable }
            let actual = page.annotations.compactMap { annotation -> (CGRect, Int)? in
                guard let target = (annotation.destination ?? (annotation.action as? PDFActionGoTo)?.destination)?.page else { return nil }
                return (annotation.bounds, checked.index(for: target))
            }
            guard group.allSatisfy({ jump in
                let index = outputIndex[jump.target]
                return actual.contains { bounds, target in
                    index == target && abs(bounds.minX - jump.box.minX) < 0.5 &&
                        abs(bounds.minY - jump.box.minY) < 0.5 && abs(bounds.width - jump.box.width) < 0.5 &&
                        abs(bounds.height - jump.box.height) < 0.5
                }
            }) else { throw ImportError.unreadable }
        }
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: linked, to: url)
    }

    /// Ink is drawn as it is on its paper; without the paper, as on white.
    static func inkStyle(for page: NotebookPage, options: Options) -> InkVectors.Style {
        let dark = options.paper && page.effectivePaperColor.isDark
        return InkVectors.Style(appearance: options.paper ? page.effectivePaperColor.inkAppearance : .light, multipliesHighlighter: !dark,
                                pictureScale: options.inkScale, evenHighlights: options.evenHighlights)
    }

    /// Under the file system's 255 bytes for a name, with room for the " 2" a copy saved beside it is given.
    static let nameLimit = 240

    /// The title as a file name ending in `number` and `extension`, cut at a whole character to fit `nameLimit`,
    /// counted decomposed as some file systems store it.
    static func fileName(_ title: String, number: String = "", extension ext: String) -> String {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let tail = "\(number).\(ext)", room = nameLimit - bytes(tail)
        var name = "", used = 0
        for character in cleaned {
            let size = bytes(String(character))
            guard used + size <= room else { break }
            name.append(character)
            used += size
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (name.orUntitled) + tail
    }

    private static func bytes(_ text: String) -> Int { text.decomposedStringWithCanonicalMapping.utf8.count }

    /// The " 07" a page's file name ends in, padded to the widest number; nothing for a lone page.
    static func pageNumber(_ index: Int, of count: Int) -> String {
        guard count > 1 else { return "" }
        let number = String(index + 1)
        return " " + String(repeating: "0", count: String(count).count - number.count) + number
    }

    /// Writes each page as a PNG, twice the page's size in points, numbered in page order.
    static func exportImages(_ input: Input, options: Options = Options(), progress: @escaping @Sendable (Double) async -> Void) async throws -> [URL] {
        let interval = signposter.beginInterval("Export", "\(input.pages.count) images")
        defer { signposter.endInterval("Export", interval) }
        return try await ExportFolder.make(.export) { directory in
            let assets = input.package.assetsDirectory, links = LinkTitles(pages: input.allPages)
            let count = Double(max(input.pages.count, 1))
            var urls: [URL] = []
            for (index, page) in input.pages.enumerated() {
                try Task.checkCancellation()
                let url = directory.appending(path: fileName(input.title, number: pageNumber(index, of: input.pages.count), extension: "png"))
                let (exported, ink) = input.exportContent(for: page)
                let data = autoreleasepool {
                    let page = Whiteboard.whole(exported, ink: ink)
                    return PageRenderer.image(of: page, ink: ink, assets: assets, width: page.size.width, scale: Whiteboard.scale(for: page.size, wanted: 2), links: links,
                                              paper: options.paper, evenHighlights: options.evenHighlights).pngData()
                }
                guard let data else { throw ImportError.unreadable }
                try data.write(to: url, options: .atomic)
                urls.append(url)
                await progress(Double(index + 1) / count)
            }
            return urls
        }
    }

    /// Writes each page as an SVG with a shape for every stroke, numbered in page order and titled with the notebook and the page.
    static func exportSVG(_ input: Input, options: Options = Options(), progress: @escaping @Sendable (Double) async -> Void) async throws -> [URL] {
        let interval = signposter.beginInterval("Export", "\(input.pages.count) SVGs")
        defer { signposter.endInterval("Export", interval) }
        return try await ExportFolder.make(.export) { directory in
            let assets = input.package.assetsDirectory, links = LinkTitles(pages: input.allPages), numbers = input.numbers
            let count = Double(max(input.pages.count, 1))
            var urls: [URL] = []
            for (index, page) in input.pages.enumerated() {
                try Task.checkCancellation()
                let url = directory.appending(path: fileName(input.title, number: pageNumber(index, of: input.pages.count), extension: "svg"))
                let title = input.allPages.count == 1 ? input.title : input.title + ", " + page.bookmarkTitle(number: numbers[page.id] ?? index + 1)
                let (exported, ink) = input.exportContent(for: page)
                let data = autoreleasepool { PageSVG.data(for: exported, ink: ink, assets: assets, title: title, options: options, links: links) }
                try data.write(to: url, options: .atomic)
                urls.append(url)
                await progress(Double(index + 1) / count)
            }
            return urls
        }
    }

    /// The words of each page, read first where they haven't been yet: plain text, or Markdown with a heading for the notebook
    /// and one for each page that has words.
    static func exportText(_ input: Input, markdown: Bool, progress: @escaping @Sendable (Double) async -> Void) async throws -> URL {
        try await ExportFolder.make(.export) { directory in
            let url = directory.appending(path: fileName(input.title, extension: markdown ? "md" : "txt"))
            let numbers = input.numbers, count = Double(max(input.pages.count, 1))
            var parts = [markdown ? "# " + input.title : input.title]
            for (index, page) in input.pages.enumerated() {
                try Task.checkCancellation()
                await HandwritingIndexer.shared.index(HandwritingIndexer.Job(package: input.package, pages: [page]))
                let words = StudyGuide.body(ofPageText: await input.package.readText(page.id) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !words.isEmpty { parts.append((markdown ? "## " : "") + page.bookmarkTitle(number: numbers[page.id] ?? index + 1) + "\n\n" + words) }
                await progress(Double(index + 1) / count)
            }
            try Task.checkCancellation()
            try Data((parts.joined(separator: "\n\n") + "\n").utf8).write(to: url, options: .atomic)
            return url
        }
    }

    /// The pages that links on other pages open, so those links still work in the exported PDF.
    static func linkedPages(in pages: [NotebookPage]) -> Set<UUID> {
        let ids = Set(pages.map(\.id))
        var linked = Set<UUID>()
        for page in pages where page.hasItems {
            for item in page.items {
                // Attached links and sub-page entrances count, not just link tabs.
                let target = item.tapLink?.target ?? item.subpageID
                if let target, ids.contains(target) { linked.insert(target) }
            }
        }
        return linked
    }

    /// Bookmarks become the PDF's outline, so they show in any reader's sidebar.
    static func outline(for pages: [NotebookPage], numbers: [UUID: Int] = [:]) -> [String: Any]? {
        let children: [[String: Any]] = pages.enumerated().compactMap { index, page in
            guard page.bookmark != nil else { return nil }
            return [kCGPDFOutlineTitle as String: page.bookmarkTitle(number: numbers[page.id] ?? index + 1), kCGPDFOutlineDestination as String: index + 1]
        }
        return children.isEmpty ? nil : [kCGPDFOutlineChildren as String: children]
    }

    /// Reads a page's saved ink directly: writes are atomic, so reading outside the package actor is safe.
    /// A file that can't be decoded exports as a blank page; the editor sets it aside when the page is opened.
    static func savedInk(_ page: NotebookPage, in package: NotebookPackage) -> PKDrawing {
        guard let data = try? Data(contentsOf: package.inkURL(page.id)) else { return PKDrawing() }
        return (try? NotebookPackage.decodeInk(data)) ?? PKDrawing()
    }
}

extension NotebookExporter.Input {
    /// A page and its ink as exports carry them: master objects included (exclusions
    /// honoured), hidden-layer objects and strokes left out, opacity applied.
    func exportContent(for page: NotebookPage, ink: PKDrawing? = nil) -> (page: NotebookPage, ink: PKDrawing) {
        let exported = OwlLayers.exportPage(page, allPages: allPages, notebook: package.id)
        return (exported, OwlLayers.exportInk(ink ?? self.ink(for: page), page: page, notebook: package.id))
    }

    /// The ink the editor holds for a page, unsaved, or else what is saved.
    func ink(for page: NotebookPage) -> PKDrawing {
        inMemoryInk[page.id] ?? NotebookExporter.savedInk(page, in: package)
    }

    /// `pages` narrows the export to some of the notebook's pages; nil takes them all.
    @MainActor
    init(document: NotebookDocument, pages: [NotebookPage]? = nil) {
        let chosen = pages ?? document.pages
        var inMemory: [UUID: PKDrawing] = [:]
        for page in chosen { if let ink = document.loadedInk(page.id) { inMemory[page.id] = ink } }
        self.init(title: document.title, pages: chosen, inMemoryInk: inMemory, package: document.package, recordings: document.manifest.recordings, videos: document.manifest.owlVideoLibrary,
                  notebook: pages == nil ? nil : document.pages)
    }

    /// The pages `range` of the notebook takes, by their place in it.
    func narrowed(to range: ClosedRange<Int>) -> Self {
        let all = allPages
        let range = range.clamped(to: 0...max(all.count - 1, 0))
        guard !all.isEmpty, range != 0...(all.count - 1) || notebook != nil else { return self }
        var copy = self
        copy.pages = Array(all[range])
        copy.notebook = all
        copy.inMemoryInk = inMemoryInk.filter { id, _ in copy.pages.contains { $0.id == id } }
        return copy
    }
}

