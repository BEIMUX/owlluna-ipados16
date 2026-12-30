import Combine
import SwiftUI
import PencilKit

/// What the chrome needs from the page canvas, whatever its implementation.
@MainActor
protocol EditorCanvasControlling: AnyObject {
    func scrollToPage(_ index: Int, animated: Bool)
    func toolTrayDidChange()
    func setModalShowing(_ showing: Bool)
    /// Takes the keys back when something over a sheet has let them go.
    func reclaimKeys()
    func setDrawingPolicy(_ policy: PKCanvasViewDrawingPolicy)
    func fitAllContent()
    func setZoom(_ newZoom: CGFloat)
    func fit(_ fit: PageFit)
    func setPresenting(_ presenting: Bool)
    func present(page index: Int)
    func setPageFlow(_ flow: PageFlow)
    func setLaserColor(_ color: LaserColor)
    func visibleCenter(ofPage index: Int) -> CGPoint?
    func visibleRect(ofPage index: Int) -> CGRect?
    func workspaceRect(ofPage index: Int) -> CGRect?
    func revealInsertedPhoto(onPage pageID: UUID, frame: CGRect)
    func select(_ selection: ItemSelection?)
    func editText()
    func finishText()
    /// Inserts at the live editor's cursor, replacing its selection
    /// (D07 公式插入点）. False when no text is being edited.
    @discardableResult func insertTextAtCursor(_ text: String) -> Bool
    /// Discards the live editor without committing (D05 取消）.
    func cancelTextEditing()
    func textInputDidChange()
    func refreshTextEditor()
    func beginCrop()
    func endCrop(keeping: Bool)
    func resetCrop()
    func linksDidChange()
    func refreshItemViews()
    func showReplay(_ timeline: ReplayTimeline?, at time: TimeInterval)
    func paneBecameActive()
    func setSelectingInk(_ selecting: Bool)
    func catchInk(inside outline: [CGPoint])
    func keepOnlySelectedInk()
    func clearInkSelection()
    func keepHeldLoop()
    func duplicateInkSelection()
    func duplicateLassoInPlace()
    func nudgeLasso(dx: CGFloat, dy: CGFloat)
    var displayPixelInPage: CGFloat { get }
    func selectPageContents(pageID: UUID, invert: Bool, previous: Set<UUID>)
    var lassoSize: CGSize? { get }
    func scaleLasso(_ factors: CGSize)
    func mirrorLasso(horizontal: Bool)
    func rotateLasso(radians: CGFloat)
    func subdocumentStrokeIndices() -> [UUID: [Int]]?
    func selectedStrokeIndicesForReplacement(pageID: UUID) -> [Int]?
    func selectPastedLasso(pageID: UUID, ids: Set<UUID>, strokes: Range<Int>)
    /// Gives the caught ink a colour, as one undo step. Each stroke stays as faint as it was.
    func tintInkSelection(_ tint: UInt32)
    /// Shows the caught ink with its lines changed from how they were when the change began. Nothing is saved until it is settled.
    func tryInkLine(_ line: InkLine)
    /// Puts the line that was tried down as one undo step.
    func settleInkLine()
    /// Shows the caught ink in a colour, each stroke as faint as it was. Nothing is saved until it is settled.
    func tryInkTint(_ tint: UInt32)
    /// Puts the colour that was tried down as one undo step.
    func settleInkTint()
    /// Opens the card on the caught ink, as a tap on it does.
    func showInkMenu()
    func deleteInkSelection()
    /// Puts the lasso-caught ink on a layer; returns how many strokes moved.
    @discardableResult func moveInkSelectionToLayer(_ layerID: UUID) -> Int
    func copyInkSelection()
    func cutInkSelection()
    var canPasteInk: Bool { get }
    @discardableResult func pasteInk(at point: CGPoint?) -> Bool
    @discardableResult func pastePicture(at point: CGPoint, placing: PicturePlacing) -> Bool
    func selectedInk() -> [PKDrawing]
    func selectedInkByPage() -> [(pageID: UUID, ink: PKDrawing)]
    func replaceInkSelection(with text: String) -> ItemSelection?
    func tapesDidChange()
    func setFinding(_ finding: Bool)
    func showFind(_ matches: [FindMatch], current: FindMatch?)
    func setZoomWindow(_ open: Bool)
    func setSelectingText(_ selecting: Bool)
    func selectAllText()
    func highlightSelectedText(_ color: HighlightColor)
    /// Where the pages are now, for a tab to come back to. Nil until they are on screen.
    func place() -> EditorPlace?
    /// Goes back to a saved place: its page, point and zoom (view bookmarks, view history).
    func restore(place: EditorPlace)
    /// While armed, the next tap on the pages samples its colour instead of drawing or selecting.
    func setEyedropper(_ armed: Bool)
}

enum PageFit { case width, page }

/// Focus hides the chrome and leaves the tool tray; presenting hides both and turns the Pencil into a laser pointer;
/// replaying plays a recording while the ink written during it appears as it was written; selecting picks ink out
/// across pages to move, copy or delete; finding looks for words and marks them on the pages; selecting text picks
/// out a PDF page's own words to copy or highlight.
enum EditorMode: Equatable {
    case writing, focus, presenting, replaying, selecting, finding, selectingText

    /// What VoiceOver hears on entering the mode.
    var announcement: String {
        switch self {
        case .writing: String(localized: "Back to writing")
        case .focus: String(localized: "Focus mode. The toolbar is hidden.")
        case .presenting: String(localized: "Presenting. Drag on the page to point.")
        case .replaying: String(localized: "Replaying. Ink appears as it was written; tap ink to jump to that moment.")
        case .selecting: String(localized: "Selecting ink. Draw round ink on any page, then drag it.")
        case .finding: String(localized: "Find in notebook. Type what to look for.")
        case .selectingText: String(localized: "Selecting text. Drag across the words of a PDF page.")
        }
    }
}

@MainActor
final class EditorSession: ObservableObject {
    private var legacyChildObservations: [AnyCancellable] = []
    let document: NotebookDocument
    let recorder: NotebookRecorder
    let finder: NotebookFinder
    @Published var currentPage: Int
    /// Whether the tools are out. The tray itself also waits on the mode, see `showsToolTray`.
    @Published var showsTools = true
    /// Whether anything can be undone or redone now. Nothing is while presenting or replaying.
    @Published var canUndo = false
    @Published var canRedo = false
    /// While a box is typed in, only a change of its style can be undone or redone from the bar.
    @Published var undoesStyle = false
    @Published var redoesStyle = false
    @Published private(set) var editorSelection = OwlEditorSelection()

    func commitSelection(_ next: OwlEditorSelection) {
        if let focus = next.focus, let i = document.index(of: focus.pageID) {
            let page = document.pages[i], ids = next.multiIDs.union([focus.itemID])
            let layers = OwlLayers.layers(forPage: page, notebook: document.id)
            if page.items.contains(where: { ids.contains($0.id) &&
                OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers) }) {
                if editorSelection.focus != nil { editorSelection = OwlEditorSelection() }
                return
            }
        }
        if editorSelection != next { editorSelection = next }
    }

    var selection: ItemSelection? {
        get { editorSelection.focus }
        set { commitSelection(editorSelection.focusing(newValue)) }
    }
    @Published var isEditingText = false
    @Published private(set) var isPlacingText = false
    /// Empty new boxes are only a draft; saving with Done puts a single undoable item on the page.
    @Published private(set) var textDraft: PageItem?
    /// What is kept of the selected picture while it is being cropped. The canvas owns it; it's mirrored here for the chrome.
    @Published var crop: CGRect?
    /// The whiteboard that is open on its own, if one is. The canvas owns it; it's mirrored here for the chrome.
    @Published var openBoard: UUID?
    /// The page being written on is Chalkboard, where ink is light: the tray's pens show it so.
    @Published var inkIsLight = false
    /// The page being written on is light paper shown dark, where ink is light too.
    @Published var paperIsNight = false
    /// How far the zoom window stands above the foot of the editor's safe area, for the tray to stand on it.
    @Published var zoomPanelLift: CGFloat = 0
    /// Quick Zoom: a two-finger pinch while a writing tool is in hand temporarily zooms.
    /// The tool itself never changes, so letting go restores it exactly as it was.
    @Published var isQuickZooming = false
    /// Tracks this edit's floating toolbar without invalidating the whole editor while it scrolls.
    let textToolbar = TextToolbarAnchor()
    private var sizeSteps: (run: UUID, last: ContinuousClock.Instant)?
    /// Where the ink dish is out, in the page view's points: at the Pencil's tip when it was squeezed. Nil while it is put away.
    @Published var dish: CGPoint?
    /// The words selected on a PDF page, while its text is being selected. The canvas owns the selection.
    @Published var selectedText: String?
    /// The page a link was followed from, while the page it opened is still showing.
    @Published private(set) var linkReturn: UUID?
    /// Parent pages drilled through to reach the sub-page showing, outermost first.
    /// Empty on an ordinary page; the return bar steps back up one level at a time.
    @Published var owlSubReturns: [OwlSubReturn] = []
    @Published var owlLinkReturnStack = OwlSessionLinkStack()
    var owlSubLastViewed: [UUID: UUID] = [:]
    var owlNavigatingSubpage = false
    @Published var owlSubCopyToken: UUID?
    /// A table double-tapped on the page, waiting for its editor panel. The chrome opens it and clears this.
    @Published var tableEditRequest: UUID?
    /// The ⓘ disclosure after a loop selected ink or a rough shape was tidied (ZoomNotes):
    /// it offers the other readings of the same stroke until writing goes on.
    @Published var shapeDisclosure: OwlShapeDisclosure?
    /// Views settled at, for stepping back and forward (ZoomNotes view rewind). Not saved.
    @Published private(set) var viewHistory = OwlViewHistory()
    /// A bookmark presentation in progress, if one is playing (G05).
    @Published var bookmarkPlayback: OwlBookmarkPlayback?
    var bookmarkPlaybackTask: Task<Void, Never>?
    var bookmarkPlaybackGeneration = 0
    var bookmarkViewTask: Task<Void, Never>?
    var bookmarkAutoPlayChecked = false
    /// A restore is under way; the settling it causes must not record itself as a new view.
    private var restoringView = false
    /// The eyedropper is armed: the next tap on the pages picks its colour for `eyedropperApply`.
    @Published private(set) var eyedropperArmed = false
    private var eyedropperApply: ((UInt32) -> Void)?
    @Published private(set) var mode = EditorMode.writing
    // These read-only projections cannot diverge between the canvas, menu and keyboard.
    var inkSelectionCount: Int { editorSelection.strokeCount }
    var lassoObjectCount: Int { editorSelection.objectCount }
    var owlInkPageIDs: Set<UUID> { Set(editorSelection.strokes.keys) }
    var owlSelectionPages: Set<UUID> { editorSelection.pages }
    var owlLassoObjects: [UUID: Set<UUID>] { editorSelection.objects }
    var owlHasLasso: Bool { editorSelection.hasLasso }
    var owlMultiPageID: UUID? { owlMultiIDs.isEmpty ? nil : editorSelection.focus?.pageID }
    var owlMultiIDs: Set<UUID> { editorSelection.multiIDs }
    /// A panel the Edit Menu or the favourites bar asked the chrome to open, anchored.
    @Published var owlPanelRequest: OwlPanelRequest?
    @Published var owlLongPressMenu: OwlLongPressKind?
    /// Type filtering (ZoomNotes Select tool options): only these kinds can be picked by
    /// select-all / filter; empty means every kind. Locked objects join in only when asked.
    @Published var owlTypeFilter: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: "owlTypeFilter") ?? []) {
        didSet { UserDefaults.standard.set(Array(owlTypeFilter), forKey: "owlTypeFilter") }
    }
    @Published var owlSelectLocked = UserDefaults.standard.bool(forKey: "owlSelectLocked") {
        didSet { UserDefaults.standard.set(owlSelectLocked, forKey: "owlSelectLocked") }
    }
    /// 只选当前层 (D01): the lasso catches only ink/objects on the
    /// current layer. Hidden layers never hit either way, and a locked
    /// layer stays protected even when locked objects may be viewed.
    @Published var owlSelectCurrentLayerOnly = UserDefaults.standard.bool(forKey: "owlSelectCurrentLayerOnly") {
        didSet { UserDefaults.standard.set(owlSelectCurrentLayerOnly, forKey: "owlSelectCurrentLayerOnly") }
    }
    /// Last thing an Edit Menu action wants the reader to see (a sum, a length, a size).
    @Published var owlEditNotice: String?
    struct MissingLayer {
        let name: String
        let page: UUID
        var strokes = Set<String>()
        var items = Set<UUID>()
        var message: String { "未找到图层「\(name)」，已暂存到当前层。" }
    }
    @Published var missingLayer: MissingLayer?

    func routedLayer(pageID: UUID, name: String?, legacy: UUID?, stroke: String? = nil, item: UUID? = nil) -> UUID? {
        guard let i = document.index(of: pageID), !document.isReadOnly else { return nil }
        let page = document.pages[i]
        let layers = OwlLayers.definitions(for: page, notebook: document.id)
        if let match = OwlLayerLogic.assigned(name: name, legacy: legacy, in: layers) {
            if match.locked {
                owlNotice("图层「\(match.name)」已锁定，改用当前可写图层。")
                return nil
            }
            return match.id
        }
        guard let name, !name.isEmpty else { return nil }
        if UserDefaults.standard.bool(forKey: "znAutoCreateAssignedLayer") {
            return makeLayer(name, on: page)
        }
        var pending = missingLayer ?? MissingLayer(name: name, page: pageID)
        if pending.name != name || pending.page != pageID { pending = MissingLayer(name: name, page: pageID) }
        if let stroke { pending.strokes.insert(stroke) }
        if let item { pending.items.insert(item) }
        missingLayer = pending
        owlEditNotice = pending.message
        return nil
    }

    private func makeLayer(_ name: String, on page: NotebookPage) -> UUID? {
        let local = OwlLayers.pageLayers(of: page)
        let list = local ?? OwlLayers.layers(notebook: document.id)
        if let existing = OwlLayerLogic.assigned(name: name, legacy: nil, in: list) {
            return existing.locked ? nil : existing.id
        }
        let layer = OwlLayer(name: name)
        document.editLayerDefinitions(list + [layer], localPage: local == nil ? nil : page.id)
        return layer.id
    }

    func migratePendingLayer() {
        guard let pending = missingLayer, let i = document.index(of: pending.page),
              !document.isReadOnly, !document.isSetAside else { return }
        let page = document.pages[i]
        let layers = OwlLayers.definitions(for: page, notebook: document.id)
        let tags = OwlLayers.inkLayerMap(of: page)
        let keys = document.loadedInk(page.id)?.strokes.map { OwlLayers.strokeKey($0) }.filter {
            pending.strokes.contains($0) && !OwlLayerLogic.isLocked(tagged: tags[$0], in: layers)
        } ?? []
        let ids = Set(page.items.filter { pending.items.contains($0.id) &&
            !OwlLayers.isLocked($0, notebook: document.id, page: page) }.map(\.id))
        let draft = textDraft.flatMap { pending.items.contains($0.id) && !OwlLayers.isLocked($0, notebook: document.id, page: page) ? $0.id : nil }
        missingLayer = nil
        guard !keys.isEmpty || !ids.isEmpty || draft != nil, let layer = makeLayer(pending.name, on: page) else {
            return owlNotice("内容已移除或图层已锁定，未迁入。")
        }
        if !keys.isEmpty { document.setInkLayer(keysByPage: [page.id: keys], to: layer, actionName: "迁入指定图层") }
        if draft != nil { textDraft?.raw["layer"] = .string(layer.uuidString) }
        if !ids.isEmpty {
            document.updatePage(page.id, actionName: "迁入指定图层") { page in
                var items = page.items
                for j in items.indices where ids.contains(items[j].id) { items[j].raw["layer"] = .string(layer.uuidString) }
                page.items = items
            }
        }
        owlNotice("已迁入「\(pending.name)」。")
    }
    /// The live text editor's selection, reported by the canvas (D05).
    @Published var owlTextSelectionRange: NSRange?
    /// F: play the time anchor(s) bound to an item. The chrome owns the
    /// video engine; returns false when the item has no anchor to play.
    var editVideoAnchors: ((Bool) -> Void)?
    var playTimeAnchor: ((PageItem, UUID) -> Bool)?
    /// F: a long-press on blank paper sets where the next screenshot or
    /// time chip drops. The chrome owns the video state.
    var setNextDropPoint: ((UUID, CGPoint) -> Void)?
    /// F: the tapped local-video cover's frame in window points, so inline
    /// playback can anchor on the cover instead of a corner.
    var owlLocalVideoAnchorRect: CGRect?
    /// The colours and line widths of what the lasso has caught. The canvas keeps it; nil with nothing caught.
    @Published var inkLook: InkLook?
    /// The card open on the page for ink, on what is caught or where bare paper was tapped. The canvas opens it.
    @Published var inkMenu: InkMenu?
    @Published var owlSymbolStamp: OwlSymbolStamp?
    @Published var owlClipDrop: OwlClipDrop?
    /// Whether the round loop that started the selection can still be kept as the circle it reads as.
    @Published var canKeepHeldLoop = false
    /// The study tape that is lifted for now. It isn't saved: every strip is back in place when the notebook is opened again.
    @Published private(set) var liftedTapes: Set<UUID> = []
    /// The recording being replayed with its ink, and what was said in it if it has been transcribed.
    @Published private(set) var replay: ReplayTimeline?
    @Published private(set) var replayLines: [Transcript.Line] = []
    /// Where the position slider is held while it is dragged: the page follows it, not the sound, until it is let go.
    @Published private(set) var scrubbing: TimeInterval?
    /// The zoom window: a magnified strip at the foot of the editor for writing small and neat.
    @Published private(set) var isZoomWindowOpen = false
    /// What an imported PDF lists as its contents, for the pages still in the notebook.
    @Published private(set) var contents: [OutlineEntry] = []
    private var contentsPages: [UUID]?
    private var replayPage: UUID?
    @Published var laserColor = LaserColor.red {
        didSet { canvas?.setLaserColor(laserColor) }
    }
    /// 对照录屏图 14：点击图层面板「钉住迷你窗」后，在画布左上角常驻显示的 ~184pt 迷你图层悬浮窗开关。
    @Published var znLayersMiniPinned = false
    @Published var drawingInput: DrawingInput {
        didSet {
            UserDefaults.standard.set(drawingInput.rawValue, forKey: SettingsKey.drawingInput)
            canvas?.setDrawingPolicy(drawingInput.policy)
            if drawingInput != .pencilOnly { document.dismissNotices(.onlyPencilDraws) }
            if drawingInput == .pencilOnly { document.dismissNotices(.twoFingersScroll) }
        }
    }
    @Published var pageFlow: PageFlow {
        didSet {
            UserDefaults.standard.set(pageFlow.rawValue, forKey: SettingsKey.pageFlow)
            canvas?.setPageFlow(pageFlow)
        }
    }
    /// Once a Pencil touches an iPhone's pages only the Pencil draws, as on an iPad, unless a choice was made before.
    func pencilSeen() {
        guard Device.isPhone, UserDefaults.standard.string(forKey: SettingsKey.drawingInput) == nil else { return }
        drawingInput = .pencilOnly
    }

    weak var canvas: EditorCanvasControlling?
    /// The titles of the notebooks this one links to. Nil until they've been looked up.
    var notebookTitles: [UUID: String]? {
        didSet { if notebookTitles != oldValue { canvas?.linksDidChange() } }
    }
    /// Called when a touch lands on the pages, so a window showing two notebooks knows which one is being worked on.
    var onTouchDown: (() -> Void)?
    /// Whether this is the pane being worked in: a double-tap of the Pencil reaches both panes of a window.
    var isActivePane: () -> Bool = { true }
    var openURL: (URL) -> Void = { UIApplication.shared.open($0) }
    /// Opens another notebook, at a page if the link names one; the last value is the page the link sits on.
    var openNotebook: ((UUID, UUID?, UUID) -> Void)?
    var openOwlVideoBookmark: ((UUID) -> Void)?
    /// Plays a local video object placed on a page (its poster was tapped).
    var openOwlLocalVideo: ((PageItem) -> Void)?
    var openRecording: ((UUID) -> Void)?
    /// The last page that isn't a whiteboard, for leaving a whiteboard by.
    private var lastPage: UUID?

    /// Where the pages were left when this notebook's tab was last on show. The canvas opens there.
    let initialPlace: EditorPlace?
    /// Where the pages are now, for the tab to come back to.
    var place: EditorPlace? { canvas?.place() }

    init(document: NotebookDocument, initialPageID: UUID? = nil, initialPlace: EditorPlace? = nil) {
        self.document = document
        recorder = NotebookRecorder(document: document)
        finder = NotebookFinder(document: document)
        let saved = document.manifest.library.currentPage
        let placed = initialPageID == nil ? initialPlace.flatMap { document.index(of: $0.pageID) } : nil
        self.initialPlace = placed == nil ? nil : initialPlace
        currentPage = max(0, min(initialPageID.flatMap(document.index(of:)) ?? placed ?? saved, document.pages.count - 1))
        // A Mac shows no Draw With choice, so a pointer always draws there.
        drawingInput = Device.isMac
            ? .anyInput
            : UserDefaults.standard.string(forKey: SettingsKey.drawingInput).flatMap(DrawingInput.init(rawValue:)) ?? .initial
        pageFlow = UserDefaults.standard.pageFlow
        finder.startPage = { [weak self] in self?.currentPage ?? 0 }
        finder.onChange = { [weak self] in
            guard let self else { return }
            self.canvas?.showFind(self.finder.matches, current: self.finder.current)
        }
        legacyChildObservations = [
            document.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
            recorder.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
            finder.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        ]
        notePage(currentPage)
        owlNoteSubpage(currentPage)
        BenchProbes.phase("sessionMade")
    }

    func pageDidChange(_ index: Int) {
        if !owlNavigatingSubpage { owlNoteSubpage(index) }
        guard index != currentPage else { return }
        currentPage = index
        linkReturn = nil
        document.noteCurrentPage(index)
        notePage(index)
    }

    private func notePage(_ index: Int) {
        guard document.pages.indices.contains(index), !document.pages[index].isBoard else { return }
        lastPage = document.pages[index].id
    }

    /// The page being written on, nil only while the notebook has none.
    var shownPage: NotebookPage? {
        document.pages.indices.contains(currentPage) ? document.pages[currentPage] : nil
    }

    /// Reads a PDF's contents off the main thread, and again only once the notebook's PDF pages have changed.
    func readContents() async {
        let pages = document.pages
        let pdfPages = pages.filter { if case .pdf = $0.background { true } else { false } }.map(\.id)
        guard pdfPages != contentsPages else { return }
        contentsPages = pdfPages
        let assets = document.package.assetsDirectory
        let entries = pdfPages.isEmpty ? [] : await Task.detached(priority: .userInitiated) { PDFOutlineReader.entries(pages: pages, assets: assets) }.value
        if contentsPages == pdfPages { contents = entries }
    }

    /// Where leaving the open whiteboard goes: the page it was opened from, or the nearest page before or after it.
    var pageBehindBoard: Int? {
        guard let board = openBoard.flatMap(document.index(of:)) else { return nil }
        let pages = document.pages
        if let index = lastPage.flatMap(document.index(of:)), !pages[index].isBoard { return index }
        return pages[..<board].lastIndex { !$0.isBoard } ?? pages[board...].firstIndex { !$0.isBoard }
    }

    func leaveBoard() {
        guard let index = pageBehindBoard else { return }
        go(to: index)
    }

    func go(to index: Int, animated: Bool = true) {
        guard document.pages.indices.contains(index) else { return }
        canvas?.scrollToPage(index, animated: animated)
        pageDidChange(index)
    }

    func enter(_ newMode: EditorMode) {
        guard newMode != mode, newMode != .replaying || replay != nil else { return }
        // Leaving presenting by any route ends a bookmark presentation and
        // puts the working view back (spec G05).
        if mode == .presenting, newMode != .presenting, bookmarkPlayback != nil {
            stopBookmarkPlayback(restoring: true, leavingPresenting: false)
        }
        guard newMode != .selecting || !document.isReadOnly else { return }
        guard newMode != .selectingText || document.hasPDFPages else { return }
        if mode == .replaying { stopReplay() }
        if mode == .selecting { canvas?.setSelectingInk(false) }
        if mode == .selectingText { canvas?.setSelectingText(false) }
        if mode == .finding {
            finder.clear()
            canvas?.setFinding(false)
        }
        if newMode != .writing, newMode != .focus {
            setTextPlacement(false)
            canvas?.finishText()
            setZoomWindow(false)
        }
        mode = newMode
        canvas?.setPresenting(newMode == .presenting)
        if newMode == .selecting { canvas?.setSelectingInk(true) }
        if newMode == .finding { canvas?.setFinding(true) }
        if newMode == .selectingText { canvas?.setSelectingText(true) }
        refreshUndoState()
    }

    /// Circle and hold: starts selecting with the ink inside `outline`, given in the page stack's points, already caught.
    func selectInk(inside outline: [CGPoint]) {
        guard mode == .writing || mode == .focus else { return }
        enter(.selecting)
        if mode == .selecting { canvas?.catchInk(inside: outline) }
    }

    // MARK: Zoom window

    func setZoomWindow(_ open: Bool) {
        guard open != isZoomWindowOpen, !open || (!document.isReadOnly && (mode == .writing || mode == .focus)) else { return }
        isZoomWindowOpen = open
        canvas?.setZoomWindow(open)
        LegacyAccessibility.Announcement(open ? String(localized: "Zoom window open. Write in the strip at the bottom.")
                                                    : String(localized: "Zoom window closed")).post()
    }

    /// The canvas closed it itself: its page was deleted, or its close button was pressed.
    func zoomWindowDidClose() {
        guard isZoomWindowOpen else { return }
        isZoomWindowOpen = false
        LegacyAccessibility.Announcement(String(localized: "Zoom window closed")).post()
    }

    // MARK: Replaying a recording

    /// Plays a recording from its start with the page as it was: ink written later in the recording is faint until
    /// the sound reaches it. Reads the pages written on during the recording, or every page for an older recording.
    func beginReplay(_ recording: RecordingEntry, at time: TimeInterval = 0) async -> Bool {
        guard mode != .presenting, mode != .replaying, !recorder.isRecording else { return false }
        let ids = recording.inkedPages?.filter { document.index(of: $0) != nil } ?? document.pages.map(\.id)
        var drawings: [UUID: PKDrawing] = [:]
        for id in ids { drawings[id] = await document.ink(id) }
        guard mode != .presenting, mode != .replaying, await recorder.beginReplay(recording) else { return false }
        guard mode != .presenting, mode != .replaying else {
            recorder.stopPlayback()
            return false
        }
        replay = ReplayTimeline(recording: recording, drawings: drawings)
        replayLines = recorder.transcript(for: recording)?.lines ?? []
        replayPage = nil
        recorder.onPlaybackTime = { [weak self] time in
            guard let self, self.scrubbing == nil else { return }
            self.showReplay(at: time)
        }
        enter(.replaying)
        showReplay(at: 0)
        if time > 0 { recorder.seek(to: time) }
        return true
    }

    /// Shows the ink as it was at `time`, and turns to the page being written on when that changes.
    func showReplay(at time: TimeInterval) {
        guard let replay else { return }
        canvas?.showReplay(replay, at: time)
        guard let page = replay.page(at: time), page != replayPage, let index = document.index(of: page) else { return }
        replayPage = page
        if index != currentPage { go(to: index) }
    }

    /// The position slider moved under a finger. The sound plays on; `seekReplay` takes it there once the slider is let go.
    func scrubReplay(to time: TimeInterval) {
        guard replay != nil else { return }
        scrubbing = time
        showReplay(at: time)
    }

    func seekReplay(to time: TimeInterval) {
        guard replay != nil else { return }
        scrubbing = nil
        recorder.seek(to: time)
    }

    private func stopReplay() {
        recorder.onPlaybackTime = nil
        recorder.stopPlayback()
        scrubbing = nil
        replay = nil
        replayLines = []
        canvas?.showReplay(nil, at: 0)
    }

    /// A page forward or back. While presenting, each page is shown whole.
    func step(_ delta: Int) {
        guard let index = owlAdjacentPage(from: currentPage, delta: delta) else { return }
        guard index != currentPage else { return }
        show(index)
    }

    // MARK: Links

    func addLink(to target: UUID) { addLink(PageLink(target: target)) }

    func addLink(_ link: PageLink) {
        let title = LinkTitles(pages: document.pages, notebooks: notebookTitles).title(for: link)
        addItem(.link(link), size: PageLinkArt.size(for: title), actionName: String(localized: "Add Link"))
    }

    /// Opens what a link points at. For a page of this notebook it remembers where it was followed from.
    func follow(_ link: PageLink, from origin: UUID, directoryItem: UUID? = nil) {
        switch link.destination {
        case .page(let target):
            guard let index = document.index(of: target) else {
                LegacyAccessibility.Announcement(String(localized: "The page this link opened was deleted")).post()
                return
            }
            canvas?.select(nil)
            if let directoryItem, mode != .presenting,
               let heading = document.pages[index].items.first(where: { $0.id == directoryItem && $0.text != nil }),
               canvas?.place() != nil {
                showVideoNote(on: document.pages[index], at: heading.center)
            } else {
                show(index)
            }
            linkReturn = document.index(of: origin) == index ? nil : origin
        case .web(let url):
            canvas?.select(nil)
            if let number = link.repeatedSourcePage {
                owlNotice("原 PDF 第 \(number) 页有多个副本。请编辑链接，选择要跳转的笔记页。")
            } else if let missing = link.owlMissingSourcePage {
                // B03 选页留下的缺失目标：说明去向，不打开假网址。
                owlNotice(String(localized: "链接目标缺失：原第 \(missing) 页未导入"))
            }
            else if link.owlVideoLink { if let id = link.owlVideoID { openOwlVideoBookmark?(id) } }
            else if link.owlRecordingLink { if let id = link.owlRecordingID { openRecording?(id) } }
            else { openURL(url) }
        case .notebook(let notebook, let page, _):
            canvas?.select(nil)
            openNotebook?(notebook, page, origin)
        }
    }

    func goBack() {
        guard let index = linkReturn.flatMap(document.index(of:)) else { return dismissLinkReturn() }
        show(index)
    }

    func dismissLinkReturn() { linkReturn = nil }

    // MARK: View history and bookmarks

    /// The pages have come to rest somewhere: remember the view for stepping back to.
    /// Called by the canvas when scrolling and zooming settle; near-duplicates are dropped.
    func noteViewSettled() {
        guard !restoringView, mode == .writing || mode == .focus, let place = canvas?.place() else { return }
        var history = viewHistory
        history.record(place)
        if history != viewHistory { viewHistory = history }
    }

    func viewBack() {
        noteViewSettled()
        var history = viewHistory
        guard let target = history.back() else { return }
        viewHistory = history
        restoreView(target)
    }

    func viewForward() {
        noteViewSettled()
        var history = viewHistory
        guard let target = history.forward() else { return }
        viewHistory = history
        restoreView(target)
    }

    /// Goes to a saved view, with the layers it saved showing. Where the
    /// reader was is recorded first, so view-back returns there.
    func jump(to bookmark: OwlViewBookmark) {
        bookmarkViewTask?.cancel()
        noteViewSettled()
        applyLayerVisibility(bookmark.layerVisibility)
        restoreView(bookmark.place)
        var history = viewHistory
        history.record(bookmark.place)
        viewHistory = history
    }

    /// Return to a timestamp in the note, preserving the reader's zoom
    /// and giving View Back a destination even across pages and boards.
    func showVideoNote(on page: NotebookPage, at point: CGPoint) {
        guard let current = canvas?.place(),
              let place = current.focusingVideoNote(page: page.id, center: point, board: page.isBoard) else {
            owlNotice("暂时无法定位这个时间点")
            return
        }
        bookmarkViewTask?.cancel()
        noteViewSettled()
        restoreView(place)
        var history = viewHistory
        history.record(place)
        viewHistory = history
    }

    func restoreView(_ place: EditorPlace) {
        guard let index = document.index(of: place.pageID) else {
            LegacyAccessibility.Announcement(String(localized: "这一页已被删除")).post()
            return
        }
        restoringView = true
        canvas?.select(nil)
        canvas?.restore(place: place)
        pageDidChange(index)
        // The scroll the restore causes settles a moment later; don't record it over the history.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            self?.restoringView = false
        }
    }

    // MARK: Eyedropper

    /// Arms page colour sampling: the panel closes, the reader taps the page, `apply` gets that colour.
    func armEyedropper(apply: @escaping (UInt32) -> Void) {
        eyedropperApply = apply
        eyedropperArmed = true
        canvas?.setEyedropper(true)
        LegacyAccessibility.Announcement(String(localized: "取色：点页面任意处")).post()
    }

    func cancelEyedropper() {
        guard eyedropperArmed else { return }
        eyedropperArmed = false
        eyedropperApply = nil
        canvas?.setEyedropper(false)
    }

    /// The canvas sampled a colour (nil when the tap landed off the pages).
    func eyedropperPicked(_ tint: UInt32?) {
        let apply = eyedropperApply
        cancelEyedropper()
        guard let tint, let apply else { return }
        apply(tint)
        LegacyAccessibility.Announcement(String(localized: "已取色 \(OwlPenPaletteSelection.hex(tint))")).post()
    }

    private func show(_ index: Int) {
        if mode == .presenting {
            canvas?.present(page: index)
        } else {
            go(to: index)
        }
    }

    /// New objects land on the current layer, as in ZoomNotes. Untagged older objects stay on the base layer.
    var owlCurrentLayer: OwlLayer? {
        shownPage.flatMap { OwlLayers.current(on: $0, notebook: document.id) }
    }

    @discardableResult
    func tagCurrentLayer(_ item: inout PageItem, onPage pageID: UUID? = nil) -> Bool {
        guard let target = pageID ?? shownPage?.id, let layer = document.writableLayer(on: target) else {
            owlNotice("目标页图层不可写，请先显示或解锁图层")
            return false
        }
        let assigned = item.text == nil ? nil : routedLayer(pageID: target, name: ZNTextStyle.current.assignedLayerName, legacy: nil, item: item.id)
        item.raw["layer"] = .string((assigned ?? layer.id).uuidString)
        return true
    }

    @discardableResult
    func insertVideoHeading(_ title: String, on page: NotebookPage, drop: CGPoint?) -> Bool {
        guard !document.isReadOnly, !document.isSetAside, let index = document.index(of: page.id),
              !title.isEmpty else { return false }
        let sheet = CGRect(origin: .zero, size: page.sheetSize)
        let visible = canvas?.visibleRect(ofPage: index) ?? sheet
        let inside = visible.intersection(sheet)
        let area = page.isBoard ? visible : (inside.isEmpty ? sheet : inside)
        var box = TextBox(string: String(title.prefix(240)))
        box.fontSize = 22
        box.isBold = true
        let width = min(area.width, min(520, max(120, area.width - 48)))
        guard width > 0 else { return false }
        let height = box.height(width: width)
        let bounds = page.isBoard ? (canvas?.workspaceRect(ofPage: index) ?? area) : sheet
        var x = drop?.x ?? area.minX + min(24, (area.width - width) / 2)
        x = max(bounds.minX, min(x, bounds.maxX - width))
        var y = drop?.y ?? area.minY + 20
        if drop == nil {
            // Keep nearby writing and earlier titles in place. Prefer the
            // first free vertical band in the reader's current viewport.
            var occupied = page.items.map {
                CGRect(x: $0.center.x - $0.size.width / 2, y: $0.center.y - $0.size.height / 2,
                       width: $0.size.width, height: $0.size.height)
            }
            if let ink = document.loadedInk(page.id) { occupied += ink.strokes.map(\.renderBounds) }
            for rect in occupied.sorted(by: { $0.minY < $1.minY }) {
                if CGRect(x: x, y: y, width: width, height: height).intersects(rect.insetBy(dx: -4, dy: -6)) {
                    y = rect.maxY + 8
                }
            }
            guard y + height <= bounds.maxY else {
                owlNotice("下方空间不足，请长按空白处设置落点或新增一页")
                return false
            }
        }
        y = max(bounds.minY, min(y, bounds.maxY - height))
        var item = PageItem(content: .text(box), center: CGPoint(x: x + width / 2, y: y + height / 2),
                            size: CGSize(width: width, height: height))
        guard tagCurrentLayer(&item, onPage: page.id) else { return false }
        item.owlRich = OwlRichText(paragraphs: [.init(line: 0, heading: 1)])
        let inserted = item
        document.updateItems(onPage: page.id, actionName: "插入小节标题") { $0.append(inserted) }
        canvas?.revealInsertedPhoto(onPage: page.id, frame: CGRect(x: x, y: y, width: width, height: height))
        return true
    }

    /// Puts everything selected — the single object, the multi pick, and lasso-caught ink —
    /// on a layer, and says what moved. Moving into a hidden layer hides it at once; moving
    /// into a locked layer is refused by the callers that offer the choice.
    @discardableResult
    func setSelectedLayer(_ layerID: UUID) -> Int {
        guard !document.isReadOnly else { return 0 }
        let objects = owlTransferTargets()
        guard (owlLassoObjects.isEmpty && owlMultiIDs.isEmpty && selection == nil) || objects != nil else {
            owlNotice("选区跨页或包含受保护内容，请分页面操作")
            return 0
        }
        if let (pageID, targets) = objects {
            guard let index = document.index(of: pageID), !targets.contains(where: { $0.owlLocked }),
                  OwlLayers.layers(forPage: document.pages[index], notebook: document.id)
                    .contains(where: { $0.id == layerID && $0.visible && !$0.locked }) else {
                owlNotice("选区已锁定或目标图层不可写，未移动")
                return 0
            }
        }
        let expected = inkSelectionCount
        guard expected > 0 || objects != nil else { owlNotice("请先选择对象或笔迹"); return 0 }
        document.undoManager.beginUndoGrouping()
        defer { document.undoManager.endUndoGrouping() }
        var moved = expected > 0 ? (canvas?.moveInkSelectionToLayer(layerID) ?? 0) : 0
        guard moved == expected else { owlNotice("笔迹选区已变化或图层不可写，未移动"); return 0 }
        if let (pageID, targets) = objects {
            let ids = Set(targets.map(\.id))
            if !ids.isEmpty {
                document.updateItems(onPage: pageID, actionName: String(localized: "移到图层")) { items in
                    for index in items.indices where ids.contains(items[index].id) {
                        items[index].raw["layer"] = .string(layerID.uuidString)
                    }
                }
                moved += ids.count
            }
        }
        canvas?.refreshItemViews()
        if moved > 0 {
            let name = shownPage.flatMap { OwlLayers.definitions(for: $0, notebook: document.id).first { $0.id == layerID }?.name } ?? "图层"
            owlEditNotice = "已把 \(moved) 项移到「\(name)」"
            LegacyAccessibility.Announcement(owlEditNotice ?? "").post()
        }
        return moved
    }

    func setLinkLabel(_ label: String) {
        updateSelectedItem(actionName: String(localized: "Rename Link")) { item in
            guard var link = item.link else { return }
            link.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
            item.content = .link(link)
        }
    }

    /// One undo step for a change to the selected item, or for a whole `run` of them.
    private func updateSelectedItem(actionName: String, run: UUID? = nil, _ change: (inout PageItem) -> Void) {
        guard let selection else { return }
        if var draft = draftItem(selection.itemID) {
            change(&draft)
            if textDraft != draft {
                textDraft = draft
                canvas?.refreshTextEditor()
            }
            return
        }
        document.updateItems(onPage: selection.pageID, actionName: actionName, run: run) { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
            change(&items[index])
        }
    }

    // MARK: Study tape

    func addTape() {
        let last = UserDefaults.standard.string(forKey: SettingsKey.tapeColor).flatMap(TapeColor.init(rawValue:)) ?? .mustard
        addItem(.tape(last), size: TapeArt.defaultSize, actionName: String(localized: "Add Study Tape"))
    }

    func toggleTape(_ id: UUID) {
        if liftedTapes.remove(id) == nil { liftedTapes.insert(id) }
        canvas?.tapesDidChange()
        LegacyAccessibility.Announcement(liftedTapes.contains(id) ? String(localized: "Tape lifted") : String(localized: "Tape put back")).post()
    }

    func coverAllTapes() {
        guard !liftedTapes.isEmpty else { return }
        liftedTapes = []
        canvas?.tapesDidChange()
    }

    func setTapeColor(_ color: TapeColor) {
        guard selection != nil else { return }
        UserDefaults.standard.set(color.rawValue, forKey: SettingsKey.tapeColor)
        updateSelectedItem(actionName: String(localized: "Tape Colour")) { item in
            if item.tape != nil { item.content = .tape(color) }
        }
    }

    // MARK: Today's events

    /// Prints the day's events on the current page as a text box, which can then be moved, restyled or deleted.
    func addAgenda(_ events: [AgendaEvent], on day: Date = .now) {
        guard !document.isReadOnly, let page = shownPage else { return }
        var box = TextBox(string: Agenda.text(for: events, heading: page.day == nil ? day.formatted(.dayName) : nil))
        box.fontSize = 13
        let width = min(max(box.naturalWidth(limit: page.sheetSize.width * 0.6), 150), page.sheetSize.width * 0.6)
        addItem(.text(box), size: CGSize(width: width, height: box.height(width: width)), actionName: String(localized: "Add Today's Events"))
    }

    // MARK: Text boxes

    static let addTextAction = String(localized: "Add Text Box")

    /// Ask for an exact page position, instead of dropping an empty box at the viewport centre.
    func addText() {
        guard !document.isReadOnly, !isEditingText, mode == .writing || mode == .focus else { return }
        if !isPlacingText { canvas?.select(nil) }
        setTextPlacement(!isPlacingText)
    }

    func setTextPlacement(_ placing: Bool) {
        guard placing != isPlacingText else { return }
        isPlacingText = placing
        canvas?.textInputDidChange()
    }

    func placeText(onPage pageID: UUID, at point: CGPoint) {
        guard document.writableLayer(on: pageID) != nil else {
            owlEditNotice = "当前图层已锁定或隐藏，不能添加，请在图层里选可写图层"
            setTextPlacement(false)
            return
        }
        guard isPlacingText, !isEditingText, !document.isReadOnly,
              let index = document.index(of: pageID), let canvas else { return }
        let page = document.pages[index]
        let box = ZNTextStyle.current.box()
        // D05: 220pt wide (narrower only when the paper itself is), and
        // the tap is the box's exact top-left — no silent clamping.
        let width = max(1, min(TextPlacement.defaultWidth, page.size.width))
        let size = CGSize(width: width, height: box.height(width: width))
        let anchor = TextPlacement.exactAnchor(at: point)
        var draft = PageItem(content: .text(box), center: CGPoint(x: anchor.x + width / 2, y: anchor.y + size.height / 2), size: size)
        guard tagCurrentLayer(&draft, onPage: pageID) else { return }
        if page.isBoard, openBoard != pageID { go(to: index, animated: false) }
        textDraft = draft
        canvas.select(ItemSelection(pageID: pageID, itemID: draft.id))
        canvas.editText()
        if !isEditingText {
            textDraft = nil
            canvas.select(nil)
        }
        setTextPlacement(!isEditingText)
    }

    /// Double-tapping an object starts a text box the same size, centred on it (ZoomNotes):
    /// a draft until words are typed, so backing out leaves the page as it was.
    func beginTextOver(_ item: PageItem, onPage pageID: UUID) {
        guard !document.isReadOnly, !isEditingText, document.index(of: pageID) != nil, let canvas else { return }
        var draft = PageItem(content: .text(ZNTextStyle.current.box()), center: item.center,
                             size: CGSize(width: max(item.size.width, PageItem.minimumWidth),
                                          height: max(item.size.height, 28)),
                             rotation: item.rotation)
        guard tagCurrentLayer(&draft, onPage: pageID) else { return }
        textDraft = draft
        canvas.select(ItemSelection(pageID: pageID, itemID: draft.id))
        canvas.editText()
        if !isEditingText {
            textDraft = nil
            canvas.select(nil)
        }
    }

    /// D06 双击空白： a text box filling the page (36pt margins), as a
    /// draft until words are typed.
    func beginFullPageText(onPage pageID: UUID) {
        guard !document.isReadOnly, !isEditingText,
              let index = document.index(of: pageID), let canvas else { return }
        let page = document.pages[index]
        let frame = TextPlacement.fullPageBox(page: page.sheetSize)
        var draft = PageItem(content: .text(ZNTextStyle.current.box()),
                             center: CGPoint(x: frame.midX, y: frame.midY), size: frame.size)
        guard tagCurrentLayer(&draft, onPage: pageID) else { return }
        textDraft = draft
        canvas.select(ItemSelection(pageID: pageID, itemID: draft.id))
        canvas.editText()
        if !isEditingText {
            textDraft = nil
            canvas.select(nil)
        }
    }

    /// D06 两指双击： a 220pt box whose top-left is the tap, exactly.
    func beginTextAt(_ point: CGPoint, onPage pageID: UUID) {
        guard !document.isReadOnly, !isEditingText,
              document.index(of: pageID) != nil, let canvas else { return }
        let box = ZNTextStyle.current.box()
        let width = TextPlacement.defaultWidth
        let size = CGSize(width: width, height: box.height(width: width))
        let anchor = TextPlacement.exactAnchor(at: point)
        var draft = PageItem(content: .text(box),
                             center: CGPoint(x: anchor.x + width / 2, y: anchor.y + size.height / 2),
                             size: size)
        guard tagCurrentLayer(&draft, onPage: pageID) else { return }
        textDraft = draft
        canvas.select(ItemSelection(pageID: pageID, itemID: draft.id))
        canvas.editText()
        if !isEditingText {
            textDraft = nil
            canvas.select(nil)
        }
    }

    func clearTextDraft() { textDraft = nil }

    func draftItem(_ id: UUID) -> PageItem? {
        textDraft?.id == id ? textDraft : nil
    }

    /// With a `run`, every change made under it is one undo step: a new `UUID` for each slide of a knob.
    func updateText(run: UUID? = nil, _ change: (inout TextBox) -> Void) {
        updateSelectedItem(actionName: String(localized: "Text Style"), run: run) { item in
            guard var box = item.text else { return }
            let before = box
            change(&box)
            guard box != before else { return }
            item.content = .text(box)
            item = item.fittedToText()
            item.raw["agenda"] = nil
        }
    }

    /// The type a whole point or more larger or smaller. Steps within a second of one another are one undo step.
    func stepTextSize(by points: Int) {
        let now = ContinuousClock.now
        if sizeSteps.map({ now - $0.last > .seconds(1) }) ?? true { sizeSteps = (UUID(), now) }
        sizeSteps?.last = now
        updateText(run: sizeSteps?.run) { $0.fontSize = TextBox.size($0.fontSize, steppedBy: points) }
    }

    var selectedItem: PageItem? {
        guard let selection = owlSingleTarget else { return nil }
        if let draft = draftItem(selection.itemID) { return draft }
        guard let page = document.pages.first(where: { $0.id == selection.pageID }) else { return nil }
        return page.items.first { $0.id == selection.itemID }
    }

    // MARK: Pictures and stickers

    /// Places a new item and selects it: where it was dropped, or in the middle of what's showing of the current page.
    func addItem(_ content: PageItem.Content, size: CGSize, onPage index: Int? = nil, at point: CGPoint? = nil,
                 actionName: String = String(localized: "Add to Page"), source: String? = nil,
                 configure: (inout PageItem) -> Void = { _ in }) {
        let index = index ?? currentPage
        guard document.pages.indices.contains(index) else { return }
        guard !document.isReadOnly else {
            // B04: refused at the document layer, and said out loud.
            owlEditNotice = document.isUserReadOnly
                ? OwlUserReadOnly.reason(title: document.title)
                : String(localized: "这本笔记是只读的，不能添加内容")
            return
        }
        guard document.writableLayer(on: document.pages[index].id) != nil else {
            owlEditNotice = "当前图层已锁定或隐藏，不能添加，请在图层里选可写图层"
            return
        }
        let page = document.pages[index]
        // A whiteboard is opened first, so the new thing lands in the part of it that is looked at.
        if page.isBoard { go(to: index, animated: false) }
        var centre = point ?? canvas?.visibleCenter(ofPage: index) ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2)
        // Never exactly on top of the last one placed.
        let taken = page.items.map(\.center)
        while taken.contains(where: { abs($0.x - centre.x) < 6 && abs($0.y - centre.y) < 6 }), centre.y + 28 < page.size.height {
            centre = CGPoint(x: min(centre.x + 28, page.size.width), y: centre.y + 28)
        }
        var item = PageItem(content: content, center: centre, size: size)
        item.source = source
        configure(&item)
        guard tagCurrentLayer(&item, onPage: page.id) else { return }
        document.updateItems(onPage: page.id, actionName: actionName) { $0.append(item) }
        canvas?.select(ItemSelection(pageID: page.id, itemID: item.id))
    }

    /// Stores a picture in the notebook and places it on a page, sized to sit comfortably on it.
    func addPicture(_ data: Data) async throws {
        guard let image = UIImage(data: data) else { throw ImportError.unreadable }
        try await addPicture(image)
    }

    func addPicture(_ image: UIImage, onPage index: Int? = nil, at point: CGPoint? = nil) async throws {
        guard !document.isReadOnly else {
            owlEditNotice = OwlUserReadOnly.reason(title: document.title)
            return
        }
        let initial = index ?? currentPage
        guard document.pages.indices.contains(initial) else { throw OwlDocumentError("原页面已移除") }
        let targetID = document.pages[initial].id
        let picture = try await Task.detached(priority: .userInitiated) { try PhotoImport.picture(image) }.value
        try Task.checkCancellation()
        let file = try await document.package.writeAsset(picture.data, ext: picture.ext)
        guard !Task.isCancelled, !document.isReadOnly, !document.isSetAside,
              let index = document.index(of: targetID) else {
            try? FileManager.default.removeItem(at: document.package.assetURL(file))
            try Task.checkCancellation()
            throw OwlDocumentError("原页面已移除或不可编辑")
        }
        guard document.writableLayer(on: document.pages[index].id) != nil else {
            try? FileManager.default.removeItem(at: document.package.assetURL(file))
            throw OwlDocumentError("当前图层已锁定或隐藏，请先选择可写图层")
        }
        let page = document.pages[index].sheetSize
        let fit = min(page.width * 0.55 / picture.size.width, page.height * 0.4 / picture.size.height)
        addItem(.image(file: file), size: CGSize(width: (picture.size.width * fit).rounded(), height: (picture.size.height * fit).rounded()),
                onPage: index, at: point)
        // F: a confirmed picture joins the recording timeline at once.
        if let selection, document.pages.indices.contains(index) {
            recorder.stamp(itemIDs: [selection.itemID], pageID: document.pages[index].id)
        }
    }

    /// A local video placed on the page like a picture: `poster` is its thumbnail, and the item carries the
    /// movie's asset name so tapping it plays. Selected on landing, ready to drag or resize; no timestamp
    /// chip and no link is made for it. False when the page is gone or read-only.
    @discardableResult
    func addLocalVideoItem(poster: UIImage, videoFile: String, sourceID: UUID, title: String,
                           duration: Double?, pageID: UUID) async throws -> Bool {
        guard !document.isReadOnly, document.index(of: pageID) != nil else { return false }
        let stored = try await Task.detached(priority: .userInitiated) { try PhotoImport.picture(poster) }.value
        guard !document.isReadOnly, document.index(of: pageID) != nil else { return false }
        let file = try await document.package.writeAsset(stored.data, ext: stored.ext)
        guard !document.isReadOnly, !document.isSetAside, let index = document.index(of: pageID),
              document.writableLayer(on: pageID) != nil else {
            try? FileManager.default.removeItem(at: document.package.assetURL(file))
            return false
        }
        let page = document.pages[index].sheetSize
        let fit = min(page.width * 0.55 / stored.size.width, page.height * 0.4 / stored.size.height)
        addItem(.image(file: file),
                size: CGSize(width: (stored.size.width * fit).rounded(), height: (stored.size.height * fit).rounded()),
                onPage: index, actionName: "添加相册视频") { item in
            item.localVideoFile = videoFile
            item.localVideoSourceID = sourceID
            item.localVideoTitle = title
            item.localVideoDuration = duration
        }
        return true
    }

    /// A video timestamp chip, with its screenshot tight underneath when
    /// there is one, appended below the marks already on the page so they
    /// line up in the order they were taken (wrapping to a fresh column at
    /// the foot of the page). Nothing is selected afterwards: no edit bar
    /// pops up over a screenshot the user only meant to file away.
    @discardableResult
    func addVideoMark(picture: UIImage?, link: PageLink, onPage index: Int) async throws -> Bool {
        guard document.pages.indices.contains(index) else { return false }
        return try await addVideoMark(picture: picture, link: link, pageID: document.pages[index].id)
    }

    @discardableResult
    func addVideoMark(picture: UIImage?, link: PageLink, pageID: UUID,
                      drop: CGPoint? = nil, inViewport: Bool = false,
                      actionName: String = "添加视频时间点") async throws -> Bool {
        guard !document.isReadOnly, document.index(of: pageID) != nil else { return false }
        var savedImage: (file: String, size: CGSize)?
        if let picture {
            let stored = try await Task.detached(priority: .userInitiated) { try PhotoImport.picture(picture) }.value
            guard !document.isReadOnly, document.index(of: pageID) != nil else { return false }
            let file = try await document.package.writeAsset(stored.data, ext: stored.ext)
            savedImage = (file, stored.size)
        }
        // Re-resolve by ID after every suspension. A page may have moved or
        // been deleted while the image was encoded or written.
        guard !document.isReadOnly, let index = document.index(of: pageID) else { return false }
        let page = document.pages[index]
        let sheet = page.sheetSize
        let image = savedImage.map { stored -> (file: String, size: CGSize) in
            let size = OwlVideoItemPairs.fittedScreenshotSize(
                natural: stored.size,
                sheet: sheet,
                rememberedWidth: OwlVideoItemPairs.rememberedScreenshotWidth()
            )
            return (stored.file, size)
        }
        let chipSize = PageLinkArt.compactSize(for: link.label, recording: link.owlRecordingLink)
        let outsideChipHeight = image != nil ? chipSize.height + 2 : 0
        let blockWidth = max(chipSize.width, image?.size.width ?? 0)
        let blockHeight = image != nil ? (outsideChipHeight + (image?.size.height ?? 0)) : chipSize.height
        let margin: CGFloat = 44, gap: CGFloat = 18
        // Append after the last thing on THIS page, whatever it was:
        // handwriting, something she added, or the previous screenshot.
        // Other pages never count, so coming back to an early page to add
        // a screenshot continues from that page's own last content.
        var candidates: [(left: CGFloat, bottom: CGFloat)] = page.items.map {
            ($0.center.x - $0.size.width / 2, $0.center.y + $0.size.height / 2)
        }
        if let ink = document.loadedInk(page.id), !ink.strokes.isEmpty {
            let bounds = ink.bounds
            if bounds.width > 0, bounds.height > 0 {
                candidates.append((bounds.minX, bounds.maxY))
            }
            if let lastStroke = ink.strokes.last {
                let stroke = lastStroke.renderBounds
                if stroke.width > 0, stroke.height > 0 {
                    candidates.append((stroke.minX, stroke.maxY))
                }
            }
        }
        var x = margin, y = margin
        if let last = candidates.max(by: { $0.bottom < $1.bottom }) {
            x = min(max(last.left, margin), max(margin, sheet.width - margin - blockWidth))
            y = last.bottom + gap
        }
        if y + blockHeight > sheet.height - margin {
            let nextX = x + blockWidth + 28
            if nextX + blockWidth <= sheet.width - margin {
                x = nextX
                y = margin
            } else {
                // No free column: clamp back onto the sheet instead of
                // placing the chip below the page, where it is invisible
                // and the import looks like it did nothing.
                x = min(max(x, margin), max(margin, sheet.width - margin - blockWidth))
                y = max(margin, sheet.height - margin - blockHeight)
            }
        }
        if let drop {
            x = drop.x
            y = drop.y
        } else if inViewport, let visible = canvas?.visibleRect(ofPage: index) {
            x = visible.midX - blockWidth / 2
            y = visible.midY - blockHeight / 2
        }
        x = min(max(0, x), max(0, sheet.width - blockWidth))
        y = min(max(0, y), max(0, sheet.height - blockHeight))
        var chip = PageItem(content: .link(link),
                            center: CGPoint(x: x + chipSize.width / 2, y: y + chipSize.height / 2),
                            size: chipSize)
        chip.source = OwlVideoItemPairs.markSource
        var placed: [PageItem]
        if let image {
            var shot = PageItem(content: .image(file: image.file),
                                center: CGPoint(x: x + image.size.width / 2,
                                                y: y + image.size.height / 2),
                                size: image.size)
            shot.source = OwlVideoItemPairs.markSource
            chip.owlVideoShotID = shot.id
            chip.center = OwlVideoItemPairs.labelCenter(shot: shot, label: chip.size)
            // Last item draws above the screenshot and receives the tap.
            placed = [shot, chip]
        } else {
            placed = [chip]
        }
        document.updateItems(onPage: page.id, actionName: actionName) { $0.append(contentsOf: placed) }
        if currentPage == index { canvas?.select(nil) }
        return true
    }

    /// Stores each picture in the notebook and makes it a page of its own at `position`, as one undo step.
    func addPicturePages(_ images: [UIImage], at position: Int) async throws {
        guard !document.isReadOnly else {
            owlEditNotice = OwlUserReadOnly.reason(title: document.title)
            return
        }
        var pages: [NotebookPage] = []
        for image in images {
            let picture = try await Task.detached(priority: .userInitiated) { try PhotoImport.picture(image, longSide: 2400) }.value
            let file = try await document.package.writeAsset(picture.data, ext: picture.ext)
            pages.append(DocumentScan.page(file: file, pictureSize: picture.size))
        }
        guard !pages.isEmpty, !document.isReadOnly else { return }
        insert(pages, at: position, actionName: String(localized: "Paste Picture"))
    }

    /// Places one of the user's own stickers. The notebook keeps its own copy, and one copy serves every placement.
    func addSticker(_ sticker: CustomSticker) async throws {
        guard !document.isReadOnly else {
            owlEditNotice = OwlUserReadOnly.reason(title: document.title)
            return
        }
        guard document.pages.indices.contains(currentPage) else { return }
        let placed = document.pages.lazy.filter(\.hasItems).flatMap(\.items).first { $0.source == sticker.id && $0.assetFile != nil }
        var file = placed?.assetFile, shape = placed?.cropped(to: nil).size
        if let name = file, !FileManager.default.fileExists(atPath: document.package.assetURL(name).path(percentEncoded: false)) { file = nil }
        if file == nil {
            let url = sticker.url
            let picture = try await Task.detached(priority: .userInitiated) {
                guard let image = UIImage(contentsOfFile: url.path(percentEncoded: false)) else { throw ImportError.unreadable }
                return try PhotoImport.picture(image)
            }.value
            file = try await document.package.writeAsset(picture.data, ext: picture.ext)
            shape = picture.size
        }
        guard let file, let shape, let page = shownPage?.sheetSize else { return }
        let fit = min(150, page.width * 0.4) / max(shape.width, shape.height, 1)
        addItem(.image(file: file), size: CGSize(width: (shape.width * fit).rounded(), height: (shape.height * fit).rounded()), source: sticker.id)
    }

    // MARK: Photos from the camera

    private enum CameraInsertionError: LocalizedError {
        case missingPage, noRoom, noAsset, noAttachment
        var errorDescription: String? {
            switch self {
            case .missingPage: "拍摄时的页面已不可用。"
            case .noRoom: "当前页面没有足够空间。"
            case .noAsset: "照片文件没有保存成功。"
            case .noAttachment: "没有能把照片附到笔记页上。"
            }
        }
    }

    struct CameraTarget {
        let pageID: UUID
        let visible: CGRect
    }

    struct CameraReceipt {
        let pageID: UUID
        let itemID: UUID
        let frame: CGRect
    }

    func cameraTarget() -> CameraTarget? {
        guard !document.isReadOnly, !document.isSetAside, document.pages.indices.contains(currentPage) else { return nil }
        let page = document.pages[currentPage]
        return CameraTarget(pageID: page.id,
                            visible: canvas?.visibleRect(ofPage: currentPage) ?? CGRect(origin: .zero, size: page.size))
    }

    /// Returns a receipt only once the photo file and the page's image item both exist.
    func insertCapturedPhoto(_ image: UIImage, at target: CameraTarget) async throws -> CameraReceipt {
        let picture = try await Task.detached(priority: .userInitiated) {
            try PhotoImport.picture(image, longSide: 2400)
        }.value
        guard !picture.data.isEmpty else { throw CameraInsertionError.noAsset }
        guard !document.isReadOnly, !document.isSetAside, document.index(of: target.pageID) != nil else {
            throw CameraInsertionError.missingPage
        }
        let file = try await document.package.writeAsset(picture.data, ext: picture.ext)
        let url = document.package.assetURL(file)
        var attached = false
        defer { if !attached { try? FileManager.default.removeItem(at: url) } }
        let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard bytes == picture.data.count else { throw CameraInsertionError.noAsset }
        guard !document.isReadOnly, !document.isSetAside, let index = document.index(of: target.pageID) else {
            throw CameraInsertionError.missingPage
        }
        guard let frame = CameraMediaPlacement.frame(picture: picture.size, visible: target.visible,
                                                       page: document.pages[index].size) else {
            throw CameraInsertionError.noRoom
        }
        var item = PageItem(content: .image(file: file), center: CGPoint(x: frame.midX, y: frame.midY), size: frame.size)
        guard tagCurrentLayer(&item, onPage: target.pageID) else { throw CameraInsertionError.noAttachment }
        document.updateItems(onPage: target.pageID, actionName: String(localized: "Take Photo")) { $0.append(item) }
        attached = document.pages.first { $0.id == target.pageID }?.items.contains { $0.id == item.id } == true
        guard attached else { throw CameraInsertionError.noAttachment }
        recorder.stamp(itemIDs: [item.id], pageID: target.pageID)
        return CameraReceipt(pageID: target.pageID, itemID: item.id, frame: frame)
    }

    @discardableResult
    func showCapturedPhoto(_ receipt: CameraReceipt) -> Bool {
        guard let index = document.index(of: receipt.pageID),
              document.pages[index].items.contains(where: { $0.id == receipt.itemID }) else { return false }
        // Preserve the current viewport if it still shows the original page.
        if currentPage != index { go(to: index, animated: false) }
        canvas?.revealInsertedPhoto(onPage: receipt.pageID, frame: receipt.frame)
        return true
    }

    private var photoRun: (id: UUID, pageID: UUID, run: PhotoRun)?
    private var photoQueue: Task<Void, Never>?

    /// Lays out what the camera takes from here on, sized to what is showing of the current page.
    func beginPhotos() -> Bool {
        guard !document.isReadOnly, !document.isSetAside, photoRun == nil,
              document.pages.indices.contains(currentPage) else { return false }
        let page = document.pages[currentPage]
        let visible = canvas?.visibleRect(ofPage: currentPage) ?? CGRect(origin: .zero, size: page.sheetSize)
        let bounds = page.isBoard
            ? CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: page.size.height - visible.minY)
            : CGRect(origin: .zero, size: page.size)
        let inside = bounds.insetBy(dx: PhotoRun.margin, dy: PhotoRun.margin)
        photoRun = (UUID(), page.id, PhotoRun(visible: visible, bounds: inside.isEmpty ? bounds : inside))
        return true
    }

    /// Stores a photo and places it after the one before, in the order they were taken.
    func addPhoto(_ data: Data) async throws {
        guard let id = photoRun?.id else { throw CameraInsertionError.missingPage }
        let previous = photoQueue
        let placing = Task { @MainActor in
            await previous?.value
            try await placePhoto(data, runID: id)
        }
        photoQueue = Task { _ = try? await placing.value }
        try await placing.value
    }

    /// Once the last photo is placed, shows the page it went on.
    func endPhotos() {
        guard let id = photoRun?.id else { return }
        if photoQueue == nil || document.isSetAside {
            photoRun = nil
            return
        }
        let queue = photoQueue
        Task { @MainActor in
            await queue?.value
            guard let run = photoRun, run.id == id else { return }
            photoRun = nil
            photoQueue = nil
            if run.run.last != nil, let index = document.index(of: run.pageID) {
                go(to: index, animated: false)
                if let frame = run.run.last { canvas?.revealInsertedPhoto(onPage: run.pageID, frame: frame) }
            }
        }
    }

    private func photoInsertion(_ id: UUID) throws -> (id: UUID, pageID: UUID, run: PhotoRun) {
        guard !document.isReadOnly, !document.isSetAside, let current = photoRun, current.id == id,
              document.index(of: current.pageID) != nil else { throw CameraInsertionError.missingPage }
        return current
    }

    private func placePhoto(_ data: Data, runID: UUID) async throws {
        _ = try photoInsertion(runID)
        let picture = try await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: data) else { throw ImportError.unreadable }
            return try PhotoImport.picture(image, longSide: 2400)
        }.value
        _ = try photoInsertion(runID)
        let file = try await document.package.writeAsset(picture.data, ext: picture.ext)
        var current = try photoInsertion(runID)
        guard var index = document.index(of: current.pageID) else { throw CameraInsertionError.missingPage }
        let size = current.run.size(for: picture.size)
        var frame = current.run.place(size)
        if frame == nil {
            let new = document.newPage(after: index)
            let bounds = CGRect(origin: .zero, size: new.size)
            let inside = bounds.insetBy(dx: PhotoRun.margin, dy: PhotoRun.margin)
            current.run.turnPage(to: inside.isEmpty ? bounds : inside)
            frame = current.run.place(size)
            guard frame != nil else { throw CameraInsertionError.noRoom }
            document.insertPages([new], at: index + 1)
            index += 1
        }
        guard let frame else { throw CameraInsertionError.noRoom }
        current.pageID = document.pages[index].id
        photoRun = current
        // Commit the run's exact placement, without the interactive Add path nudging it or changing pages mid-capture.
        var item = PageItem(content: .image(file: file), center: CGPoint(x: frame.midX, y: frame.midY), size: frame.size)
        guard tagCurrentLayer(&item, onPage: current.pageID) else { throw CameraInsertionError.noAttachment }
        document.updateItems(onPage: current.pageID, actionName: String(localized: "Take Photo")) { $0.append(item) }
    }

    func deleteSelection() {
        guard selection != nil || owlHasLasso else { return }
        owlDeleteTargets()
    }

    func duplicateSelection() {
        if owlHasLasso || !owlMultiIDs.isEmpty || selectedItem?.owlGroupID != nil {
            owlDuplicateTargets()
            return
        }
        guard let selection, let page = document.pages.first(where: { $0.id == selection.pageID }) else { return }
        if let item = selectedItem, item.owlLocked {
            owlEditNotice = String(localized: "对象已锁定，先解锁再复制")
            return
        }
        let items = page.items, pairs = OwlVideoItemPairs(items)
        let ids = pairs.expanded([selection.itemID]), anchorID = pairs.anchor(for: selection.itemID)
        guard let anchor = items.first(where: { $0.id == anchorID }) else { return }
        let d = CGSize(width: min(anchor.center.x + 24, page.size.width) - anchor.center.x,
                       height: min(anchor.center.y + 24, page.size.height) - anchor.center.y)
        var map: [UUID: UUID] = [:]
        for id in ids { map[id] = UUID() }
        let copies = items.filter { ids.contains($0.id) }.map { item in
            var copy = pairs.retargeted(item, copyIDs: map)
            copy.center = CGPoint(x: copy.center.x + d.width, y: copy.center.y + d.height)
            // A connector copied with both its objects joins the copies; a
            // lone copy keeps its place as a free line (spec E01).
            copy = OwlConnectorLayout.retargeted(copy, copyIDs: map, offset: d)
            return copy
        }
        document.updateItems(onPage: selection.pageID, actionName: String(localized: "Duplicate")) { $0 += copies }
        if let id = map[selection.itemID] { canvas?.select(ItemSelection(pageID: selection.pageID, itemID: id)) }
    }

    /// One step forward or back in the page's stack of pictures and stickers.
    func moveSelection(forward: Bool) {
        guard let selection else { return }
        if let item = selectedItem, item.owlLocked {
            owlEditNotice = String(localized: "对象已锁定，先解锁再调整顺序")
            return
        }
        document.updateItems(onPage: selection.pageID, actionName: forward ? String(localized: "Bring Forward") : String(localized: "Send Backward")) { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
            let target = index + (forward ? 1 : -1)
            guard items.indices.contains(target) else { return }
            let pairs = OwlVideoItemPairs(items)
            let ids = pairs.expanded([items[index].id, items[target].id])
            items = items.map { ids.contains($0.id) ? pairs.retargeted($0) : $0 }
            items.swapAt(index, target)
        }
    }

    /// On a folded iPhone Duo the tools stand in the vertical bar, so the foot of the editor stays clear for the pages.
    @Published var toolsInRail = false
    /// A top or side dock already uses its own space; don't leave a second
    /// toolbar's worth of vertical inset below the last page.
    var toolTrayAtFoot = true

    /// The tool tray is at the foot of the editor while the page can be written on and nothing is being typed.
    var showsToolTray: Bool {
        showsTools && (mode == .writing || mode == .focus) && !document.isReadOnly && !isEditingText
    }

    /// The bar's Undo and Redo. While a box is typed in, its words are the text view's to undo.
    var canUndoFromBar: Bool { canUndo && (!isEditingText || undoesStyle) }
    var canRedoFromBar: Bool { canRedo && (!isEditingText || redoesStyle) }

    func toggleTools() {
        showsTools.toggle()
        canvas?.toolTrayDidChange()
    }

    func refreshUndoState() {
        let held = mode == .presenting || mode == .replaying
        canUndo = !held && document.undoManager.canUndo
        canRedo = !held && document.undoManager.canRedo
        undoesStyle = canUndo && document.undoManager.undoActionName == String(localized: "Text Style")
        redoesStyle = canRedo && document.undoManager.redoActionName == String(localized: "Text Style")
    }

    /// Inserts after `index` (or at the end) and makes the new page current.
    func addPage(after index: Int? = nil) {
        guard !document.isReadOnly else { return }
        if index == nil, shownPage?.owlSubDocID != nil { return addPageAtEnd() }
        let position = (index ?? document.pages.count - 1) + 1
        document.insertPages([owlNewSibling(at: index)], at: position)
        go(to: position)
    }

    /// Inserts a page like the one at `index` in front of it and makes the new page current.
    func addPage(before index: Int) {
        guard !document.isReadOnly else { return }
        let position = min(max(index, 0), document.pages.count)
        document.insertPages([owlNewSibling(at: index)], at: position)
        go(to: position)
    }

    /// Adds a page like the last one at the end and makes it current: a pull past the last page, the card under it
    /// and Page at End all add this way.
    func addPageAtEnd() {
        guard !document.isReadOnly else { return }
        if let group = shownPage?.owlSubDocID,
           let last = document.pages.lastIndex(where: { $0.owlSubDocID == group }) {
            return addPage(after: last)
        }
        let position = document.pages.count
        document.insertPages([document.newPageAtEnd()], at: position)
        go(to: position)
    }

    /// Inserts at `position`, kept within the notebook, and makes the first new page current.
    func insert(_ pages: [NotebookPage], at position: Int, actionName: String = String(localized: "Add Page")) {
        let position = min(max(position, 0), document.pages.count)
        document.insertPages(pages, at: position, actionName: actionName)
        go(to: position)
    }

    func duplicatePage(at index: Int) async {
        if let position = await document.duplicatePage(at: index) { go(to: position) }
    }

    /// Inserts a whiteboard after `index` (or at the end) and opens it. It takes the colour of the page before it.
    func addBoard(after index: Int? = nil) {
        guard !document.isReadOnly else { return }
        let position = (index ?? document.pages.count - 1) + 1
        let paper = document.newPage(after: index)
        document.insertPages([.board(template: .dotted, color: paper.paperColor)], at: position, actionName: String(localized: "Add Whiteboard"))
        go(to: position)
    }
}
