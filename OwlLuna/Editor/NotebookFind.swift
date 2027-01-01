import Combine
import SwiftUI
import UIKit
import PDFKit
import Vision
import PencilKit

/// Where a match was found, named in the results list (spec G01: every
/// result says which field it came from).
enum FindSource: String, Hashable, Sendable, CaseIterable {
    case typed, pdf, pictureOCR, handwriting, tag, pageTitle, documentName, comment, recording
    var title: String {
        switch self {
        case .typed: "正文"
        case .pdf: "PDF 文字"
        case .pictureOCR: "图片识别"
        case .handwriting: "手写识别"
        case .tag: "标签"
        case .pageTitle: "页标题"
        case .documentName: "文档名"
        case .comment: "批注"
        case .recording: "录音转写"
        }
    }
    var symbol: String {
        switch self {
        case .typed: "character.textbox"
        case .pdf: "doc.richtext"
        case .pictureOCR: "photo"
        case .handwriting: "pencil.and.scribble"
        case .tag: "tag"
        case .pageTitle: "textformat"
        case .documentName: "book.closed"
        case .comment: "text.bubble"
        case .recording: "waveform"
        }
    }
}

/// One place the words being looked for were found: a rectangle on a page,
/// in page points, with its source field and a snippet around the match.
struct FindMatch: Hashable, Sendable, Identifiable {
    let pageID: UUID
    let page: Int
    let rect: CGRect
    var source: FindSource = .typed
    var snippet: String = ""
    var id: String { "\(pageID.uuidString)-\(page)-\(rect.minX)-\(rect.minY)-\(rect.width)-\(rect.height)-\(source.rawValue)" }
}

/// Which pages the editor search covers (spec G01).
enum FindScope: String, CaseIterable, Identifiable, Sendable {
    case page, book, bookWithSubpages
    var id: String { rawValue }
    var title: String {
        switch self {
        case .page: "本页"
        case .book: "全本"
        case .bookWithSubpages: "含子页"
        }
    }
}

/// A line the recogniser read, kept so each new search can ask it where its words are.
struct RecognizedLine: @unchecked Sendable {
    let text: VNRecognizedText
}

/// Where the query is marked on a page, and the text of each source it was looked for in.
struct FindRects: Sendable {
    struct Entry: Sendable, Hashable {
        var rect: CGRect
        var source: FindSource
        var snippet: String = ""
    }
    var texts: [String] = []
    var entries: [Entry] = []
    var rects: [CGRect] { entries.map(\.rect) }

    /// Every term is on the page, each within one source's text.
    func holds(_ search: SearchQuery) -> Bool {
        search.terms.allSatisfy { term in texts.contains { search.contains(term, in: $0) } }
    }

    static func += (found: inout FindRects, more: FindRects) {
        found.texts += more.texts
        found.entries += more.entries
    }

    /// A short window of `text` around `range`, for the results list.
    static func snippet(of text: String, around range: Range<String.Index>) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let hit = flat.range(of: String(text[range]), options: [.caseInsensitive, .diacriticInsensitive]) else {
            return String(flat.prefix(60))
        }
        let lower = flat.index(hit.lowerBound, offsetBy: -24, limitedBy: flat.startIndex) ?? flat.startIndex
        let upper = flat.index(hit.upperBound, offsetBy: 36, limitedBy: flat.endIndex) ?? flat.endIndex
        return (lower > flat.startIndex ? "…" : "") + flat[lower..<upper] + (upper < flat.endIndex ? "…" : "")
    }
}

/// Pieces of text joined by single spaces, each word kept with its place in its piece.
struct FlatText {
    let pieces: [String]
    private(set) var text = ""
    private var words: [(piece: Int, range: Range<String.Index>, start: Int, length: Int)] = []

    init(_ pieces: [String]) {
        self.pieces = pieces
        var count = 0
        for (index, piece) in pieces.enumerated() {
            for word in piece.split(whereSeparator: \.isWhitespace) {
                if count > 0 {
                    text.append(" ")
                    count += 1
                }
                words.append((index, word.startIndex..<word.endIndex, count, word.utf16.count))
                text.append(contentsOf: word)
                count += word.utf16.count
            }
        }
    }

    /// What a range of the text covers of each piece, in order.
    func spans(of range: Range<String.Index>) -> [(piece: Int, range: Range<String.Index>)] {
        let lower = text.utf16.distance(from: text.startIndex, to: range.lowerBound)
        let upper = text.utf16.distance(from: text.startIndex, to: range.upperBound)
        var spans: [(piece: Int, range: Range<String.Index>)] = []
        for word in words where word.start < upper && lower < word.start + word.length {
            let utf16 = pieces[word.piece].utf16
            let from = utf16.index(word.range.lowerBound, offsetBy: max(lower - word.start, 0))
            let to = utf16.index(word.range.lowerBound, offsetBy: min(upper - word.start, word.length))
            if let last = spans.last, last.piece == word.piece {
                spans[spans.count - 1].range = last.range.lowerBound..<to
            } else {
                spans.append((word.piece, from..<to))
            }
        }
        return spans
    }
}

/// Where words are on a page: in what was typed, in a PDF's own text, and in what the recogniser reads of ink, scans and pictures.
enum NotebookFind {
    static func contains(_ text: String, anyOf search: SearchQuery) -> Bool {
        search.terms.contains { search.contains($0, in: text) }
    }

    /// A text box that holds a term is marked whole; presenter notes count toward the page but aren't marked.
    static func typed(_ search: SearchQuery, on page: NotebookPage) -> FindRects {
        var found = FindRects(texts: [SearchQuery.collapsed(page.notes)])
        guard page.hasItems else { return found }
        for item in page.items {
            let raw: String?
            if let box = item.text { raw = box.string }
            else if let table = item.table { raw = table.typedText }
            else if let shape = item.shape { raw = shape.kind.title }
            else if let connector = item.connector, !connector.label.isEmpty { raw = connector.label }
            else { raw = nil }
            guard let raw else { continue }
            let text = SearchQuery.collapsed(raw)
            found.texts.append(text)
            if contains(text, anyOf: search) {
                let range = ranges(of: search, in: text).first
                found.entries.append(.init(rect: item.boundingBox, source: .typed,
                                           snippet: range.map { FindRects.snippet(of: text, around: $0) } ?? String(text.prefix(60))))
            }
        }
        return found
    }

    /// The phrase and word-start terms, or a term anywhere it starts no word; overlaps merged.
    static func ranges(of search: SearchQuery, in text: String) -> [Range<String.Index>] {
        let words = search.highlights(in: text)
        let inside = search.terms.filter { term in !words.contains { text[$0].localizedStandardRange(of: term)?.lowerBound == $0.lowerBound } }
        let ranges = words + inside.flatMap { SearchQuery.ranges(of: $0, in: text) }
        return ranges.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { merged, range in
            if let last = merged.last, range.lowerBound < last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
    }

    /// Vision waits synchronously for its own tasks. Suspend the caller instead of holding a
    /// cooperative worker, which can otherwise stop recognition and unrelated work on small pools.
    static func readInBackground(_ image: UIImage, quickly: Bool = false) async -> [RecognizedLine]? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: read(image, quickly: quickly))
            }
        }
    }

    /// Read quickly, a dense page of print takes a fourteenth of the time, with about nine words in ten as a careful reading has them.
    static func read(_ image: UIImage, quickly: Bool = false, language: String? = OwlRecognition.chosenLanguage) -> [RecognizedLine]? {
        guard let cgImage = image.cgImage else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = quickly ? .fast : .accurate
        request.usesLanguageCorrection = !quickly
        // G01: a chosen language asks the on-device recogniser for that
        // language; nil keeps automatic detection.
        if let language, !language.isEmpty,
           (try? request.supportedRecognitionLanguages())?.contains(language) == true {
            request.recognitionLanguages = [language]
            request.automaticallyDetectsLanguage = false
        } else {
            request.automaticallyDetectsLanguage = true
        }
        do { try VNImageRequestHandler(cgImage: cgImage).perform([request]) } catch { return nil }
        return request.results?.compactMap { $0.topCandidates(1).first.map(RecognizedLine.init) } ?? []
    }

    /// The image the lines were read from filled the page, so their boxes are fractions of it, measured from the bottom.
    static func rects(for search: SearchQuery, in lines: [RecognizedLine], pageSize: CGSize,
                      source: FindSource = .pictureOCR) -> FindRects {
        let flat = FlatText(lines.map(\.text.string))
        var entries: [FindRects.Entry] = []
        for range in ranges(of: search, in: flat.text) {
            let snippet = FindRects.snippet(of: flat.text, around: range)
            for span in flat.spans(of: range) {
                guard let box = try? lines[span.piece].text.boundingBox(for: span.range)?.boundingBox else { continue }
                let rect = CGRect(x: box.minX * pageSize.width, y: (1 - box.maxY) * pageSize.height,
                                  width: box.width * pageSize.width, height: box.height * pageSize.height)
                if !entries.contains(where: { $0.rect == rect }) {
                    entries.append(.init(rect: rect, source: source, snippet: snippet))
                }
            }
        }
        return FindRects(texts: [flat.text], entries: entries)
    }

    static func pdfRects(for search: SearchQuery, on page: PDFPage, pageSize: CGSize) -> FindRects {
        guard let string = page.string else { return FindRects() }
        let toPage = transform(of: page, to: pageSize), flat = FlatText([string])
        var entries: [FindRects.Entry] = []
        for range in ranges(of: search, in: flat.text) {
            let snippet = FindRects.snippet(of: flat.text, around: range)
            for span in flat.spans(of: range) {
                for line in page.selection(for: NSRange(span.range, in: string))?.selectionsByLine() ?? [] {
                    let rect = line.bounds(for: page).applying(toPage).standardized
                    if rect.width > 0, rect.height > 0 {
                        entries.append(.init(rect: rect, source: .pdf, snippet: snippet))
                    }
                }
            }
        }
        return FindRects(texts: [flat.text], entries: entries)
    }

    /// From a PDF page's own space to the page as it is shown: the same turn and flip the page is drawn with.
    static func transform(of page: PDFPage, to size: CGSize) -> CGAffineTransform {
        let box = page.bounds(for: .cropBox)
        let rotation = ((page.rotation % 360) + 360) % 360
        let display = rotation == 90 || rotation == 270 ? CGSize(width: box.height, height: box.width) : box.size
        var transform = CGAffineTransform(translationX: 0, y: size.height)
            .scaledBy(x: size.width / max(display.width, 1), y: -size.height / max(display.height, 1))
        switch rotation {
        case 90: transform = transform.translatedBy(x: 0, y: display.height).rotated(by: -.pi / 2)
        case 180: transform = transform.translatedBy(x: display.width, y: display.height).rotated(by: .pi)
        case 270: transform = transform.translatedBy(x: display.width, y: 0).rotated(by: .pi / 2)
        default: break
        }
        return transform.translatedBy(x: -box.minX, y: -box.minY)
    }

    /// Changes whenever the ink does, without reading every stroke.
    static func fingerprint(_ ink: PKDrawing) -> String {
        "\(ink.strokes.count)|\(ink.bounds)|\(ink.strokes.last?.path.creationDate.timeIntervalSince1970 ?? 0)"
    }

    /// Top to bottom, then left to right, the way the page is read.
    static func inReadingOrder(_ rects: [CGRect]) -> [CGRect] {
        inReadingOrder(rects) { $0 }
    }

    static func inReadingOrder<Item>(_ items: [Item], by rect: (Item) -> CGRect) -> [Item] {
        items.sorted {
            let one = rect($0), other = rect($1)
            return abs(one.midY - other.midY) > min(one.height, other.height) / 2 ? one.midY < other.midY : one.minX < other.minX
        }
    }
}

/// Does the reading off the main thread, and keeps what it has read so the next search of the same page is quick.
actor FindReader {
    private var lines: [String: [RecognizedLine]] = [:]
    private var pdfs: [String: PDFDocument] = [:]

    func inkRects(for search: SearchQuery, page: NotebookPage, ink: PKDrawing, assets: URL) async -> FindRects {
        guard !ink.strokes.isEmpty else { return FindRects() }
        // A whiteboard is read as the part of it that has something on it, and what is found is put back where it lies.
        let piece = Whiteboard.whole(page, ink: ink)
        let key = "ink-\(page.id.uuidString)-\(NotebookFind.fingerprint(ink))" + (piece.cut == nil ? "" : "-\(piece.inkRect)")
        var found = await rects(for: search, key: key, pageSize: piece.size, source: .handwriting) {
            PageRenderer.image(of: piece, ink: ink, assets: assets, width: Whiteboard.readingWidth(for: piece), includeBackground: false)
        }
        guard let cut = piece.cut else { return found }
        found.entries = found.entries.map { entry in
            var entry = entry
            entry.rect = entry.rect.offsetBy(dx: cut.x, dy: cut.y)
            return entry
        }
        return found
    }

    func pictureRects(for search: SearchQuery, file: URL, pageSize: CGSize) async -> FindRects {
        // The stamp is part of the key: a picture replaced under the same
        // name is read again, so a deleted word cannot come back from cache.
        await rects(for: search, key: "picture-\(file.lastPathComponent)-\(Self.stamp(of: file))", pageSize: pageSize) {
            UIImage(contentsOfFile: file.path(percentEncoded: false))
        }
    }

    private static func stamp(of file: URL) -> String {
        let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return "\(values?.fileSize ?? 0)-\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
    }

    /// A placed picture is read as it shows, cropped, and what is found is taken through its turn to where it lies.
    func placedPictureRects(for search: SearchQuery, item: PageItem, assets: URL) async -> FindRects {
        guard let file = item.assetFile, let key = item.readingKey else { return FindRects() }
        var found = await rects(for: search, key: "item-\(key)-\(Self.stamp(of: assets.appending(path: file)))", pageSize: item.size) {
            PageItemRenderer.image(file, assets: assets, crop: item.crop, cached: false).map(UIImage.init(cgImage:))
        }
        found.entries = found.entries.map { entry in
            var entry = entry
            entry.rect = entry.rect.applying(item.placement).standardized
            return entry
        }
        return found
    }

    private func rects(for search: SearchQuery, key: String, pageSize: CGSize,
                       source: FindSource = .pictureOCR, image: () -> UIImage?) async -> FindRects {
        if lines[key] == nil {
            guard let image = image(), let read = await NotebookFind.readInBackground(image) else { return FindRects() }
            if lines.count > 400 { lines.removeAll() }
            lines[key] = read
        }
        return NotebookFind.rects(for: search, in: lines[key] ?? [], pageSize: pageSize, source: source)
    }

    func pdfRects(for search: SearchQuery, file: URL, index: Int, pageSize: CGSize) async -> FindRects {
        let key = file.path(percentEncoded: false)
        if pdfs[key] == nil { pdfs[key] = PDFDocument(url: file) }
        guard let page = pdfs[key]?.page(at: index) else { return FindRects() }
        guard PDFText.isPicture(withText: page.string) else { return NotebookFind.pdfRects(for: search, on: page, pageSize: pageSize) }
        return await rects(for: search, key: "pdf-\(file.lastPathComponent)#\(index)", pageSize: pageSize) { PDFText.picture(of: page) }
    }
}

/// Find in the notebook that is open: what is being looked for, where it was found, and which match is shown.
@MainActor
final class NotebookFinder: ObservableObject {
    @Published private(set) var query = ""
    @Published private(set) var matches: [FindMatch] = []
    @Published private(set) var current: FindMatch?
    @Published private(set) var isSearching = false
    /// 本页 / 全本 / 含子页 (spec G01). 子页 are pages drilled into from a
    /// preview card; 全本 leaves them out, 含子页 searches them too.
    @Published private(set) var scope: FindScope = .bookWithSubpages
    /// Tags the page must carry, combined with the words; empty is no limit.
    @Published private(set) var selectedTags: [String] = []
    /// True: every selected tag must be on the page; false: any one of them.
    @Published private(set) var tagsAll = true
    /// Pages read so far in this search, for the progress line.
    @Published private(set) var searchedPages = 0
    @Published private(set) var totalPages = 0
    /// Pages still being indexed/read in this search (G01 索引进度):
    /// existing results stay visible while this counts down.
    var pendingPages: Int { max(totalPages - searchedPages, 0) }
    var indexProgressText: String {
        isSearching ? "索引中：已查 \(searchedPages)/\(totalPages) 页，待处理 \(pendingPages) 页"
                    : "已查 \(searchedPages)/\(totalPages) 页"
    }
    private let document: NotebookDocument
    private let reader = FindReader()
    private var task: Task<Void, Never>?
    /// Called when the matches or the one being shown change.
    var onChange: (() -> Void)?
    /// The page a search starts from, so the first match shown is the nearest one ahead.
    var startPage: () -> Int = { 0 }
    var delay = Duration.milliseconds(300)

    init(document: NotebookDocument) {
        self.document = document
    }

    var position: Int? { current.flatMap(matches.firstIndex(of:)) }

    func search(_ text: String) {
        task?.cancel()
        query = text
        restart()
    }

    func setScope(_ scope: FindScope) {
        guard scope != self.scope else { return }
        self.scope = scope
        restart()
    }

    func toggleTag(_ tag: String) {
        if let index = selectedTags.firstIndex(where: { Tags.key($0) == Tags.key(tag) }) {
            selectedTags.remove(at: index)
        } else {
            selectedTags.append(tag)
        }
        restart()
    }

    func setTagsAll(_ all: Bool) {
        guard all != tagsAll else { return }
        tagsAll = all
        restart()
    }

    /// Every tag carried by a page of this notebook, for the tag chips.
    var availableTags: [String] { document.manifest.pageTags }

    private func restart() {
        task?.cancel()
        let search = SearchQuery(query)
        // Words, tags, or both: tags alone list the pages carrying them.
        guard !search.isEmpty || !selectedTags.isEmpty else { return reset() }
        isSearching = true
        task = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.run(search)
        }
    }

    /// Jump straight to a result tapped in the list: the canvas brings its
    /// page and rectangle into view and highlights it.
    func select(_ match: FindMatch) {
        guard matches.contains(match) else { return }
        current = match
        onChange?()
        LegacyAccessibility.Announcement(
            "第 \(match.page + 1) 页，\(match.source.title)").post()
    }

    func clear() {
        task?.cancel()
        query = ""
        selectedTags = []
        reset()
    }

    private func reset() {
        matches = []
        current = nil
        isSearching = false
        searchedPages = 0
        totalPages = 0
        onChange?()
    }

    /// When no page has the words, they are looked for again a letter or two off, as handwriting is often misread.
    /// What was read for the first look is kept, so the second is quick.
    private func run(_ search: SearchQuery) async {
        let pages = document.pages
        guard !pages.isEmpty else { return reset() }
        matches = []
        current = nil
        searchedPages = 0
        totalPages = scopedIndices(in: pages).count
        onChange?()
        guard await look(for: search, in: pages) else { return }
        if matches.isEmpty, !search.isEmpty, search.canBeNear {
            searchedPages = 0
            guard await look(for: search.nearly, in: pages) else { return }
        }
        isSearching = false
        let count = matches.count
        LegacyAccessibility.Announcement(count == 0 ? String(localized: "No matches") : String(localized: "\(count) matches")).post()
    }

    /// Page indices the scope covers, in document order.
    private func scopedIndices(in pages: [NotebookPage]) -> [Int] {
        switch scope {
        case .page:
            let start = min(max(startPage(), 0), max(pages.count - 1, 0))
            return pages.indices.contains(start) ? [start] : []
        case .book:
            return pages.indices.filter { pages[$0].owlParentID == nil }
        case .bookWithSubpages:
            return Array(pages.indices)
        }
    }

    /// Whether a page carries the selected tags (the notebook's own tags
    /// count toward 全满足, as in the library's tag rule).
    private func tagsMatch(_ page: NotebookPage) -> Bool {
        guard !selectedTags.isEmpty else { return true }
        let rule = TagRule(tags: selectedTags, match: tagsAll ? .all : .any)
        return rule.lists(page: page.tags, in: document.manifest.library.tags)
    }

    /// Reads from the page being looked at to the end, then from the start, so the nearest match ahead comes first.
    /// False when a newer search took over.
    private func look(for search: SearchQuery, in pages: [NotebookPage]) async -> Bool {
        let scoped = scopedIndices(in: pages)
        let start = min(max(startPage(), 0), max(pages.count - 1, 0))
        // Nearest ahead first, then wrap, within the scope.
        let order = scoped.filter { $0 >= start } + scoped.filter { $0 < start }
        var found: [Int: [FindMatch]] = [:]
        for index in order {
            if Task.isCancelled { return false }
            searchedPages += 1
            guard tagsMatch(pages[index]) else { continue }
            let entries = await entries(for: search, on: pages[index])
            if Task.isCancelled { return false }
            guard !entries.isEmpty else { continue }
            let locked = document.manifest.library.isLocked
            found[index] = entries.map {
                FindMatch(pageID: pages[index].id, page: index, rect: $0.rect, source: $0.source,
                          snippet: locked ? "已锁定，不显示摘要" : $0.snippet)
            }
            matches = found.keys.sorted().flatMap { found[$0] ?? [] }
            if current == nil { current = found[index]?.first }
            onChange?()
        }
        return true
    }

    /// Marks only a page that has every term somewhere on it. With no words
    /// (tags alone), the page itself is the match, marked at its head.
    private func entries(for search: SearchQuery, on page: NotebookPage) async -> [FindRects.Entry] {
        if search.isEmpty {
            let rect = CGRect(x: 24, y: 24, width: min(page.size.width - 48, 320), height: 44)
            return [.init(rect: rect, source: .tag, snippet: Tags.line(page.tags))]
        }
        // Field index (G01): document name, page title/bookmark, tags and
        // presenter notes are searched as their own fields, so a hit says
        // where it came from instead of pretending to be body text.
        var fields = FindRects()
        let head = CGRect(x: 24, y: 24, width: min(page.size.width - 48, 320), height: 44)
        func field(_ text: String, _ source: FindSource) {
            let clean = SearchQuery.collapsed(text)
            guard !clean.isEmpty else { return }
            fields.texts.append(clean)
            if NotebookFind.contains(clean, anyOf: search) {
                fields.entries.append(.init(rect: head, source: source, snippet: clean))
            }
        }
        field(document.title, .documentName)
        field(page.bookmark ?? "", .pageTitle)
        field(Tags.line(page.tags), .tag)
        field(page.notes, .comment)
        let package = document.package, unsaved = document.hasUnsavedInk(page.id)
        // What the page was last read as, while that is still what is on it, says whether it is worth reading again.
        if !unsaved, let text = await package.readText(page.id), text.hasPrefix(HandwritingIndexer.header(for: page)),
           !search.matches(SearchQuery.searchable(text)) {
            // The body index says no, but a field (title/tag/name) may still
            // hold every term on its own.
            return fields.holds(search) ? fields.entries : []
        }
        var found = fields
        found += NotebookFind.typed(search, on: page)
        switch page.background {
        case .pdf(let file, let index) where page.hasPDFText:
            found += await reader.pdfRects(for: search, file: package.assetURL(file), index: index, pageSize: page.size)
        case .image(let file) where page.hasPicture:
            found += await reader.pictureRects(for: search, file: package.assetURL(file), pageSize: page.size)
        default:
            break
        }
        let pictures = page.placedPictures
        // What a picture showed was kept when it was read, and it can't change, so one without any of the words is passed over.
        let read = pictures.isEmpty ? [:] : await package.readPictureText(page.id)
        for item in pictures
        where read[item.readingKey ?? ""].map({ NotebookFind.contains(SearchQuery.searchable($0.joined(separator: "\n")), anyOf: search) }) ?? true {
            found += await reader.placedPictureRects(for: search, item: item, assets: package.assetsDirectory)
        }
        if page.inkHash != nil || unsaved {
            let ink = await document.ink(page.id)
            found += await reader.inkRects(for: search, page: page, ink: ink, assets: package.assetsDirectory)
        }
        return found.holds(search) ? NotebookFind.inReadingOrder(found.entries) { $0.rect } : []
    }

    /// The next match, or the one before; past either end it comes round again.
    func step(_ delta: Int) {
        guard !matches.isEmpty else { return }
        let index = ((position ?? (delta > 0 ? -1 : 0)) + delta + matches.count) % matches.count
        current = matches[index]
        onChange?()
        LegacyAccessibility.Announcement(String(localized: "Match \(index + 1) of \(matches.count), page \(matches[index].page + 1)")).post()
    }
}

// MARK: - G01 recognition: language, low-confidence confirmation, glyph training

/// One recognised line with its alternatives. Lines under the confidence
/// floor are never silently turned into text: the reader confirms or picks
/// a candidate first (spec G01).
struct OwlRecognisedLine: Identifiable, Equatable, Sendable {
    var id = UUID()
    var text: String
    var confidence: Float
    var candidates: [String] = []
    var confirmed = false
    static let floor: Float = 0.55
    var needsConfirmation: Bool { confidence < Self.floor && !confirmed }
}

/// Personal glyph training （字样训练）: corrections the reader taught, kept
/// apart from any original. Applied to every later recognition and to the
/// handwriting index, so a taught word stops being misread everywhere.
enum OwlGlyphTraining {
    private static let key = "owlGlyphTraining"
    static func all(defaults: UserDefaults = .standard) -> [String: String] {
        defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }
    static func teach(wrong: String, right: String, defaults: UserDefaults = .standard) {
        let wrong = wrong.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = right.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wrong.isEmpty, !right.isEmpty, wrong != right else { return }
        var map = all(defaults: defaults); map[wrong] = right
        defaults.set(map, forKey: key)
    }
    static func forget(_ wrong: String, defaults: UserDefaults = .standard) {
        var map = all(defaults: defaults); map[wrong] = nil
        defaults.set(map, forKey: key)
    }
    static func apply(to text: String, defaults: UserDefaults = .standard) -> String {
        var out = text
        for (wrong, right) in all(defaults: defaults).sorted(by: { $0.key.count > $1.key.count }) {
            out = out.replacingOccurrences(of: wrong, with: right)
        }
        return out
    }
}

enum OwlRecognition {
    /// Languages offered for a chosen-language recognition; "" is automatic.
    static let languages: [(code: String, title: String)] = [
        ("", "自动"), ("zh-Hans", "简体中文"), ("zh-Hant", "繁体中文"),
        ("en-US", "英语"), ("ja-JP", "日语"), ("ko-KR", "韩语"),
    ]
    static var chosenLanguage: String {
        get { UserDefaults.standard.string(forKey: "owlRecognitionLanguage") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "owlRecognitionLanguage") }
    }

    /// Recognise an image in the chosen language, keeping candidates and
    /// confidence per line. Nil when the model is unavailable: the original
    /// stays and the caller offers a later retry.
    static func recognise(_ image: UIImage, language: String) async -> [OwlRecognisedLine]? {
        guard let cgImage = image.cgImage else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                if !language.isEmpty,
                   (try? request.supportedRecognitionLanguages())?.contains(language) == true {
                    request.recognitionLanguages = [language]
                    request.automaticallyDetectsLanguage = false
                } else {
                    request.automaticallyDetectsLanguage = true
                }
                do { try VNImageRequestHandler(cgImage: cgImage).perform([request]) }
                catch { continuation.resume(returning: nil); return }
                let lines = (request.results ?? []).compactMap { observation -> OwlRecognisedLine? in
                    let candidates = observation.topCandidates(3)
                    guard let best = candidates.first else { return nil }
                    return OwlRecognisedLine(
                        text: OwlGlyphTraining.apply(to: best.string),
                        confidence: best.confidence,
                        candidates: candidates.map { OwlGlyphTraining.apply(to: $0.string) })
                }
                continuation.resume(returning: lines)
            }
        }
    }

    /// The confirmed text: unconfirmed low-confidence lines are left out
    /// rather than guessed into the notebook.
    static func confirmedText(_ lines: [OwlRecognisedLine]) -> String {
        lines.filter { !$0.needsConfirmation }.map(\.text).joined(separator: "\n")
    }
}

/// Pick a picture's language, confirm doubtful lines, then make a text copy
/// (the original picture/ink is never replaced). Present with the image;
/// `onMakeCopy` receives the confirmed text to place as a new text box.
struct OwlRecognitionPanel: View {
    let image: UIImage
    var onMakeCopy: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var language = OwlRecognition.chosenLanguage
    @State private var lines: [OwlRecognisedLine] = []
    @State private var state = "点「识别文字」开始"
    @State private var training: [String: String] = OwlGlyphTraining.all()
    @State private var teachWrong = ""
    @State private var teachRight = ""

    var body: some View {
        PanelChrome(fill: Color.board, done: { dismiss() }) {
            Text("识别文字")
        } content: {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(spacing: Space.x2) {
                Picker("语言", selection: $language) {
                    ForEach(OwlRecognition.languages, id: \.code) { Text($0.title).tag($0.code) }
                }.pickerStyle(.menu)
                Button("识别文字") { run() }
                    .buttonStyle(.owlLuna(.primary, compact: true))
                    .accessibilityIdentifier("recognition.run")
                Spacer()
                Button("完成") { dismiss() }
            }
            Text(state).font(.footnote).foregroundStyle(Color.textSecondary)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x2) {
                    ForEach($lines) { $line in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: Space.x2) {
                                TextField("识别结果", text: $line.text)
                                    .textFieldStyle(.roundedBorder)
                                Text("\(Int(line.confidence * 100))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(line.needsConfirmation ? Color.red : Color.textSecondary)
                                if line.needsConfirmation {
                                    Button("确认") { line.confirmed = true }
                                        .buttonStyle(.owlLuna(.secondary, compact: true))
                                }
                            }
                            if line.needsConfirmation, line.candidates.count > 1 {
                                HStack(spacing: Space.x2) {
                                    Text("候选").font(.caption).foregroundStyle(Color.textSecondary)
                                    ForEach(line.candidates, id: \.self) { candidate in
                                        Button(candidate) { line.text = candidate; line.confirmed = true }
                                            .buttonStyle(.owlLuna(.secondary, compact: true))
                                    }
                                }
                            }
                        }
                    }
                    Divider()
                    Text("个人字样训练").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    Text("教它把常认错的词改对，之后识别和搜索索引都会用。原稿单独保留，不会被改。")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                    HStack(spacing: Space.x2) {
                        TextField("常认成", text: $teachWrong).textFieldStyle(.roundedBorder)
                        Text("→").foregroundStyle(Color.textSecondary)
                        TextField("应为", text: $teachRight).textFieldStyle(.roundedBorder)
                        Button("记住") {
                            OwlGlyphTraining.teach(wrong: teachWrong, right: teachRight)
                            training = OwlGlyphTraining.all(); teachWrong = ""; teachRight = ""
                        }.buttonStyle(.owlLuna(.secondary, compact: true))
                    }
                    ForEach(training.keys.sorted(), id: \.self) { wrong in
                        HStack {
                            Text("\(wrong) → \(training[wrong] ?? "")").font(.footnote).foregroundStyle(Color.ink)
                            Spacer()
                            Button("删除") { OwlGlyphTraining.forget(wrong); training = OwlGlyphTraining.all() }
                                .font(.footnote)
                        }
                    }
                }
            }
            Button("转成文字副本（保留原图）") {
                let text = OwlRecognition.confirmedText(lines)
                guard !text.isEmpty else { state = "没有已确认的文字：低置信的行先确认或选候选。"; return }
                onMakeCopy(text); dismiss()
            }
            .buttonStyle(.owlLuna(.primary, compact: true))
            .accessibilityIdentifier("recognition.makeCopy")
        }
        .padding(Space.x4)
        .frame(idealWidth: 440, idealHeight: 560)
        }
    }

    private func run() {
        OwlRecognition.chosenLanguage = language
        state = "识别中…"
        Task { @MainActor in
            if let found = await OwlRecognition.recognise(image, language: language) {
                lines = found
                let doubtful = found.filter(\.needsConfirmation).count
                state = found.isEmpty ? "没有识别到文字，原图保留，可换语言重试。"
                    : "共 \(found.count) 行\(doubtful > 0 ? "，其中 \(doubtful) 行把握不大，请确认" : "")。"
            } else {
                state = "识别模型现在不可用，原图保留，稍后可重试。"
            }
        }
    }
}

// MARK: - G02 wiring: text-selection menu, insert-gap entry

/// 选字标注请求 (G02). The edit menu posts this with `kindKey` one of
/// highlight/underline/strikethrough/comment/link. Applying needs the
/// selection's line rects, which live with the canvas: PageStack should
/// observe this and apply with its current TextSelection (or post it back
/// with `selectionKey`/`pageIDKey` filled, which the editor host applies).
enum OwlTextNoteRequest {
    static let note = Notification.Name("owlluna.textNote.request")
    static let kindKey = "kind"
    static let selectionKey = "selection"
    static let pageIDKey = "pageID"
    static let commentKey = "comment"
}

/// Boxes a TextSelection for notification userInfo.
final class OwlTextSelectionBox: NSObject {
    let selection: TextSelection
    init(_ selection: TextSelection) { self.selection = selection }
}

/// 插入空隙手势入口 (G02): arm the drag-boundary gesture. PageStack owns
/// the gesture; it should observe this, let the user drag a boundary on
/// the shown page, then call OwlInsertGap.apply. Until then the numeric
/// panel below is the working entry.
enum OwlGapArmRequest {
    static let note = Notification.Name("owlluna.insertGap.arm")
}

/// Applies a text note/link to a page (G02), shared by the host and any
/// canvas-side presenter. Returns a user-facing result line.
@MainActor
enum OwlTextNoteApply {
    @discardableResult
    static func apply(kind: String, selection: TextSelection, pageID: UUID,
                      session: EditorSession, comment: String = "") -> String {
        guard !session.document.isReadOnly else {
            return String(localized: "只读文档不能加标注")
        }
        guard let index = session.document.index(of: pageID) else {
            return String(localized: "页面已不在文档里")
        }
        if kind == "link" {
            guard let item = OwlTextActions.linkItem(selection, to: PageLink(.page(pageID))) else {
                return String(localized: "没有选中文字，不能加链接")
            }
            session.document.updateItems(onPage: pageID,
                                         actionName: String(localized: "选字链接")) { $0.append(item) }
            session.canvas?.refreshItemViews()
            return String(localized: "已在选字上加链接，点它编辑目标")
        }
        guard let noteKind = OwlPDFNote.Kind(rawValue: kind) else {
            return String(localized: "不认识的标注类型")
        }
        let note = OwlTextActions.note(noteKind, from: selection, comment: comment)
        var page = session.document.pages[index]
        page.owlPDFNotes.append(note)
        session.document.replacePage(page)
        session.canvas?.refreshItemViews()
        return String(localized: "已加\(noteKind.title)标注，导出 PDF 时写回批注")
    }
}

/// 选字菜单 (G02): drop-in for the editor's text bar. Copy/speak/lookup
/// act here; marks post OwlTextNoteRequest with the selection boxed so
/// the host applies them with real line rects.
struct OwlTextSelectionMenu: View {
    @ObservedObject var session: EditorSession
    var selection: TextSelection?
    var pageID: UUID?
    @State private var notice: String?
    @State private var lookup: OwlWordBox?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: Space.x2) {
                menuButton("拷贝", "doc.on.doc") {
                    notice = OwlTextActions.copy(selection)
                }
                menuButton("朗读", "speaker.wave.2") { OwlTextActions.speak(selection) }
                menuButton("停止", "speaker.slash") { OwlTextActions.stopSpeaking() }
                menuButton("查词", "character.book.closed") {
                    if let text = selection?.text, !text.isEmpty {
                        lookup = OwlWordBox(word: text)
                    }
                }
                menuButton("高亮", "highlighter") { post("highlight") }
                menuButton("下划线", "underline") { post("underline") }
                menuButton("删除线", "strikethrough") { post("strikethrough") }
                menuButton("评论", "text.bubble") { post("comment") }
                menuButton("链接", "link") { post("link") }
            }
            if let notice {
                Text(notice).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .sheet(item: $lookup) { box in
            if let controller = OwlTextActions.lookup(TextSelection(text: box.word, lines: [])) {
                OwlControllerBox(controller: controller)
            } else {
                Text("词典里没有这个词").padding()
            }
        }
    }

    private func menuButton(_ title: String, _ symbol: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                Text(title).font(.caption2)
            }
            .frame(minWidth: 52, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(selection == nil || (selection?.text.isEmpty ?? true))
    }

    private func post(_ kind: String) {
        var info: [String: Any] = [OwlTextNoteRequest.kindKey: kind]
        if let selection { info[OwlTextNoteRequest.selectionKey] = OwlTextSelectionBox(selection) }
        if let pageID { info[OwlTextNoteRequest.pageIDKey] = pageID }
        NotificationCenter.default.post(name: OwlTextNoteRequest.note, object: nil, userInfo: info)
    }
}

/// 插入空隙面板 (G02): numeric boundary + delta with a live plan preview;
/// the drag gesture is armed through OwlGapArmRequest for PageStack.
struct OwlInsertGapPanel: View {
    @ObservedObject var session: EditorSession
    var close: () -> Void
    @State private var boundaryY: Double = 0
    @State private var delta: Double = 80
    @State private var allowOverlap = false
    @State private var ink = PKDrawing()
    @State private var loaded = false
    @State private var message: String?

    private var page: NotebookPage? { session.shownPage }

    private var plan: OwlInsertGap.Plan? {
        guard let page, loaded else { return nil }
        return OwlInsertGap.plan(page: page, ink: ink, boundaryY: boundaryY,
                                 delta: delta, notebook: session.document.id,
                                 allowOverlap: allowOverlap)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack {
                Text("插入空隙").font(.headline)
                Spacer()
                Button("完成", action: close)
            }
            if let page {
                Text("分界线以下的对象与墨迹整体移动；PDF 背景和绑在原文上的批注不动。")
                    .font(.footnote).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: Space.x1) {
                    Text("分界线位置 \(Int(boundaryY)) / \(Int(page.size.height))")
                        .font(.subheadline)
                    Slider(value: $boundaryY, in: 0...max(page.size.height, 1))
                }
                Stepper("移动距离 \(Int(delta)) 点（负数压缩）",
                        value: $delta, in: -400...600, step: 10)
                Toggle("压缩时允许重叠", isOn: $allowOverlap)
                if let plan {
                    Text("将移动 \(plan.movedItemIDs.count) 个对象、\(plan.movedStrokes) 笔墨迹"
                         + (plan.applied != plan.requested
                            ? "，实际移动 \(Int(plan.applied)) 点" : ""))
                        .font(.footnote)
                    if !plan.message.isEmpty {
                        Text(plan.message).font(.footnote).foregroundStyle(.orange)
                    }
                }
                if let message {
                    Text(message).font(.footnote.weight(.semibold))
                }
                HStack(spacing: Space.x2) {
                    Button("应用空隙") { apply() }
                        .buttonStyle(.owlLuna(.primary))
                        .disabled(session.document.isReadOnly || delta == 0)
                    Button("在页面上拖分界线") {
                        NotificationCenter.default.post(name: OwlGapArmRequest.note, object: nil)
                        message = String(localized: "已请求页面画布进入拖分界线；若画布未接手，用上面的数值应用")
                    }
                    .buttonStyle(.owlLuna(.secondary))
                }
                if session.document.isReadOnly {
                    Text("只读文档不能插入空隙。").font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("当前没有打开的页面。")
            }
        }
        .padding(Space.x3)
        .frame(idealWidth: 480, maxWidth: 520)
        .task {
            guard let page else { return }
            if boundaryY == 0 {
                let targets = session.owlTargets()?.items ?? []
                boundaryY = Double(targets.map(\.owlBounds.maxY).max() ?? page.size.height / 2)
            }
            ink = await session.document.ink(page.id)
            loaded = true
        }
    }

    private func apply() {
        guard let page else { return }
        Task { @MainActor in
            guard let plan = await OwlInsertGap.apply(document: session.document,
                                                      pageID: page.id,
                                                      boundaryY: boundaryY,
                                                      delta: delta,
                                                      allowOverlap: allowOverlap) else {
                message = String(localized: "没能插入空隙（只读或页面已变化）")
                return
            }
            session.canvas?.refreshItemViews()
            message = plan.message.isEmpty
                ? String(localized: "已移动 \(Int(plan.applied)) 点，一步可撤销")
                : plan.message
            ink = await session.document.ink(page.id)
        }
    }
}
