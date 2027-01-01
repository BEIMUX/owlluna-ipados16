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
        var imageScale: CGFloat = 2
        var fitToPaper = false
        var solidInk = false
        var inkOnly = false
        var tagMarkers = false
        var splitBoards = false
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
        // Master objects may be added after the initial page filtering.
        var excludedLayers: Set<UUID> = []
        var includeObjectLinks = true
        var includeObjectMedia = true
        var includeEntireMediaLibrary = true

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
        do {
            let url = try await ExportFolder.make(.export) { directory in
                let url = directory.appending(path: fileName(input.title, extension: "pdf"))
                try Task.checkCancellation()
                try await renderPDF(input, to: url, options: options, progress: progress)
                try Task.checkCancellation()
                await progress(1)
                return url
            }
            OwlSaveLog.log(kind: "export.pdf",
                           detail: "pages=\(input.pages.count) title=\(input.title)")
            return url
        } catch {
            if !(error is CancellationError) {
                OwlSaveLog.logFailure(kind: "export.pdf", error: error)
            }
            throw error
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

    /// 仅改变输出页。第一个分片沿用原页标识，后续分片仅在本次导出中存在。
    private struct PDFTile {
        let source: NotebookPage
        let rect: CGRect
    }

    private static func pdfSheets(_ source: Input, options: Options,
                                  cancelled: OSAllocatedUnfairLock<Bool>) throws -> (Input, [UUID: PDFTile]) {
        guard options.splitBoards else { return (source, [:]) }
        var input = source
        input.notebook = source.allPages
        input.pages = []
        var tiles: [UUID: PDFTile] = [:]
        for original in source.pages {
            guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
            guard original.isBoard, original.cut == nil else { input.pages.append(original); continue }
            let (page, ink) = source.exportContent(for: original)
            let imported = original.extra["owlGridBoard"]?.boolValue == true
            let sheet = imported ? original.size : original.extent.base
            var bounds = Whiteboard.contentBounds(of: page, ink: ink) ?? .null
            if !options.inkOnly, imported || original.extra["owlExtent"] != nil {
                let anchor = imported ? CGPoint.zero : original.extent.origin
                bounds = bounds.union(CGRect(origin: anchor, size: sheet))
            }
            if bounds.isNull { input.pages.append(original); continue }
            let cells = OwlPageExtent.grid(bounds, sheet: sheet)
            guard !cells.isEmpty else { throw OwlDocumentError("白板拆分超过 100 页，请先关闭网格分页或缩小内容范围。") }
            for (index, rect) in cells.enumerated() {
                var copy = original
                if index > 0 { copy.id = UUID(); copy.bookmark = nil }
                tiles[copy.id] = PDFTile(source: original, rect: rect)
                input.pages.append(copy)
            }
        }
        return (input, tiles)
    }

    private static func drawTags(_ tags: [String], bounds: CGRect, in context: CGContext) {
        guard !tags.isEmpty, bounds.width > 36, bounds.height > 24 else { return }
        let label = Tags.line(tags) as NSString
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let rect = CGRect(x: 8, y: 6, width: bounds.width - 16, height: 16)
        context.saveGState()
        label.draw(in: rect, withAttributes: [.font: UIFont.systemFont(ofSize: 10, weight: .medium),
            .foregroundColor: UIColor.darkGray, .backgroundColor: UIColor.white.withAlphaComponent(0.85),
            .paragraphStyle: style])
        context.restoreGState()
    }

    private static func writePDF(_ source: Input, to url: URL, options: Options, cancelled: OSAllocatedUnfairLock<Bool>,
                                 progress: @escaping @Sendable (Double) async -> Void) throws {
        guard !source.pages.isEmpty else { throw ImportError.empty }
        let (input, tiles) = try pdfSheets(source, options: options, cancelled: cancelled)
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
        var jumps: [(source: Int, box: CGRect, target: UUID, viewport: CGRect?)] = []
        // H02: pages carrying PDF notes to write back, and pages standing
        // on an original PDF whose own links must be preserved.
        var origins: [UUID: CGPoint] = [:]
        var placements: [UUID: OwlPDFPlacement] = [:]
        var notePages: [(index: Int, notes: [OwlPDFNote], size: CGSize)] = []
        var originalPages: [(index: Int, file: String, sourceIndex: Int,
                              size: CGSize, hotspots: [CGRect])] = []
        try PageRenderer.$pictureLimit.withValue(options.pictureLimit) {
            try renderer.writePDF(to: url) { context in
                if let outline { CGPDFContextSetOutline(context.cgContext, outline as CFDictionary) }
                for (index, page) in input.pages.enumerated() {
                    if cancelled.withLock({ $0 }) { return }
                    autoreleasepool {
                        let tile = tiles[page.id]
                        let source = tile?.source ?? page
                        let unsaved = input.inMemoryInk[source.id]
                        // 先过滤图层，再生成页面和识别文字，避免泄露隐藏内容。
                        var (exported, ink) = input.exportContent(for: source,
                                                                   ink: unsaved ?? savedInk(source, in: input.package))
                        exported.id = page.id
                        if options.inkOnly {
                            exported.items = []
                            exported.background = .template(.blank)
                            exported.paperID = nil
                            exported.owlPDFNotes = []
                        }
                        let page = tile.map { Whiteboard.piece(of: exported, in: $0.rect) }
                            ?? Whiteboard.exportPage(exported, ink: ink, includingSurroundings: options.area == .everything)
                        let bounds = CGRect(origin: .zero, size: page.size)
                        let origin = page.cut ?? .zero
                        origins[page.id] = origin
                        let placement = OwlPDFPlacement(content: page.size,
                            fitTo: options.fitToPaper && !exported.isBoard ? exported.size : nil)
                        placements[page.id] = placement
                        context.beginPage(withBounds: CGRect(origin: .zero, size: placement.size), pageInfo: [:])
                        context.cgContext.saveGState()
                        context.cgContext.translateBy(x: placement.offset.x, y: placement.offset.y)
                        context.cgContext.scaleBy(x: placement.scale, y: placement.scale)
                        context.cgContext.clip(to: bounds)
                        // E05: background without objects, then objects and
                        // ink interleaved layer by layer (bottom first), so
                        // a lower layer's ink never covers an upper layer's
                        // objects. Tape keeps its over-ink place at the end.
                        if !options.inkOnly {
                            var paper = page
                            if tile != nil && source.extra["owlGridBoard"]?.boolValue == true {
                                paper.extra["owlGridBoard"] = nil
                            }
                            PageRenderer.drawBackground(paper, assets: assets, in: context.cgContext, size: page.size,
                                                        items: false, links: links, paper: options.paper, originalPaper: exported.size)
                        }
                        drawInterleaved(page: page, original: exported, ink: ink,
                                        notebook: input.package.id, assets: assets,
                                        links: links, options: options, in: context.cgContext)
                        if options.searchable {
                            PageWords.draw(PageWords.read(page, ink: ink, package: input.package, unsaved: unsaved != nil || options.inkOnly || tile != nil || !input.excludedLayers.isEmpty, originalPaper: exported.size), in: context.cgContext)
                        }
                        if options.tagMarkers && !options.inkOnly { drawTags(exported.tags, bounds: bounds, in: context.cgContext) }
                        context.cgContext.restoreGState()
                        var hotspotBoxes: [CGRect] = []
                        if page.hasItems {
                            for item in page.items {
                                // A PDF hotspot can represent only one URL. Never
                                // guess which of several playback times to open.
                                guard let link = destinations.hotspotLink(for: item) else {
                                    let times = destinations.timeTargets(for: item, pageID: page.id)
                                    if times.count == 1, case .video(let source, let mark) = times[0].target,
                                       let url = ExportLinks.webVideo(source, mark: mark),
                                       let box = ExportLinks.visibleBox(item, pageSize: page.size),
                                       let area = ExportLinks.pdfRect(box, crop: bounds) {
                                        context.setURL(url, for: placement.map(area))
                                        hotspotBoxes.append(box)
                                    }
                                    continue
                                }
                                // Link tabs, links attached to any object, and
                                // sub-page entrances all keep a hotspot.
                                guard let box = ExportLinks.rect(item, link: link, pageSize: page.size, title: links.title(for: link)),
                                      // H02: hotspot transform (crop/flip/clip)
                                      // in one tested place.
                                      let area = ExportLinks.pdfRect(box, crop: bounds) else { continue }
                                hotspotBoxes.append(box)
                                switch destinations.destination(link) {
                                case .page(let target):
                                    // Target viewport (normalised region on
                                    // the target page) rides along (H02).
                                    let viewport = item.owlLinkRegion.flatMap { region -> CGRect? in
                                        guard let targetPage = input.allPages.first(where: { $0.id == target })
                                        else { return nil }
                                        return CGRect(x: region.minX * targetPage.size.width,
                                                      y: region.minY * targetPage.size.height,
                                                      width: region.width * targetPage.size.width,
                                                      height: region.height * targetPage.size.height)
                                    }
                                    jumps.append((index, placement.map(area), target, viewport))
                                case .web(let url): context.setURL(url, for: placement.map(area))
                                case .video(let source, let mark):
                                    if let url = ExportLinks.webVideo(source, mark: mark) { context.setURL(url, for: placement.map(area)) }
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
                        if !exported.owlPDFNotes.isEmpty {
                            let shifted = exported.owlPDFNotes.map { source in
                                var note = source
                                note.lines = source.lines.map { placement.map($0.offsetBy(dx: -origin.x, dy: -origin.y)) }
                                return note
                            }
                            notePages.append((index, shifted, placement.size))
                        }
                        // After import the editable items own the links. Reading
                        // the PDF again would undo a deletion, move or hidden layer.
                        if input.includeObjectLinks, page.paperID == nil, !exported.hasPDFLinksRead,
                           case .pdf(let file, let sourceIndex) = exported.background {
                            originalPages.append((index, file, sourceIndex, page.size, hotspotBoxes))
                        }
                    }
                    let fraction = 0.90 * Double(index + 1) / count
                    Task { await progress(fraction) }
                }
            }
        }
        guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
        // H02 post-pass runs when there is anything to add: internal
        // jumps, written-back PDF notes, or original-PDF links.
        guard !jumps.isEmpty || !notePages.isEmpty || !originalPages.isEmpty else { return }
        guard let pdf = PDFDocument(url: url), pdf.pageCount == input.pages.count else { throw ImportError.unreadable }
        let outputIndex = Dictionary(input.pages.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Defence in depth: `destination` already refuses targets outside the
        // exported set, but a jump that somehow points outside it is dropped
        // here too, so one such link can never fail the whole file.
        let keptJumps = jumps.filter { outputIndex[$0.target] != nil && input.pages.indices.contains($0.source) }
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
            // H02: land on the saved viewport when the link carries one.
            let cut = origins[jump.target] ?? .zero
            let viewport = jump.viewport.map { box in
                let shifted = box.offsetBy(dx: -cut.x, dy: -cut.y)
                return placements[jump.target]?.map(shifted) ?? shifted
            }
            let point = ExportLinks.pdfDestinationPoint(viewport: viewport,
                                                        targetPageSize: paper.size)
            annotation.action = PDFActionGoTo(destination: PDFDestination(page: targetPage, at: point))
            sourcePage.addAnnotation(annotation)
        }
        // H02 批注写回： highlight/underline/strikethrough/comment notes
        // become real PDF annotations with quad points and excerpt text.
        for entry in notePages {
            guard let outputPage = pdf.page(at: entry.index) else { continue }
            PDFMarks.writeBack(entry.notes, onto: outputPage, pageSize: entry.size)
        }
        // H02 原 PDF 链接全保留： every link annotation on the source
        // page (hidden/named ones included) is carried over, deduped
        // against hotspots already drawn from imported link items.
        var sourceDocuments: [String: PDFDocument] = [:]
        var originalTargets: [String: OwlPDFPageMap] = [:]
        var checkedJumps = keptJumps
        for entry in originalPages {
            guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
            guard let outputPage = pdf.page(at: entry.index) else { continue }
            if originalTargets[entry.file] == nil {
                originalTargets[entry.file] = OwlPDFPageMap(pages: input.allPages, file: entry.file)
            }
            let source: PDFDocument?
            if let cached = sourceDocuments[entry.file] {
                source = cached
            } else {
                source = PDFDocument(url: assets.appending(path: entry.file))
                if let source { sourceDocuments[entry.file] = source }
            }
            guard let source, let sourcePage = source.page(at: entry.sourceIndex) else { continue }
            let sheet = input.pages[entry.index]
            let cut = origins[sheet.id] ?? .zero
            let toPage = NotebookFind.transform(of: sourcePage, to: sheet.size)
            for link in ExportLinks.originalLinks(on: sourcePage) {
                let box = link.bounds.applying(toPage).standardized.offsetBy(dx: -cut.x, dy: -cut.y)
                guard box.width > 0, box.height > 0 else { continue }
                let duplicate = entry.hotspots.contains {
                    abs($0.minX - box.minX) < 2 && abs($0.minY - box.minY) < 2
                        && abs($0.width - box.width) < 2 && abs($0.height - box.height) < 2
                }
                guard !duplicate,
                      let area = ExportLinks.pdfRect(box, crop: CGRect(origin: .zero, size: entry.size))
                else { continue }
                let annotation = PDFAnnotation(bounds: placements[sheet.id]?.map(area) ?? area, forType: .link, withProperties: nil)
                let border = PDFBorder()
                border.lineWidth = 0
                annotation.border = border
                annotation.color = .clear
                if let url = link.url {
                    annotation.action = PDFActionURL(url: url)
                } else if let targetIndex = link.targetIndex,
                          let mapping = originalTargets[entry.file],
                          case .page(let id) = mapping.resolve(targetIndex, from: entry.sourceIndex, pageID: sheet.id),
                          let offset = outputIndex[id], let targetPage = pdf.page(at: offset) {
                    checkedJumps.append((entry.index, area, id, nil))
                    let point = ExportLinks.pdfDestinationPoint(
                        viewport: nil, targetPageSize: targetPage.bounds(for: .mediaBox).size)
                    annotation.action = PDFActionGoTo(
                        destination: PDFDestination(page: targetPage, at: point))
                } else {
                    continue
                }
                outputPage.addAnnotation(annotation)
            }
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
        let wanted = Dictionary(grouping: checkedJumps, by: { $0.source })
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

    /// Objects and ink interleaved by layer (E05 墨迹对象交错）, bottom
    /// layer first: each layer's objects, then that layer's strokes.
    /// Page-detached definitions order the page (E05 页面独立层）.
    /// Study tape still goes over all ink, as it does on the page.
    private static func drawInterleaved(page: NotebookPage, original: NotebookPage,
                                        ink: PKDrawing, notebook: UUID, assets: URL,
                                        links: LinkTitles, options: Options,
                                        in ctx: CGContext) {
        let layers = OwlLayers.layers(forPage: original, notebook: notebook)
        let items = page.hasItems ? page.items : []
        let map = OwlLayers.inkLayerMap(of: original)
        func layerID(tagged: String?) -> UUID? {
            OwlLayerLogic.resolve(tagged: tagged, in: layers)?.id
        }
        let onDark = options.paper && page.isDark(night: false)
        var drawnItems = Set<UUID>()
        var drawnStrokes = Set<Int>()
        for layer in layers.reversed() {
            let subset = items.filter { layerID(tagged: $0.raw["layer"]?.stringValue) == layer.id }
            if !subset.isEmpty {
                PageItemRenderer.draw(subset, pageSize: page.size, assets: assets, in: ctx,
                                      size: page.size, onDark: onDark, links: links)
                drawnItems.formUnion(subset.map(\.id))
            }
            let strokes = ink.strokes.enumerated().filter {
                layerID(tagged: map[OwlLayers.strokeKey($0.element)]) == layer.id
            }
            if !strokes.isEmpty {
                InkVectors.draw(PKDrawing(strokes: strokes.map(\.element)),
                                from: page.inkRect, in: ctx, size: page.size,
                                style: inkStyle(for: page, options: options))
                drawnStrokes.formUnion(strokes.map(\.offset))
            }
        }
        // Anything whose layer no longer resolves still goes out, on top
        // of the interleaved stack rather than vanishing.
        let restItems = items.filter { !drawnItems.contains($0.id) }
        if !restItems.isEmpty {
            PageItemRenderer.draw(restItems, pageSize: page.size, assets: assets, in: ctx,
                                  size: page.size, onDark: onDark, links: links)
        }
        let restStrokes = ink.strokes.enumerated().filter { !drawnStrokes.contains($0.offset) }
        if !restStrokes.isEmpty {
            InkVectors.draw(PKDrawing(strokes: restStrokes.map(\.element)),
                            from: page.inkRect, in: ctx, size: page.size,
                            style: inkStyle(for: page, options: options))
        }
        PageRenderer.drawOverInk(page, assets: assets, in: ctx, size: page.size)
    }

    /// Ink is drawn as it is on its paper; without the paper, as on white.
    static func inkStyle(for page: NotebookPage, options: Options) -> InkVectors.Style {
        let dark = options.paper && !options.inkOnly && page.effectivePaperColor.isDark
        return InkVectors.Style(appearance: options.paper && !options.inkOnly ? page.effectivePaperColor.inkAppearance : .light, multipliesHighlighter: !dark,
                                pictureScale: options.inkScale, evenHighlights: options.evenHighlights, solidInk: options.solidInk)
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
                    let page = Whiteboard.exportPage(exported, ink: ink, includingSurroundings: options.area == .everything)
                    return PageRenderer.image(of: page, ink: ink, assets: assets, width: page.size.width, scale: Whiteboard.scale(for: page.size, wanted: options.imageScale), links: links,
                                              paper: options.paper, evenHighlights: options.evenHighlights, originalPaper: exported.size).pngData()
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
        var exported = OwlLayers.exportPage(page, allPages: allPages, notebook: package.id)
        var drawing = ink ?? self.ink(for: page)
        if !excludedLayers.isEmpty {
            let layers = OwlLayers.layers(forPage: page, notebook: package.id)
            func allowed(_ tag: String?) -> Bool {
                guard let layer = OwlLayerLogic.resolve(tagged: tag, in: layers) else { return true }
                return !excludedLayers.contains(layer.id)
            }
            exported.items = exported.items.filter { allowed($0.raw["layer"]?.stringValue) }
            let map = OwlLayers.inkLayerMap(of: page)
            drawing = PKDrawing(strokes: drawing.strokes.filter { allowed(map[OwlLayers.strokeKey($0)]) })
        }
        return (exported, OwlLayers.exportInk(drawing, page: page, notebook: package.id))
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
        // Keep loaded ink for every page in the notebook so E06 subdocument
        // expansion can pull in child pages without losing unsaved handwriting.
        for page in document.pages { if let ink = document.loadedInk(page.id) { inMemory[page.id] = ink } }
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
        return copy
    }
}

