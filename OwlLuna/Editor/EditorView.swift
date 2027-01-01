import SwiftUI
import Combine
import AVFoundation
import PhotosUI
import PencilKit
import UniformTypeIdentifiers
import CoreLocation
import MapKit

struct EditorView: View {
    @ObservedObject var document: NotebookDocument
    let initialPageID: UUID?
    let initialPlace: EditorPlace?
    /// True while a locked notebook is behind its lock screen.
    var isCovered = false
    /// Hands over the editor's session once it is on screen, for the window to ask where its pages are.
    var shown: (EditorSession) -> Void = { _ in }
    let close: () -> Void
    @State private var slot = SessionSlot()
    @Environment(\.editorPaneWidth) private var width

    init(document: NotebookDocument, initialPageID: UUID? = nil, initialPlace: EditorPlace? = nil, isCovered: Bool = false,
         shown: @escaping (EditorSession) -> Void = { _ in }, close: @escaping () -> Void) {
        self.document = document
        self.initialPageID = initialPageID
        self.initialPlace = initialPlace
        self.isCovered = isCovered
        self.shown = shown
        self.close = close
    }

    var body: some View {
        let session = slot.session { EditorSession(document: document, initialPageID: initialPageID, initialPlace: initialPlace) }
        EditorContent(session: session, isCovered: isCovered, width: width, close: close)
            .onAppear { shown(session) }
    }
}

/// What the bar's buttons measure. Only the title reads it, in a view of its own, so a new measure redraws the title alone.
@MainActor
private final class BarWidths: ObservableObject {
    @Published var leadingGroup: CGFloat = 456
    @Published var more: CGFloat = 44
    @Published var buttons: CGFloat = 232
    @Published var leaveBoard: CGFloat = 150
}

/// Holds the title to the room the bar's buttons leave it.
private struct TitleRoom<Title: View>: View {
    @ObservedObject var bar: BarWidths
    let room: (BarWidths, CGFloat) -> CGFloat?
    @ViewBuilder let title: Title
    @Environment(\.trafficLightsRoom) private var lights

    var body: some View {
        if let room = room(bar, lights) {
            title.frame(maxWidth: room).clipped()
        } else {
            title.frame(width: 0).clipped().hidden()
        }
    }
}

enum BarRoom {
    /// What a title between the bar's ends may take: the pane less the trailing buttons, the back button and its gaps,
    /// any other leading button, and the traffic lights' gap. Under the lights, nil when not even the chip fits.
    static func title(pane: CGFloat, trailing: CGFloat, leading: CGFloat = 0, lights: CGFloat = 0) -> CGFloat? {
        let room = pane - trailing - 90 - leading - (lights > 0 ? lights + Space.x2 : 0)
        guard room >= 44 else { return nil }
        return room
    }
}

/// Makes the editor's session once: the screen around the editor makes its view again each time it is redrawn.
@MainActor
private final class SessionSlot {
    private var made: EditorSession?

    func session(_ make: () -> EditorSession) -> EditorSession {
        if let made { return made }
        let session = make()
        made = session
        return session
    }
}

/// Only this button reads the recording's time, so the timer redraws it and not the editor around it.
private struct RecordButton: View {
    @ObservedObject var recorder: NotebookRecorder
    let isCompact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if recorder.isRecording {
            let seconds = Int(recorder.elapsed)
            Button { recorder.stopRecording() } label: {
                HStack(spacing: Space.x2) {
                    Image(systemName: "stop.fill")
                        .legacyBreathe(active: !reduceMotion)
                    if !isCompact {
                        Text(PlaybackScrubber.clock(recorder.elapsed))
                            .monospacedDigit()
                            .legacyNumericText(Double(seconds), reduced: reduceMotion)
                            .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: seconds)
                    }
                }
            }
            .buttonStyle(.owlLuna(.destructive, compact: true, inBar: true))
            .padding(.horizontal, Space.x1)
            .accessibilityLabel(Text("Stop Recording"))
            .accessibilityValue(Text(Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))))
            .accessibilityIdentifier("editor.record")
        } else {
            Button { recorder.startRecording() } label: { Label("Record Audio", systemImage: "mic") }
                .disabled(recorder.isReadOnly)
                .accessibilityIdentifier("editor.record")
        }
    }
}

fileprivate struct EditorContent: View {
    @ObservedObject var session: EditorSession
    var isCovered = false
    let close: () -> Void

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var flashcards: FlashcardLibrary
    @LegacyOptionalObject(\.legacyAppModel) private var app
    @LegacyOptionalObject(\.legacyEditorWindow) private var window
    @Environment(\.editorPane) private var pane
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Environment(\.verticalBar) private var verticalBar
    @State private var paneWidth: CGFloat = 1024
    @State private var topBand: TopBand?
    @State private var pickingBeside = false
    @StateObject private var owlVideos = OwlNotebookVideo()
    @State private var showingOwlVideos = false
    @State private var videosOpenedByToolbar = false
    @State private var showingLayers = false
    @State private var showingPencilQuick = false
    @State private var showingToolSettings = false
    @State private var showingViewBookmarks = false
    @State private var focusEventID: UUID?
    @State private var showingLayerSheet = false
    /// Where the button that asked for a shared panel stands (window
    /// coordinates), captured from `PanelTrigger` as the panel opens so
    /// the card hangs beside that button, not the page top.
    @State private var panelTriggerFrame: CGRect?
    @State private var showingOwlEpisodes = false
    @State private var addingOwlVideoLink = false
    @State private var owlVideoLinkText = ""
    @State private var owlManualTimeText = ""
    @State private var owlManualLessonURL = ""
    @State private var showingRecordingsSheet = false
    @State private var showingPages = false
    @State private var openOutline = false
    @State private var showingRecordings = false
    private enum EditorPicker {
        case file(OwlFileTarget)
        case photos(page: UUID, asPage: Bool)
        case scan(UUID, CGPoint?)
        case camera(EditorSession.CameraTarget)
        case export(UUID?)
    }
    @State private var pickerQueue = OwlPresenter<EditorPicker>()
    @State private var photoTarget: UUID?
    @State private var filePresentation = OwlFilePresentation()
    private var showingFilePicker: Bool { filePresentation.request != nil }
    @State private var pdfImport: PDFImportRun?
    @State private var showingPhotoPicker = false
    @State fileprivate var photoItem: PhotosPickerItem?
    @State private var export: ExportJob?
    @State private var confirmingDelete = false
    @State private var goToPage = false
    @State private var goToText = ""
    @State private var renaming = false
    @State private var titleText = ""
    @State fileprivate var errorMessage: String?
    @State private var paperMode: PaperDrawer.Mode?
    @State private var editingCover: NotebookRecord?
    @State private var knownPages: Set<UUID> = []
    @State private var photoBecomesPage = true
    @State private var showingStickers = false
    @State private var showingTable = false
    @AppStorage("owlFavoritesBarShown") private var showingFavoritesBar = false
    @State private var owlTableInsertNew = false
    @State private var editingTable: OwlTable?
    @State private var showingSymbols = false
    @State private var showingWorkspaces = false
    @ObservedObject private var workspaces = OwlWorkspaces.shared
    @IndexQuery(sort: \FolderRecord.sortIndex) private var workspaceFolders: [FolderRecord]
    @State private var attachingLink = false
    @State private var namingSubpage = false
    @State private var subpageName = ""
    @State private var renamingSubpage = false
    @State private var pickingLink = false
    @State private var renamingLink = false
    @State private var linkLabel = ""
    @State private var namingBookmark: UUID?
    @State private var bookmarkHoldGate = TrayHoldGate()
    @State private var bookmarkName = ""
    @State private var editingNotes: NotesTarget?
    @State private var presenterPanel: Bool?
    @State private var presentingSince = Date.now
    @State private var readingInk: InkToRead?
    @State private var hidesTranscript = false
    @State private var scanning = false
    @State private var takingPhotos = false
    @State private var checkingCamera = false
    @State private var photoCoverActive = false
    @State private var nativePhotoTarget: EditorSession.CameraTarget?
    @State private var nativePhotoBusy = false
    @State private var cameraReceipt: EditorSession.CameraReceipt?
    @State private var cameraFailure: String?
    @State private var showingCameraReceipt = false
    @State private var showingDeck = false
    @State private var cardDraft: CardDraft?
    @State private var studyGuide: StudyGuideRequest?
    @State private var showingBoardGuide = false
    @State private var tagging: TagTarget?
    @AppStorage(SettingsKey.whiteboardTipSeen) private var boardTipSeen = false
    /// The top row is laid out with the page, not drawn over the navigation bar.
    /// Off-top the tray is compact, with optional edge docks or a free position.
    @AppStorage("owlToolTrayEdge") private var trayEdge = "bottom"
    /// Where along its edge the tray stands, as an offset from the middle:
    /// snapping sticks it to the edge, it keeps the place it was dropped.
    @AppStorage("owlToolTrayAlong") private var trayAlong: Double = 0
    @AppStorage("owlToolTrayFloatX") private var trayFloatX: Double = 0.5
    @AppStorage("owlToolTrayFloatY") private var trayFloatY: Double = 0.8
    @GestureState private var trayDrag: CGSize = .zero
    @State private var traySize: CGSize = .zero
    @AppStorage("znDockShown") private var dockShown = false
    @State private var collectionTrayShown = false
    @GestureState private var collectionTrayDrag: CGSize = .zero
    @State private var collectionTraySize: CGSize = .zero
    @State private var typingPageFrame: CGRect = .zero
    @State private var typingObstacles: [TextToolbarObstacle: CGRect] = [:]
    @AppStorage("owlCollectionTrayEdge") private var collectionTrayEdge = ""
    @AppStorage("owlCollectionTrayAlong") private var collectionTrayAlong: Double = 0
    @AppStorage("owlCollectionTrayFloatX") private var collectionTrayFloatX: Double = 0.5
    @AppStorage("owlCollectionTrayFloatY") private var collectionTrayFloatY: Double = 0.7
    @AppStorage("owlCollectionTrayInnerLane") private var collectionTrayInnerLane = false
    /// One gate for the contextual bars (arrange/ink/crop/find/text/
    /// presentation): a hold that drags the bar must not fire a button.
    @State private var contextualGate = TrayHoldGate()

    private enum TextToolbarObstacle: Hashable { case penTray, collection }
    @AppStorage(SettingsKey.leftHanded) private var leftHanded = false
    @State private var highlightColor = HighlightColor.last
    @State private var findText = ""
    @State private var showingFindResults = false
    @State private var showingFindTags = false
    @FocusState private var findFocused: Bool
    @ScaledMetric(relativeTo: .body) private var findWidth: CGFloat = 260
    @ScaledMetric(relativeTo: .body) private var compactFindWidth: CGFloat = 190
    @StateObject private var bar = BarWidths()
    /// A03 snap-slot previews while a bar is being dragged, one per tray.
    @State private var traySnap = OwlSnapHysteresis()
    @State private var collectionSnap = OwlSnapHysteresis()
    @State private var traySnapCentre = CGPoint.zero
    @State private var collectionSnapCentre = CGPoint.zero
    /// Set when the app leaves the foreground mid-drag (A03): the landing
    /// is cancelled and the bar returns to its last committed place.
    @State private var dragCancelled = false
    @Environment(\.scenePhase) private var scenePhase
    /// The keyboard's frame in window coordinates, for collection
    /// avoidance (A06); nil while no keyboard is up.
    @State private var keyboardFrame: CGRect?
    @State private var showingProperties = false
    /// F: the media insert panel, camera-denied card, triple-tap settings.
    @State private var showingMediaInsert = false
    @State private var showingCameraDenied = false
    @State private var showingTripleSettings = false
    /// F: where a scan should land, frozen when scanning starts.
    @State private var scanTarget: (pageID: UUID, point: CGPoint?)?
    /// F: several time anchors on one object, for the chooser.
    @State private var anchorChoices: [OwlNotebookVideo.TimeAnchor] = []
    @State private var showingAnchorChoices = false
    /// J: every shortcut/menu command passes canExecute first.
    @State private var commandRouter = OwlCommandRouter()
    /// A06 焦点回触发钮： which chrome button a closing panel returns to.
    private enum ChromeFocus: Hashable { case layers, more, add, bookmarks }
    @FocusState private var chromeFocus: ChromeFocus?
    @State private var readOnlyNotice: String?
    @State private var userReadOnlyTick = 0
    @State private var restoredTabState = false
    @ObservedObject private var legacyExternalDisplay = ExternalDisplay.shared

    init(session: EditorSession, isCovered: Bool, width: CGFloat?, close: @escaping () -> Void) {
        self.session = session
        self.isCovered = isCovered
        self.close = close
        // At the pane's width from the start, the bar is built once instead of narrow first.
        if let width { _paneWidth = State(initialValue: width) }
    }

    private struct NotesTarget: Identifiable {
        let id: UUID
    }

    private struct InkToRead: Identifiable {
        let id = UUID()
        let ink: [PKDrawing]
    }

    /// Notes and the next page sit beside the page while a second screen shows it, or when asked for.
    private var showsPresenterPanel: Bool {
        session.mode == .presenting && !isCompact && (presenterPanel ?? legacyExternalDisplay.isShowing)
    }

    /// What was said sits beside the page while a transcribed recording is replayed.
    private var showsTranscriptPanel: Bool {
        session.mode == .replaying && !isCompact && !session.replayLines.isEmpty && !hidesTranscript
    }

    /// A pane beside another notebook has about half a window: its bar keeps the essentials and the rest move into More.
    private var widthTier: OwlWidthTier { OwlWidthTier(width: paneWidth) }
    private var isNarrow: Bool { widthTier.isCompact }
    /// Bold, Italic and Underline stand in a text box's bar only where the bar still clears the page ribbons.
    private var textBarIsRoomy: Bool {
        !(isCompact || dynamicTypeSize.isAccessibilitySize) && paneWidth >= (dynamicTypeSize > .large ? 820 : 760)
    }
    private var isCompact: Bool { sizeClass == .compact || isNarrow }

    /// Where the system keeps a vertical bar, as an iPhone Duo does folded and opened sideways, the bar and the tools
    /// stand in it, and the title and page go over the page's top margin.
    private var railBar: VerticalBar? { pane == .single ? verticalBar : nil }
    /// Opened and held upright it keeps a band across the top instead, and they stand in a row along it.
    private var bandBar: TopBand? { pane == .single && railBar == nil ? topBand : nil }
    /// Whether the bar's buttons and the tools are in the system's column or band, in place of the app's bar and tray.
    private var inStrip: Bool { railBar != nil || bandBar != nil }
    /// The bar's buttons that a narrow bar, the rail or the band has no room for are rows of More.
    private var headerPlan: OwlChromeMetrics.Header {
        OwlChromeMetrics.Header(width: paneWidth, editing: session.isEditingText,
                                large: dynamicTypeSize > .large, board: session.openBoard != nil)
    }
    private var compactHeader: Bool { !headerPlan.full }
    private var extendedHeader: Bool { !inStrip && headerPlan.usable >= 1060 }
    private var barInMore: Bool { compactHeader || inStrip }

    /// An open whiteboard has its own button in the bar, where there is room for one; otherwise its rows are in More.
    private var showsBoardMenu: Bool { session.openBoard != nil && !compactHeader && !inStrip }
    private var showsLeaveBoard: Bool { showsBoardMenu && session.pageBehindBoard != nil }
    /// Where the whiteboard guide finds each control: the column, the band, a narrow pane's More, or the bar and tray.
    private var guideLayout: WhiteboardGuide.Layout { railBar != nil ? .rail : bandBar != nil ? .band : compactHeader ? .narrow : .bar }

    /// With two notebooks in the window, keyboard shortcuts go to the one last touched.
    private var isActivePane: Bool { pane == .single || window?.active == nil || window?.active == document.id }

    private func shortcut(_ key: KeyEquivalent, _ modifiers: EventModifiers = .command, always: Bool = false) -> KeyboardShortcut? {
        isActivePane && (always || !isPresentingModal) ? KeyboardShortcut(key, modifiers: modifiers) : nil
    }

    fileprivate var document: NotebookDocument { session.document }
    private var cloth: ClothColor { document.manifest.cover.cloth }

    var body: some View {
        // The layout is a 20 KB value and every modifier below would copy it onto the stack, more than an iPad's main thread has.
        let editor = AnyView(sheets(AnyView(layout)))
        let study = AnyView(studySheets(editor))
        return AnyView(owlVideoSheets(study))
            .onAppear {
                // Each tab returns with its own tool, layer and
                // selection (A01), not the previous tab's.
                if !restoredTabState {
                    restoredTabState = true
                    OwlTabStates.restore(session: session)
                }
            }
            .legacyOnChange(of: isActivePane, initial: true) { _, active in
                if active {
                    workspaces.activate(folder: store.record(document.id)?.folder?.id, tree: FolderTree(folders: workspaceFolders))
                }
            }
            .onDisappear { OwlTabStates.capture(session: session) }
            .legacyOnChange(of: scenePhase) { _, phase in
                if phase != .active, trayDrag != .zero || collectionTrayDrag != .zero {
                    dragCancelled = true
                    traySnap.reset()
                    collectionSnap.reset()
                }
                if phase == .active { dragCancelled = false } else { owlVideos.checkpoint(force: true) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                    keyboardFrame = frame.height > 0 && frame.minY < UIScreen.main.bounds.height ? frame : nil
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardFrame = nil
            }
            .onReceive(NotificationCenter.default.publisher(for: .owlUserReadOnlyDidChange)) { _ in
                session.refreshUndoState()
                userReadOnlyTick += 1
                if !OwlUserReadOnly.isOn(document.id) { readOnlyNotice = nil }
            }
            // C02: triple-tap 开设置 presents Settings from the editor.
            .onReceive(NotificationCenter.default.publisher(for: OwlTripleTap.openSettingsNote)) { _ in
                showingTripleSettings = true
            }
            .sheet(isPresented: $showingTripleSettings) {
                OwlLunaSettingsView()
                    .presentationBackground(Color.surface)
                    .appModels()
            }
            // D06 键盘集合折叠： keyboard up + collection tray out folds
            // the collection (its group selection is kept for recall).
            .legacyOnChange(of: keyboardFrame) { _, frame in
                if frame != nil { foldCollectionForKeyboard() }
            }
            .legacyOnChange(of: session.isEditingText) { _, editing in
                if editing { foldCollectionForKeyboard() }
            }
            .onReceive(NotificationCenter.default.publisher(for: OwlCollectionCoordination.foldNote)) { _ in
                collectionTrayShown = false
            }
    }

    private var layout: some View {
        let _ = userReadOnlyTick
        return NavigationStack {
            GeometryReader { paneGeometry in
                VStack(spacing: 0) {
                    if hasTopTrayRow {
                        Color.board
                            .frame(height: max(ToolTray.height, traySize.height))
                            .overlay(alignment: .topLeading) {
                                primaryTray(in: paneGeometry)
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("editor.tools.dockedRow")
                            .zIndex(1)
                    }
                    if dockShown && !isCovered && !owlVideos.fullscreen && !document.isReadOnly &&
                        (session.mode == .writing || session.mode == .selecting) {
                        ZNCollectionDock(session: session, shown: $dockShown)
                    }
                    HStack(spacing: 0) {
                        if side == .leading { AnyView(sidePanels) }
                        AnyView(pageStack)
                            .overlay {
                                if OwlUserReadOnly.isOn(document.id) {
                                    OwlReadOnlyPencilBlocker {
                                        readOnlyNotice = OwlUserReadOnly.reason(title: document.title)
                                    }
                                }
                            }
                            .overlay(alignment: .top) {
                                if OwlUserReadOnly.isOn(document.id) {
                                    Label(readOnlyNotice ?? "只读中：在文档属性里关掉只读后可编辑",
                                          systemImage: "lock.doc")
                                        .font(.callout.weight(.semibold))
                                        .padding(.horizontal, Space.x3).padding(.vertical, Space.x2)
                                        .floatingBar()
                                        .padding(.top, Space.x2 + collectionTopExtra)
                                        .accessibilityIdentifier("editor.readOnly.banner")
                                }
                            }
                            .overlay(alignment: .top) {
                                if let skipped = session.shownPage?.extra["owlSkippedPDFPages"]?.arrayValue,
                                   !skipped.isEmpty {
                                    let numbers = skipped.compactMap { value -> Int? in
                                        if case .number(let number) = value { return Int(number) }
                                        return nil
                                    }
                                    Label("导入时跳过损坏页：第 \(numbers.map(String.init).joined(separator: "、")) 页，其余页已正常导入",
                                          systemImage: "exclamationmark.triangle")
                                        .font(.callout.weight(.semibold))
                                        .padding(.horizontal, Space.x3).padding(.vertical, Space.x2)
                                        .floatingBar()
                                        .padding(.top, Space.x2 + collectionTopExtra + (OwlUserReadOnly.isOn(document.id) ? 44 : 0))
                                        .accessibilityIdentifier("editor.skippedPages.banner")
                                }
                            }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global).integral } action: { typingPageFrame = $0 }
                        if side == .trailing { AnyView(sidePanels) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .environment(\.panelTopInset, dockedChromeBottom)
                .overlay(alignment: .topLeading) { floatingTrays(in: paneGeometry) }
                .overlay(alignment: .topLeading) {
                    if session.znLayersMiniPinned && !owlVideos.fullscreen {
                        ZNPinnedLayersOverlay(session: session) {
                            showingLayers = true
                        }
                        .padding(.leading, 8)
                        .padding(.top, 8 + collectionTopExtra)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if bottomControls.hasRail {
                        ZNLeftEdgePagesBar(
                            session: session,
                            onOpenPageNavigator: { openOutline = true; showingPages = true },
                            onGoToPageNumber: { goToText = ""; goToPage = true },
                            onOpenPagePaperSettings: {
                                if let current = session.shownPage {
                                    paperMode = .change(pageID: current.id)
                                }
                            },
                            onOpenProperties: { showingProperties = true }
                        )
                        .padding(.leading, bottomControls.railX)
                        .padding(.bottom, max(12, favoritesBottomInset))
                    }
                }
                .overlay(alignment: .topLeading) { textControlsOverlay }
                // A shape chooser may extend past a floating tray, but
                // nothing drawn in the page pane can cover the native bar.
                .clipped()
                .contentShape(.interaction, Rectangle())
            }
            .background {
                Color.desk.ignoresSafeArea()
                TopBandReader { topBand = $0 }
            }
            // The first layout comes with no width yet; taken for a pane, it would build the narrow bar and then the wide one.
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if $0 > 0 { paneWidth = $0 } }
            .systemBar(rail: session.mode == .writing ? railBar : nil, band: session.mode == .writing ? bandBar : nil) {
                AnyView(stripBar(.vertical))
            } row: {
                AnyView(stripBar(.horizontal))
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .modifier(EditorBar(shown: session.mode == .writing && !inStrip && !owlVideos.fullscreen))
        }
        .makesRoomForTrafficLights()
        // The video float and its popovers stand outside the page VStack;
        // they get the same docked-chrome floor as everything in it.
        .environment(\.panelTopInset, dockedChromeBottom)
        // Give the movie the whole editor pane in fullscreen, without
        // presenting a second SwiftUI owner of the same WKWebView.
        .overlay(alignment: .topLeading) { AnyView(owlVideoOverlay) }
        .overlay(alignment: .topTrailing) { AnyView(fallbackMediaPanelAnchors) }
        .legacyOnChange(of: inStrip, initial: true) { _, railed in
            guard session.toolsInRail != railed else { return }
            session.toolsInRail = railed
            session.canvas?.toolTrayDidChange()
        }
        .legacyOnChange(of: trayEdge, initial: true) { _, edge in
            let atFoot = edge == "bottom"
            guard session.toolTrayAtFoot != atFoot else { return }
            session.toolTrayAtFoot = atFoot
            session.canvas?.toolTrayDidChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: .owlLunaPencilSeen)) { _ in session.pencilSeen() }
        .statusBarHidden(session.mode != .writing || owlVideos.fullscreen)
        .persistentSystemOverlays(session.mode == .writing && !owlVideos.fullscreen ? .automatic : .hidden)
    }

    /// The side the ribbons and the panels beside the page keep to.
    private var side: HorizontalEdge { .editorSide(leftHanded: leftHanded) }

    @ViewBuilder
    private var sidePanels: some View {
        if showsPresenterPanel {
            PresenterPanel(session: session, since: presentingSince, side: side) {
                if let page = session.shownPage { editingNotes = NotesTarget(id: page.id) }
            }
            .frame(width: 300)
            .transition(.move(edge: side.edge))
        }
        if showsTranscriptPanel {
            TranscriptPanel(session: session, side: side)
                .frame(width: 300)
                .transition(.move(edge: side.edge))
        }
        if showsPagesColumn {
            PagesColumn(session: session, side: side)
                .transition(.move(edge: side.edge))
        }
    }

    /// An iPhone wide enough for it, as an unfolded iPhone Duo is, keeps the pages beside the page while nothing else is there.
    private var showsPagesColumn: Bool {
        Device.isPhone && sizeClass == .regular && pane == .single && session.mode == .writing && !showsPresenterPanel && !showsTranscriptPanel
    }

    private var writingSurface: some View {
        PageStack(session: session)
            .overlay {
                if let stamp = session.owlSymbolStamp {
                    OwlStampOverlay(session: session, stamp: stamp).id(stamp.id)
                }
            }
            .legacyOnChange(of: session.mode) { _, _ in session.owlSymbolStamp = nil }
            .legacyOnChange(of: session.owlPanelRequest) { _, request in
                if request != nil { session.owlSymbolStamp = nil }
            }
            .ignoresSafeArea(edges: .bottom)
            .background {
                Group {
                    Button("Page After Current") { session.addPage(after: session.currentPage) }
                        .keyboardShortcut(shortcut("n", always: true))
                        .disabled(document.isReadOnly || [.replaying, .selecting, .finding, .selectingText].contains(session.mode))
                    Button("Find in Notebook") { enter(.finding) }
                        .keyboardShortcut(shortcut("f"))
                    if session.mode == .finding {
                        Button("Next Match") { session.finder.step(1) }.keyboardShortcut(shortcut("g", always: true))
                        Button("Previous Match") { session.finder.step(-1) }.keyboardShortcut(shortcut("g", [.command, .shift], always: true))
                    }
                    Button("Focus Mode") { enter(session.mode == .focus ? .writing : .focus) }
                        .keyboardShortcut(shortcut("f", [.command, .control], always: true))
                    Button("Present") { enter(session.mode == .presenting ? .writing : .presenting) }
                        .keyboardShortcut(shortcut(.return, [.command, .option], always: true))
                    if session.mode != .writing {
                        Button("Done") { enter(.writing) }.keyboardShortcut(shortcut(.escape, [], always: true))
                    }
                    ToolShortcuts(session: session, isActive: isActivePane && !isPresentingModal)
                }
                .hidden()
                .accessibilityHidden(true)
            }
            .overlay(alignment: side.topCorner) {
                Group {
                    switch session.mode {
                    // In a narrow pane the bar for caught ink takes the ribbons' place, as it does in Select Ink.
                    case .writing: if !inStrip, !(isCompact && (session.inkSelectionCount + session.lassoObjectCount > 0)) { ribbons }
                    case .focus: focusExit
                    case .presenting, .replaying, .selecting, .finding, .selectingText: EmptyView()
                    }
                }
                // Under a top-docked collection tray, in the middle area.
                .padding(.top, collectionTopExtra)
            }
            .overlay(alignment: .top) { banners.padding(.top, collectionTopExtra) }
            .overlay(alignment: .top) {
                if session.eyedropperArmed {
                    HStack(spacing: 12) {
                        Image(systemName: "eyedropper").foregroundStyle(Color.accentColor)
                        Text("取色：点页面任意处")
                        Button("取消") { session.cancelEyedropper() }
                            .accessibilityIdentifier("editor.eyedropper.cancel")
                    }
                    .font(.callout)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .floatingBar()
                    .padding(.top, 56 + collectionTopExtra)
                    .accessibilityIdentifier("editor.eyedropper.banner")
                }
            }
            .overlay(alignment: .topTrailing) {
                if let disclosure = session.shapeDisclosure {
                    OwlLunaMenu {
                        if disclosure.kind == .shape {
                            Button { session.disclosureSelect() } label: {
                                Label("要选择圈内内容", systemImage: "lasso")
                            }
                        }
                        if disclosure.kind == .selection, session.canKeepHeldLoop {
                            Button { session.disclosureShape() } label: {
                                Label("要形状", systemImage: "circle")
                            }
                        }
                        Button { session.disclosureRaw() } label: {
                            Label("要原始笔迹", systemImage: "scribble")
                        }
                        Button { session.shapeDisclosure = nil } label: {
                            Label("就这样", systemImage: "checkmark")
                        }
                    } label: {
                        Label(disclosure.kind == .shape ? "已转成形状" : "已选中圈内内容",
                              systemImage: "info.circle.fill")
                    }
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .floatingBar()
                    .padding(.top, 56 + collectionTopExtra)
                    .padding(.trailing, Space.x4)
                    .background { OwlOutsideTouch { session.shapeDisclosure = nil } }
                    .accessibilityIdentifier("editor.shape.disclosure")
                }
            }
    }

    private var writingControls: some View {
        AnyView(writingSurface)
            .overlay(alignment: .top) {
              if hasTopContextBar {
                OwlDockableBar(storageKey: "owlContextualTopBar", defaultEdge: .top,
                               edgeInset: { edge in
                                   switch edge {
                                   case .top: collectionTopExtra
                                   case .bottom: (offersTrays && trayEdge == "bottom" ? ToolTray.height : 0) + session.zoomPanelLift
                                   case .leading, .trailing: 0
                                   }
                               }) { _, _ in topContextContent }
              } else {
                topContextContent.padding(.top, collectionTopExtra)
              }
              // The arrange/ink/find/text/crop bars hang from the page
              // top by default; a top-docked collection tray is docked
              // chrome, so the top inset starts them under it, in the
              // middle area. Long-press drag snaps them to any edge.
              // The running head / return bar / board tip are not bars
              // and keep their place.
            }
            .overlay(alignment: .bottom) {
              if session.mode == .presenting || session.mode == .replaying {
              OwlDockableBar(storageKey: "owlContextualBottomBar", defaultEdge: .bottom) { _, _ in
                Group {
                if session.mode == .presenting {
                    presentationBar
                } else if session.mode == .replaying {
                    ReplayBar(session: session, room: paneWidth - (showsTranscriptPanel ? 300 : 0),
                              transcript: isCompact || session.replayLines.isEmpty ? nil : !hidesTranscript,
                              toggleTranscript: { withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { hidesTranscript.toggle() } },
                              done: { enter(.writing) })
                        .floatingBar()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                }
              }
              }
            }
            .overlay(alignment: .leading) {
                if session.mode == .writing && (isCompact || inStrip) {
                    OwlDockableBar(storageKey: "owlPageRail", defaultEdge: .leading) { vertical, _ in
                        ZoomPageRail(session: session, vertical: vertical, onPageSettings: {
                            if let current = session.shownPage {
                                paperMode = .change(pageID: current.id)
                            }
                        })
                    }
                }
            }
            .overlay(alignment: .bottom) {
                OwlDockableBar(storageKey: "owlRecordingBar", defaultEdge: .bottom,
                               edgeInset: { edge in
                                   edge == .bottom
                                       ? (offersTrays && trayEdge == "bottom" ? ToolTray.height : 0) + session.zoomPanelLift
                                       : 0
                               }) { vertical, _ in
                    RecordingPlaybackBar(recorder: session.recorder, vertical: vertical)
                }
            }
            .overlay {
                if let point = session.dish, session.mode == .writing || session.mode == .focus, !isCovered {
                    InkDish(session: session, point: point)
                }
            }
            .overlay { AnyView(InkCard(session: session)) }
            // Import progress and the video busy plate hang from the page
            // top, under the docked rows — not from the editor's top,
            // where they sat behind the toolbar and tab rows.
            .overlay(alignment: .top) {
                if let pdfImport {
                    PDFImportStatus(run: pdfImport, edge: .top) { self.pdfImport = nil }
                        .id(ObjectIdentifier(pdfImport))
                        .padding(.top, collectionTopExtra)
                }
            }
            .overlay(alignment: .topLeading) {
                if owlVideos.busy, session.mode == .writing || session.mode == .focus {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在处理视频…").font(.callout)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.leading, Space.x3)
                    .padding(.top, Space.x2 + collectionTopExtra)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if session.mode == .writing {
                    VStack(alignment: .leading, spacing: Space.x2) {
                        OwlOffPaperIndicator(session: session)
                        HStack(spacing: Space.x2) {
                            Button { session.backToPaper() } label: {
                                Label("回到纸面", systemImage: "arrow.uturn.backward.circle")
                                    .font(.caption.weight(.semibold))
                            }
                            .accessibilityIdentifier("editor.backToPaper")
                            if session.selection != nil {
                                Button { _ = session.moveSelectionToAdjacentPage(forward: false) } label: {
                                    Label("移到上一页", systemImage: "arrow.left.doc")
                                        .font(.caption.weight(.semibold))
                                }
                                Button { _ = session.moveSelectionToAdjacentPage(forward: true) } label: {
                                    Label("移到下一页", systemImage: "arrow.right.doc")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.ink)
                        .padding(.horizontal, Space.x3).padding(.vertical, Space.x2)
                        .background(Color.board.opacity(0.92), in: Capsule())
                        .overlay { Capsule().strokeBorder(Color.hairline) }
                    }
                    .padding(.leading, bottomControls.paperX)
                    .padding(.bottom, favoritesBottomInset + (showingFavoritesBar ? ToolTray.height + Space.x2 : 0))
                }
            }
    }

    private var pageStack: some View {
        AnyView(writingControls)
            .overlay(alignment: .top) { owlPanelAnchor }
            .overlay(alignment: .top) { layersPanelAnchor }
            .overlay(alignment: .bottom) { owlFavoritesOverlay }
            .overlay(alignment: .top) { owlNoticeOverlay }
            .overlay(alignment: .bottom) { recordingFloatBar }
            .notice("播放此处", isPresented: $showingAnchorChoices) {
                for anchor in anchorChoices {
                    OwlAction(owlVideos.anchorLabel(anchor, document: document)) {
                        _ = owlVideos.playAnchor(anchor, document: document)
                    }
                }
                OwlAction("取消", role: .cancel) {}
            }
            .legacyOnChange(of: session.owlPanelRequest) { old, request in
                // A fresh request anchors to the button just touched; a
                // sub-panel swapped in from inside keeps that anchor.
                if old == nil, request != nil { panelTriggerFrame = PanelTrigger.frame }
                owlHandlePanelRequest(request)
            }
            .legacyOnChange(of: showingLayerSheet) { _, shown in
                if shown { panelTriggerFrame = PanelTrigger.frame }
                else { chromeFocus = .layers }
            }
            .legacyOnChange(of: showingLayers) { _, shown in
                // J 侧栈互斥： layers / symbols / bookmarks, one at a time.
                if shown {
                    showingViewBookmarks = false
                    if session.owlPanelRequest == .symbols { session.owlPanelRequest = nil }
                } else { chromeFocus = .layers }
            }
            .legacyOnChange(of: session.owlPanelRequest) { _, request in
                if request == nil { chromeFocus = .more }
            }
            .legacyOnChange(of: showingRecordingsSheet) { _, shown in
                if shown { panelTriggerFrame = PanelTrigger.frame }
            }
            .legacyOnChange(of: showingViewBookmarks) { _, shown in
                if shown {
                    panelTriggerFrame = PanelTrigger.frame
                    showingLayers = false
                    if session.owlPanelRequest == .symbols { session.owlPanelRequest = nil }
                } else { chromeFocus = .bookmarks }
            }
            .legacyOnChange(of: showingOwlVideos) { _, shown in
                if shown { panelTriggerFrame = PanelTrigger.frame }
            }
            .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: session.showsToolTray)
            .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: session.isEditingText)
            .legacyOnChange(of: session.tableEditRequest) { _, request in
                guard request != nil else { return }
                editingTable = session.selectedItem?.table
                session.tableEditRequest = nil
                session.owlPanelRequest = .table
            }
            .legacyOnChange(of: session.showsToolTray) { session.canvas?.toolTrayDidChange() }
            .legacyOnChange(of: session.mode) { session.dish = nil }
    }

    @ViewBuilder private var textControlsOverlay: some View {
        if session.isEditingText, session.mode == .writing || session.mode == .focus,
           !isCovered, !owlVideos.fullscreen, let item = session.selectedItem, let box = item.text {
            let collection = offersTrays && collectionTrayShown ? typingObstacles[.collection] : nil
            let pens = offersTrays && !inStrip && !hasTopTrayRow ? typingObstacles[.penTray] : nil
            AnchoredTextControls(session: session, box: box, shortcuts: isActivePane && !isPresentingModal,
                                 page: typingPageFrame, obstacles: [collection, pens].compactMap { $0 }, anchor: session.textToolbar)
                .id(item.id)
        }
    }

    /// F 录音浮条： while recording, pause/resume and 标记 stay one tap
    /// away above the tray.
    @ViewBuilder private var recordingFloatBar: some View {
        if session.recorder.isRecording {
            HStack(spacing: Space.x3) {
                Circle().fill(Color.red).frame(width: 10, height: 10)
                    .opacity(session.recorder.recordingPaused ? 0.35 : 1)
                Text(session.recorder.recordingPaused ? "录音已暂停" : "录音中")
                    .font(.caption.weight(.semibold))
                Button {
                    if session.recorder.recordingPaused { session.recorder.resumeRecording() }
                    else { session.recorder.pauseRecording() }
                } label: {
                    Label(session.recorder.recordingPaused ? "继续" : "暂停",
                          systemImage: session.recorder.recordingPaused ? "play.fill" : "pause.fill")
                        .font(.caption.weight(.semibold))
                }
                Button { session.recorder.addRecordingMark() } label: {
                    Label("标记\(session.recorder.recordingMarks.isEmpty ? "" : "（\(session.recorder.recordingMarks.count)）")",
                          systemImage: "bookmark.fill")
                        .font(.caption.weight(.semibold))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.x3).padding(.vertical, Space.x2)
            .background(Color.board.opacity(0.94), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.hairline) }
            .padding(.bottom, (offersTrays && trayEdge == "bottom" ? ToolTray.height : 0) + Space.x3)
        }
    }

    private func foldCollectionForKeyboard() {
        guard collectionTrayShown else { return }
        let decision = OwlCollectionCoordination.resolve(
            collectionFrame: typingObstacles[.collection] ?? CGRect(x: 0, y: 0, width: 10, height: 10),
            formatFrame: typingObstacles[.penTray] ?? CGRect(x: 0, y: 0, width: 10, height: 10),
            keyboardTop: keyboardFrame?.minY)
        if decision.foldCollection {
            NotificationCenter.default.post(name: OwlCollectionCoordination.foldNote, object: nil)
        }
    }

    /// J 命令路由： the context canExecute judges against, filled fresh
    /// at each dispatch from the live editor state.
    private var commandContext: OwlCommandContext {
        OwlCommandContext(
            isReadOnly: document.isReadOnly,
            selectionCount: (session.selection == nil ? 0 : 1)
                + session.inkSelectionCount + session.lassoObjectCount,
            activeLayerWritable: OwlLayerLogic.isWritable(session.owlCurrentLayer),
            activeLayerName: session.owlCurrentLayer?.name ?? "",
            canUndo: session.canUndo, canRedo: session.canRedo,
            clipboardHasContent: UIPasteboard.general.hasStrings || UIPasteboard.general.hasImages,
            mediaCapabilities: owlVideos.capabilities,
            isOnline: true)
    }

    private func commandID(for extra: ToolExtra) -> OwlCommandID? {
        switch extra {
        case .picture, .importImage: .insertImage
        case .importWord, .importPDF: nil
        case .text: .text
        case .video: .video
        case .layers, .layerShortcut: .layers
        case .undo, .redo, .deleteSelection, .pages, .find, .focusMode, .exportNotebook, .documentProperties: nil
        case .penCollections: .penCollections
        case .table: .insertTable
        case .symbols: .insertSymbol
        case .zoomWindow: .zoomWindow
        case .sticker, .link, .penColor, .tape, .ruler, .typing, .shapes, .subpage: nil
        }
    }

    /// A shortcut in the tool tray: the same things the Add and More menus do.
    /// J: routed through OwlCommandRouter.canExecute first; a disabled
    /// command says why instead of silently doing nothing.
    private func use(_ extra: ToolExtra) {
        if let id = commandID(for: extra),
           let reason = commandRouter.disabledReason(id, context: commandContext) {
            session.owlNotice(reason)
            return
        }
        switch extra {
        case .importWord: queuePageFile(filter: .word)
        case .importPDF: queuePageFile(filter: .pdf)
        case .importImage: queuePageFile(filter: .image)
        case .picture:
            queuePhotos(asPage: false)
        case .text: session.addText()
        case .sticker: showingStickers = true
        case .link: pickingLink = true
        case .video: openVideoList()
        case .layers, .layerShortcut: showingLayerSheet = true
        case .undo:
            if document.undoManager.canUndo { document.undoManager.undo() }
            else { session.owlNotice("没有可撤销的操作") }
        case .redo:
            if document.undoManager.canRedo { document.undoManager.redo() }
            else { session.owlNotice("没有可重做的操作") }
        case .deleteSelection:
            guard !document.isReadOnly, !session.isEditingText, session.crop == nil else { return }
            session.owlDeleteTargets()
        case .pages: showingPages = true
        case .find: enter(.finding)
        case .focusMode: enter(session.mode == .focus ? .writing : .focus)
        case .exportNotebook: requestExport()
        case .documentProperties: showingProperties = true
        case .penCollections: toggleCollectionTray()
        case .penColor: break // This card is anchored to its tray shortcut.
        case .tape: session.addTape()
        case .table: owlTableInsertNew = true; session.owlPanelRequest = .table
        case .subpage: subpageName = ""; namingSubpage = true
        case .symbols: session.owlPanelRequest = .symbols
        case .ruler: Toolbox.shared.isRulerActive.toggle()
        case .typing:
            Toolbox.shared.typesHandwriting.toggle()
            LegacyAccessibility.Announcement(Toolbox.shared.typesHandwriting
                ? String(localized: "Handwriting to Text on. What you write with a pen is set as text when you pause.")
                : String(localized: "Handwriting to Text off")).post()
        case .zoomWindow: session.setZoomWindow(!session.isZoomWindowOpen)
        case .shapes:
            let toolbox = Toolbox.shared
            toolbox.setShapesOut(toolbox.shape == nil)
            LegacyAccessibility.Announcement(toolbox.shape.map { String(localized: "Shapes: \($0.title). Drag on the page to draw it.") }
                ?? String(localized: "Shapes put away")).post()
        }
    }

    /// The editor's sheets, alerts and observers, kept apart from the layout so each stays quick to type-check.
    private func sheetsHead<Content: View>(_ content: Content) -> some View {
        content
        .sheet(item: $editingNotes) { target in PresenterNotesSheet(document: document, pageID: target.id).presentationCornerRadius(Radius.sheet).appModels() }
        .sheet(item: $readingInk) { target in
            InkTextSheet(ink: target.ink) { text in
                guard let placed = session.canvas?.replaceInkSelection(with: text) else { return }
                session.enter(.writing)
                session.canvas?.select(placed)
                announce(String(localized: "Handwriting replaced with text"))
            }
            .presentationCornerRadius(Radius.sheet)
            .appModels()
        }
        .sheet(isPresented: $pickingBeside) {
            BesidePicker(current: document.id, exclude: Set(window?.tabs.map(\.id) ?? [])) { id in
                guard window?.goesToItsWindow(id) != true else { return }
                window?.beside = OpenNotebook(id: id)
                window?.active = id
            }
            .presentationCornerRadius(Radius.sheet)
            .appModels()
        }
        .sheet(isPresented: Binding(
            get: { showingPages && (!headerPlan.regularLeading || inStrip || session.mode != .writing || !workspaces.current.shows("pages")) },
            set: { if !$0 { showingPages = false } }
        )) {
            PageNavigator(session: session, startsInOutline: openOutline)
                .onDisappear { openOutline = false }
                .presentationCornerRadius(Radius.sheet)
                .appModels()
        }
        .sheet(isPresented: $showingProperties) {
            OwlDocumentPropertiesView(document: document, session: session)
                .frame(idealWidth: 420, maxWidth: 480, idealHeight: 540)
                .presentationCornerRadius(Radius.sheet)
                .appModels()
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: Binding(get: { showingBoardGuide && !showsBoardMenu }, set: { showingBoardGuide = $0 })) {
            WhiteboardGuide(layout: guideLayout).presentationBackground(Color.surface)
                .presentationCornerRadius(Radius.sheet)
                .appModels()
        }
        .sheet(item: Binding(
            get: { (compactHeader || inStrip || !workspaces.current.shows("share")) ? export : nil },
            set: { if $0 == nil { export = nil } }
        )) { job in
            ExportSheet(job: job).presentationCornerRadius(Radius.sheet).appModels()
        }
        .sheet(item: $editingCover) { record in
            CoverEditorView(record: record)
                .presentationCornerRadius(Radius.sheet)
                .appModels()
                .presentationDetents([.large])
                .legacyPageSheet()
        }
        .photosPicker(isPresented: $showingPhotoPicker, selection: $photoItem, matching: .any(of: [.images, .videos]))
        .fullScreenCover(isPresented: $scanning) {
            DocumentScanner { images in
                scanning = false
                insertScan(images)
            }
            .ignoresSafeArea()
            .appModels()
        }
        .fullScreenCover(isPresented: $takingPhotos, onDismiss: cameraDidDismiss) {
            if nativePhotoTarget != nil {
                SystemStillCamera(finish: finishNativePhoto)
                    .ignoresSafeArea()
            } else {
                PhotoCamera { data in
                    try await addPhoto(data)
                } done: {
                    takingPhotos = false
                }
                .appModels()
            }
        }
        .overlay(alignment: .bottom) {
            if nativePhotoBusy || showingCameraReceipt {
                HStack(spacing: 8) {
                    if nativePhotoBusy { ProgressView() } else { Image(systemName: "checkmark.circle") }
                    Text(nativePhotoBusy ? "正在插入照片…" : "照片已插入当前页")
                }
                .font(.callout)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color.board, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.hairline) }
                .padding(.bottom, 64)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .task(id: showingCameraReceipt) {
            guard showingCameraReceipt else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            showingCameraReceipt = false
        }
        .legacyOnChange(of: photoItem) { _, item in
            guard let item else { return }
            guard let pageID = photoTarget, document.index(of: pageID) != nil,
                  !document.isReadOnly, !document.isSetAside else {
                photoItem = nil
                errorMessage = "原页面已移除或不可编辑，已取消插图。"
                return
            }
            let asPage = photoBecomesPage
            let isMovie = OwlPickedMovie.isMovie(supportedContentTypes: item.supportedContentTypes)
            document.perform {
                if isMovie {
                    await addPickedMovie(item, on: pageID)
                } else if asPage {
                    await insertPhoto(item, after: pageID)
                } else {
                    await addPicture(item, on: pageID)
                }
            }
        }
    }

    private func sheets<Content: View>(_ content: Content) -> some View {
        let primary = AnyView(sheetsHead(content))
        return sheetsObservers(AnyView(sheetsTail(primary)))
    }

    private func sheetsTail<Content: View>(_ content: Content) -> some View {
        content
        .sheet(isPresented: $showingStickers) {
            StickerDrawer { sticker in
                session.addItem(.sticker(sticker.rawValue), size: sticker.defaultSize)
                announce(String(localized: "\(sticker.displayName) added to the page"))
            } onPickOwn: { sticker in
                document.perform { await addSticker(sticker) }
            }
            .presentationCornerRadius(Radius.sheet)
            .appModels()
            .presentationDetents([.medium, .large])
            .presentationBackground(Color.surface)
        }
        .sheet(isPresented: $pickingLink) {
            LinkSheet(session: session) { link in
                session.addLink(link)
                refreshNotebookTitles()
                announce(String(localized: "Link added to the page"))
            }
            .presentationCornerRadius(Radius.sheet)
            .appModels()
        }
        .sheet(isPresented: $attachingLink) {
            LinkSheet(session: session) { link in
                session.setAttachedLink(link)
                refreshNotebookTitles()
                announce(String(localized: "链接已附到对象上，点它跳转"))
            }
            .presentationCornerRadius(Radius.sheet)
            .appModels()
        }
        // Native alerts here, not the custom notice presenter: the sub-page
        // prompt is raised from inside a hosted panel (tray shortcut / Add
        // menu), and the custom overFullScreen host could come up under that
        // panel's dismissal and swallow every tap, freezing the page until
        // relaunch. A system alert always owns its buttons.
        .notice("插入子页面", isPresented: $namingSubpage) {
            OwlField("子页面名称（可空）", text: $subpageName)
            OwlAction("取消", role: .cancel) {}
            OwlAction("插入") { session.addSubpage(title: subpageName) }
            OwlMessage("子页面会以预览卡放在当前页，双击预览进入；子页面里还能再放子页面。")
        }
        .notice("子页面改名", isPresented: $renamingSubpage) {
            OwlField("名称", text: $subpageName)
            OwlAction("取消", role: .cancel) {}
            OwlAction("保存") { session.renameSelectedSubpage(subpageName) }
        }
        .notice("重命名链接", isPresented: $renamingLink, message: ("留空将使用链接目标的名称。")) {
            OwlField("名称", text: $linkLabel)
            OwlAction("取消", role: .cancel) {}
            OwlAction("保存") { session.setLinkLabel(linkLabel) }
        }
        .notice("删除第 \(session.owlPageNumber) 页？", isPresented: $confirmingDelete, message: ("可以撤销。")) {
            OwlAction("取消", role: .cancel) {}
            OwlAction("删除此页", role: .destructive) {
                if let page = session.shownPage { session.owlDeletePages([page.id]) }
            }
        }
        .notice("跳转到指定页", isPresented: $goToPage, message: ("请输入 1 到 \(session.owlPageCount) 之间的页码")) {
            OwlField("页码", text: $goToText).keyboardType(.numberPad)
            OwlAction("取消", role: .cancel) {}
            OwlAction("跳转") { if let number = Int(goToText) { session.owlGoToNumber(number) } }
        }
        .notice("书签名称", isPresented: Binding(isPresent: $namingBookmark)) {
            OwlField("名称", text: $bookmarkName)
                .accessibilityIdentifier("editor.bookmark.name")
            OwlAction("取消", role: .cancel) {}
            OwlAction("保存") {
                if let namingBookmark, document.index(of: namingBookmark) != nil, !document.isReadOnly {
                    document.setBookmark(bookmarkName.trimmingCharacters(in: .whitespacesAndNewlines), forPage: namingBookmark)
                }
            }
        }
        .notice("重命名笔记本", isPresented: $renaming) {
            OwlField("标题", text: $titleText)
            OwlAction("取消", role: .cancel) {}
            OwlAction("保存") { document.rename(titleText) }
        }
        .notice("出错了", isPresented: Binding(get: { errorMessage != nil || session.recorder.errorMessage != nil || flashcards.lastError != nil },
                                                             set: { if !$0 { errorMessage = nil; session.recorder.errorMessage = nil; flashcards.clearError() } }),
                message: (errorMessage ?? session.recorder.errorMessage ?? flashcards.lastError ?? "")) {
            OwlAction("好", role: .cancel) {}
        }
        .legacyOnChange(of: isPresentingModal) { _, presenting in session.canvas?.setModalShowing(presenting) }
        .legacyOnChange(of: session.recorder.isRecording) { _, recording in
            announce(recording ? String(localized: "Recording started") : String(localized: "Recording saved"))
            if !recording, let latest = session.recorder.recordings.last {
                // A finished recording leaves its marker on the current page.
                let total = max(0, Int(latest.duration.rounded()))
                let label = String(format: "录音 %d:%02d", total / 60, total % 60)
                Task { try? await session.addVideoMark(picture: nil,
                                     link: .owlRecording(id: latest.id, label: label),
                                     onPage: session.currentPage) }
            }
        }
    }

    private func sheetsObservers<Content: View>(_ content: Content) -> some View {
        content
        .legacyOnChange(of: document.pages.count) { old, new in announcePages(from: old, to: new) }
        .onAppear {
            knownPages = Set(document.pages.map(\.id))
            document.noteCurrentPage(session.currentPage)
            connectSession()
            // A notebook coming back from behind the tab bar still has its undo history.
            session.refreshUndoState()
            refreshNotebookTitles()
            Task { await session.readContents() }
        }
        .legacyOnChange(of: window?.active) { if pane != .single, window?.active == document.id { session.canvas?.paneBecameActive() } }
        .legacyOnChange(of: session.mode, initial: true) {
            if pane != .secondary { window?.hidesChrome = session.mode != .writing || owlVideos.fullscreen }
        }
        .legacyOnChange(of: owlVideos.fullscreen) {
            if pane != .secondary { window?.hidesChrome = session.mode != .writing || owlVideos.fullscreen }
        }
        .legacyOnChange(of: store.indexVersion) { refreshNotebookTitles() }
        .onReceive(Publishers.Merge3(NotificationCenter.default.publisher(for: .NSUndoManagerDidCloseUndoGroup),
                                     NotificationCenter.default.publisher(for: .NSUndoManagerDidUndoChange),
                                     NotificationCenter.default.publisher(for: .NSUndoManagerDidRedoChange))) { _ in session.refreshUndoState() }
        .onDisappear {
            owlVideos.closePlayer()
            session.recorder.shutdown()
            disconnectSession()
        }
        .onReceive(NotificationCenter.default.publisher(for: .owlLunaShowPage)) { note in
            guard (note.object as? UUID) == document.id, let page = note.userInfo?["page"] as? UUID, let index = document.index(of: page) else { return }
            session.go(to: index)
        }
        .onReceive(NotificationCenter.default.publisher(for: .owlOpenEvent)) { note in
            guard (note.object as? UUID) == document.id,
                  let page = note.userInfo?["page"] as? UUID,
                  let event = note.userInfo?["event"] as? UUID else { return }
            openEvent(page: page, event: event)
        }
        .onAppear {
            if let pending = OwlEventStore.pendingOpen, pending.notebook == document.id {
                openEvent(page: pending.page, event: pending.event)
            }
        }
    }

    /// Flashcards and the study guide.
    private func studySheets<Content: View>(_ content: Content) -> some View {
        content
        .sheet(isPresented: $showingDeck) {
            DeckSheet(session: session).presentationCornerRadius(Radius.sheet).appModels().presentationBackground(Color.surface)
        }
        .sheet(item: $cardDraft) { draft in
            CardComposer(notebook: document.id, draft: draft) { _ in announce(String(localized: "Flashcard saved")) }
                .presentationCornerRadius(Radius.sheet)
                .appModels()
                .presentationDetents([.medium, .large])
                .presentationBackground(Color.surface)
        }
        .sheet(item: $studyGuide) { request in
            StudyGuideSheet(session: session, request: request)
                .presentationCornerRadius(Radius.sheet)
                .appModels()
                .presentationDetents([.large])
                .presentationBackground(Color.surface)
        }
        .sheet(item: $tagging) { target in
            EditorTagSheet(document: document, target: target)
                .presentationCornerRadius(Radius.sheet)
                .appModels()
                .presentationDetents([.medium, .large])
                .presentationBackground(Color.surface)
        }
    }

    private func makeCardFromInk() {
        document.perform {
            guard let clipping = await session.inkClipping() else { return }
            cardDraft = CardDraft(pageID: clipping.pageID, answer: clipping.image, answerText: clipping.text)
        }
    }

    private func makeCard(from tape: PageItem) {
        guard let page = document.pages.first(where: { $0.id == session.selection?.pageID }) else { return }
        document.perform {
            do {
                try await session.makeCard(from: tape, on: page, in: flashcards)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                announce(String(localized: "Flashcard made from the tape"))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private var isPresentingModal: Bool {
        showingPages || showingBoardGuide || showingRecordings || showingRecordingsSheet || pickingBeside || export != nil || showingFilePicker || pickerQueue.token != nil || showingPhotoPicker || renaming || goToPage || paperMode != nil
            || editingCover != nil || namingBookmark != nil || showingStickers || pickingLink || renamingLink || editingNotes != nil || readingInk != nil
            || showingTable || editingTable != nil || showingSymbols || showingWorkspaces || attachingLink || namingSubpage || renamingSubpage
            || showingLayers || showingLayerSheet || showingToolSettings
            || showingOwlVideos || showingOwlEpisodes || showingMediaInsert || addingOwlVideoLink || owlVideos.fullscreen
            || isCovered || scanning || takingPhotos || showingDeck || cardDraft != nil || studyGuide != nil || (pane != .secondary && window?.pickingTab == true) || tagging != nil
    }

    private func enter(_ mode: EditorMode) {
        guard !isPresentingModal else { return }
        if mode == .presenting {
            presentingSince = .now
            presenterPanel = nil
        }
        withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { session.enter(mode) }
        if mode == .finding { findText = "" }
        announce(mode.announcement)
    }

    fileprivate func announce(_ message: String) {
        LegacyAccessibility.Announcement(message).post()
    }

    private func announcePages(from old: Int, to new: Int) {
        let ids = document.pages.map(\.id), total = document.pageCountText
        if new == old + 1, let added = ids.firstIndex(where: { !knownPages.contains($0) }) {
            announce(String(localized: "Page \(added + 1) added. \(total)"))
        } else if new > old {
            announce(String(localized: "\(new - old) pages added. \(total)"))
        } else if new == old - 1 {
            announce(String(localized: "Page deleted. \(total)"))
        } else if new < old {
            announce(String(localized: "\(old - new) pages deleted. \(total)"))
        }
        knownPages = Set(ids)
    }

    // MARK: Pen tray placement

    private var offersTrays: Bool {
        session.showsToolTray && !isCovered && !owlVideos.fullscreen && !OwlUserReadOnly.isOn(document.id) &&
        session.mode != .presenting && session.mode != .replaying
    }

    private var hasTopTrayRow: Bool { offersTrays && !inStrip && trayEdge == "top" }

    /// The bottom edge of the docked chrome in window coordinates: the top
    /// toolbar row, the notebook tab row and a top-docked pen tray are all
    /// above the page, so the page's own top edge already measures them —
    /// including when the tab row is hidden or the bar is put away, which
    /// the old fixed 150/110 estimate got wrong. A collection tray docked
    /// to the top floats over the page instead of taking layout room, so
    /// its measured bottom extends the line. Every panel, popover and
    /// indicator keeps its top at or below this line; docking, undocking
    /// or moving a tray to a side or the foot re-measures it live.
    private var dockedChromeBottom: CGFloat {
        let pageTop = typingPageFrame.minY
        var bottom = pageTop > 0 ? pageTop : (hasTopTrayRow ? 150 : 110)
        if offersTrays, collectionTrayShown, collectionTrayEdge == "top",
           let collection = typingObstacles[.collection], collection.maxY > bottom {
            bottom = collection.maxY
        }
        return bottom + Space.x1
    }

    /// How far under the page's top edge the middle area starts, for the
    /// bars and banners that hang from the page's top: only a top-docked
    /// collection tray pushes them down, the pen row is already layout.
    private var collectionTopExtra: CGFloat {
        guard offersTrays, collectionTrayShown, collectionTrayEdge == "top",
              typingPageFrame.minY > 0, let collection = typingObstacles[.collection] else { return 0 }
        return max(0, collection.maxY - typingPageFrame.minY) + Space.x1
    }

    @ViewBuilder private func floatingTrays(in geo: GeometryProxy) -> some View {
        if offersTrays {
            // A03: the landing slot, flush to its edge, while the
            // 16/30 hysteresis holds the preview.
            if trayDrag != .zero, let edge = traySnap.preview {
                OwlSnapSlotPreview(edge: edge, along: snapAlong(edge: edge, centre: traySnapCentre, in: geo),
                                   bar: traySize, room: geo.size)
            }
            if collectionTrayDrag != .zero, let edge = collectionSnap.preview {
                OwlSnapSlotPreview(edge: edge, along: snapAlong(edge: edge, centre: collectionSnapCentre, in: geo),
                                   bar: collectionTraySize, room: geo.size)
            }
            if !inStrip, !hasTopTrayRow { primaryTray(in: geo) }
            if collectionTrayShown { collectionTray(in: geo) }
        }
    }

    private func snapAlong(edge: OwlTrayPlacement.Edge, centre: CGPoint, in geo: GeometryProxy) -> Double {
        Double(edge.horizontal ? centre.x - geo.size.width / 2 : centre.y - geo.size.height / 2)
    }

    /// Feeds a live drag into the hysteresis; called as the tray moves.
    private func noteDrag(collection: Bool, centre: CGPoint, room: CGSize, bar: CGSize) {
        let gaps = OwlSnapHysteresis.gaps(centre: centre, room: room, bar: bar)
        if collection {
            collectionSnapCentre = centre
            var snap = collectionSnap
            _ = snap.update(gaps: gaps)
            if snap != collectionSnap { collectionSnap = snap }
        } else {
            traySnapCentre = centre
            var snap = traySnap
            _ = snap.update(gaps: gaps)
            if snap != traySnap { traySnap = snap }
        }
    }

    private func primaryTray(in geo: GeometryProxy) -> some View {
        let edge = OwlTrayPlacement.Edge(rawValue: trayEdge)
        let vertical = edge == .leading || edge == .trailing
        let resting = edge.map {
            OwlTrayPlacement.centre(edge: $0, along: trayAlong, room: geo.size, bar: traySize,
                                    inset: $0 == .bottom ? session.zoomPanelLift : 0)
        } ?? OwlTrayPlacement.floatingCentre(x: trayFloatX, y: trayFloatY, room: geo.size, bar: traySize)
        let moved = CGPoint(x: resting.x + trayDrag.width, y: resting.y + trayDrag.height)
        let centre = OwlTrayPlacement.bounded(moved, room: geo.size, bar: traySize)
        // Keep the same active gesture surface until lift; switching a
        // ViewBuilder branch during the drag could cancel the recognizer.
        // Floating tray keeps its full content width; it only shrinks to the pane, never to an arbitrary cap.
        let width = geo.size.width
        return ToolTray(session: session, room: vertical ? geo.size.height : width,
                        vertical: vertical, dockEdge: edge?.rawValue,
                        dockGesture: trayDockGesture(in: geo, from: resting, drag: $trayDrag, isCollection: false),
                        dock: { dockTray($0, along: trayAlong) },
                        collectionsVisible: collectionTrayShown, use: use)
            .onGeometryChange(for: CGSize.self) { $0.size } action: {
                // Always: after landing on a side the bar stands vertical
                // and its measured size is what the next landing uses.
                if traySize != $0 { traySize = $0 }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global).integral } action: {
                if typingObstacles[.penTray] != $0 { typingObstacles[.penTray] = $0 }
            }
            .position(centre)
            .legacyOnChange(of: trayDrag) { _, drag in
                if drag == .zero { traySnap.reset() }
                else { noteDrag(collection: false, centre: centre, room: geo.size, bar: traySize) }
            }
    }

    private func collectionTray(in geo: GeometryProxy) -> some View {
        let edge = OwlTrayPlacement.Edge(rawValue: collectionTrayEdge)
        let vertical = edge == .leading || edge == .trailing
        // A02: docked to the top with no pen-tray row above it, the
        // collection stands flush under the tab row — seam 0 pt. The
        // inner lane (one tray height in) applies only when it shares
        // the pen tray's own edge.
        let sharesEdge = collectionTrayInnerLane && edge?.rawValue == trayEdge
        let inset = (edge == .bottom ? session.zoomPanelLift : 0) +
            (hasTopTrayRow && edge == .top ? ToolTray.height : sharesEdge ? ToolTray.height : 0)
        let resting = edge.map {
            OwlTrayPlacement.centre(edge: $0, along: collectionTrayAlong, room: geo.size, bar: collectionTraySize, inset: inset)
        } ?? OwlTrayPlacement.floatingCentre(x: collectionTrayFloatX, y: collectionTrayFloatY,
                                             room: geo.size, bar: collectionTraySize)
        let moved = CGPoint(x: resting.x + collectionTrayDrag.width, y: resting.y + collectionTrayDrag.height)
        let bounded = OwlTrayPlacement.bounded(moved, room: geo.size, bar: collectionTraySize)
        let topOfContent = hasTopTrayRow ? ToolTray.height : 0
        let half = min(geo.size.height / 2, collectionTraySize.height / 2)
        var centre = CGPoint(x: bounded.x, y: min(max(bounded.y, topOfContent + half), geo.size.height - half))
        // A06: the keyboard moves the collection, not the input panel —
        // only the intersecting part is avoided, and the bar returns to
        // its committed place when the keyboard goes away.
        if collectionTrayDrag == .zero, let keyboardFrame {
            let origin = geo.frame(in: .global).origin
            let barFrame = CGRect(x: origin.x + centre.x - collectionTraySize.width / 2,
                                  y: origin.y + centre.y - collectionTraySize.height / 2,
                                  width: collectionTraySize.width, height: collectionTraySize.height)
            centre.y -= OwlKeyboardAvoidance.lift(bar: barFrame, keyboard: keyboardFrame)
        }
        return CollectionToolTray(session: session, vertical: vertical, dockEdge: edge?.rawValue,
                                  room: vertical ? geo.size.height - topOfContent : geo.size.width,
                                  dockGesture: trayDockGesture(in: geo, from: resting, drag: $collectionTrayDrag, isCollection: true))
            .onGeometryChange(for: CGSize.self) { $0.size } action: {
                if collectionTraySize != $0 { collectionTraySize = $0 }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global).integral } action: {
                if typingObstacles[.collection] != $0 { typingObstacles[.collection] = $0 }
            }
            .position(centre)
            .legacyOnChange(of: collectionTrayDrag) { _, drag in
                if drag == .zero { collectionSnap.reset() }
                else { noteDrag(collection: true, centre: centre, room: geo.size, bar: collectionTraySize) }
            }
    }

    private func toggleCollectionTray() {
        if !collectionTrayShown && collectionTrayEdge.isEmpty {
            collectionTrayEdge = inStrip ? "top" : trayEdge
            collectionTrayAlong = trayAlong
            collectionTrayFloatX = trayFloatX
            collectionTrayFloatY = min(0.92, trayFloatY + 0.12)
            collectionTrayInnerLane = !inStrip && collectionTrayEdge == trayEdge
        }
        collectionTrayShown.toggle()
    }

    private func dockTray(_ edge: String, along: Double = 0) {
        trayEdge = edge
        trayAlong = along
        session.canvas?.toolTrayDidChange()
    }

    /// Installed on the whole bar, buttons included: a tap taps, a
    /// still hold opens the tool's own subordinate function on
    /// release, a hold moved past 12pt drags the bar and releasing
    /// snaps it flush to the nearest edge, along-edge place kept.
    private func trayDockGesture(in geo: GeometryProxy, from centre: CGPoint,
                                 drag: GestureState<CGSize>, isCollection: Bool) -> ToolTray.DockGesture {
        OwlBarDock.gesture(drag: drag) { value in
            // 切后台取消 (A03): restore the last committed position.
            if dragCancelled { dragCancelled = false; return }
            let frame = geo.frame(in: .global)
            let finger = CGPoint(x: value.location.x - frame.minX, y: value.location.y - frame.minY)
            let moved = CGPoint(x: centre.x + value.translation.width, y: centre.y + value.translation.height)
            let bar = isCollection ? collectionTraySize : traySize
            guard let landing = OwlTrayPlacement.landing(finger: finger, movingCentre: moved,
                                                         room: geo.size, bar: bar),
                  case .edge(let edge, let along) = landing else { return }
            if isCollection {
                collectionTrayEdge = edge.rawValue
                collectionTrayAlong = along
                collectionTrayInnerLane = !inStrip && edge.rawValue == trayEdge
            } else {
                dockTray(edge.rawValue, along: along)
            }
        }
    }

    private func openVideoList(fromToolbar: Bool = false) {
        videosOpenedByToolbar = fromToolbar
        showingOwlVideos = true
    }

    private var owlVideoButton: some View {
        Button { openVideoList(fromToolbar: true) } label: { Label("视频", systemImage: "film") }
            .accessibilityIdentifier("editor.videos")
            .dockedPopover(isPresented: videoPanelBinding(toolbar: true), arrowEdge: .top) { videoLibraryPanel }
    }

    private func videoPanelBinding(toolbar: Bool) -> Binding<Bool> {
        Binding(get: { showingOwlVideos && videosOpenedByToolbar == toolbar },
                set: { if !$0, videosOpenedByToolbar == toolbar { showingOwlVideos = false } })
    }

    /// Cards asked for from a menu row or a shortcut, whose own button
    /// cannot present them: the presenter stands here, but the arrow
    /// points at the recorded trigger button and the card hangs beside
    /// it, below the docked rows. The video list's own presenter is the
    /// player's list button, so this one only answers while no player
    /// stands (opened from the tray or More before any video).
    private var fallbackMediaPanelAnchors: some View {
        ZStack {
            Color.clear.frame(width: 36, height: 36)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .dockedPopover(isPresented: $showingRecordingsSheet, arrowEdge: .top,
                               anchorFrame: panelTriggerFrame) { recordingsPanel { showingRecordingsSheet = false } }
            Color.clear.frame(width: 36, height: 36)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .dockedPopover(isPresented: Binding(
                    get: { showingOwlVideos && !videosOpenedByToolbar && !owlVideos.playback.isOpen },
                    set: { if !$0 { showingOwlVideos = false } }),
                    arrowEdge: .top, anchorFrame: panelTriggerFrame) { videoLibraryPanel }
            Color.clear.frame(width: 36, height: 36)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .dockedPopover(isPresented: $showingViewBookmarks, arrowEdge: .top,
                               anchorFrame: panelTriggerFrame) {
                    OwlViewBookmarksPanel(session: session)
                        .presentationBackground(Color.board)
                        .presentationCompactAdaptation(.popover)
                }
        }
        .padding(.trailing, Space.x3)
    }

    /// The floating player stays mounted while sheets are up (episode list,
    /// video panel): removing it would tear down the WKWebView and stop
    /// playback. Sheets present above it.
    private var owlVideoPlayer: some View {
        OwlVideoFloatingPlayer(
            playback: owlVideos.playback,
            episodeLabel: owlVideos.episodeLabel,
            dockText: owlVideos.dockText,
            hasEpisodes: owlVideos.hasEpisodes,
            canPrev: owlVideos.canPrev,
            canNext: owlVideos.canNext,
            onPrev: { owlVideos.stepEpisode(-1, document: document) },
            onNext: { owlVideos.stepEpisode(1, document: document) },
            onShowEpisodes: { showOwlSheet { showingOwlEpisodes = true } },
            onShowList: {
                showOwlSheet { openVideoList() }
            },
            onMark: { owlVideos.queueMark(session, capture: false) },
            onCapture: { owlVideos.queueMark(session, capture: true) },
            onHeading: { owlVideos.insertHeading(session) },
            onDismiss: { owlVideos.closePlayer() },
            storageKey: document.id.uuidString,
            onManualMark: { owlVideos.requestManualTime(session) },
            fullscreen: $owlVideos.fullscreen,
            showingEpisodes: $showingOwlEpisodes,
            showingList: videoPanelBinding(toolbar: false),
            episodesPanel: { AnyView(videoEpisodesPanel) },
            listPanel: { AnyView(videoLibraryPanel) }
        )
    }

    /// Return to the note before presenting its video library or part list.
    private func showOwlSheet(_ show: @escaping () -> Void) {
        owlVideos.fullscreen = false
        show()
    }

    @ViewBuilder private var owlVideoOverlay: some View {
        if session.mode == .writing || session.mode == .focus {
            owlVideoPlayer
        }
    }

    private var videoLibraryPanel: some View {
        PanelChrome(fill: Color.board, done: { showingOwlVideos = false }) {
            Text("视频")
        } content: {
                OwlNotebookVideoList(
                    panel: owlVideos.panelIndex(document: document),
                    canEdit: !document.isReadOnly,
                    currentSourceID: owlVideos.sourceID,
                    anchored: true,
                    onOpen: { source in
                        showingOwlVideos = false
                        owlVideos.open(source, document: document)
                    },
                    onFollow: { row in
                        showingOwlVideos = false
                        if let chip = row.chip {
                            owlVideos.follow(chip.id, document: document)
                        } else {
                            owlVideos.playAnchor(row.moment, document: document)
                        }
                    },
                    onLocate: { row in
                        showingOwlVideos = false
                        owlVideos.locateTime(row, session: session)
                    },
                    onImport: { owlVideoInput = .file; showingOwlVideos = false },
                    onLink: { owlVideoInput = .link; showingOwlVideos = false },
                    onDone: { showingOwlVideos = false },
                    onToggleFavorite: { owlVideos.toggleFavorite($0, document: document) },
                    onRename: { owlVideos.rename($0, to: $1, document: document) },
                    onDeleteSource: { owlVideos.deleteSource($0, document: document) },
                    onRemoveTime: { row in
                        let removed = owlVideos.removeTime(row, document: document)
                        if removed { session.canvas?.refreshItemViews() }
                        return removed
                    },
                    onUpdateWebCard: { source, title, note, manual in
                        owlVideos.updateWebCard(source, title: title, note: note,
                                                manualText: manual, document: document)
                    }
                )
        }
        .frame(idealWidth: 400, maxWidth: 460, idealHeight: 420, maxHeight: 525)
        .presentationBackground(Color.board)
        .presentationCompactAdaptation(.popover)
        .appModels()
        .onDisappear {
            Task { @MainActor in
                // The native card is dismissing; start the importer/alert
                // afterwards so UIKit has only one presenting controller.
                try? await Task.sleep(for: .milliseconds(280))
                if !showingOwlVideos { presentQueuedOwlVideoInput() }
            }
        }
        .accessibilityIdentifier("editor.videos.panel")
    }

    private func finishFilePicker(_ id: UUID, _ url: URL?) {
        guard let target = filePresentation.take(id), let url else { return }
        receiveFile(url, for: target)
    }

    private func filePickerHost<V: View>(_ base: V) -> some View {
        base
            .background {
                if let request = filePresentation.request {
                    OwlEditorDocumentPicker(request: request, submit: { filePresentation.submit($0) },
                                            appeared: { filePresentation.appeared($0) },
                                            finish: finishFilePicker, failure: { errorMessage = $0 })
                        .id(request.id)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .task(id: filePresentation.pendingID) {
                guard let id = filePresentation.pendingID else { return }
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                if filePresentation.expire(id) { errorMessage = "文件浏览器未能打开，请重试。" }
            }
            .legacyOnChange(of: isCovered || document.isSetAside) { _, unavailable in
                if unavailable {
                    if let id = filePresentation.pendingID { filePresentation.cancel(id) }
                    pickerQueue.cancel()
                }
            }
    }

    private func owlVideoSheets<V: View>(_ base: V) -> some View {
        AnyView(filePickerHost(base))
            .owlPresenter($pickerQueue, blocked: pickerBlocked, timeout: { _ in
                errorMessage = "选择器暂时无法打开，请关闭其他弹窗后重试。"
            }, present: presentPicker)
            .owlClampedAlert("添加视频链接", isPresented: $addingOwlVideoLink,
                             message: "粘贴 B 站视频页、b23.tv 短链接、av 号链接或 YouTube 链接，分集会自动识别。") {
                OwlField("B 站 / YouTube 链接（b23.tv 短链接也可以）", text: $owlVideoLinkText).keyboardType(.URL)
                OwlAction("取消", role: .cancel) { addingOwlVideoLink = false }
                OwlAction("打开") {
                    addingOwlVideoLink = false
                    let text = owlVideoLinkText
                    document.perform { await owlVideos.addLink(text, document: document) }
                }
            }
            .notice("手工输入时间点", isPresented: $owlVideos.manualTimePrompt) {
                OwlField("例如 03:21.800", text: $owlManualTimeText)
                    .keyboardType(.numbersAndPunctuation)
                if owlVideos.currentSource?.youtubeIDs?.playlistID != nil {
                    OwlField("单集链接（选填）", text: $owlManualLessonURL)
                        .keyboardType(.URL)
                }
                OwlAction("取消", role: .cancel) {
                    owlManualTimeText = ""
                    owlManualLessonURL = ""
                    owlVideos.cancelManualTime()
                }
                OwlAction("记录时间点") {
                    let text = owlManualTimeText, lesson = owlManualLessonURL
                    owlManualTimeText = ""
                    owlManualLessonURL = ""
                    owlVideos.recordManualTime(text, lessonURL: lesson, session: session)
                }
                if owlVideos.currentSource?.youtubeIDs?.playlistID != nil {
                    OwlMessage("输入画面上的时间，例如 03:21.800。在原站观看时可粘贴当前单集链接。记录会优先使用这个视频，时间以手工输入为准。")
                } else {
                    OwlMessage("读不到播放器时间时，按画面里显示的时间输入，例如 03:21.800。记录会保留毫秒。")
                }
            }
            .notice("视频", isPresented: Binding(get: { owlVideos.issue != nil }, set: { if !$0 { owlVideos.issue = nil } })) {
                OwlAction("好", role: .cancel) {}
                OwlMessage(owlVideos.issue ?? "")
            }
    }

    private var videoEpisodesPanel: some View {
        PanelChrome(fill: Color.board, done: { showingOwlEpisodes = false }) {
            Text(owlVideos.currentSource?.isYouTube == true ? "播放列表" : "分集")
        } content: {
            OwlVideoEpisodeList(video: owlVideos, anchored: true, select: { episode in
                guard let source = owlVideos.currentSource else { return }
                showingOwlEpisodes = false
                owlVideos.open(source, document: document, episode: episode)
            }, close: { showingOwlEpisodes = false },
               onRetry: { owlVideos.retryMetadata(document: document) })
        }
        .frame(idealWidth: 360, maxWidth: 420, idealHeight: 365, maxHeight: 490)
        .presentationBackground(Color.board)
        .presentationCompactAdaptation(.popover)
        .appModels()
    }

    private enum OwlVideoInput { case file, link }
    @State private var owlVideoInput: OwlVideoInput?

    private func presentQueuedOwlVideoInput() {
        let pending = owlVideoInput
        owlVideoInput = nil
        switch pending {
        case .file: enqueueFile(.libraryVideo)
        case .link: owlVideoLinkText = ""; addingOwlVideoLink = true
        case nil: break
        }
    }

    // MARK: Edit Menu / favourites panels (anchored, not sheets)

    /// Requests the chrome itself answers with its existing flows; the rest
    /// stay set and the anchored panel below presents them.
    private func owlHandlePanelRequest(_ request: OwlPanelRequest?) {
        switch request {
        case .addLink:
            session.owlPanelRequest = nil
            if let target = session.owlSingleTarget {
                if session.owlHasLasso { session.canvas?.select(target) }
                attachingLink = true
            } else if session.owlHasLasso { session.owlNotice("添加链接时请只选择一个页面对象") }
            else { pickingLink = true }
        case .pageStyle:
            session.owlPanelRequest = nil
            if let current = session.shownPage {
                paperMode = .change(pageID: current.id)
            }
        case .layers:
            session.owlPanelRequest = nil
            showingLayerSheet = true
        case .table:
            editingTable = owlTableInsertNew ? nil : session.selectedItem?.table
            owlTableInsertNew = false
        default:
            break
        }
    }

    /// The layers panel on the same stage as every other floating
    /// panel, so its header drags and snaps the same way; it is not
    /// a sheet or a native popover, which the system would own.
    private var layersPanelAnchor: some View {
        Color.clear
            .frame(width: 44, height: 44)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .modifier(PanelPresenter(isPresented: $showingLayerSheet, anchorFrame: panelTriggerFrame) {
                OwlLayersPanel(session: session, isPresented: $showingLayerSheet)
            })
    }

    private var owlPanelAnchor: some View {
        Color.clear
            .frame(width: 44, height: 44)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .modifier(PanelPresenter(isPresented: Binding(
                get: { session.owlPanelRequest != nil },
                set: { if !$0 { session.owlPanelRequest = nil } }),
                anchorFrame: panelTriggerFrame) {
                owlPanelContent
            })
    }

    @ViewBuilder
    private var owlPanelContent: some View {
        let close = { session.owlPanelRequest = nil }
        switch session.owlPanelRequest {
        case .editMenu:
            OwlEditMenuPanel(session: session, close: close)
        case .imageEdit:
            OwlImageEditPanel(session: session, close: close) {
                session.owlPanelRequest = .scanCorrect
            }
        case .scanCorrect:
            OwlScanCorrectPanel(session: session, close: close)
        case .symbols:
            OwlSymbolPanel(session: session, close: close)
        case .table:
            OwlTablePanel(session: session, editing: editingTable, close: close)
        case .favoritesEdit:
            OwlFavoritesEditPanel(close: close)
        case .events:
            OwlEventsPanel(session: session, close: close,
                           seedTitle: session.selectedItem?.text?.string ?? "",
                           seedItemID: session.selectedItem?.owlEventID == nil ? session.selection?.itemID : nil,
                           focusEventID: focusEventID ?? session.selectedItem?.owlEventID)
                .id(focusEventID?.uuidString ?? session.selection?.itemID.uuidString ?? "events")
        case .shapeStyle:
            OwlShapePanel(session: session, close: close)
        case .connectorStyle:
            OwlConnectorPanel(session: session, close: close)
        case .connectTo:
            OwlConnectPanel(session: session, close: close)
        case .size, .opacity, .align, .filter, .typeFilter, .options, .comment,
             .goPage, .migratePage, .pdfLink, .saveSymbol:
            if let request = session.owlPanelRequest {
                OwlEditSubPanel(session: session, request: request, close: close)
                    .id(request)
            }
        case .addLink, .pageStyle, .layers, nil:
            EmptyView()
        }
    }

    /// Whether a contextual bar (arrange / ink / find / crop / placing) is
    /// standing at the top of the page, which the favourites strip must
    /// clear instead of covering.
    @ViewBuilder private var topContextContent: some View {
              Group {
                if session.isPlacingText {
                    HStack(spacing: 12) {
                        Text("点页面放置文字框")
                        Button("取消") { session.setTextPlacement(false) }
                    }
                    .font(.callout)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .floatingBar()
                } else if session.mode == .selecting || session.inkSelectionCount + session.lassoObjectCount > 0 {
                    AnyView(inkBar)
                } else if session.mode == .finding {
                    findBar
                } else if session.mode == .selectingText {
                    textBar
                } else if session.crop != nil {
                    AnyView(cropBar)
                } else if session.isEditingText {
                    EmptyView()
                } else if session.selection != nil, session.mode != .presenting, !session.isEditingText {
                    arrangeBar
                } else {
                    VStack(spacing: 0) {
                        if inStrip, session.mode == .writing { AnyView(runningHead) }
                        returnBar
                        if session.mode == .writing, session.openBoard != nil, !boardTipSeen { boardTip }
                    }
                }
              }
    }

    private var hasTopContextBar: Bool {
        session.isPlacingText || session.mode == .selecting || session.mode == .finding ||
        session.mode == .selectingText || session.crop != nil ||
        session.inkSelectionCount + session.lassoObjectCount > 0 ||
        (session.selection != nil && session.mode != .presenting && !session.isEditingText)
    }

    @AppStorage("znLeftEdgePagesBarShown") private var showsLeftPagesBar = true
    private var bottomControls: OwlChromeMetrics.BottomControls {
        var width: CGFloat = 0
        if offersTrays && !inStrip && trayEdge == "leading" {
            width += max(ToolTray.height, traySize.width)
        }
        if offersTrays && collectionTrayShown && collectionTrayEdge == "leading" {
            width += max(ToolTray.height, collectionTraySize.width)
        }
        return .init(trayWidth: width,
                     hasRail: showsLeftPagesBar && !inStrip && !isCompact && !owlVideos.fullscreen && session.mode == .writing,
                     favoritesVisible: offersTrays && !showingFavoritesBar)
    }

    private var favoritesBottomInset: CGFloat {
        var inset = session.zoomPanelLift
        if offersTrays && !inStrip && trayEdge == "bottom" { inset += max(ToolTray.height, traySize.height) }
        if offersTrays && collectionTrayShown && collectionTrayEdge == "bottom" {
            inset += max(ToolTray.height, collectionTraySize.height)
        }
        return inset + Space.x2
    }

    @ViewBuilder
    private var owlFavoritesOverlay: some View {
        if offersTrays || (session.mode == .selecting && !isCovered && !document.isReadOnly && !owlVideos.fullscreen) {
            if showingFavoritesBar {
                OwlDockableBar(storageKey: "owlBottomFavorites", defaultEdge: .bottom,
                               edgeInset: { edge in
                                   switch edge {
                                   case .top: (hasTopContextBar ? 56 : 0) + collectionTopExtra
                                   case .bottom: favoritesBottomInset
                                   case .leading, .trailing: 0
                                   }
                               }) { vertical, room in
                    OwlFavoritesBar(session: session, vertical: vertical, room: room,
                                    edit: { session.owlPanelRequest = .favoritesEdit },
                                    collapse: { showingFavoritesBar = false })
                        .background { OwlOutsideTouch { showingFavoritesBar = false } }
                }
                .padding(.leading, bottomControls.favoritesX)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                favoritesBlockButton
                    .buttonStyle(.plain)
                    .board(in: RoundedRectangle.bar)
                    .padding(.bottom, favoritesBottomInset)
                    .padding(.leading, bottomControls.favoritesX)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var favoritesBlockButton: some View {
        Button {
            withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) {
                showingFavoritesBar = true
            }
        } label: {
            Label("常用功能", systemImage: "star.square.on.square")
                .labelStyle(.iconOnly).foregroundStyle(Color.ink)
                .frame(width: OwlChromeMetrics.hit, height: OwlChromeMetrics.hit)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("editor.favorites.block")
        .toolHold {
            showingFavoritesBar = true
            session.owlPanelRequest = .favoritesEdit
        }
        .accessibilityLabel(Text("常用功能"))
        .accessibilityValue(Text(showingFavoritesBar ? "已展开" : "已收起"))
        .accessibilityHint(Text("点按展开常用功能集合，长按添加功能"))
        .recordsPanelTrigger()
    }

    @ViewBuilder
    private var owlNoticeOverlay: some View {
        if let notice = session.owlEditNotice {
            HStack(spacing: Space.x2) {
                Text(notice).font(.callout.weight(.semibold)).foregroundStyle(Color.ink)
                if let pending = session.missingLayer, notice == pending.message {
                    Button("一键新建「\(pending.name)」并迁入") { session.migratePendingLayer() }
                }
                Button {
                    session.missingLayer = nil
                    session.owlEditNotice = nil
                } label: {
                    Label("关闭", systemImage: "xmark").labelStyle(.iconOnly)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.textSecondary)
            }
            .padding(.horizontal, Space.x4)
            .padding(.vertical, Space.x2)
            .floatingBar()
            .padding(.top, 108 + collectionTopExtra)
            .accessibilityIdentifier("editor.owl.notice")
            .task(id: notice) {
                try? await Task.sleep(for: .seconds(4))
                if session.owlEditNotice == notice, session.missingLayer?.message != notice { session.owlEditNotice = nil }
            }
        }
    }

    // MARK: Chrome

    /// Each menu is a value of several kilobytes and the bar is built deep in the stack, so they go in behind `AnyView`.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if MacTitlebar.barsRise { TrafficLightsBarItem() }
        ToolbarItem(placement: .navigationBarLeading) {
            Button(action: leave) {
                if pane == .secondary { Label("Close", systemImage: "xmark") } else { Label("Library", systemImage: "chevron.backward") }
            }
            .buttonStyle(.plateIcon)
            // With tabs open, ⌘W closes the tab on show; the tab bar has it.
            .keyboardShortcut(pane != .secondary && (window?.tabs.count ?? 0) > 1 ? nil : shortcut("w", always: true))
            .accessibilityIdentifier(pane == .secondary ? "editor.close.pane" : "editor.back")
        }
        .boardBackground()
        if showsLeaveBoard {
            ToolbarItem(placement: .navigationBarLeading) {
                leaveBoardButton
                    .buttonStyle(.owlLuna(.secondary, inBar: true))
                    .labelStyle(.titleAndIcon)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bar.leaveBoard = $0 }
            }
            .boardBackground()
        }
        if headerPlan.history {
            ToolbarItem(placement: .navigationBarLeading) {
                HStack(spacing: 6) {
                    BarGroup {
                        undoButtons
                        if headerPlan.regularLeading {
                            if workspaces.current.shows("delete") { deleteSelectedButton }
                            if workspaces.current.shows("settings") { toolSettingsButton }
                            if workspaces.current.shows("tools") { ToolsCard(session: session, use: use) }
                            if !compactHeader, workspaces.current.shows("add") { AnyView(addMenu) }
                        }
                    }
                    if headerPlan.regularLeading && !compactHeader && !session.isEditingText {
                        ZNTopBarQuickToolsStrip(
                            session: session,
                            availablePaneWidth: paneWidth,
                            use: use,
                            onScan: startScan, onPhoto: startPhotos,
                            onZoomOneToOne: { session.canvas?.setZoom(1) },
                            onOpenBookmarks: { showingViewBookmarks = true }
                        )
                    }
                }
                .environment(\.panelTopInset, dockedChromeBottom)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bar.leadingGroup = $0 }
            }
            .boardBackground()
        }
        if headerPlan.showsTitle {
            ToolbarItem(placement: .principal) {
                AnyView(titleMenu.environment(\.panelAnchorHeight, 44).environment(\.panelTopInset, dockedChromeBottom))
            }
        }
        if session.isEditingText {
            // D05 顶栏唯一完成键 (the strip carries none).
            ToolbarItem(placement: .navigationBarTrailing) {
                OwlTextTopDone(session: session)
            }
            .boardBackground()
        }
        if showsBoardMenu {
            ToolbarItem(placement: .navigationBarTrailing) {
                BarGroup { AnyView(boardMenu) }
                    .environment(\.panelTopInset, dockedChromeBottom)
            }
            .boardBackground()
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            BarGroup {
                if !compactHeader, workspaces.current.shows("number") { pageNumberButton }
                if headerPlan.regularLeading, workspaces.current.shows("pages") { pagesButton }
                layersButton
                if !compactHeader, workspaces.current.shows("pencil") { pencilQuickButton }
                if !compactHeader { recordButton }
                if extendedHeader {
                    recordingsButton
                    if workspaces.current.shows("video") { owlVideoButton }
                }
                if !compactHeader, workspaces.current.shows("share") { AnyView(exportMenu) }
            }
            .environment(\.panelTopInset, dockedChromeBottom)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bar.buttons = $0 }
        }
        .boardBackground()
        // Keep the system menu outside the variadic button group. It owns
        // a separate navigation item even when the title has no space.
        ToolbarItem(placement: .navigationBarTrailing) {
            AnyView(moreMenu)
                .buttonStyle(.plain)
                .background { Color.clear.plate(in: RoundedRectangle.plate).padding(.vertical, BarMetrics.inset) }
                .fixedSize()
                .environment(\.panelTopInset, dockedChromeBottom)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bar.more = $0 }
        }
        .boardBackground()
    }

    @ViewBuilder
    private var undoButtons: some View {
        if workspaces.current.shows("undo") {
            Button { document.undoManager.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
            .keyboardShortcut(session.isEditingText ? nil : shortcut("z"))
            .disabled(!session.canUndoFromBar)
            .accessibilityIdentifier("editor.undo")
        }
        if workspaces.current.shows("redo") {
            Button { document.undoManager.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
            .keyboardShortcut(session.isEditingText ? nil : shortcut("z", [.command, .shift]))
            .disabled(!session.canRedoFromBar)
            .accessibilityIdentifier("editor.redo")
        }
    }

    private func leave() {
        session.canvas?.select(nil)
        session.recorder.shutdown()
        if window?.linkReturn?.destination == document.id { window?.linkReturn = nil }
        if pane != .secondary { window?.closing = .library }
        close()
    }

    private var deleteSelectedButton: some View {
        Button(role: .destructive) {
            guard !document.isReadOnly, !session.isEditingText, session.crop == nil else { return }
            session.owlDeleteTargets()
        } label: { Label("删除所选", systemImage: "trash") }
        .disabled(document.isReadOnly || session.isEditingText || session.crop != nil ||
                  (session.selection == nil && session.owlMultiIDs.isEmpty && !session.owlHasLasso))
        .accessibilityIdentifier("editor.delete.selected")
    }

    /// The bar's buttons and the tools, one above another down the vertical bar, or side by side along the top band.
    private func stripBar(_ axis: Axis) -> some View {
        let down = axis == .vertical
        let rule = Rectangle().fill(Color.hairline)
            .frame(width: down ? 24 : 1, height: down ? 1 : 24)
            .padding(down ? .vertical : .horizontal, Space.x1)
        return (down ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))) {
            Button(action: leave) { Label("Library", systemImage: "chevron.backward") }
                .buttonStyle(.plateIcon)
                .keyboardShortcut((window?.tabs.count ?? 0) > 1 ? nil : shortcut("w", always: true))
                .accessibilityIdentifier("editor.back")
                .padding(down ? .bottom : .trailing, Space.x1)
            undoButtons.buttonStyle(TrayIconStyle())
            deleteSelectedButton.buttonStyle(TrayIconStyle())
            if session.showsTools, !document.isReadOnly {
                rule
                ToolTray(session: session, room: 0, vertical: down, inBand: !down,
                         collectionsVisible: collectionTrayShown, use: use)
                ToolsCard(session: session, use: use)
            }
            rule
            AnyView(addMenu).buttonStyle(TrayIconStyle())
            if session.recorder.isRecording { RecordButton(recorder: session.recorder, isCompact: true) }
            layersButton.buttonStyle(TrayIconStyle())
            AnyView(moreMenu).buttonStyle(TrayIconStyle())
        }
        .labelStyle(.iconOnly)
        .environment(\.panelsOpenBeside, down)
        .environment(\.panelTopInset, dockedChromeBottom)
        .shapeStripBeside(session: session, rail: down ? railBar : nil, band: down ? nil : bandBar,
                          clearing: down ? (showsPagesColumn && side == railBar?.edge ? PagesColumn.width : 0) : Space.x2 + Self.headHeight)
        .dynamicTypeSize(...barTextLimit)
    }

    /// The running head's plates are this tall.
    private static let headHeight: CGFloat = 36

    /// The title and the page, set in the top margin over the page as a running head.
    private var runningHead: some View {
        let page = session.owlPageNumber, count = session.owlPageCount
        return HStack(spacing: Space.x2) {
            AnyView(titleMenu.environment(\.panelAnchorHeight, Self.headHeight).environment(\.panelTopInset, dockedChromeBottom))
                .padding(.horizontal, Space.x2)
                .frame(height: Self.headHeight)
                .plate(in: RoundedRectangle.plate, fill: Color.surface)
            Spacer(minLength: Space.x2)
            Button { showingPages = true } label: {
                Text("\(page) of \(count)")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(cloth.onCloth)
                    .padding(.horizontal, Space.x3)
                    .frame(height: Self.headHeight)
                    .background { RoundedRectangle.plate.fill(cloth.color) }
            }
            .buttonStyle(.plain)
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in goToText = ""; goToPage = true })
            .accessibilityLabel(Text("Page \(session.owlPageNumber) of \(session.owlPageCount)"))
            .accessibilityHint(Text("Opens the page navigator. Touch and hold to go to a page."))
            .accessibilityAction(named: Text("Go to page")) { goToText = ""; goToPage = true }
            .accessibilityIdentifier("editor.ribbon")
        }
        .dynamicTypeSize(...barTextLimit)
        .padding(.horizontal, Space.x3)
        .padding(.top, Space.x2)
    }

    /// The bar lets a long title run under the buttons, so the title is given what they leave. Only the title reads
    /// the buttons' widths, so measuring them doesn't redraw the editor.
    private var titleRoom: (BarWidths, CGFloat) -> CGFloat? {
        let paneWidth = paneWidth, inStrip = inStrip, column = showsPagesColumn ? PagesColumn.width : 0
        let boardMenu = showsBoardMenu, leaveBoard = showsLeaveBoard, editing = session.isEditingText
        return { bar, lights in
            if inStrip { return max(paneWidth - column - 150, 44) }
            let leading = bar.leadingGroup + (leaveBoard ? bar.leaveBoard + Space.x2 : 0)
            let trailing = bar.buttons + bar.more + Space.x4 + (boardMenu ? 52 + Space.x4 : 0)
            return BarRoom.title(pane: paneWidth, trailing: trailing + (editing ? 72 : 0),
                                 leading: leading, lights: lights)
        }
    }

    @AppStorage("owlShowTabs") private var tabRowShown = true

    private var tabsToggleButton: some View {
        Button { withAnimation { tabRowShown.toggle() } } label: {
            Label("标签页", systemImage: tabRowShown
                  ? "rectangle.topthird.inset.filled" : "rectangle.topthird.inset")
        }
        .accessibilityIdentifier("editor.tabs.toggle")
    }

    private var focusButton: some View {
        Button { enter(session.mode == .focus ? .writing : .focus) } label: {
            Label("专注模式", systemImage: session.mode == .focus
                  ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
        }
        .accessibilityIdentifier("editor.focus")
    }

    private var toolsButton: some View {
        Button { session.toggleTools() } label: {
            Label(session.showsTools ? "Hide Tools" : "Show Tools",
                  systemImage: session.showsTools ? "pencil.circle.fill" : "pencil.circle")
        }
        .disabled(document.isReadOnly)
    }

    private var toolSettingsButton: some View {
        Button { showingToolSettings = true } label: {
            Label("自定义工具", systemImage: "slider.horizontal.3")
        }
        .accessibilityIdentifier("editor.toolSettings")
        .modifier(PanelPresenter(isPresented: $showingToolSettings) {
            PanelChrome(fill: Color.board, done: { showingToolSettings = false }) {
                Text("自定义工具")
            } content: {
                ShortcutOptions(toolbox: Toolbox.shared, close: { showingToolSettings = false })
            }
        })
    }

    private var pageNumberButton: some View {
        Button { goToText = ""; goToPage = true } label: {
            Text("\(session.owlPageNumber)/\(session.owlPageCount)")
                .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                .frame(minWidth: OwlChromeMetrics.hit, maxWidth: 60, minHeight: OwlChromeMetrics.hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut("p", [.command, .shift]))
        .accessibilityLabel(Text("前往页码"))
        .accessibilityIdentifier("editor.pageNumber")
    }

    private var pagesButton: some View {
        Button { showingPages = true } label: { Label("页面", systemImage: "rectangle.stack") }
            .popover(isPresented: Binding(
                get: { showingPages && headerPlan.regularLeading && !inStrip && session.mode == .writing && workspaces.current.shows("pages") },
                set: { if !$0 { showingPages = false } }
            ), attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                PageNavigator(session: session, startsInOutline: openOutline)
                    .onDisappear { openOutline = false }
                    .frame(idealWidth: 420, maxWidth: 460, idealHeight: 560, maxHeight: 640)
                    .presentationBackground(Color.board)
                    .presentationCompactAdaptation(.popover)
                    .appModels()
            }
            .accessibilityIdentifier("editor.pages")
    }

    private var layersButton: some View {
        Button { showingLayers = true } label: {
            if inStrip {
                Label(ToolExtra.layers.title, systemImage: ToolExtra.layers.symbol)
            } else {
                ZNTopBarLayerLabel(session: session)
            }
        }
        .buttonStyle(.plain)
        .focused($chromeFocus, equals: .layers)
        .accessibilityLabel(Text(ToolExtra.layers.title))
        .accessibilityIdentifier("editor.layers")
        .modifier(PanelPresenter(isPresented: $showingLayers) {
            OwlLayersPanel(session: session, isPresented: $showingLayers)
        })
    }

    private var pencilQuickButton: some View {
        Button { showingPencilQuick.toggle() } label: {
            Label("触控笔设置", systemImage: "applepencil.gen2")
        }
        .accessibilityIdentifier("editor.pencilQuick")
        .modifier(PanelPresenter(isPresented: $showingPencilQuick) {
            ZNPencilQuickPanel(session: session) {
                showingPencilQuick = false
            }
        })
    }

    @ViewBuilder
    private func notebookOptions(native: Bool) -> some View {
        Button { showingProperties = true } label: { Label("文档属性…", systemImage: "info.circle") }
            .accessibilityIdentifier("editor.title.properties")
        Button { titleText = document.title; renaming = true } label: { Label("Rename…", systemImage: "pencil") }
            .disabled(document.isReadOnly || OwlUserReadOnly.isOn(document.id))
        if !document.isReadOnly {
            Button { editingCover = store.record(document.id) } label: { Label("Change Cover…", systemImage: "book.closed") }
            let locked = document.manifest.library.isLocked
            Button { toggleLock() } label: { Label(locked ? "Remove Lock…" : "Lock…", systemImage: locked ? "lock.open" : "lock") }
            Button { tagging = .notebook } label: { Label("Tags…", systemImage: "tag") }
            MoveToShelfMenu(current: document.manifest.library.folderID, move: moveToShelf)
        }
        if let window, pane != .secondary {
            if native { Divider() } else { MenuBreak() }
            Button { window.pickingTab = true } label: { Label("Open Another Notebook in a Tab…", systemImage: "plus.rectangle.on.rectangle") }
                .disabled(window.tabs.count >= EditorWindow.tabLimit)
            if pane == .single, !isNarrow, sizeClass != .compact, !Device.isPhone {
                Button { pickingBeside = true } label: { Label("Open Another Notebook Beside…", systemImage: "rectangle.split.2x1") }
                    .disabled(window.beside != nil)
                // B06 同本分窗： the same notebook beside itself, on
                // the next page, each pane with its own page and zoom.
                Button {
                    let next = document.pages.indices.contains(session.currentPage + 1)
                        ? document.pages[session.currentPage + 1].id : session.shownPage?.id
                    window.beside = OpenNotebook(id: document.id, pageID: next)
                    window.active = document.id
                } label: { Label("本本分窗看另一页", systemImage: "rectangle.split.2x1") }
                    .disabled(window.beside != nil)
                    .accessibilityIdentifier("editor.title.splitSame")
            } else if pane == .primary, let beside = window.beside {
                Button {
                    if beside.id == document.id {
                        window.beside = nil
                        DocumentRegistry.shared.register(document, scene: window.scene)
                    } else {
                        NotificationCenter.default.post(name: .owlLunaCloseEditor, object: beside.id)
                    }
                } label: {
                    Label("Close the Other Notebook", systemImage: "rectangle")
                }
            }
        }
    }

    private var titleMenu: some View {
        OwlLunaMenu(Text(document.title)) {
            notebookOptions(native: false)
        } label: {
            TitleRoom(bar: bar, room: titleRoom) {
                HStack(spacing: Space.x2) {
                    SpineChip(cloth: cloth)
                    Text(document.title).font(.headline).foregroundStyle(Color.ink).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Color.textSecondary)
                }
            }
        }
        .accessibilityLabel(Text("\(document.title), notebook options"))
        .accessibilityIdentifier("editor.title")
    }

    private func requestExport() {
        closeFloatingPanelsBeforeSystemPicker()
        pickerQueue.enqueue(.export(session.shownPage?.id), busy: pickerBusy || export != nil)
    }

    private var exportMenu: some View {
        Button(action: requestExport) {
            Label("导出与分享", systemImage: "square.and.arrow.up")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("editor.export")
        .popover(item: Binding(
            get: { (!compactHeader && !inStrip && workspaces.current.shows("share")) ? export : nil },
            set: { if $0 == nil { export = nil } }
        ), attachmentAnchor: .rect(.bounds), arrowEdge: .top) { job in
            ExportSheet(job: job)
                .frame(idealWidth: 376, maxWidth: 410, idealHeight: 560, maxHeight: 640)
                .presentationBackground(Color.board)
                .presentationCompactAdaptation(.popover)
                .appModels()
        }
    }

    private var cameraButton: some View {
        Button(action: startPhotos) { Label("Take Photos", systemImage: "camera") }
            .disabled(document.isReadOnly)
            .accessibilityIdentifier("editor.camera")
    }

    private var recordingsButton: some View {
        Button { showingRecordings = true } label: { Label("Recordings", systemImage: "waveform") }
            .dockedPopover(isPresented: $showingRecordings, arrowEdge: .top) {
                recordingsPanel { showingRecordings = false }
            }
            .accessibilityIdentifier("editor.recordings")
    }

    private func recordingsPanel(dismiss: @escaping () -> Void) -> some View {
        PanelChrome(fill: Color.board, done: dismiss) { Text("Recordings") } content: {
            RecordingList(recorder: session.recorder, replay: { recording, time in
                dismiss()
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    if await session.beginReplay(recording, at: time) { announce(EditorMode.replaying.announcement) }
                }
            }, insertIcon: { recording in
                if let page = session.shownPage {
                    session.recorder.insertIcon(of: recording, pageID: page.id)
                    dismiss()
                }
            }, anchored: true)
        }
        .frame(idealWidth: 410, maxWidth: 465, idealHeight: 420, maxHeight: 525)
        .presentationBackground(Color.board)
        .presentationCompactAdaptation(.popover)
        .appModels()
        .accessibilityIdentifier("editor.recordings.panel")
    }

    private func toggleBookmark() {
        guard let page = session.shownPage, !document.isReadOnly else { return }
        document.setBookmark(page.bookmark == nil ? "" : nil, forPage: page.id)
        announce(page.bookmark == nil ? String(localized: "Page bookmarked") : String(localized: "Bookmark removed"))
    }

    private func nameBookmark(_ page: NotebookPage) {
        guard !document.isReadOnly, document.index(of: page.id) != nil else { return }
        bookmarkName = page.bookmark ?? ""
        namingBookmark = page.id
    }

    /// The page's own ribbon keeps to the edge.
    private var ribbons: some View {
        HStack(alignment: .top, spacing: Space.x1) {
            if side == .trailing { AnyView(bookmarkRibbon) }
            if compactHeader { ribbon }
            if side == .leading { AnyView(bookmarkRibbon) }
        }
        .padding(Edge.Set(side.edge), Space.x8)
    }

    /// A slim ribbon beside the page number: mustard once the page is bookmarked.
    private var bookmarkRibbon: some View {
        let page = session.shownPage, marked = page?.bookmark != nil
        return Button {
            if !bookmarkHoldGate.tapSuppressed && namingBookmark == nil { toggleBookmark() }
        } label: {
            Image(systemName: marked ? "bookmark.fill" : "bookmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(marked ? Color.onMustard : Color.textSecondary)
                .frame(width: 28)
                .padding(.top, Space.x2)
                .padding(.bottom, Space.x2 + 28 * RibbonShape.notch)
                .background { marked ? Color.mustard : Color.surface }
                .clipShape(RibbonShape())
                .overlay { if !marked { RibbonShape().stroke(Color.hairline, lineWidth: 1) } }
                .shadow(color: .black.opacity(marked ? 0.15 : 0.06), radius: 1, y: 1)
                .frame(width: 44, height: 44, alignment: .top)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(document.isReadOnly)
        .keyboardShortcut(shortcut("d"))
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.43, maximumDistance: 10).onEnded { _ in
            guard let page, page.id == session.shownPage?.id, !document.isReadOnly else { return }
            bookmarkHoldGate.holdEnded()
            nameBookmark(page)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggleBookmark() }
        .accessibilityAction(named: Text("Name Bookmark…")) { if let page { nameBookmark(page) } }
        .animation(Motion.adaptive(Motion.ribbon, reduceMotion: reduceMotion), value: marked)
        .accessibilityLabel(Text(marked ? "Remove Bookmark" : "Bookmark Page"))
        .accessibilityValue(Text(marked ? (page?.bookmarkTitle(number: session.currentPage + 1) ?? "") : ""))
        .accessibilityIdentifier("editor.bookmark")
    }

    private var ribbon: some View {
        let page = session.owlPageNumber, count = session.owlPageCount
        return Button { showingPages = true } label: {
            RibbonLayout {
                VStack(spacing: 0) {
                    // Formatted here: a Text given a format style resolves it through an attributed string, slow on the first open.
                    Text(page.formatted(.number.locale(locale)))
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .legacyNumericText(Double(page), reduced: reduceMotion)
                    Text("of \(count)")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .legacyNumericText(Double(count), reduced: reduceMotion)
                }
                .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: page)
                .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: count)
                .foregroundStyle(cloth.onCloth)
                .padding(.horizontal, Space.x2)
            }
            .background { cloth.color }
            .clipShape(RibbonShape())
            .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut("p", [.command, .shift]))
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in goToText = ""; goToPage = true })
        .accessibilityLabel(Text("Page \(session.owlPageNumber) of \(session.owlPageCount)"))
        .accessibilityHint(Text("Opens the page navigator. Touch and hold to go to a page."))
        .accessibilityAction(named: Text("Go to page")) { goToText = ""; goToPage = true }
        .accessibilityIdentifier("editor.ribbon")
    }

    private var focusExit: some View {
        HStack(spacing: 8) {
            Button { enter(.writing) } label: { Label("退出全屏", systemImage: "arrow.down.right.and.arrow.up.left") }
                .accessibilityIdentifier("editor.focus.exit")
            if workspaces.current.shows("focus.prev") {
                focusStep(-1, name: "上一页", symbol: "chevron.left")
            }
            if workspaces.current.shows("focus.pages") {
                Button { showingPages = true } label: { Label("页面管理", systemImage: "square.grid.2x2") }
            }
            if workspaces.current.shows("focus.next") {
                focusStep(1, name: "下一页", symbol: "chevron.right")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plateIcon(lifted: true))
        .padding(Edge.Set(side.edge), Space.x8)
        .padding(.top, Space.x2)
    }

    private func focusStep(_ delta: Int, name: String, symbol: String) -> some View {
        let index = session.owlAdjacentPage(from: session.currentPage, delta: delta)
        return Button { if let index { session.go(to: index) } } label: {
            Label(name, systemImage: symbol)
        }.disabled(index == nil)
    }

    /// Shown while something on the page is selected. A text box and a link add their own controls in front.
    private var arrangeBar: some View {
        let item = session.selectedItem
        return HStack(spacing: 0) {
            if let box = item?.text {
                arrangeButton("Edit Text", "keyboard") { session.canvas?.editText() }
                    .disabled(session.isEditingText || item?.owlLocked == true)
                    .accessibilityIdentifier("editor.arrange.edit")
                AnyView(TextStyleControls(session: session, box: box, roomy: textBarIsRoomy,
                                          shortcuts: isActivePane && !isPresentingModal))
            }
            if let link = item?.link {
                arrangeButton("Open Link", "arrow.turn.down.right") {
                    if let page = session.selection?.pageID { session.follow(link, from: page) }
                }
                .disabled(link.target.map { document.index(of: $0) == nil } ?? false)
                .accessibilityIdentifier("editor.arrange.open")
                arrangeButton("Rename Link", "pencil") { linkLabel = link.label; renamingLink = true }
            }
            if let item, item.isLocalVideo {
                arrangeButton("播放", "play.fill") { session.openOwlLocalVideo?(item) }
                    .accessibilityIdentifier("editor.arrange.playVideo")
            } else if item?.assetFile != nil {
                arrangeButton("Crop", "crop") { session.canvas?.beginCrop() }
                    .disabled(item?.owlLocked == true)
                    .accessibilityIdentifier("editor.arrange.crop")
            }
            if let table = item?.table {
                arrangeButton("编辑表格", "tablecells") { editingTable = table; session.owlPanelRequest = .table }
                    .accessibilityIdentifier("editor.arrange.table")
            }
            if let childID = item?.subpageID {
                arrangeButton("进入子页面", "doc.on.doc") {
                    if let page = session.selection?.pageID { session.enterSubpage(childID, from: page, entryID: session.selection?.itemID) }
                }
                .disabled(document.index(of: childID) == nil)
                .accessibilityIdentifier("editor.arrange.subpage")
                arrangeButton("子页面改名", "pencil") {
                    subpageName = item?.subpageTitle ?? ""
                    renamingSubpage = true
                }
            }
            if item != nil, item?.link == nil, item?.tape == nil {
                if item?.attachedLink != nil {
                    arrangeButton("打开链接", "arrow.turn.down.right") {
                        if let link = item?.attachedLink, let page = session.selection?.pageID {
                            session.follow(link, from: page)
                        }
                    }
                    .accessibilityIdentifier("editor.arrange.openAttached")
                    arrangeButton("移除链接", "link.badge.plus") { session.setAttachedLink(nil) }
                } else {
                    arrangeButton("附上链接", "link") { attachingLink = true }
                        .accessibilityIdentifier("editor.arrange.attach")
                }
                arrangeButton("存为符号", "seal") { session.owlPanelRequest = .saveSymbol }
                    .accessibilityIdentifier("editor.arrange.symbol")
            }
            if let tape = item?.tape, let id = item?.id {
                let lifted = session.liftedTapes.contains(id)
                arrangeButton(lifted ? "Put Tape Back" : "Lift Tape", lifted ? "eye.slash" : "eye") { session.toggleTape(id) }
                    .accessibilityIdentifier("editor.arrange.lift")
                tapeColorMenu(tape)
                if let item, flashcards.canChange(document.id) {
                    let made = flashcards.card(for: id, in: document.id) != nil
                    arrangeButton(made ? "Flashcard Made" : "Make Flashcard", "rectangle.on.rectangle.angled") { makeCard(from: item) }
                        .symbolVariant(made ? .fill : .none)
                        .disabled(made)
                        .accessibilityIdentifier("editor.arrange.card")
                }
                arrangeButton("Duplicate", "plus.square.on.square") { session.duplicateSelection() }
            } else if isCompact, item?.text != nil || item?.link != nil || item?.assetFile != nil {
                OwlLunaMenu {
                    Button { session.duplicateSelection() } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                    Button { session.moveSelection(forward: true) } label: { Label("Bring Forward", systemImage: "square.2.layers.3d.top.filled") }
                    Button { session.moveSelection(forward: false) } label: { Label("Send Backward", systemImage: "square.2.layers.3d.bottom.filled") }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            } else {
                arrangeButton("Duplicate", "plus.square.on.square") { session.duplicateSelection() }
                arrangeButton("Bring Forward", "square.2.layers.3d.top.filled") { session.moveSelection(forward: true) }
                arrangeButton("Send Backward", "square.2.layers.3d.bottom.filled") { session.moveSelection(forward: false) }
            }
            if item?.shape != nil {
                arrangeButton("形状", "pentagon") { session.owlPanelRequest = .shapeStyle }
                    .accessibilityIdentifier("editor.arrange.shape")
            }
            if item?.connector != nil {
                arrangeButton("线条", "arrow.up.right") { session.owlPanelRequest = .connectorStyle }
                    .accessibilityIdentifier("editor.arrange.connector")
            }
            if item != nil, item?.connector == nil {
                arrangeButton("连接到…", "point.3.connected.trianglepath.dotted") { session.owlPanelRequest = .connectTo }
                    .accessibilityIdentifier("editor.arrange.connect")
            }
            if item?.owlEventID != nil {
                arrangeButton("打开事件", "calendar") { session.owlPanelRequest = .events }
                    .accessibilityIdentifier("editor.arrange.event")
            } else if item != nil {
                arrangeButton("建事件", "calendar.badge.plus") { session.owlPanelRequest = .events }
                    .accessibilityIdentifier("editor.arrange.newEvent")
            }
            arrangeButton("编辑菜单", "list.bullet.rectangle", hold: { session.owlPanelRequest = .editMenu }) { session.owlPanelRequest = .editMenu }
                .accessibilityIdentifier("editor.arrange.editMenu")
            if item?.assetFile != nil, item?.isLocalVideo != true {
                arrangeButton("编辑图片", "photo.badge.gearshape") { session.owlPanelRequest = .imageEdit }
                    .accessibilityIdentifier("editor.arrange.imageEdit")
            }
            arrangeButton("Delete", "trash", role: .destructive) { session.deleteSelection() }
            barRule
            barDone { session.canvas?.select(nil) }
                .accessibilityIdentifier("editor.arrange.done")
        }
        .floatingBar()
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Arrange"))
        .accessibilityIdentifier("editor.arrange.bar")
    }

    /// While a picture is being cropped: back to the whole of it, or leave with the crop kept or as it was.
    private var cropBar: some View {
        let says = !(isCompact || dynamicTypeSize.isAccessibilitySize)
        return HStack(spacing: 0) {
            if says {
                Text("Drag an edge or corner")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .padding(.trailing, Space.x2)
            }
            arrangeButton("Reset Crop", "arrow.counterclockwise") { session.canvas?.resetCrop() }
                .disabled(session.crop.map(PageItem.isWhole) ?? true)
                .accessibilityIdentifier("editor.crop.reset")
            barRule
            Button("Cancel") { if !contextualGate.tapSuppressed { session.canvas?.endCrop(keeping: false) } }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                .fixedSize()
                .trayHold(gate: contextualGate) {}
                .accessibilityIdentifier("editor.crop.cancel")
            barDone { session.canvas?.endCrop(keeping: true) }
                .accessibilityIdentifier("editor.crop.done")
        }
        .floatingBar(leading: says ? Space.x5 : Space.x1)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Crop"))
        .accessibilityIdentifier("editor.crop.bar")
    }

    private func tapeColorMenu(_ current: TapeColor) -> some View {
        OwlLunaMenu {
            OwlLunaPicker(selection: Binding(get: { current }, set: { session.setTapeColor($0) })) {
                ForEach(TapeColor.allCases) { Text($0.displayName).owlLunaTag($0) }
            }
        } label: {
            Label("Tape Colour", systemImage: "paintpalette")
        }
        .accessibilityValue(Text(current.displayName))
        .accessibilityIdentifier("editor.arrange.tape")
    }

    /// While ink is being selected, or the tray's lasso has caught some: what to do, then what can be done with it.
    private var inkBar: some View {
        let count = session.inkSelectionCount
        let objects = session.lassoObjectCount
        let item = session.selectedItem
        let hasSelection = count + objects > 0
        // With a selection, the buttons need the room in a narrow pane and at the largest text sizes.
        let says = !hasSelection || !(isCompact || dynamicTypeSize.isAccessibilitySize)
        let status = objects > 0 ? String(localized: "\(count) strokes, \(objects) objects. Drag to move, tap for more.")
            : count == 0 ? String(localized: "Draw around handwriting or page objects")
            : String(localized: "\(count) strokes. Drag to move, tap for more.")
        return HStack(spacing: 0) {
            if says {
                Text(status)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    // It carries the bar's actions for assistive technologies, so it is as tall as anything else that acts.
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .padding(.trailing, Space.x2)
                    .accessibilityIdentifier("editor.ink.status")
            }
            if count > 0, session.canKeepHeldLoop {
                Button("Keep Circle") { if !contextualGate.tapSuppressed { session.canvas?.keepHeldLoop() } }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .fixedSize()
                    .padding(.trailing, Space.x1)
                    .accessibilityIdentifier("editor.ink.keep")
            }
            if count > 0, objects == 0 {
                arrangeButton("Turn into Text", "text.viewfinder") {
                    if let ink = session.canvas?.selectedInk(), !ink.isEmpty { readingInk = InkToRead(ink: ink) }
                }
                .accessibilityIdentifier("editor.ink.text")
                if flashcards.canChange(document.id) {
                    arrangeButton("Make Flashcard", "rectangle.on.rectangle.angled", action: makeCardFromInk)
                        .accessibilityIdentifier("editor.ink.card")
                }
            }
            if hasSelection {
                if item?.shape != nil {
                arrangeButton("形状", "pentagon") { session.owlPanelRequest = .shapeStyle }
                    .accessibilityIdentifier("editor.arrange.shape")
            }
            if item?.connector != nil {
                arrangeButton("线条", "arrow.up.right") { session.owlPanelRequest = .connectorStyle }
                    .accessibilityIdentifier("editor.arrange.connector")
            }
            if item != nil, item?.connector == nil {
                arrangeButton("连接到…", "point.3.connected.trianglepath.dotted") { session.owlPanelRequest = .connectTo }
                    .accessibilityIdentifier("editor.arrange.connect")
            }
            if item?.owlEventID != nil {
                arrangeButton("打开事件", "calendar") { session.owlPanelRequest = .events }
                    .accessibilityIdentifier("editor.arrange.event")
            } else if item != nil {
                arrangeButton("建事件", "calendar.badge.plus") { session.owlPanelRequest = .events }
                    .accessibilityIdentifier("editor.arrange.newEvent")
            }
            arrangeButton("编辑菜单", "list.bullet.rectangle", hold: { session.owlPanelRequest = .editMenu }) { session.owlPanelRequest = .editMenu }
                    .accessibilityIdentifier("editor.ink.editMenu")
            }
            arrangeButton("Undo", "arrow.uturn.backward") { document.undoManager.undo() }
                .disabled(!session.canUndo)
                .accessibilityIdentifier("editor.ink.undo")
            barRule
            barDone { if session.mode == .selecting { enter(.writing) } else { session.canvas?.clearInkSelection() } }
                .accessibilityIdentifier("editor.ink.done")
        }
        .floatingBar(leading: says ? Space.x5 : Space.x1)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Lasso Selection"))
        .accessibilityIdentifier("editor.ink.bar")
        // What the card on the caught ink holds, for those who can't tap the ink itself.
        .accessibilityActions {
            if hasSelection {
                if !document.isReadOnly {
                    Button(objects == 0 ? String(localized: "Colour and Width") : String(localized: "Selection Actions")) {
                        session.canvas?.showInkMenu()
                    }
                }
                if !document.isReadOnly { Button("Cut") { session.owlCutTargets() } }
                Button("Copy") { session.owlCopyTargets() }
                if !document.isReadOnly {
                    Button("Duplicate") { session.canvas?.duplicateInkSelection() }
                    Button("Delete") { session.canvas?.deleteInkSelection() }
                }
            }
        }
    }

    /// While the notebook is being searched: the words, the scope
    /// (本页/全本/含子页), tag limits, how many matches and the way from one
    /// to the next, and the results list — each result names its page,
    /// source field and snippet, and tapping it jumps there and highlights
    /// it (spec G01). The extra rows hang under the search row, inside the
    /// same floating bar under the top rows.
    private var findBar: some View {
        let finder = session.finder, count = finder.matches.count
        let asked = !finder.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !finder.selectedTags.isEmpty
        let status = count > 0 ? String(localized: "\((finder.position ?? 0) + 1) of \(count)")
                               : asked && !finder.isSearching ? String(localized: "No matches") : ""
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                OwlLunaSearchField("Find in Notebook", text: $findText, handlesEscape: false, capsTextSize: false, identifier: "editor.find.field",
                                  focus: $findFocused)
                    .fontWeight(.regular)
                    .onSubmit {
                        finder.step(1)
                        findFocused = true
                    }
                    .legacyOnChange(of: findText) { _, text in finder.search(text) }
                    .frame(width: isCompact || dynamicTypeSize.isAccessibilitySize ? min(compactFindWidth, 240) : min(findWidth, 340))
                    .padding(.vertical, 2)
                    .padding(.trailing, Space.x1)
                if finder.isSearching, count == 0 {
                    ProgressView().controlSize(.small).padding(.horizontal, Space.x2)
                } else if !status.isEmpty {
                    Text(status)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                        .padding(.horizontal, Space.x2)
                        .accessibilityIdentifier("editor.find.status")
                }
                arrangeButton("Previous Match", "chevron.up") { finder.step(-1) }
                    .disabled(count == 0)
                    .accessibilityIdentifier("editor.find.previous")
                arrangeButton("Next Match", "chevron.down") { finder.step(1) }
                    .disabled(count == 0)
                    .accessibilityIdentifier("editor.find.next")
                barRule
                barDone { enter(.writing) }
                    .accessibilityIdentifier("editor.find.done")
            }
            HStack(spacing: Space.x2) {
                ForEach(FindScope.allCases) { scope in
                    Button(scope.title) { finder.setScope(scope) }
                        .buttonStyle(.owlLuna(finder.scope == scope ? .primary : .secondary, compact: true))
                        .accessibilityIdentifier("editor.find.scope.\(scope.rawValue)")
                        .accessibilityAddTraits(finder.scope == scope ? [.isSelected] : [])
                }
                Button {
                    showingFindTags.toggle()
                } label: {
                    Label(finder.selectedTags.isEmpty ? "标签" : "标签 \(finder.selectedTags.count)",
                          systemImage: "tag")
                }
                .buttonStyle(.owlLuna(showingFindTags || !finder.selectedTags.isEmpty ? .primary : .secondary, compact: true))
                .accessibilityIdentifier("editor.find.tags")
                Button {
                    showingFindResults.toggle()
                } label: {
                    Label("结果 \(count)", systemImage: "list.bullet")
                }
                .buttonStyle(.owlLuna(showingFindResults ? .primary : .secondary, compact: true))
                .disabled(count == 0)
                .accessibilityIdentifier("editor.find.results.toggle")
                if finder.isSearching {
                    Text("已查 \(finder.searchedPages)/\(finder.totalPages) 页")
                        .font(.caption.monospacedDigit()).foregroundStyle(Color.textSecondary)
                        .accessibilityIdentifier("editor.find.progress")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.x2)
            .padding(.vertical, Space.x1)
            if showingFindTags {
                findTagsRow(finder)
            }
            if showingFindResults, count > 0 {
                findResultsList(finder)
            }
        }
        .floatingBar()
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Find in Notebook"))
        .accessibilityIdentifier("editor.find.bar")
        .onAppear { findFocused = true }
    }

    /// Tag chips limiting the search, combined with the words: a page must
    /// carry all of them, or any one, as picked here. Tags alone (no words)
    /// list the pages carrying them.
    private func findTagsRow(_ finder: NotebookFinder) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            if finder.availableTags.isEmpty {
                Text("这本笔记还没有页面标签。在「更多 → 页面 → 给本页加标签」里加。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.x2) {
                        ForEach(finder.availableTags, id: \.self) { tag in
                            let chosen = finder.selectedTags.contains { Tags.key($0) == Tags.key(tag) }
                            Button("#\(tag)") { finder.toggleTag(tag) }
                                .buttonStyle(.owlLuna(chosen ? .primary : .secondary, compact: true))
                                .accessibilityAddTraits(chosen ? [.isSelected] : [])
                                .accessibilityIdentifier("editor.find.tag.\(tag)")
                        }
                    }
                }
                HStack(spacing: Space.x2) {
                    Text("标签组合").font(.footnote).foregroundStyle(Color.textSecondary)
                    Button("全满足") { finder.setTagsAll(true) }
                        .buttonStyle(.owlLuna(finder.tagsAll ? .primary : .secondary, compact: true))
                    Button("任一") { finder.setTagsAll(false) }
                        .buttonStyle(.owlLuna(!finder.tagsAll ? .primary : .secondary, compact: true))
                }
            }
        }
        .padding(.horizontal, Space.x3)
        .padding(.bottom, Space.x2)
        .frame(maxWidth: 560, alignment: .leading)
    }

    /// Every match: page, source field and snippet. Tapping one jumps to
    /// its page and highlights the exact rectangle; 上一个/下一个 walk the
    /// same list in order.
    private func findResultsList(_ finder: NotebookFinder) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(finder.matches) { match in
                    Button {
                        finder.select(match)
                    } label: {
                        HStack(spacing: Space.x3) {
                            Image(systemName: match.source.symbol)
                                .foregroundStyle(Color.accentColor).frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("第 \(match.page + 1) 页 · \(match.source.title)")
                                    .font(.subheadline.weight(finder.current == match ? .bold : .semibold))
                                    .foregroundStyle(Color.ink)
                                if !match.snippet.isEmpty {
                                    Text(match.snippet)
                                        .font(.caption).foregroundStyle(Color.textSecondary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer(minLength: 0)
                            if finder.current == match {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                        .frame(minHeight: 44)
                        .padding(.horizontal, Space.x3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("editor.find.result.\(match.page).\(match.source.rawValue)")
                }
            }
        }
        .frame(width: min(520, max(paneWidth - 32, 280)), height: min(CGFloat(finder.matches.count) * 52 + 8, 300))
        .accessibilityIdentifier("editor.find.results")
    }

    /// While a PDF page's text is being selected: what to do, then what can be done with the words that are selected.
    private var textBar: some View {
        let text = session.selectedText
        let says = text == nil && !(isCompact || dynamicTypeSize.isAccessibilitySize)
        return HStack(spacing: 0) {
            if says {
                Text("Drag across the words of a PDF page")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .padding(.trailing, Space.x2)
                    .accessibilityIdentifier("editor.text.status")
            }
            arrangeButton("Select All on This Page", "text.justify.leading") { session.canvas?.selectAllText() }
                .accessibilityIdentifier("editor.text.all")
            if let text {
                arrangeButton("Copy", "doc.on.doc") {
                    UIPasteboard.general.string = text
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    announce(String(localized: "Copied"))
                }
                .accessibilityValue(Text("\(text.split(whereSeparator: \.isWhitespace).count) words"))
                .accessibilityIdentifier("editor.text.copy")
                if !document.isReadOnly {
                    arrangeButton("Highlight", "highlighter") { session.canvas?.highlightSelectedText(highlightColor) }
                        .accessibilityValue(Text(highlightColor.displayName))
                        .accessibilityIdentifier("editor.text.highlight")
                    OwlLunaMenu {
                        OwlLunaPicker(selection: Binding(get: { highlightColor }, set: { highlightColor = $0; HighlightColor.last = $0 })) {
                            ForEach(HighlightColor.allCases) { Text($0.displayName).owlLunaTag($0) }
                        }
                    } label: {
                        Label {
                            Text("Highlight Colour")
                        } icon: {
                            Circle()
                                .fill(Color(uiColor: highlightColor.uiColor))
                                .frame(width: 18, height: 18)
                                .overlay { Circle().strokeBorder(Color.ink.opacity(0.35)) }
                        }
                    }
                    .accessibilityValue(Text(highlightColor.displayName))
                    .accessibilityIdentifier("editor.text.colour")
                }
            }
            barRule
            barDone { enter(.writing) }
                .accessibilityIdentifier("editor.text.done")
        }
        .floatingBar(leading: says ? Space.x5 : Space.x1)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Select Text"))
        .accessibilityIdentifier("editor.text.bar")
    }

    /// After a link was followed: the way back to the page it was on, or to the notebook it was in.
    @ViewBuilder
    private var returnBar: some View {
        if let position = session.owlSubDocPosition, session.owlCanGoUp {
            HStack(spacing: Space.x2) {
                Button { session.leaveSubpage() } label: {
                    Image(systemName: "arrow.uturn.backward").frame(minWidth: 40, minHeight: 40)
                }
                .accessibilityLabel("返回上一级")
                .accessibilityIdentifier("editor.subpage.back")
                .contextMenu {
                    ForEach(Array(session.owlSubReturns.indices), id: \.self) { level in
                        Button(session.owlCrumbTitle(level)) { session.owlJumpToAncestor(level) }
                    }
                }
                Text(session.owlDepthTitle).lineLimit(1)
                barRule
                Button { session.step(-1) } label: { Label("上一页", systemImage: "chevron.left") }
                    .disabled(session.owlPageNumber <= 1)
                Text(position).font(.caption.monospacedDigit()).lineLimit(1)
                Button { session.step(1) } label: { Label("下一页", systemImage: "chevron.right") }
                    .disabled(session.owlPageNumber >= session.owlPageCount)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: 440)
            .floatingBar(leading: Space.x1, trailing: Space.x1)
        } else if let index = session.linkReturn.flatMap(document.index(of:)) {
            returnBar(String(localized: "Back to Page \(index + 1)"), back: { session.goBack() }, dismiss: { session.dismissLinkReturn() })
        } else if let origin = window?.linkReturn, origin.destination == document.id, session.mode == .writing {
            returnBar(String(localized: "Back to \(origin.title)"), back: {
                window?.linkReturn = nil
                window?.openNotebook?(origin.origin, origin.page)
            }, dismiss: { window?.linkReturn = nil })
        }
    }

    private func returnBar(_ title: String, back: @escaping () -> Void, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button { if !contextualGate.tapSuppressed { back() } } label: {
                HStack(spacing: Space.x2) {
                    Image(systemName: "arrow.uturn.backward").accessibilityHidden(true)
                    Text(title)
                }
                .font(.subheadline.weight(.semibold))
                .imageScale(.medium)
                .padding(.horizontal, Space.x1)
            }
            .trayHold(gate: contextualGate) {}
            .accessibilityIdentifier("editor.link.back")
            barRule
            Button { if !contextualGate.tapSuppressed { dismiss() } } label: { Label("Dismiss", systemImage: "xmark").imageScale(.medium) }
                .trayHold(gate: contextualGate) {}
        }
        .frame(maxWidth: 420)
        .floatingBar(leading: Space.x1, trailing: Space.x1)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: Whiteboard

    /// An open whiteboard's own controls, behind one button in the bar: they take nothing from the board.
    private var boardMenu: some View {
        OwlLunaMenu {
            boardActions
        } label: {
            Label("Whiteboard", systemImage: "scribble.variable")
        }
        .panel("Whiteboard Guide", isPresented: Binding(get: { showingBoardGuide && showsBoardMenu }, set: { showingBoardGuide = $0 }), adapts: true) {
            WhiteboardGuide(layout: guideLayout)
        }
        .accessibilityHint(Text("Fits the whiteboard, shows the pages and opens the guide"))
        .accessibilityIdentifier("editor.board.menu")
    }

    private var leaveBoardButton: some View {
        Button { session.leaveBoard() } label: { Label("Back to Pages", systemImage: "book.pages") }
            .accessibilityHint(Text("Closes the whiteboard and goes back to the page you were on"))
            .accessibilityIdentifier("editor.board.leave")
    }

    @ViewBuilder
    private var boardActions: some View {
        Button { session.canvas?.fit(.page) } label: { Label("Show Everything", systemImage: "arrow.up.left.and.arrow.down.right") }
            .accessibilityIdentifier("editor.board.everything")
        Button { session.canvas?.fit(.width) } label: { Label("Actual Size", systemImage: "1.magnifyingglass") }
            .accessibilityIdentifier("editor.board.actual")
        Button { showingPages = true } label: { Label("Pages", systemImage: "rectangle.stack") }
            .accessibilityIdentifier("editor.board.pages")
        Button { showingBoardGuide = true } label: { Label("Whiteboard Guide", systemImage: "questionmark.circle") }
            .accessibilityIdentifier("editor.board.guide")
    }

    /// Shown over a whiteboard until it is put away once.
    private var boardTip: some View {
        WhiteboardTip(showGuide: { showingBoardGuide = true }, dismiss: {
            withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { boardTipSeen = true }
        })
        // Keeps clear of the ribbons, and stays in the middle.
        .padding(.horizontal, Space.x8 + 100)
        .padding(.top, Space.x2)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    /// Cloth, like the library slip's Undo.
    private func barDone(_ action: @escaping () -> Void) -> some View {
        Button("Done") { if !contextualGate.tapSuppressed { action() } }
            .buttonStyle(.owlLuna(.primary, compact: true))
            .fixedSize()
            .padding(.leading, Space.x1)
            .trayHold(gate: contextualGate) {}
    }

    private var barRule: some View {
        Rectangle().fill(Color.hairline).frame(width: 1, height: 24).padding(.horizontal, Space.x2)
    }

    /// A contextual-bar button: tap runs it; a still hold runs its
    /// subordinate function where it has one (the edit menu) and
    /// otherwise nothing; a hold moved past the threshold drags the
    /// bar instead, and the release fires neither.
    private func arrangeButton(_ title: LocalizedStringKey, _ symbol: String, role: ButtonRole? = nil,
                               hold: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role) { if !contextualGate.tapSuppressed { action() } } label: { Label(title, systemImage: symbol) }
            .trayHold(gate: contextualGate) { hold?() }
            .recordsPanelTrigger()
    }

    private var presentationBar: some View {
        let page = session.owlPageNumber, count = session.owlPageCount
        return HStack(spacing: 0) {
            Button { if !contextualGate.tapSuppressed { session.step(-1) } } label: { Label("Previous Page", systemImage: "chevron.up") }
                .trayHold(gate: contextualGate) {}
                .disabled(page <= 1)
            Text("Page \(page) of \(count)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Space.x1)
            Button { if !contextualGate.tapSuppressed { session.step(1) } } label: { Label("Next Page", systemImage: "chevron.down") }
                .trayHold(gate: contextualGate) {}
                .disabled(page >= count)
                .accessibilityIdentifier("editor.present.next")
            barRule
            if legacyExternalDisplay.isShowing {
                Image(systemName: "tv")
                    .font(.body.weight(.medium))
                    .imageScale(.large)
                    .foregroundStyle(Color.textSecondary)
                    .frame(width: 44, height: 44)
                    .accessibilityLabel(Text("Showing on the second screen"))
                    .accessibilityIdentifier("editor.present.screen")
            }
            if !isCompact {
                Button {
                    guard !contextualGate.tapSuppressed else { return }
                    let shows = showsPresenterPanel
                    withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { presenterPanel = !shows }
                } label: {
                    Label("Notes and Next Page", systemImage: side == .leading ? "sidebar.leading" : "sidebar.trailing")
                        .symbolVariant(showsPresenterPanel ? .fill : .none)
                }
                .trayHold(gate: contextualGate) {}
                .accessibilityValue(Text(showsPresenterPanel ? "Showing" : "Hidden"))
                .accessibilityIdentifier("editor.present.notes")
            }
            Button {
                if !contextualGate.tapSuppressed { session.laserColor = session.laserColor == .red ? .green : .red }
            } label: {
                Circle()
                    .fill(Color(uiColor: session.laserColor.uiColor))
                    .frame(width: 18, height: 18)
                    .overlay { Circle().strokeBorder(Color.ink.opacity(0.35)) }
            }
            .trayHold(gate: contextualGate) {}
            .accessibilityLabel(Text("Laser Colour"))
            .accessibilityValue(Text(session.laserColor.displayName))
            if let playback = session.bookmarkPlayback {
                barRule
                Button { if !contextualGate.tapSuppressed { session.stepBookmarkPlayback(-1) } } label: {
                    Label("上一书签", systemImage: "backward.frame")
                }
                .trayHold(gate: contextualGate) {}
                .disabled(playback.index <= 0)
                .accessibilityIdentifier("editor.present.bookmark.previous")
                Text("\(playback.index + 1)/\(playback.bookmarks.count) \(playback.current?.name ?? "")")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    .lineLimit(1).fixedSize()
                    .accessibilityIdentifier("editor.present.bookmark.status")
                Button { if !contextualGate.tapSuppressed { session.toggleBookmarkPlaybackPause() } } label: {
                    Label(playback.paused ? "继续" : "暂停", systemImage: playback.paused ? "play.fill" : "pause.fill")
                }
                .trayHold(gate: contextualGate) {}
                .accessibilityIdentifier("editor.present.bookmark.pause")
                Button { if !contextualGate.tapSuppressed { session.stepBookmarkPlayback(1) } } label: {
                    Label("下一书签", systemImage: "forward.frame")
                }
                .trayHold(gate: contextualGate) {}
                .disabled(playback.index >= playback.bookmarks.count - 1)
                .accessibilityIdentifier("editor.present.bookmark.next")
                Button { if !contextualGate.tapSuppressed { session.stopBookmarkPlayback(restoring: true) } } label: {
                    Label("停止演示", systemImage: "stop.fill")
                }
                .trayHold(gate: contextualGate) {}
                .accessibilityIdentifier("editor.present.bookmark.stop")
            }
            barDone { enter(.writing) }
                .accessibilityIdentifier("editor.present.done")
        }
        .floatingBar()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.present.bar")
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    @ViewBuilder
    private var banners: some View {
        VStack(spacing: Space.x2) {
            ForEach(document.notices) { notice in
                NoticeBanner(notice: notice, action: bannerAction(notice.kind)) { document.dismissNotice(notice) }
            }
        }
        // Under the running head, where there is one.
        .padding(.top, Space.x2 + (inStrip && session.mode == .writing ? Self.headHeight + Space.x2 : 0))
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: document.notices)
    }

    private func bannerAction(_ kind: DocumentNotice.Kind) -> NoticeBanner.Action? {
        switch kind {
        case .onlyPencilDraws:
            NoticeBanner.Action(title: "Let Fingers Draw") { session.drawingInput = .anyInput }
        case .newerVersion where app != nil && document.recorder?.isRecording != true:
            NoticeBanner.Action(title: "Keep Both") {
                let document = document, sync = app?.sync
                // Said again when both can't be kept yet, so closing still does it.
                Task { if await sync?.keepBoth(document.id) != true { document.noteNewerVersion() } }
            }
        default:
            nil
        }
    }

    private var recordButton: some View {
        RecordButton(recorder: session.recorder, isCompact: !extendedHeader)
    }

    /// F: the + button opens one panel: page actions, the media insert
    /// menu (photo/video/camera/scan/file/web/map/clipboard) and the
    /// page-object rows. Nothing the old menu offered is dropped.
    private var addMenu: some View {
        insertPanels(on: Button { showingMediaInsert = true } label: {
            Label("Add", systemImage: "plus")
                .frame(minWidth: 32, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityIdentifier("editor.add")
        .disabled(document.isReadOnly)
        .recordsPanelTrigger()
        .focused($chromeFocus, equals: .add))
    }

    private func insertPanels<V: View>(on anchor: V) -> some View {
        anchor
        .panel("添加", isPresented: $showingMediaInsert, adapts: true) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x2) {
                    Button { queuePageFile() } label: {
                        Label("导入文件…", systemImage: "folder")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("editor.insert.file")
                    .accessibilityHint("选择 PDF、Office 文档、Markdown、表格、图片或视频")
                    Button { queuePageFile(filter: .word) } label: {
                        Label("导入 Word…", systemImage: "doc.text")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("editor.insert.word")
                    Divider()
                    addRow("Page Before Current", "arrow.up.doc") { session.addPage(before: session.currentPage) }
                    addRow("Page After Current", "doc.badge.plus") { session.addPage(after: session.currentPage) }
                    addRow("Page at End", "arrow.down.doc") { session.addPageAtEnd() }
                    addRow("Choose Paper…", "square.grid.3x3") { paperMode = .add(after: session.currentPage) }
                    addRow("Whiteboard", "scribble.variable") { session.addBoard(after: session.currentPage) }
                    Divider()
                    OwlMediaInsertMenu(
                        addPhoto: { queuePhotos(asPage: false) },
                        addVideo: { queuePageFile(videoOnly: true) },
                        takePhoto: { showingMediaInsert = false; startPhotos() },
                        scan: { showingMediaInsert = false; startScan() },
                        web: { showingMediaInsert = false; owlVideoLinkText = ""; addingOwlVideoLink = true },
                        map: { showingMediaInsert = false; insertMapSnapshotHere() },
                        clipboard: { showingMediaInsert = false; insertClipboardHere() })
                    addRow("插入照片或视频成新页…", "photo") { queuePhotos(asPage: true) }
                    Divider()
                    addRow("Sticker…", "seal") { showingStickers = true }
                    addRow("Text Box", "character.textbox") { session.addText() }
                    addRow("Link…", "link") { pickingLink = true }
                    addRow("表格…", "tablecells") { owlTableInsertNew = true; session.owlPanelRequest = .table }
                    addRow("子页面…", "doc.on.doc") { subpageName = ""; namingSubpage = true }
                    addRow("符号库…", "face.smiling") { session.owlPanelRequest = .symbols }
                    addRow("Study Tape", "rectangle.dashed") { session.addTape() }
                    addRow("Today's Events", "calendar") { addAgenda() }
                    addRow("事件/提醒…", "calendar.badge.plus") { focusEventID = nil; session.owlPanelRequest = .events }
                    addRow("形状/直线/箭头（在页面上拖画）", "pentagon") { use(.shapes) }
                }
                .padding(Space.x3)
                .frame(width: 320, alignment: .leading)
            }
            .frame(maxHeight: 560)
            .onDisappear { chromeFocus = .add }
        }
        .panel("Paper", item: Binding(get: { paperMode?.isAdding == true ? paperMode : nil }, set: { paperMode = $0 }), adapts: true) { mode in
            PaperDrawer(session: session, mode: mode)
        }
        .owlClampedSheet("相机", isPresented: $showingCameraDenied) {
            OwlCameraDeniedView(
                chooseFile: { queuePageFile() },
                choosePhoto: { queuePhotos(asPage: false) },
                openSettings: {
                    showingCameraDenied = false
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                },
                cancel: { showingCameraDenied = false })
                .presentationBackground(Color.surface)
        }
    }

    private func addRow(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        InsertRow(title: title, symbol: symbol, showing: $showingMediaInsert, action: action)
    }

    /// 在卡内读取关闭回调，避免新面板挂到正在退出的「添加」上。
    private struct InsertRow: View {
        let title: String
        let symbol: String
        @Binding var showing: Bool
        let action: () -> Void
        @Environment(\.panelClose) private var close

        var body: some View {
            Button {
                if let close { close(then: action) }
                else { showing = false; action() }
            } label: {
                Label(LocalizedStringKey(title), systemImage: symbol)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.ink)
        }
    }

    private func insertClipboardHere() {
        guard let page = session.shownPage else { return }
        let point = owlVideos.nextDropPoint?.pageID == page.id ? owlVideos.nextDropPoint?.point : nil
        owlVideos.nextDropPoint = nil
        document.perform {
            do {
                try await OwlMediaInsert.insertClipboard(
                    document: document, pageID: page.id, point: point,
                    visible: session.canvas?.visibleRect(ofPage: session.currentPage) ?? CGRect(origin: .zero, size: page.sheetSize))
            } catch { errorMessage = error.localizedDescription }
        }
    }

    private func insertMapSnapshotHere() {
        guard let page = session.shownPage else { return }
        let point = owlVideos.nextDropPoint?.pageID == page.id ? owlVideos.nextDropPoint?.point : nil
        owlVideos.nextDropPoint = nil
        // No location picker exists yet, so the snapshot centres on
        // Chengdu (home) as a starting frame the user can replace.
        let centre = CLLocationCoordinate2D(
            latitude: 30.5728,
            longitude: 104.0668)
        document.perform {
            do {
                try await OwlMediaInsert.insertMapSnapshot(
                    center: centre,
                    span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05),
                    document: document, pageID: page.id,
                    point: point, visible: session.canvas?.visibleRect(ofPage: session.currentPage) ?? CGRect(origin: .zero, size: page.sheetSize))
            } catch { errorMessage = error.localizedDescription }
        }
    }

    /// System menu: a dismissed submenu must not leave a full-screen touch
    /// catcher over the editor. Keep custom panel styles for actual tools.
    @ViewBuilder
    private var moreMenu: some View {
        if needsAddFallback {
            // 隐藏顶栏添加按钮后，仍需给插入面板保留一个有效的展示位置。
            insertPanels(on: moreButton)
        } else {
            moreButton
        }
    }

    private var needsAddFallback: Bool {
        !inStrip && (compactHeader || !headerPlan.history || !headerPlan.regularLeading || !workspaces.current.shows("add"))
    }

    private var moreButton: some View {
        Menu {
            Button { session.owlPanelRequest = .editMenu } label: {
                Label("编辑菜单", systemImage: "list.bullet.rectangle")
            }
            .keyboardShortcut(shortcut("e", [.command, .shift]))
            .accessibilityIdentifier("editor.more.editMenu")
            Button { dockShown.toggle() } label: {
                Label(dockShown ? "收起合集栏" : "显示合集栏", systemImage: "square.stack.3d.up")
            }
            Button { queuePageFile() } label: { Label("导入文件…", systemImage: "folder") }
                .accessibilityIdentifier("editor.more.importFile")
                .disabled(document.isReadOnly)
            Button { queuePageFile(filter: .word) } label: { Label("导入 Word…", systemImage: "doc.text") }
                .accessibilityIdentifier("editor.more.word")
                .disabled(document.isReadOnly)
            if !headerPlan.showsTitle && !inStrip {
                Menu { notebookOptions(native: true) } label: { Label(document.title, systemImage: "book.closed") }
            }
            if needsAddFallback {
                Button { showingMediaInsert = true } label: { Label("添加…", systemImage: "plus") }
                    .accessibilityIdentifier("editor.more.add")
                    .disabled(document.isReadOnly)
                if !headerPlan.history { undoButtons }
                if !headerPlan.regularLeading {
                    deleteSelectedButton
                    pagesButton
                }
            }
            Section {
                if !extendedHeader || !workspaces.current.shows("video") {
                    Button { openVideoList() } label: { Label("视频", systemImage: "film") }
                }
                if !extendedHeader {
                    Button { showingRecordingsSheet = true } label: { Label("Recordings", systemImage: "waveform") }
                }
                if barInMore {
                    if !inStrip || !session.recorder.isRecording { recordButton }
                }
                if barInMore || !workspaces.current.shows("share") { exportMenu }
                if PhotoCamera.isAvailable { cameraButton }
                toolsButton
                tabsToggleButton
                focusButton
            }
            Button { enter(.finding) } label: { Label("Find in Notebook…", systemImage: "magnifyingglass") }
            Menu { pageRows } label: { Label("Page", systemImage: "doc") }
                .disabled(document.isReadOnly)
            Menu { viewRows } label: { Label("View", systemImage: "eye") }
            // In a narrow pane the whiteboard has no button of its own in the bar.
            if session.openBoard != nil, !showsBoardMenu {
                Menu {
                    if session.pageBehindBoard != nil { leaveBoardButton }
                    boardActions
                } label: { Label("Whiteboard", systemImage: "scribble.variable") }
            }
            selectRows
            // Workspaces live in this existing menu, not a new bar (A05):
            // tap a name to switch tool set, gestures and bar layout at once.
            Menu {
                ForEach(workspaces.profiles) { profile in
                    Button { workspaces.switchTo(profile.id) } label: {
                        if profile.id == workspaces.currentID {
                            Label(profile.name, systemImage: "checkmark")
                        } else {
                            Text(profile.name)
                        }
                    }
                }
                Divider()
                Button { showingWorkspaces = true } label: {
                    Label("管理工作区…", systemImage: "square.grid.2x2")
                }
            } label: {
                Label("工作区（\(workspaces.current.name)）", systemImage: "square.grid.2x2")
            }
            Menu { studyRows } label: { Label("Study", systemImage: "graduationcap") }
            presentRows
            if DrawingInput.hasPencil {
                Picker(selection: $session.drawingInput) {
                    ForEach(DrawingInput.allCases) { Text($0.displayName).tag($0) }
                } label: { Label("Draw With", systemImage: "hand.draw") }
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
                .font(.body.weight(.medium))
                .foregroundStyle(Color.ink)
                .frame(minWidth: OwlChromeMetrics.hit, minHeight: OwlChromeMetrics.hit)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("More"))
        .accessibilityIdentifier("editor.more")
        .sheet(item: Binding(get: { paperMode?.isAdding == false ? paperMode : nil }, set: { paperMode = $0 })) { mode in
            PaperDrawer(session: session, mode: mode)
                .presentationBackground(Color.surface)
                .appModels()
        }
        .sheet(isPresented: $showingWorkspaces) {
            NavigationStack { OwlWorkspacesView(showsDone: true) }
                .presentationBackground(Color.surface)
                .appModels()
        }
    }

    @ViewBuilder
    private var pageRows: some View {
        let current = session.shownPage
        if let current {
            Button { paperMode = .change(pageID: current.id) } label: { Label("页面设置（模板/大小/方向）…", systemImage: "slider.horizontal.3") }
        }
        if let current {
            if current.bookmark == nil {
                Button(action: toggleBookmark) { Label("Bookmark Page", systemImage: "bookmark") }
            }
            Button { nameBookmark(current) } label: { Label("Name Bookmark…", systemImage: "bookmark") }
        }
        if let current { Button { tagging = .page(current.id) } label: { Label("Tag Page…", systemImage: "tag") } }
        Button { Task { await session.duplicatePage(at: session.currentPage) } } label: {
            Label("Duplicate Page", systemImage: "plus.square.on.square")
        }
        Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete Page", systemImage: "trash") }
    }

    /// How the page is fitted and shown. An open whiteboard is fitted from its own card.
    @ViewBuilder
    private var viewRows: some View {
        Button { session.viewBack() } label: { Label("视角回退", systemImage: "arrow.uturn.backward") }
            .disabled(!session.viewHistory.canBack)
        Button { session.viewForward() } label: { Label("视角前进", systemImage: "arrow.uturn.forward") }
            .disabled(!session.viewHistory.canForward)
        Button { showingViewBookmarks = true } label: { Label("视图书签…", systemImage: "bookmark") }
        if session.openBoard == nil {
            Button { session.canvas?.fit(.width) } label: { Label("Fit Width", systemImage: "arrow.left.and.right") }
            Button { session.canvas?.fit(.page) } label: { Label("Fit Page", systemImage: "arrow.up.and.down") }
            Button { session.canvas?.fitAllContent() } label: { Label("适合全部内容", systemImage: "arrow.up.left.and.arrow.down.right") }
        }
        if !document.isReadOnly {
            Button { session.setZoomWindow(!session.isZoomWindowOpen) } label: {
                Label(session.isZoomWindowOpen ? "Close Zoom Window" : "Zoom Window", systemImage: "plus.magnifyingglass")
            }
        }
        Button { enter(.focus) } label: { Label("Focus Mode", systemImage: "arrow.up.left.and.arrow.down.right") }
        if session.openBoard == nil {
            Picker("Pages", selection: $session.pageFlow) {
                ForEach(PageFlow.allCases) { Text($0.displayName).tag($0) }
            }
        }
        AppearanceRows(nativeMenu: true)
    }

    /// Two ways to select share a card. One alone stays a row of More.
    @ViewBuilder
    private var selectRows: some View {
        let ink = Button { enter(.selecting) } label: { Label("Select Ink Across Pages", systemImage: "lasso") }
        let text = Button { enter(.selectingText) } label: { Label("Select PDF Text", systemImage: "text.cursor") }
        if document.isReadOnly {
            if document.hasPDFPages { text }
        } else if document.hasPDFPages {
            Menu {
                ink
                text
            } label: { Label("Select", systemImage: "lasso") }
        } else {
            ink
        }
    }

    @ViewBuilder
    private var studyRows: some View {
        Button { showingDeck = true } label: { Label("Flashcards…", systemImage: "rectangle.on.rectangle.angled") }
        Button { studyGuide = StudyGuideRequest(scope: .notebook) } label: { Label("Study Guide…", systemImage: "text.badge.star") }
        if !session.liftedTapes.isEmpty {
            Button { session.coverAllTapes() } label: { Label("Put All Tape Back", systemImage: "eye.slash") }
        }
    }

    /// Presenting and the notes for it share a card. Where no notes can be written, presenting stays a row of More.
    @ViewBuilder
    private var presentRows: some View {
        let start = Button { enter(.presenting) } label: { Label("Start Presenting", systemImage: "play.rectangle") }
        let bookmarks = Button { showingViewBookmarks = true } label: {
            Label("视图书签与按书签演示…", systemImage: "bookmark")
        }
        if let current = session.shownPage, !document.isReadOnly {
            Menu {
                start
                bookmarks
                Button { editingNotes = NotesTarget(id: current.id) } label: { Label("Presenter Notes…", systemImage: "note.text") }
            } label: { Label("Present", systemImage: "play.rectangle") }
        } else {
            Menu {
                start
                bookmarks
            } label: { Label("Present", systemImage: "play.rectangle") }
        }
    }

    // MARK: Import

    private func queuePageFile(videoOnly: Bool = false, filter: OwlFileFilter = .all) {
        showingMediaInsert = false
        showingCameraDenied = false
        guard !document.isReadOnly, let page = session.shownPage else {
            errorMessage = "请先打开可编辑的笔记页。"
            return
        }
        enqueueFile(videoOnly ? .pageVideo(page.id) : .pageFile(page.id, filter))
    }

    private var pickerBusy: Bool {
        showingFilePicker || showingPhotoPicker || photoItem != nil || checkingCamera || photoCoverActive || nativePhotoBusy
    }

    private var pickerBlocked: Bool {
        pickerBusy || showingMediaInsert || showingCameraDenied || showingOwlVideos ||
            isCovered || scanning || takingPhotos || export != nil
    }

    /// 发起系统文件/相册/相机/导出选择器前主动清空所有浮动气泡状态，根治 pickerBlocked 自锁超时。
    fileprivate func closeFloatingPanelsBeforeSystemPicker() {
        showingMediaInsert = false
        showingCameraDenied = false
        showingOwlVideos = false
        showingOwlEpisodes = false
        showingLayers = false
        showingPencilQuick = false
        showingSymbols = false
        showingToolSettings = false
        showingRecordings = false
        showingTable = false
        session.owlPanelRequest = nil
    }

    private func enqueueFile(_ target: OwlFileTarget) {
        closeFloatingPanelsBeforeSystemPicker()
        if pdfImport?.isFinished == false {
            errorMessage = "请等当前导入完成后再选择文件。"
            return
        }
        pickerQueue.enqueue(.file(target), busy: pickerBusy)
    }

    private func queuePhotos(asPage: Bool) {
        closeFloatingPanelsBeforeSystemPicker()
        guard !document.isReadOnly, let page = session.shownPage else {
            errorMessage = "请先打开可编辑的笔记页。"
            return
        }
        pickerQueue.enqueue(.photos(page: page.id, asPage: asPage), busy: pickerBusy)
    }

    private func presentPicker(_ request: EditorPicker) {
        if case .export(let id) = request {
            guard !document.isSetAside else { return }
            let current = id.flatMap { document.index(of: $0) }
            guard id == nil || current != nil else {
                errorMessage = "导出前页面已移除，请重新选择。"
                return
            }
            let job = ExportJob(document: document, choosing: true, current: current, thisPage: current != nil)
            job.enableNotebookFile(store: store, id: document.id)
            export = job
            return
        }
        guard !document.isReadOnly, !document.isSetAside else {
            errorMessage = "笔记已关闭或不可编辑，已取消导入。"
            return
        }
        switch request {
        case .export: return
        case .camera(let target): openCamera(target)
        case .scan(let pageID, let point):
            guard document.index(of: pageID) != nil else {
                errorMessage = "原页面已移除，请重新选择扫描位置。"
                return
            }
            scanTarget = (pageID, point)
            #if DEBUG
            if LaunchOptions.arguments.contains("-fakeScan") { return insertScan(DocumentScan.samples()) }
            #endif
            guard DocumentScan.isAvailable else {
                scanTarget = nil
                errorMessage = "当前设备无法扫描，请改用相册或文件。"
                return
            }
            scanning = true
        case .file(let target):
            switch target {
            case .pageFile(let id, _), .pageVideo(let id):
                guard document.index(of: id) != nil else {
                    errorMessage = "原页面已移除，已取消导入。"
                    return
                }
            case .libraryVideo: break
            }
            filePresentation.open(target)
        case .photos(let id, let asPage):
            guard document.index(of: id) != nil else {
                errorMessage = "原页面已移除，已取消插图。"
                return
            }
            photoTarget = id
            photoBecomesPage = asPage
            showingPhotoPicker = true
        }
    }

    private func receiveFile(_ url: URL, for target: OwlFileTarget) {
        do {
            guard !document.isReadOnly, !document.isSetAside, !isCovered else {
                throw OwlDocumentError("笔记已切换或不可编辑，已取消导入。")
            }
            switch target {
            case .libraryVideo:
                document.perform { await owlVideos.importFile(url, document: document) }
            case .pageVideo(let id):
                guard document.index(of: id) != nil else { throw OwlDocumentError("原页面已移除，已取消导入。") }
                document.perform { await owlVideos.importFileOnPage(url, pageID: id, session: session) }
            case .pageFile(let id, let filter):
                guard document.index(of: id) != nil else { throw OwlDocumentError("原页面已移除，已取消导入。") }
                let kind = OwlPageFile.classify(url)
                guard filter == .all || (filter == .word && OwlDocumentImport.isWord(url)) || (filter == .pdf && kind == .pdf) || (filter == .image && kind == .image) else {
                    throw OwlDocumentError("所选文件与导入类型不符，请重新选择。")
                }
                if kind == .video {
                    document.perform { await owlVideos.importFileOnPage(url, pageID: id, session: session) }
                    return
                }
                if url.pathExtension.lowercased() == "znd" {
                    throw OwlDocumentError("请在首页选择「导入 ZoomNotes 笔记…」将此文件导入为整本笔记。")
                }
                guard kind != .unsupported else {
                    throw OwlDocumentError("请选择 PDF、Office、Markdown、CSV、TSV、图片或 MP4/MOV/M4V 视频。")
                }
                let run = pdfImport.flatMap { $0.isFinished ? nil : $0 } ?? PDFImportRun(noun: .files)
                pdfImport = run
                document.perform {
                    run.add([url], cancellable: true) { url, password, progress in
                        try await session.insertPageFile(url, kind: kind, pageID: id,
                                                         password: password, progress: progress)
                    }
                    await run.finish()
                }
            }
        } catch is CancellationError {
        } catch let error as CocoaError where error.code == .userCancelled {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func insertPhoto(_ item: PhotosPickerItem, after pageID: UUID) async {
        await loadPhoto(item) { data in
            let (jpeg, size) = try await Task.detached(priority: .userInitiated) { try PhotoImport.normalize(data) }.value
            let file = try await document.package.writeAsset(jpeg, ext: "jpg")
            let width = PageSize.letter.points.width
            let page = NotebookPage(background: .image(file: file), paperColor: .white,
                                    size: CGSize(width: width, height: (width * size.height / size.width).rounded()))
            guard !Task.isCancelled, !document.isReadOnly, !document.isSetAside,
                  let index = document.index(of: pageID) else {
                try? FileManager.default.removeItem(at: document.package.assetURL(file))
                throw OwlDocumentError("原页面已移除或不可编辑，已取消插图。")
            }
            session.insert([page], at: index + 1, actionName: String(localized: "Insert Photo"))
        }
    }
}

extension EditorContent {
    /// Looks up the notebooks this one links to, so their links carry the current titles and grey out once a notebook is gone.
    fileprivate func refreshNotebookTitles() {
        var titles: [UUID: String] = [:]
        for page in document.pages where page.hasItems {
            for item in page.items {
                guard case .notebook(let id, _, _)? = item.link?.destination, titles[id] == nil,
                      let record = store.record(id), !record.isTrashed else { continue }
                titles[id] = record.title
            }
        }
        session.notebookTitles = titles
    }

    /// A notification tap (or a pending one) lands here: go to the event's
    /// page, select its object, and open the event panel on it — the
    /// return half of the event's backlink (spec G04).
    fileprivate func openEvent(page: UUID, event: UUID) {
        OwlEventStore.pendingOpen = nil
        focusEventID = event
        if let index = document.index(of: page) {
            session.go(to: index)
            if let item = document.pages[index].items.first(where: { $0.owlEventID == event }) {
                session.canvas?.select(ItemSelection(pageID: page, itemID: item.id))
            }
        }
        session.owlPanelRequest = .events
    }

    /// Asks for the calendar the first time, then prints today's events on the page.
    fileprivate func addAgenda() {
        document.perform {
            do {
                let events = Agenda.ordered(try await Agenda.calendar.events(on: .now, calendar: .current))
                guard !events.isEmpty else {
                    errorMessage = String(localized: "There is nothing in your calendar today.")
                    return
                }
                session.addAgenda(events)
                announce(String(localized: "\(events.count) events added to the page"))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    fileprivate func startScan() {
        closeFloatingPanelsBeforeSystemPicker()
        guard let page = session.shownPage, !document.isReadOnly else {
            errorMessage = "请先打开可编辑的笔记页。"
            return
        }
        let point = owlVideos.nextDropPoint?.pageID == page.id ? owlVideos.nextDropPoint?.point : nil
        if pickerQueue.enqueue(.scan(page.id, point), busy: pickerBusy) { owlVideos.nextDropPoint = nil }
    }

    fileprivate func startPhotos() {
        guard !checkingCamera, !photoCoverActive, !nativePhotoBusy else { return }
        closeFloatingPanelsBeforeSystemPicker()
        session.canvas?.select(nil)
        guard let target = session.cameraTarget() else {
            errorMessage = "当前页面不能插入照片。"
            return
        }
        pickerQueue.enqueue(.camera(target), busy: pickerBusy)
    }

    private func openCamera(_ target: EditorSession.CameraTarget) {
        guard document.index(of: target.pageID) != nil else {
            errorMessage = "拍摄位置已移除。"
            return
        }
        if SystemStillCamera.isAvailable {
            checkingCamera = true
            Task { @MainActor in
                let status = AVCaptureDevice.authorizationStatus(for: .video)
                let granted: Bool
                if status == .notDetermined { granted = await AVCaptureDevice.requestAccess(for: .video) }
                else { granted = status == .authorized }
                checkingCamera = false
                guard granted else {
                    showingCameraDenied = true
                    return
                }
                guard !document.isSetAside, !document.isReadOnly, !isCovered, document.index(of: target.pageID) != nil else {
                    errorMessage = "拍摄时的页面已不可用。"
                    return
                }
                nativePhotoTarget = target
                showingCameraReceipt = false
                photoCoverActive = true
                takingPhotos = true
            }
        } else if session.shownPage?.id == target.pageID && session.beginPhotos() {
            photoCoverActive = true
            takingPhotos = true
        } else {
            errorMessage = "当前页面不能插入照片。"
        }
    }

    private func finishNativePhoto(_ outcome: SystemStillCamera.Outcome) {
        guard let target = nativePhotoTarget, takingPhotos, !nativePhotoBusy else { return }
        switch outcome {
        case .image(let image):
            nativePhotoBusy = true
            document.perform {
                do { cameraReceipt = try await session.insertCapturedPhoto(image, at: target) }
                catch { cameraFailure = "照片未插入：\(error.localizedDescription)" }
                nativePhotoBusy = false
                reportCameraResult()
            }
        case .noImage:
            cameraFailure = "相机未返回可用照片，请重拍。"
        case .unavailable:
            cameraFailure = "相机暂时不可用，请关闭其他正在使用相机的窗口后重试。"
        case .cancelled:
            break
        }
        takingPhotos = false
    }

    private func cameraDidDismiss() {
        photoCoverActive = false
        if nativePhotoTarget == nil { session.endPhotos() }
        nativePhotoTarget = nil
        reportCameraResult()
    }

    private func reportCameraResult() {
        guard !photoCoverActive, !nativePhotoBusy else { return }
        if let issue = cameraFailure {
            cameraFailure = nil
            errorMessage = issue
        }
        if let receipt = cameraReceipt {
            cameraReceipt = nil
            if session.showCapturedPhoto(receipt) {
                showingCameraReceipt = true
                announce("照片已插入当前页")
            } else {
                errorMessage = "拍摄的照片已不在当前页面，未能定位。"
            }
        }
    }

    fileprivate func addPhoto(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            // The camera waits for the insertion; closing the document also waits for the same work.
            document.perform {
                do {
                    try await session.addPhoto(data)
                    done.resume()
                } catch {
                    done.resume(throwing: error)
                }
            }
        }
    }

    fileprivate func insertScan(_ images: [UIImage]) {
        let target = scanTarget
        scanTarget = nil
        guard !images.isEmpty else { return }
        guard let target, let index = document.index(of: target.pageID),
              !document.isReadOnly, !document.isSetAside else {
            errorMessage = "原页面已移除或不可编辑，扫描件未插入。"
            return
        }
        let visible = session.canvas?.visibleRect(ofPage: index)
            ?? CGRect(origin: .zero, size: document.pages[index].sheetSize)
        document.perform {
            do {
                try await DocumentScan.insertOnPage(images, document: document,
                                                     pageID: target.pageID,
                                                     point: target.point, visible: visible)
            } catch { errorMessage = error.localizedDescription }
        }
    }

    private func moveToShelf(_ folder: FolderRecord?) {
        guard let record = store.record(document.id) else { return }
        store.move([record], to: folder)
        LegacyAccessibility.Announcement(folder.map { String(localized: "Moved to \($0.name)") } ?? String(localized: "Taken off its shelf")).post()
    }

    fileprivate func toggleLock() {
        guard let record = store.record(document.id) else { return }
        Task { if let failure = await store.toggleLock(record) { errorMessage = failure } }
    }

    /// What the session and its recorder call back into. None of it holds this view, which holds the session.
    fileprivate func connectSession() {
        let id = document.id, directory = document.package.textDirectory, failure = $errorMessage
        session.openNotebook = { [weak session, weak store, weak window] notebook, page, origin in
            guard let session, let store else { return }
            guard let record = store.record(notebook), !record.isTrashed else {
                failure.wrappedValue = String(localized: "The notebook this link opened is no longer in your library.")
                return
            }
            guard let window, let open = window.openNotebook, !window.goesToItsWindow(notebook, page: page) else { return }
            window.linkReturn = NotebookReturn(origin: id, page: origin, title: session.document.title, destination: notebook)
            open(notebook, page)
        }
        session.openRecording = { [weak session] id in
            guard let session,
                  let recording = session.recorder.recordings.first(where: { $0.id == id }) else { return }
            session.recorder.togglePlayback(recording)
        }
        session.openOwlVideoBookmark = { [weak session, weak owlVideos] id in
            guard let session else { return }
            owlVideos?.follow(id, document: session.document)
        }
        session.openOwlLocalVideo = { [weak session, weak owlVideos] item in
            guard let session else { return }
            owlVideos?.playback.inlineAnchorRect = session.owlLocalVideoAnchorRect
            owlVideos?.openLocalVideo(item, document: session.document)
        }
        let favorites = $showingFavoritesBar
        session.onTouchDown = { [weak window, weak session] in
            window?.touched(id)
            if favorites.wrappedValue { favorites.wrappedValue = false }
            if session?.dish != nil { session?.dish = nil }
            if session?.shapeDisclosure != nil { session?.shapeDisclosure = nil }
            if session?.inkMenu != nil { session?.inkMenu = nil }
            if session?.owlLongPressMenu != nil { session?.owlLongPressMenu = nil }
        }
        session.isActivePane = { [weak window] in window?.isActive(id) ?? true }
        // F: recording start pauses the video; long-press blank sets
        // the next drop point; anchor taps play from that time.
        session.recorder.onRecordingWillStart = { [weak owlVideos] in
            owlVideos?.playback.pause()
        }
        session.setNextDropPoint = { [weak session, weak owlVideos] pageID, point in
            owlVideos?.nextDropPoint = (pageID, point)
            session?.owlNotice("下一次插入将落在这里")
        }
        session.editVideoAnchors = { [weak session, weak owlVideos] remove in
            guard let session else { return }
            owlVideos?.editAnchors(session: session, remove: remove)
        }
        session.playTimeAnchor = { [weak session, weak owlVideos] item, pageID in
            guard let session, let owlVideos else { return false }
            let anchors = OwlNotebookVideo.anchors(of: item)
            guard !anchors.isEmpty else { return false }
            if anchors.count == 1 {
                return owlVideos.playAnchor(anchors[0], document: session.document)
            }
            anchorChoices = anchors
            showingAnchorChoices = true
            return true
        }
        session.recorder.onTranscriptChange = { [weak store] in
            Task {
                let text = await Task.detached(priority: .utility) { LibraryIndex.searchText(in: directory) }.value
                store?.updateSearchText(text, for: id)
            }
        }
    }

    fileprivate func disconnectSession() {
        session.openNotebook = nil
        session.openOwlVideoBookmark = nil
        session.openOwlLocalVideo = nil
        session.onTouchDown = nil
        session.isActivePane = { true }
        session.recorder.onTranscriptChange = nil
        session.recorder.onRecordingWillStart = nil
        session.setNextDropPoint = nil
        session.editVideoAnchors = nil
        session.playTimeAnchor = nil
    }

    fileprivate func addSticker(_ sticker: CustomSticker) async {
        do {
            try await session.addSticker(sticker)
            announce(String(localized: "Sticker added to the page"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addPickedMovie(_ item: PhotosPickerItem, on pageID: UUID) async {
        defer { if photoItem == item { photoItem = nil } }
        // Loading lives in OwlNotebookVideo so the busy plate shows from the
        // tap and failures surface after the picker has dismissed.
        await owlVideos.importPickedMovie(item, on: pageID, session: session)
    }

    /// Places a picture on the current page as something that can be moved, rather than as a new page.
    fileprivate func addPicture(_ item: PhotosPickerItem, on pageID: UUID) async {
        await loadPhoto(item) { data in
            guard let index = document.index(of: pageID), !document.isSetAside, !document.isReadOnly else {
                throw OwlDocumentError("原页面已移除或不可编辑，已取消插图。")
            }
            guard let image = UIImage(data: data) else { throw ImportError.unreadable }
            try await session.addPicture(image, onPage: index)
            announce(String(localized: "Picture added to the page"))
        }
    }

    /// Reads the picked photo and hands it to `use`; what goes wrong is shown, and the picker is cleared either way.
    fileprivate func loadPhoto(_ item: PhotosPickerItem, then use: (Data) async throws -> Void) async {
        defer { photoItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw ImportError.unreadable }
            try await use(data)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// The editor's bar shares its flat board colour with notebook tabs and is put away outside writing.
/// It never shrinks as the pages scroll, as iOS 27 has a bar do: the pages would keep their place by scrolling back,
/// the bar would come back for that, and the two would go on taking turns until the app froze.
private struct EditorBar: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        let bar = content
            .toolbarBackground(Color.board, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar(shown ? .visible : .hidden, for: .navigationBar)
        #if OWL_SDK27
        if #available(iOS 27.0, *) {
            bar.toolbarMinimizationBehavior(.never, for: .navigationBar)
        } else {
            bar
        }
        #else
        bar
        #endif
    }
}

private extension View {
    /// The board that floats over the page: the presenter's controls and the arrange bar.
    func floatingBar(leading: CGFloat = Space.x1, trailing: CGFloat = Space.x2) -> some View {
        fontWeight(.semibold)
            .buttonStyle(.barIcon)
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .padding(.vertical, 2)
            .fixedSize()
            .board(in: RoundedRectangle.bar)
    }
}

extension EditorView {
    /// The editor's view types. The first notebook opened in a launch waits while the Swift runtime makes them, so
    /// `EditorWarmUp` has them made beforehand, off the main thread.
    nonisolated static var viewTypes: [Any.Type] {
        EditorContent.viewTypes + [Body.self, EditorScreen.Body.self, EditorPanes.Body.self, ToolTray.Body.self, InkCard.Body.self]
    }
}

extension EditorContent {
    nonisolated static var viewTypes: [Any.Type] {
        [Body.self, of { $0.layout }, of { $0.sidePanels }, of { $0.stripBar(.vertical) }, of { $0.runningHead }, of { $0.inkBar },
         of { $0.cropBar }, of { $0.titleMenu }, of { $0.addMenu }, of { $0.moreMenu }, of { $0.exportMenu }, of { $0.boardMenu }]
    }

    /// The type a view of the editor's is, without making the view.
    nonisolated private static func of<T>(_: @MainActor (EditorContent) -> T) -> Any.Type { T.self }
}
