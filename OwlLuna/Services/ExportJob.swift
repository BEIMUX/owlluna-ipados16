import Combine
import UIKit
import PencilKit
import os

@MainActor
final class ExportJob: Identifiable, ObservableObject {
    enum State: Equatable { case choosing, running, finished([URL]), failed(String), cancelled }
    /// One PDF, a PNG or an SVG for every page, a film of one page being written, the words as text, or the
    /// notebooks whole in a file OwlLuna brings in.
    enum Format: Sendable { case pdf, html, images, svg, timelapse, text, notebook }
    /// The PDF zipped with the notebook's recordings, once that has been asked for.
    enum Bundle: Equatable { case making, made(URL), failed(String) }

    let id = UUID()
    @Published private(set) var format: Format
    @Published var target = OwlExportTarget.share
    @Published var outputName = ""
    @Published private(set) var scope = OwlExportScope.all
    @Published private(set) var annotatedIndices: [Int] = []
    private var beforeVideo: OwlExportSelectionSnapshot?
    // A job owns an immutable source revision while the sheet is choosing.
    // Don't decode every page's layer definitions on every filename keystroke.
    private(set) lazy var exportLayers: [OwlLayer] = {
        guard let input = inputs.first, inputs.count == 1 else { return [] }
        var seen = Set<UUID>()
        var result: [OwlLayer] = []
        for page in input.allPages {
            for layer in OwlLayers.layers(forPage: page, notebook: input.package.id)
                where layer.visible && seen.insert(layer.id).inserted { result.append(layer) }
        }
        return result
    }()
    var suggestedName: String { inputs.first?.title.orUntitled ?? "笔记" }
    var supportsNativeFile: Bool { file != nil && inputs.count == 1 }

    func enableNotebookFile(store: LibraryStore, id: UUID) {
        guard inputs.count == 1, inputs[0].package.id == id, !isSeveral else { return }
        file = { try await store.makeNotebookFile(of: [id], progress: $0) }
    }

    func chooseFormat(_ value: Format) {
        guard value != format, state == .choosing, !isSeveral, inputs.count == 1,
              value != .notebook || supportsNativeFile else { return }
        estimateTask?.cancel()
        outsideCountTask?.cancel()
        outsideLinkCount = 0
        htmlEstimate = nil
        htmlChoice = .ask
        canShareLibrary = false
        extra.shareEntireMediaLibrary = false
        if format == .timelapse, let previous = beforeVideo {
            scope = previous.scope
            range = previous.range
            selectedIndices = Set(previous.order.picked)
            pageOrder = previous.order
            beforeVideo = nil
        }
        format = value
        extra.excludedLayers = []
        options.fitToPaper = false
        options.inkOnly = false
        if value == .timelapse {
            beforeVideo = OwlExportSelectionSnapshot(scope: scope, range: range, order: pageOrder)
            if currentPage != nil { setScope(.current) }
            else { selectPages([selectedIndices.min() ?? 0]) }
        }
        if target == .print && value != .pdf && value != .images { target = .share }
        recordingCount = value == .pdf ? inputs[0].recordings.count : 0
        notebookCount = value == .notebook ? 1 : 0
        scheduleOutsideLinkCount()
    }

    func setScope(_ value: OwlExportScope) {
        guard state == .choosing else { return }
        scope = value
        if value == .annotated, let input = inputs.first {
            annotatedIndices = input.allPages.indices.filter { i in
                let page = input.allPages[i]
                let ink = input.inMemoryInk[page.id].map { !$0.strokes.isEmpty } ?? (page.inkHash != nil)
                return ink || (page.hasItems && !page.items.isEmpty) || !page.owlPDFNotes.isEmpty
            }
        }
        if value != .selected { selectedIndices = [] }
        switch value {
        case .current: if let i = currentPage { range = i...i }
        case .all: range = 0...max(0, pages.count - 1)
        case .selected, .annotated: break
        }
        scheduleOutsideLinkCount()
    }

    func selectPages(_ indices: Set<Int>) {
        scope = .selected
        selectedIndices = indices
    }

    var outputIndices: [Int] {
        let effective: OwlExportScope = selectedIndices.isEmpty ? scope : .selected
        if effective == .all && range != 0...max(0, pages.count - 1) {
            return range.filter { pages.indices.contains($0) }
        }
        return effective.indices(count: pages.count, current: currentPage,
                                 picked: pageOrder.indices(inTapOrder: useTapOrder), annotated: annotatedIndices)
    }

    /// The first page's width over its height, for showing a film of it.
    let shape: CGFloat
    /// Locked notebooks left out of an export of several, because nobody unlocked them.
    let skipped: Int
    @Published private(set) var progress: Double = 0
    @Published private(set) var state: State
    @Published var options = NotebookExporter.Options() {
        didSet { if options.area != oldValue.area { scheduleOutsideLinkCount() } }
    }
    /// The pages chosen, by their place in the notebook. Only an export of one notebook chooses.
    @Published var range: ClosedRange<Int> {
        didSet { scheduleOutsideLinkCount() }
    }
    /// Non-contiguous page selection (spec H01 选 2、4 页）; empty means the
    /// continuous range above is used.
    private var pageOrder = OwlExportPageOrder()
    @Published var selectedIndices: Set<Int> = [] {
        didSet {
            pageOrder.update(selectedIndices)
            scheduleOutsideLinkCount()
        }
    }
    @Published var useTapOrder = false {
        didSet { scheduleOutsideLinkCount() }
    }
    /// Scope beyond pages: current viewport / selection rectangle, in page
    /// points of `currentPage`. Nil exports whole pages.
    @Published var scopeRect: CGRect? {
        didSet { if oldValue != scopeRect { scheduleOutsideLinkCount() } }
    }
    @Published var extra = OwlExportOptions() {
        didSet { if oldValue != extra { scheduleOutsideLinkCount() } }
    }
    @Published var htmlChoice: NotebookHTML.OverBudget = .ask
    @Published private(set) var htmlEstimate: NotebookHTML.Estimate?
    @Published private(set) var canShareLibrary = false
    private var estimateTask: Task<Void, Never>?
    /// Frozen revision stamp taken when generation starts (spec H01 执行）:
    /// writing during export never enters this file; the next export's
    /// stamp differs.
    private(set) var frozenRevision: String = ""
    /// Links on the pages being exported that point at a page outside the
    /// export. They degrade to no jump (never a wrong page, never a failed
    /// file); the sheet warns with this count before and after generating.
    @Published private(set) var outsideLinkCount = 0
    private var outsideCountTask: Task<Void, Never>?
    /// The page open in the editor when the export was asked for.
    let currentPage: Int?
    /// It asked what to export before it started.
    let asks: Bool
    /// The recordings that can go with a single notebook's PDF; none for any other export.
    private(set) var recordingCount: Int
    @Published private(set) var includesRecordings = false
    @Published private(set) var bundle: Bundle?
    /// How many notebooks a file of notebooks holds.
    private(set) var notebookCount: Int
    private var file: (@MainActor (@escaping LibraryBackup.Report) async throws -> URL)?
    private var inputs: [NotebookExporter.Input]
    private let refresh: (@MainActor () async -> NotebookExporter.Input?)?
    private var task: Task<Void, Never>?
    private var withRecordings: NotebookExporter.Input?
    private var bundling: Task<Void, Never>?

    /// `pages` narrows the export to some of the notebook's pages. `choosing` asks first which of them: all, or with `thisPage`
    /// the page `current`, which it can always come back to.
    convenience init(document: NotebookDocument, format: Format = .pdf, pages: [NotebookPage]? = nil, choosing: Bool = false, current: Int? = nil,
                     thisPage: Bool = false) {
        let input = NotebookExporter.Input(document: document, pages: pages)
        let ids = Set(input.pages.map(\.id))
        // Words are read from what is saved, so the text waits for the editor's ink to be written.
        var refresh: (@MainActor () async -> NotebookExporter.Input?)?
        if format == .text || choosing {
            refresh = { [weak document] () async -> NotebookExporter.Input? in
                guard let document else { return nil }
                _ = await document.flush()
                let kept: [NotebookPage]? = pages == nil ? nil : document.pages.filter { ids.contains($0.id) }
                return NotebookExporter.Input(document: document, pages: kept)
            }
        }
        self.init(inputs: [input], format: format, choosing: choosing, current: current, thisPage: thisPage, refresh: refresh)
    }

    /// Exports from the library: the open document, with its unsaved ink, if the notebook is being edited, otherwise the saved pages.
    static func forNotebook(_ id: UUID, root: StorageRoot, format: Format = .pdf, choosing: Bool = false) async throws -> ExportJob {
        if format == .text, let document = DocumentRegistry.shared.document(for: id) { _ = await document.flush() }
        return ExportJob(inputs: [try await NotebookExporter.input(for: id, root: root)], format: format, choosing: choosing)
    }

    /// A PDF of each notebook. Locked ones go in once whoever is holding the iPad has shown it is theirs, asked once
    /// for all of them; otherwise they are left out, and the sheet says so.
    static func pdfs(of records: [NotebookRecord], root: StorageRoot, choosing: Bool = false) async throws -> ExportJob {
        let ids = await unlocked(records)
        var inputs: [NotebookExporter.Input] = []
        for id in ids { inputs.append(try await NotebookExporter.input(for: id, root: root)) }
        return ExportJob(inputs: inputs, skipped: records.count - ids.count, choosing: choosing)
    }

    /// The notebooks whole in one file, to bring into OwlLuna on another device. Locked ones are asked for as `pdfs` asks.
    static func notebookFile(of records: [NotebookRecord], store: LibraryStore) async -> ExportJob {
        let ids = await unlocked(records)
        return ExportJob(notebooks: ids.count, skipped: records.count - ids.count) { try await store.makeNotebookFile(of: ids, progress: $0) }
    }

    /// The notebooks that can leave: all of them, or without the locked ones when nobody unlocked those.
    private static func unlocked(_ records: [NotebookRecord]) async -> [UUID] {
        let locked = records.filter(\.isLocked)
        guard !locked.isEmpty else { return records.map(\.id) }
        let lock = NotebookLock.shared
        let reason = locked.count == 1 ? String(localized: "Export “\(locked[0].title)”") : String(localized: "Export \(locked.count) locked notebooks")
        let unlocked = lock.isAvailable ? await lock.confirm(reason) : false
        return unlocked ? records.map(\.id) : records.filter { !$0.isLocked }.map(\.id)
    }

    /// A file of `count` notebooks that `file` writes, started at once.
    init(notebooks count: Int, skipped: Int = 0, file: @escaping @MainActor (@escaping LibraryBackup.Report) async throws -> URL) {
        format = .notebook
        self.skipped = skipped
        inputs = []
        refresh = nil
        notebookCount = count
        self.file = file
        currentPage = nil
        range = 0...0
        state = count > 0 ? .running : .finished([])
        asks = false
        recordingCount = 0
        shape = 0.77
        if count > 0 { writeFile() }
    }

    convenience init(input: NotebookExporter.Input, format: Format = .pdf) {
        self.init(inputs: [input], format: format)
    }

    /// Each notebook is written in turn into a folder of its own. Unless `choosing`, it starts at once.
    init(inputs: [NotebookExporter.Input], format: Format = .pdf, skipped: Int = 0, choosing: Bool = false, current: Int? = nil, thisPage: Bool = false,
         refresh: (@MainActor () async -> NotebookExporter.Input?)? = nil) {
        self.format = format
        self.skipped = skipped
        self.inputs = inputs
        self.refresh = refresh
        notebookCount = 0
        file = nil
        let count = inputs.count == 1 ? inputs[0].allPages.count : 0
        currentPage = current.map { min(max($0, 0), max(count - 1, 0)) }
        range = thisPage ? currentPage.map { $0...$0 } ?? 0...0 : 0...max(count - 1, 0)
        state = choosing ? .choosing : .running
        asks = choosing
        recordingCount = format == .pdf && inputs.count == 1 && skipped == 0 ? inputs[0].recordings.count : 0
        shape = inputs.first?.pages.first.map { $0.size.width / max($0.size.height, 1) } ?? 0.77
        if thisPage, currentPage != nil { scope = .current }
        refreshOutsideLinkCount()
        if !choosing { run() }
    }

    var readyToStart: Bool {
        if format == .notebook { return file != nil }
        if inputs.isEmpty { return false }
        if state == .choosing, inputs.count == 1 {
            let all = inputs[0].allPages
            let chosen = outputIndices
            if format == .timelapse && chosen.count != 1 { return false }
            guard chosen.contains(where: { extra.includeSubpages || all[$0].owlParentID == nil }) else { return false }
        }
        guard format == .html, inputs.count == 1 else { return true }
        guard let htmlEstimate else { return false }
        return !htmlEstimate.overBudget || htmlChoice != .ask
    }

    private func narrowedSelection(_ input: NotebookExporter.Input) -> NotebookExporter.Input {
        guard state == .choosing else { return input }
        if inputs.count != 1 { return input }
        if selectedIndices.isEmpty && (scope == .all || scope == .current) {
            return input.narrowed(to: range)
        }
        return input.narrowed(toIndices: outputIndices)
    }

    private func selection(_ input: NotebookExporter.Input) -> NotebookExporter.Input {
        guard state == .choosing else { return input }
        let narrowed = narrowedSelection(input)
        var filters = extra
        filters.scopeRect = scopeRect
        return filters.applied(to: narrowed)
    }

    var isSeveral: Bool { max(inputs.count, notebookCount) + skipped > 1 }

    /// Export preview (spec H01 范围 / E06 未展开与超限提示): output pages in order,
    /// objects outside the paper, hidden layers excluded, affected links, and subdoc state.
    var preview: OwlExportPreview {
        guard inputs.count == 1 else {
            return OwlExportPreview(outputPages: inputs.reduce(0) { $0 + $1.pages.count },
                                    outsideObjects: 0, hiddenLayers: 0, affectedLinks: outsideLinkCount,
                                    order: [])
        }
        let narrowed = narrowedSelection(inputs[0])
        let plan = extra.subdocumentPlan(for: narrowed)
        let input = selection(inputs[0])
        let numbers = input.numbers
        var outside = 0
        for page in input.pages where page.hasItems {
            let frame = CGRect(origin: .zero, size: page.size)
            outside += page.items.count { !$0.boundingBox.intersects(frame) }
        }
        let hidden = OwlLayers.layers(notebook: input.package.id).count { !$0.visible }
        return OwlExportPreview(outputPages: input.pages.count, outsideObjects: outside,
                                hiddenLayers: hidden, affectedLinks: outsideLinkCount,
                                order: input.pages.map { numbers[$0.id] ?? 0 },
                                unexpandedSubdocs: plan.unexpandedSubdocCount,
                                unexpandedSubpages: plan.unexpandedPageCount,
                                omittedSubdocuments: plan.omitted)
    }

    /// The notebook's pages, when one notebook is being exported.
    var pages: [NotebookPage] { inputs.count == 1 ? inputs[0].allPages : [] }
    var package: NotebookPackage? { inputs.count == 1 ? inputs[0].package : nil }
    var choosesPages: Bool { inputs.count == 1 && pages.count > 1 }

    /// Goes ahead with what was chosen.
    func start() {
        guard state == .choosing, readyToStart else { return }
        outsideCountTask?.cancel()
        estimateTask?.cancel()
        if format == .notebook {
            state = .running
            writeFile()
            return
        }
        if format == .timelapse { extra.expandSubdocuments = false }
        if target == .print { extra.imagesToFolder = false }
        inputs = inputs.map { selection($0) }
        if inputs.count == 1 {
            inputs[0].title = OwlExportNaming.title(outputName, fallback: inputs[0].title)
        }
        frozenRevision = OwlExportOptions.revision(of: inputs)
        options.evenHighlights = EvenHighlights.isOn
        state = .running
        refreshOutsideLinkCount()
        run()
    }

    /// Recounts after the chosen range settles: dragging a range end fires
    /// continuously, and counting walks the chosen pages' objects.
    private func scheduleOutsideLinkCount() {
        guard state == .choosing, format == .pdf || format == .html else { return }
        estimateTask?.cancel()
        if format == .html {
            htmlEstimate = nil
            htmlChoice = .ask
        }
        outsideCountTask?.cancel()
        outsideCountTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            self?.refreshOutsideLinkCount()
        }
    }

    private func refreshOutsideLinkCount() {
        guard format == .pdf || format == .html, inputs.count == 1 else {
            outsideLinkCount = 0
            return
        }
        let input = selection(inputs[0])
        let area = options.area
        if format == .html && state == .choosing {
            canShareLibrary = NotebookHTML.canIncludeLibrary(input, area: area)
                && scopeRect == nil && extra.includeSubpages && extra.includeMaster
            estimateTask?.cancel()
            // Avoid blocking gestures on the share sheet while reading local
            // asset sizes. A changed selection invalidates the previous result.
            estimateTask = Task { [weak self] in
                let work = Task.detached(priority: .userInitiated) {
                    let estimate = NotebookHTML.estimate(input, area: area)
                    let links = Task.isCancelled ? 0 : ExportLinks(input).outsideLinkCount(in: area)
                    return (estimate, links)
                }
                let result = await withTaskCancellationHandler {
                    await work.value
                } onCancel: { work.cancel() }
                guard !Task.isCancelled, self?.state == .choosing else { return }
                self?.htmlEstimate = result.0
                self?.outsideLinkCount = result.1
            }
        } else if format == .pdf {
            outsideLinkCount = ExportLinks(input).outsideLinkCount(in: area)
        }
    }

    private func run() {
        let format = format, options = options, refresh = refresh, prepared = inputs
        var extra = self.extra
        extra.scopeRect = scopeRect
        let frozenOptions = extra
        let choice = htmlChoice
        let count = Double(max(prepared.count, 1))
        if format == .pdf, recordingCount > 0, let input = prepared.first, input.pages.count == input.allPages.count { withRecordings = input }
        task = Task { [weak self] in
            var inputs = prepared
            let extra = frozenOptions
            if format == .text, let refresh, let fresh = await refresh(), let frozen = prepared.first {
                // A flush may reorder the document. Never broaden a sparse
                // choice of pages back to a continuous range after that wait,
                // and preserve any temporary expansion entry/return links.
                guard var selected = fresh.matchingPages(of: frozen) else {
                    if self?.state == .running { self?.state = .failed("选中的页面已发生变化，请重新选择。") }
                    return
                }
                let frozenByID = Dictionary(frozen.pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for i in selected.pages.indices {
                    guard let prev = frozenByID[selected.pages[i].id], prev.hasItems else { continue }
                    let synthetic = prev.items.filter { $0.raw["owlExportTempLink"]?.boolValue == true }
                    if !synthetic.isEmpty { selected.pages[i].items += synthetic }
                }
                var filters = extra
                filters.expandSubdocuments = false
                selected.title = frozen.title
                inputs = [filters.applied(to: selected)]
            }
            let chosen = inputs
            let report: @Sendable (Int, Double) async -> Void = { index, value in
                await MainActor.run { self?.progress = max(self?.progress ?? 0, (Double(index) + value) / count) }
            }
            let work = Task.detached(priority: .userInitiated) { () throws -> [URL] in
                var urls: [URL] = []
                do {
                    for (index, input) in chosen.enumerated() {
                        let progress: @Sendable (Double) async -> Void = { await report(index, $0) }
                        switch format {
                        case .pdf: urls.append(try await NotebookExporter.export(input, options: options, progress: progress))
                        case .html: urls.append(try await NotebookHTML.export(input, options: options, choice: choice, progress: progress))
                        case .images:
                            if extra.imageFormat == .jpeg || extra.imagesToFolder {
                                urls += try await OwlImageExport.export(input, options: options,
                                                                       extra: extra, progress: progress)
                            } else {
                                urls += try await NotebookExporter.exportImages(input, options: options, progress: progress)
                            }
                        case .svg: urls += try await NotebookExporter.exportSVG(input, options: options, progress: progress)
                        case .timelapse: urls.append(try await InkTimelapse.export(input, evenHighlights: options.evenHighlights, progress: progress))
                        case .text: urls.append(try await NotebookExporter.exportText(input, markdown: options.markdown, progress: progress))
                        case .notebook: break
                        }
                    }
                } catch {
                    let written = urls
                    await MainActor.run { ExportFolder.discard(written) }
                    throw error
                }
                return urls
            }
            do {
                let urls = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                if let self, state == .running { state = .finished(urls) } else { ExportFolder.discard(urls) }
            } catch is CancellationError {
                self?.state = .cancelled
            } catch {
                OwlSaveLog.logFailure(kind: "export", error: error)
                if format == .html, let detail = error as? NotebookHTML.Failure {
                    self?.state = .failed(detail.localizedDescription)
                } else {
                    self?.state = .failed(OwlMediaFailureCopy.message(
                        for: error, fallback: String(localized: "导出失败")))
                }
            }
        }
    }

    /// Writing can't be stopped part-way, so a file finished after its sheet closed is thrown away.
    private func writeFile() {
        guard let file else { return }
        let requestedName = OwlExportNaming.title(outputName, fallback: "")
        task = Task { [weak self] in
            do {
                let url = try await file { step in
                    let value = step.step == .writing ? Double(step.done) / Double(max(step.total, 1)) * 0.9 : 0.95
                    Task { @MainActor in self?.progress = max(self?.progress ?? 0, value) }
                }
                var result = url
                if !requestedName.isEmpty {
                    let named = url.deletingLastPathComponent().appendingPathComponent(
                        NotebookExporter.fileName(requestedName, extension: url.pathExtension))
                    if named != url {
                        do { try FileManager.default.moveItem(at: url, to: named); result = named }
                        catch { ExportFolder.discard([url]); throw error }
                    }
                }
                if let self, state == .running { state = .finished([result]) } else { ExportFolder.discard([result]) }
            } catch {
                OwlSaveLog.logFailure(kind: "exportFile", error: error)
                if self?.state == .running {
                    self?.state = .failed(OwlMediaFailureCopy.message(
                        for: error, fallback: String(localized: "导出失败")))
                }
            }
        }
    }

    /// What Share hands over: the PDF, or the zip that holds it with the recordings once they are included.
    var shared: [URL] {
        guard case .finished(let urls) = state else { return [] }
        if includesRecordings { if case .made(let zip) = bundle { return [zip] } else { return [] } }
        return urls
    }

    /// The recordings go with a PDF of the whole notebook.
    var offersRecordings: Bool { withRecordings != nil }

    /// Off until asked for each time: recordings of people talking only leave with the notes when someone means them to.
    func includeRecordings(_ include: Bool) {
        includesRecordings = include
        guard include, bundling == nil, case .finished(let urls) = state, let pdf = urls.first, let input = withRecordings else { return }
        bundle = .making
        bundling = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { try NotebookExporter.bundle(pdf, with: input) }
            do {
                let zip = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                self?.bundle = .made(zip)
            } catch is CancellationError {
                self?.bundle = nil
            } catch {
                OwlSaveLog.logFailure(kind: "exportBundle", error: error)
                self?.bundle = .failed(OwlMediaFailureCopy.message(
                    for: error, fallback: String(localized: "打包录音失败")))
                self?.bundling = nil
            }
        }
    }

    func cancel() {
        outsideCountTask?.cancel()
        estimateTask?.cancel()
        task?.cancel()
        state = .cancelled
    }

    /// Its sheet has closed: a running export stops, and the files go once nothing is sharing or printing them.
    func close() {
        if state == .running || state == .choosing { cancel() }
        bundling?.cancel()
        if case .finished(let urls) = state { ExportFolder.discard(urls) }
    }
}

// MARK: - H01 export options, preview, image export

struct OwlExportPreview: Equatable, Sendable {
    var outputPages: Int
    var outsideObjects: Int
    var hiddenLayers: Int
    var affectedLinks: Int
    /// Original page numbers in output order.
    var order: [Int]
    var unexpandedSubdocs: Int = 0
    var unexpandedSubpages: Int = 0
    var omittedSubdocuments: [OwlSubdocumentExportPlan.OmittedSubdocument] = []
    var summary: String {
        var base = "输出 \(outputPages) 页（原页 \(order.map(String.init).joined(separator: "、"))）· 纸外对象 \(outsideObjects) 个 · 隐藏图层 \(hiddenLayers) 个（已排除）· 受影响链接 \(affectedLinks) 条"
        if unexpandedSubpages > 0 {
            base += " · 未展开子页 \(unexpandedSubpages) 页（仅预览）"
        }
        if !omittedSubdocuments.isEmpty {
            base += " · 超限跳过子文档 \(omittedSubdocuments.count) 个"
        }
        return base
    }
}

/// Include/exclude switches and privacy categories (spec H01 选项 / E06 展开）.
/// Applied to the frozen input before generation, so every format agrees.
struct OwlExportOptions: Equatable, Sendable {
    var includeMaster = true
    var includeRuling = true
    var excludedLayers: Set<UUID> = []
    var includeBookmarks = true
    var includeComments = true
    var includeAgenda = true
    var includeSubpages = true
    /// E06 展开子文档： defaults to `false` (preview-only) so partial exports
    /// never silently broaden scope. When switched on, referenced subdocuments
    /// are inserted depth-first right after their parent, deduplicated by
    /// subdocument ID, capped against deep/large trees, with visible entry and
    /// return links. `includeSubpages == false` wins over this.
    var expandSubdocuments = false
    var includeLinks = true
    /// Privacy categories that can each be cancelled before sharing.
    var includeLocation = true
    var includePrivateCalendar = true
    var includeMedia = true
    var shareEntireMediaLibrary = false
    enum ImageFormat: String, Sendable { case png, jpeg }
    var imageFormat: ImageFormat = .png
    var jpegQuality: Double = 0.85
    var imagesToFolder = false
    /// Presentation film (timeline) instead of ink timelapse.
    var presentationFilm = false
    /// Viewport/selection scope in page points; items wholly outside are
    /// left out of this export.
    var scopeRect: CGRect?

    func subdocumentPlan(for input: NotebookExporter.Input) -> OwlSubdocumentExportPlan.Result {
        let notebookID = input.package.id
        let nodes = input.allPages.map { page -> OwlSubdocumentExportPlan.PageNode in
            var refs: [UUID] = []
            if page.hasItems {
                let layers = OwlLayers.layers(forPage: page, notebook: notebookID)
                for item in page.items {
                    guard let child = item.subpageID,
                          !OwlLayerLogic.isHidden(tagged: item.raw["layer"]?.stringValue, in: layers) else { continue }
                    if let layer = OwlLayerLogic.resolve(tagged: item.raw["layer"]?.stringValue, in: layers),
                       excludedLayers.contains(layer.id) { continue }
                    if !refs.contains(child) { refs.append(child) }
                }
            }
            return OwlSubdocumentExportPlan.PageNode(
                id: page.id, parentID: page.owlParentID, subDocID: page.owlSubDocID,
                title: page.owlSubTitle, referencedSubpages: refs)
        }
        return OwlSubdocumentExportPlan.plan(
            selected: input.pages.map(\.id),
            all: nodes,
            includeSubpages: includeSubpages,
            expand: includeSubpages && expandSubdocuments)
    }

    func applied(to input: NotebookExporter.Input) -> NotebookExporter.Input {
        var input = input
        let notebookID = input.package.id
        input.excludedLayers = excludedLayers
        input.includeObjectLinks = input.includeObjectLinks && includeLinks
        input.includeObjectMedia = input.includeObjectMedia && includeMedia
        input.includeEntireMediaLibrary = input.includeEntireMediaLibrary && shareEntireMediaLibrary && scopeRect == nil
            && includeLinks && includeMedia && includeSubpages && includeMaster
        if !includeSubpages {
            input.pages = input.pages.filter { $0.owlParentID == nil }
        } else if expandSubdocuments {
            input.pages = Self.expandingSubdocuments(in: input, plan: subdocumentPlan(for: input))
        }
        func filterPage(_ original: NotebookPage) -> NotebookPage {
            var page = original
            if !includeRuling, page.template != nil { page.background = .template(.blank) }
            if !includeBookmarks { page.bookmark = nil }
            if !includeComments { page.owlPDFNotes = [] }
            if page.hasItems {
                let layers = excludedLayers.isEmpty ? [] : OwlLayers.layers(forPage: page, notebook: notebookID)
                page.items = page.items.compactMap { item in
                    if !excludedLayers.isEmpty,
                       let layer = OwlLayerLogic.resolve(tagged: item.raw["layer"]?.stringValue, in: layers),
                       excludedLayers.contains(layer.id) { return nil }
                    var item = item
                    if !includeLinks {
                        if item.link != nil { return nil }
                        item.attachedLink = nil
                        item.raw["owlTimeAnchors"] = nil
                    }
                    if !includeMaster, OwlLayers.isMaster(item, notebook: notebookID) { return nil }
                    if !includeComments, item.raw["owlCommentFor"] != nil { return nil }
                    if (!includeAgenda || !includePrivateCalendar), (item.isPrintedAgenda || item.owlEventID != nil) { return nil }
                    if !includeLocation, item.raw["owlLocation"] != nil { return nil }
                    if !includeMedia {
                        // Ordinary photos and still screenshots are page content.
                        // Remove video posters and recording/video tap targets.
                        if item.localVideoFile != nil || item.link?.owlVideoLink == true ||
                            item.link?.owlRecordingLink == true { return nil }
                        if item.attachedLink?.owlVideoLink == true || item.attachedLink?.owlRecordingLink == true {
                            item.attachedLink = nil
                        }
                        item.raw["owlTimeAnchors"] = nil
                    }
                    if let scopeRect, !item.boundingBox.intersects(scopeRect) { return nil }
                    return item
                }
            }
            return page
        }
        input.pages = input.pages.map(filterPage)
        // Trim in-memory ink only AFTER expansion so pulled-in subpages keep unsaved ink.
        let finalIDs = Set(input.pages.map(\.id))
        input.inMemoryInk = input.inMemoryInk.filter { finalIDs.contains($0.key) }
        // The exporter also looks at other pages for master objects.
        // Apply the same exclusions to those copies before merging them.
        input.notebook = input.notebook?.map(filterPage)
        if !includeMedia { input.recordings = []; input.videos = nil }
        return input
    }

    /// E06 expansion: same page identities (ink lookup and existing
    /// links keep working), descendants inserted depth-first right after their
    /// parent, deduplicated by subdocument ID, with temporary links placed on a
    /// visible non-master layer so hidden base layers never erase them.
    private static func expandingSubdocuments(in input: NotebookExporter.Input,
                                              plan: OwlSubdocumentExportPlan.Result) -> [NotebookPage] {
        let notebookID = input.package.id
        let byID = Dictionary(input.allPages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func visibleLayerTag(on page: NotebookPage) -> String? {
            OwlLayers.layers(forPage: page, notebook: notebookID)
                .first(where: { $0.visible && !$0.isMaster })?.id.uuidString
        }
        var result: [NotebookPage] = []
        for id in plan.pageIDs {
            guard var page = byID[id] else { continue }
            let layerTag = visibleLayerTag(on: page)
            if let parentID = plan.returnTargetByPage[id],
               !page.items.contains(where: { $0.link?.target == parentID && $0.link?.label == "返回父页" }) {
                var back = PageItem(
                    content: .link(PageLink(target: parentID, label: "返回父页")),
                    center: CGPoint(x: min(120, page.size.width / 2), y: 60),
                    size: CGSize(width: min(160, page.size.width), height: 36))
                if let layerTag { back.raw["layer"] = .string(layerTag) }
                back.raw["owlExportTempLink"] = .bool(true)
                page.items.append(back)
            }
            if let entries = plan.entryTargetsByParent[id] {
                for (offset, targetID) in entries.enumerated() {
                    let hasEntry = page.items.contains {
                        $0.subpageID == targetID
                            || ($0.link?.target == targetID && $0.link?.label == "展开版入口")
                    }
                    guard !hasEntry else { continue }
                    var entry = PageItem(
                        content: .link(PageLink(target: targetID, label: "展开版入口")),
                        center: CGPoint(x: page.size.width / 2, y: 80 + CGFloat(offset) * 44),
                        size: CGSize(width: min(180, page.size.width), height: 36))
                    if let layerTag { entry.raw["layer"] = .string(layerTag) }
                    entry.raw["owlExportTempLink"] = .bool(true)
                    page.items.append(entry)
                }
            }
            result.append(page)
        }
        return result
    }

    static func revision(of inputs: [NotebookExporter.Input]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for input in inputs {
            for page in input.pages {
                for byte in "\(page.id)|\(page.inkHash ?? "")|\(page.items.count)|\(page.bookmark ?? "")".utf8 {
                    hash = (hash ^ UInt64(byte)) &* 0x0100_0000_01b3
                }
            }
        }
        return String(hash, radix: 16)
    }
}

extension NotebookExporter.Input {
    func matchingPages(of frozen: Self) -> Self? {
        guard package.id == frozen.package.id else { return nil }
        let all = allPages
        let positions = Dictionary(grouping: all.indices, by: { all[$0].id })
        var indices: [Int] = []
        for page in frozen.pages {
            guard let matches = positions[page.id], matches.count == 1, let index = matches.first else { return nil }
            indices.append(index)
        }
        return narrowed(toIndices: indices)
    }

    /// Indices are already in the requested output order.
    func narrowed(toIndices indices: [Int]) -> Self {
        let all = allPages
        var copy = self
        var seen = Set<Int>()
        copy.pages = indices.filter { all.indices.contains($0) && seen.insert($0).inserted }.map { all[$0] }
        copy.notebook = all
        return copy
    }
}

/// JPEG (with quality) and folder-of-images export (spec H01 格式）.
enum OwlImageExport {
    static func export(_ input: NotebookExporter.Input, options: NotebookExporter.Options,
                       extra: OwlExportOptions,
                       progress: @escaping @Sendable (Double) async -> Void) async throws -> [URL] {
        try await ExportFolder.make(.export) { directory in
            let assets = input.package.assetsDirectory, links = LinkTitles(pages: input.allPages)
            let folder = extra.imagesToFolder
                ? directory.appending(path: NotebookExporter.fileName(input.title, extension: "").trimmingCharacters(in: CharacterSet(charactersIn: ".")),
                                      directoryHint: .isDirectory)
                : directory
            if extra.imagesToFolder {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            var urls: [URL] = []
            for (index, page) in input.pages.enumerated() {
                try Task.checkCancellation()
                let ext = extra.imageFormat == .jpeg ? "jpg" : "png"
                let url = folder.appending(path: NotebookExporter.fileName(
                    input.title, number: NotebookExporter.pageNumber(index, of: input.pages.count), extension: ext))
                let (exported, ink) = input.exportContent(for: page)
                let image = autoreleasepool {
                    let whole = Whiteboard.exportPage(exported, ink: ink, includingSurroundings: options.area == .everything)
                    return PageRenderer.image(of: whole, ink: ink, assets: assets, width: whole.size.width,
                                              scale: Whiteboard.scale(for: whole.size, wanted: options.imageScale),
                                              links: links, paper: options.paper,
                                              evenHighlights: options.evenHighlights, originalPaper: exported.size)
                }
                let data = extra.imageFormat == .jpeg
                    ? image.jpegData(compressionQuality: CGFloat(min(max(extra.jpegQuality, 0.1), 1)))
                    : image.pngData()
                guard let data else { throw ImportError.unreadable }
                try data.write(to: url, options: .atomic)
                urls.append(url)
                await progress(Double(index + 1) / Double(max(input.pages.count, 1)))
            }
            return extra.imagesToFolder ? [folder] : urls
        }
    }
}
