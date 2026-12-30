import Combine
import SwiftUI
import UIKit
import PencilKit
import os

struct PageStack: UIViewControllerRepresentable {
    @ObservedObject var session: EditorSession

    func makeUIViewController(context: Context) -> PageStackController {
        let controller = PageStackController(session: session)
        session.canvas = controller
        return controller
    }

    func updateUIViewController(_ controller: PageStackController, context: Context) {}
}

private extension UIView {
    var firstResponderInside: UIView? {
        if isFirstResponder { return self }
        for subview in subviews {
            if let found = subview.firstResponderInside { return found }
        }
        return nil
    }
}

@MainActor
final class PageStackController: UIViewController, UIScrollViewDelegate, PKCanvasViewDelegate,
                                 InkObserver, EditorCanvasControlling, UIGestureRecognizerDelegate, UIDropInteractionDelegate, UITextViewDelegate,
                                 UIPencilInteractionDelegate {
    private let session: EditorSession
    private var document: NotebookDocument { session.document }
    private let scrollView = PageScrollView()
    private let contentView = UIView()
    /// Made the first time it shows, which is only ever on an iPhone: setting up its title's font is slow the first time.
    private var addPageCard: AddPageCard?
    /// The room under the last page the card takes, with the gap above the tools; kept while a pinch is under way.
    private var addPageRoom: CGFloat = 0
    /// A drag past the last page and what it shows, which follows the pages while it falls back once let go.
    private var endPull = PageEndPullGesture(reach: PageEndPull.reach)
    private let endPullView = PageEndPull()
    private var endPullFalls = false
    /// How fast the finger was moving along the pull as it lifted, in points a second.
    private var endPullLift: CGFloat = 0
    /// Dragging a page edge toward the screen's midline: the neighbouring page fades in, and
    /// letting go once the edge has crossed the midline (preview fully opaque) turns to it.
    private struct EdgeDrag {
        var from: Int
        var target: Int?
        var forward: Bool?
        /// Screen x of the dragged edge when the drag began.
        var startEdgeX: CGFloat = 0
        var startOffset: CGPoint
        var pageRect: CGRect
        var engaged = false
        var progress: CGFloat = 0
    }
    private var edgeDrag: EdgeDrag?
    private var edgePreview: UIView?
    private let anchor = ResponderAnchor()
    private let toolbox: Toolbox
    private let undoProxy: CanvasUndoProxy
    private let signposter = OSSignposter(category: "editor")

    private var layout = PageStackLayout()
    private var pages: [NotebookPage] = []
    private var fitScale: CGFloat = 1
    private var bakedScale: CGFloat = 1
    private(set) var zoom: CGFloat = 1
    private(set) var minimumZoom: CGFloat = 1
    /// 6400% (B06); the floor is 5%, set in `measure()`.
    let maximumZoom: CGFloat = OwlReadingFlow.maximumZoom

    private var slots: [UUID: PageSlotView] = [:]
    private var canvases: [UUID: PageCanvasView] = [:]
    /// Between the start and end of a pinch, while canvases cover only their ink.
    private var isPinching = false
    private var pool: [PageCanvasView] = []
    private var evensShown = EvenHighlights.isOn
    private var canvasWindow: ClosedRange<Int>?
    /// Whether light paper is being shown dark.
    private var night = false
    private var isApplyingDrawing = false
    private var isBaking = false
    private var paperLevel = 0
    private var lastBounds: CGRect = .zero
    private var isModalShowing = false
    private var keepsAnchor = false
    /// Handwriting to Text: the strokes written since the pen last rested, by page, each known by when it was begun.
    private var unreadWriting: [UUID: Set<Date>] = [:]
    /// The wait for the pen to rest and the reading after it. Writing that goes on cancels it.
    private var typingTimer: Task<Void, Never>?
    private var lastTyped: InkTyping.Last?
    private let laser = LaserTrailView()
    private let hoverDot = UIView()
    private lazy var fingerTool = UIPanGestureRecognizer(target: self, action: #selector(runFingerTool))
    private var fingerTrace: [CGPoint] = []
    private let fingerPreview = CAShapeLayer()
    private var fingerMode: ZNFingerActionMode? {
        guard !isPresenting, replay == nil, !isFinding, !session.isPlacingText, textView == nil,
              !isSelectingInk, toolbox.choice != .lasso, toolbox.shape == nil, !Device.isPhone,
              UserDefaults.standard.bool(forKey: ZNPencilQuickKeys.singleFingerEnabled, default: true) else { return nil }
        return UserDefaults.standard.string(forKey: ZNPencilQuickKeys.singleFingerAction)
            .flatMap(ZNFingerActionMode.init(rawValue:)) ?? .pan
    }
    private lazy var laserGesture = UILongPressGestureRecognizer(target: self, action: #selector(pointLaser))
    private(set) var isPresenting = false
    /// The recording being replayed with its ink, and how far it has got.
    private var replay: (timeline: ReplayTimeline, time: TimeInterval)?
    /// The ink each live canvas shows for the replay.
    private var replayPages: [UUID: ReplayInk.Page] = [:]
    /// The overlay for selecting ink across pages, while that is on, and what has been caught.
    private var inkLasso: InkLassoOverlay?
    private var inkSelection: InkSelection { session.editorSelection.strokes }
    private var objectSelection: LassoObjectSelection { session.editorSelection.objects }
    private var hasLassoSelection: Bool { session.editorSelection.hasLasso }
    private var liftedObjectIDs: LassoObjectSelection = [:]
    /// The caught ink's pages as the document held them when the ink was caught or last changed from here.
    private var caughtPages: [UUID: PKDrawing] = [:]
    /// A line or a colour being tried on what is caught. The pages show it, and nothing is saved until it is settled.
    private var inkTrial: InkTrial?
    private var inkTrialCount = 0
    /// A catch of more strokes than this has what is tried on it worked out off the main thread.
    var inkTrialAtOnce = 32
    /// Selecting ink as a mode of its own locks the pages. The tray's lasso lays the same overlay and locks nothing.
    private var isSelectingInk = false
    private let alignmentGuide = CAShapeLayer()
    private var lassoMoveOrigin: CGPoint?
    private var isMovingInk = false
    private lazy var lassoPan = GripPan(target: self, action: #selector(lassoPanned))
    /// Where a finger scrolls, one that lands on what the lasso caught drags it.
    private lazy var lassoDrag = GripPan(target: self, action: #selector(lassoPanned))
    /// Whichever of the two is holding caught ink.
    private weak var lassoHolder: UIPanGestureRecognizer?
    /// Scrolls the pages under ink a finger holds. The scroll view's own drag is spent on that finger.
    private lazy var heldScroll = UIPanGestureRecognizer(target: self, action: #selector(scrolledUnderHeldInk))
    private lazy var lassoTap = UITapGestureRecognizer(target: self, action: #selector(lassoTapped))
    /// Whether the touch now tapping is one that lassos: the Pencil, or a finger where fingers draw.
    private var lassoTapDraws = false
    /// Scrolls the pages while ink is held near the top or the foot of them.
    private var lassoScroll: CADisplayLink?
    /// How far the box round caught ink stands turned, for as long as the same ink stays caught.
    private var inkTurn: CGFloat = 0
    /// Takes hold of a handle on the box round caught ink, with the Pencil or a finger.
    private lazy var inkGrip = GripPan(target: self, action: #selector(inkGripped))
    /// The handle a drag has hold of, the box as it stood when it was taken, where in the stack the touch came down,
    /// and the longest the drag may make a side.
    private var inkShaping: (handle: InkHandle, box: InkBox, start: CGPoint, most: CGFloat)?
    /// The shape the lasso holds alone, if it holds one: its page, its place in the page's drawing, and what it is.
    private var heldShape: (page: UUID, index: Int, shape: SnappedShape)?
    /// A tab on a held shape's point being dragged.
    private var reshaping: ShapeReshaping?
    /// Clicks as a dragged line's end settles level, upright or on a diagonal.
    private let snapFeedback = UISelectionFeedbackGenerator()
    /// Whether the touch now on a handle is a finger, which could be a resting hand.
    private var inkGripIsFinger = false
    /// The held loop that started the selection, while Keep Circle can still put it back as the circle it reads as.
    private var heldLoop: (pageID: UUID, stamp: Date, circle: PKStroke, name: String)? {
        didSet { if session.canKeepHeldLoop != (heldLoop != nil) { session.canKeepHeldLoop = heldLoop != nil } }
    }
    /// Find in the notebook: the marks on each page, and the match being shown.
    private var isFinding = false
    private var findRects: [UUID: [CGRect]] = [:]
    private var findCurrent: FindMatch?
    /// Selecting a PDF page's own text: the overlay that takes the drag, where the drag began and what is selected.
    private var textOverlay: TextSelectOverlay?
    private var textAnchor: (index: Int, point: CGPoint)?
    private var textSelection: (pageID: UUID, selection: TextSelection)?
    private var textRequest = 0
    private let pdfText = PDFTextReader()
    private lazy var textPan = UIPanGestureRecognizer(target: self, action: #selector(textPanned))
    private lazy var textTap = UITapGestureRecognizer(target: self, action: #selector(textTapped))
    /// While a shape is picked from the strip over the tray: the overlay that takes the drags, and where on which page one began.
    private var shapeOverlay: ShapeOverlay?
    private var shapeDrag: (pageID: UUID, start: CGPoint)?
    private lazy var shapePan = GripPan(target: self, action: #selector(shapePanned))
    /// Nothing on the page can be changed by hand while it is presented or replayed, while ink or text is being
    /// selected, or while it is being searched.
    private var isLocked: Bool { isPresenting || replay != nil || isSelectingInk || isFinding || textOverlay != nil }
    /// The zoom window: what it covers, the strip it is written in, and the outline on the page of what it shows.
    private var zoomWindow: ZoomWindow?
    private var zoomPanel: ZoomWindowPanel?
    private var zoomCanvas: PageCanvasView?
    private var zoomPaper: PagePaperView?
    private var zoomTarget: ZoomTargetView?
    private var zoomLevel = 1
    private var zoomDragOrigin: CGPoint?
    private var zoomContinuationStroke: CGRect? {
        didSet {
            if let window = zoomWindow {
                zoomPanel?.updateContinuation(window, stroke: zoomContinuationStroke)
            }
        }
    }
    /// C07 双指倍率 / 拖分隔调窗高， applied on top of the level's size.
    private var zoomPinch: CGFloat = 1
    private var zoomPanelExtraHeight: CGFloat = 0
    private var selectionView: ItemSelectionView?
    /// The selected item's view, while it offers VoiceOver the selection's actions.
    private weak var arrangedItemView: PageItemView?
    private var cropView: ItemCropView?
    private var linkTitles = LinkTitles()
    private var textView: UITextView?
    private var typing: ItemSelection?
    /// The inline resize preview, persisted together with the edited words on Done.
    private var textGeometry: PageItem?
    /// What has been typed and the ticks that followed its lines; the box's style is read from the page.
    private var typed: TextBox?
    /// The edit the text view asked to make: where, what goes in, and the text it should leave.
    private var pendingEdit: (range: NSRange, text: String, result: String)?
    /// The ticks of the last 200 texts typed, newest last, for when the text view's own undo brings one back.
    private var typedTicks: [(text: String, ticks: Set<Int>)] = []
    private lazy var checkTap = UITapGestureRecognizer(target: self, action: #selector(tappedTypedCheckbox))
    private var typingMarkers: TextMarkersView?
    private var keyboardOverlap: CGFloat = 0
    private var mirrored: String?
    private var fingersDraw = false
    let strokeHold = StrokeHoldRecognizer()
    private lazy var itemTap = UITapGestureRecognizer(target: self, action: #selector(tappedPage))
    /// Double-tap an object: drill into a sub-page, edit a table or text box, follow a link,
    /// or start a text box over the object (ZoomNotes).
    private lazy var itemDoubleTap: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(doubleTappedPage))
        recognizer.numberOfTapsRequired = 2
        return recognizer
    }()
    private lazy var itemHold = UILongPressGestureRecognizer(target: self, action: #selector(heldPage))
    /// D06 两指双击插字： two fingers, two taps. The one-tap two-finger
    /// action waits for this to fail, so undo is not fired on the way.
    private lazy var twoFingerDoubleTap: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(twoFingersDoubleTapped))
        recognizer.numberOfTapsRequired = 2
        recognizer.numberOfTouchesRequired = 2
        recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        return recognizer
    }()
    private var itemHoldIsFinger = false
    private lazy var tapeTap = UITapGestureRecognizer(target: self, action: #selector(tappedTape))
    private lazy var fingerTaps: [(tap: FingerTap, recognizer: UITapGestureRecognizer)] = FingerTap.allCases.map { tap in
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(fingersTapped))
        recognizer.numberOfTapsRequired = tap.taps
        recognizer.numberOfTouchesRequired = tap.touches
        return (tap, recognizer)
    }
    /// The whiteboard that is open on its own, the zoom the stack of pages was left at, and where each board was left.
    private var soloID: UUID? {
        didSet { if session.openBoard != soloID { session.openBoard = soloID } }
    }
    private var stackZoom: CGFloat = 1
    private var boardViews: [UUID: (center: CGPoint, zoom: CGFloat)] = [:]
    /// While the eyedropper is armed, this clear sheet takes the tap that samples a colour,
    /// so nothing is drawn or selected by it.
    private var eyedropperSheet: UIView?
    /// The ink layer's state as last applied, so a layers change knows what to redo.
    /// Whether the current layer may be written on (visible and unlocked, spec E05).
    private var currentLayerWritable = true
    private var lastCurrentLayerID: UUID?
    private var isSolo: Bool { layout.solo != nil }
    /// How the pages flow while writing, and the page shown on its own in single flow. The stack comes back
    /// while ink is selected across pages, which needs them all laid out.
    private var pageFlow = PageFlow.continuous
    private var singleID: UUID?
    /// Reading-flow preferences (B06), as last applied to the layout.
    private var flowHorizontal = UserDefaults.standard.bool(forKey: "owlFlowHorizontal")
    private var flowSpread = UserDefaults.standard.bool(forKey: "owlFlowSpread")
    private var flowCoverSingle = UserDefaults.standard.object(forKey: "owlFlowCoverSingle") as? Bool ?? true
    private var flowPagingSnap = UserDefaults.standard.object(forKey: "owlFlowPagingSnap") as? Bool ?? true
    /// Spread wins over horizontal when both are on; single-page flow only
    /// holds in the vertical stack, so turning a reading flow on is never
    /// silently covered by it.
    private var subdocumentOnly = false
    private var readingFlow: PageStackLayout.Flow {
        if subdocumentOnly { return .vertical }
        return flowSpread ? .spread : flowHorizontal ? .horizontal : .vertical
    }
    private var isSingle: Bool { subdocumentOnly || (pageFlow == .single && !isSelectingInk && readingFlow == .vertical) }
    private var lastSafeTop: CGFloat = 0
    /// The view's top in its window at the last change of size, to tell a bar going above the pages from one below.
    private var lastTop: CGFloat?
    private var hasAppeared = false
    /// While the width keeps changing, as when a divider is dragged, the pages are magnified as they are and laid out
    /// at the new width once it rests.
    private var resizeSettle: DispatchWorkItem?
    private var lastWidthChange: CFTimeInterval = 0
    /// The place a drag of the width keeps from its first step, and where that left the scroll, so the steps don't drift.
    private var heldPlace: (place: ReadersPlace, offset: CGPoint)?
    private var firstInkPage: UUID?
    /// The place the tab was left at, kept until the pages appear so a change of size before then goes back to it.
    private var opening: EditorPlace?
    private var firstInkReported = false
    private let openedAt = CACurrentMediaTime()
    private var openInterval: OSSignpostIntervalState?

    /// Called once when the first visible page has its ink on screen (for tests and the open signpost).
    var onFirstInk: ((TimeInterval) -> Void)?

    init(session: EditorSession, toolbox: Toolbox = .shared) {
        self.session = session
        self.toolbox = toolbox
        undoProxy = CanvasUndoProxy(document: session.document.undoManager)
        super.init(nibName: nil, bundle: nil)
        openInterval = signposter.beginInterval("Open to first ink")
        document.inkObserver = self
        document.onStructureChange = { [weak self] in self?.pagesDidChange() }
        pages = document.pages
        linkTitles = LinkTitles(editorPages: pages, session: session)
        subdocumentOnly = session.shownPage?.owlSubDocID != nil
        pageFlow = session.pageFlow
        if let place = session.initialPlace {
            stackZoom = place.stackZoom
            boardViews = place.boards.mapValues { ($0.middle, $0.zoom) }
        }
        rebuildLayout()
    }

    required init?(coder: NSCoder) { fatalError() }

    var liveCanvasCount: Int { canvases.count }
    /// The whiteboard that is open on its own, if one is.
    var openBoardID: UUID? { soloID }
    var paperPixelCount: Int { slots.values.reduce(0) { $0 + ($1.paper?.pixelCount ?? 0) } }
    var zoomWindowRect: CGRect? { zoomWindow?.rect }
    var isPaperDrawn: Bool { slots.values.allSatisfy { $0.paper?.isDrawn ?? false } }
    /// How many times the pages have been laid out at a new scale (for tests).
    private(set) var bakeCount = 0

    func canvas(forPage index: Int) -> PageCanvasView? {
        pages.indices.contains(index) ? canvases[pages[index].id] : nil
    }

    // MARK: View

    override func viewDidLoad() {
        super.viewDidLoad()
        BenchProbes.phase("canvasLoaded")
        view.backgroundColor = .desk
        night = PaperNight.isOn(traitCollection)
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delaysContentTouches = false
        scrollView.bouncesZoom = true
        scrollView.panGestureRecognizer.allowedTouchTypes = Self.scrollTouchTypes
        scrollView.scrollsToTop = false
        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        endPullView.isHidden = true
        scrollView.addSubview(endPullView)
        anchor.undoProxy = undoProxy
        anchor.onResign = { [weak self] in DispatchQueue.main.async { self?.reclaimAnchor() } }
        anchor.frame = .zero
        view.addSubview(anchor)
        laser.frame = view.bounds
        laser.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(laser)
        laserGesture.minimumPressDuration = 0
        laserGesture.allowableMovement = .greatestFiniteMagnitude
        laserGesture.cancelsTouchesInView = false
        laserGesture.delegate = self
        laserGesture.isEnabled = false
        view.addGestureRecognizer(laserGesture)
        fingerTool.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerTool.maximumNumberOfTouches = 1
        fingerTool.delegate = self
        scrollView.addGestureRecognizer(fingerTool)
        hoverDot.isHidden = true
        hoverDot.isUserInteractionEnabled = false
        view.addSubview(hoverDot)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(showPenHover))
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        scrollView.addGestureRecognizer(hover)
        view.addInteraction(UIDropInteraction(delegate: self))
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        view.addInteraction(pencil)
        if PencilGestures.squeezeIsScripted {
            let squeeze = UITapGestureRecognizer(target: self, action: #selector(scriptedSqueeze))
            squeeze.numberOfTouchesRequired = 2
            view.addGestureRecognizer(squeeze)
        }
        // Two and three fingers cancel the dot the first finger may have begun where fingers draw.
        let twoFingerDouble = fingerTaps.first(where: { $0.tap == .twoFingerDoubleTap })?.recognizer
        for (tap, recognizer) in fingerTaps where !(tap == .twoFingers && PencilGestures.squeezeIsScripted) {
            if tap == .twoFingers, let twoFingerDouble { recognizer.require(toFail: twoFingerDouble) }
            recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            recognizer.cancelsTouchesInView = tap != .doubleTap
            recognizer.delaysTouchesEnded = tap != .doubleTap
            recognizer.delegate = self
            view.addGestureRecognizer(recognizer)
        }
        itemTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        itemDoubleTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        itemHold.minimumPressDuration = 0.45
        for recognizer in [itemTap, itemDoubleTap, itemHold, strokeHold, tapeTap] {
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesEnded = false
            recognizer.delegate = self
            scrollView.addGestureRecognizer(recognizer)
        }
        strokeHold.onTouchDown = { [weak self] in self?.session.onTouchDown?() }
        strokeHold.fingersDraw = { [weak self] in self?.effectivePolicy == .anyInput }
        strokeHold.onPencilDown = { FingerDrawHint.pencilTouched() }
        strokeHold.onFingerDrag = { [weak self] in self?.fingerDragged() }
        for pan in [lassoPan, textPan, inkGrip] {
            pan.maximumNumberOfTouches = 1
            pan.allowedTouchTypes = Self.scrollTouchTypes + [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        }
        lassoDrag.maximumNumberOfTouches = 1
        for pan in [lassoDrag, heldScroll] { pan.allowedTouchTypes = Self.scrollTouchTypes }
        for recognizer in [lassoPan, lassoDrag, heldScroll, lassoTap, inkGrip] { recognizer.delegate = self }
        scrollView.addGestureRecognizer(heldScroll)
        lassoTap.allowedTouchTypes = lassoPan.allowedTouchTypes
        scrollView.yieldsDrag = { [weak self] pan in self?.fingerMovesInk(pan) ?? false }
        scrollView.holdsZoom = { [weak self] in self?.inkShaping != nil || self?.reshaping != nil }
        shapePan.maximumNumberOfTouches = 1
        shapePan.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(toolChanged), name: Toolbox.didChange, object: toolbox)
        NotificationCenter.default.addObserver(self, selector: #selector(layersChanged), name: .owlLayersDidChange, object: nil)
        updateLayerPermission()
        setDrawingPolicy(session.drawingInput.policy)
        if #available(iOS 17, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (self: Self, _) in
                self.updatePageEdges()
                self.updateNight()
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged), name: UserDefaults.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(groupEnterRequested(_:)), name: OwlGroupEnterRequest.note, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(textCancelRequested), name: OwlTextEditingCancel.note, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(zoomSettingsChanged), name: ZoomWindow.settingsChanged, object: nil)
        if #available(iOS 17, *) {
            registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
                self.layoutZoomPanel()
                self.updateInsets()
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(sceneDidActivate), name: UIScene.didActivateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(secondScreenChanged), name: .owlLunaExternalDisplayChanged, object: nil)
        for name in [UIScene.willDeactivateNotification, Notification.Name.owlLunaCloseEditor] {
            NotificationCenter.default.addObserver(self, selector: #selector(finishTyping), name: name, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(settleTriedInk), name: name, object: nil)
        }
    }

    /// Fingers and the trackpad scroll and zoom; the Pencil never does.
    private static let scrollTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                           NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]

    /// The system's Only Draw with Apple Pencil switch may have been changed while the app was away.
    @objc private func sceneDidActivate() { setDrawingPolicy(drawingPolicy) }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
        applyLayerState()
        session.noteViewSettled()
        BenchProbes.shownSomething()
        BenchProbes.phase("canvasAppeared")
        opening = nil
        keepsAnchor = true
        toolTrayDidChange()
    }

    /// With a keyboard attached, a menu closing or Tab moves keyboard focus and the system has the anchor resign
    /// with nothing taking its place: the page keys and ⌘Z would go with it.
    private func reclaimAnchor() {
        guard keepsAnchor, textView == nil, !isModalShowing, !anchor.isFirstResponder, let window = view.window else { return }
        var presenter = window.rootViewController
        while let presented = presenter?.presentedViewController {
            if presented.isFirstResponder { return }
            presenter = presented
        }
        if window.firstResponderInside != nil { return }
        anchor.becomeFirstResponder()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cancelEdgeDrag()
        session.isQuickZooming = false
        keepsAnchor = false
        endTextEditing()
        session.setTextPlacement(false)
        dropInkTrial()
        if inkLasso != nil {
            // A drag can be interrupted by switching notebooks. Never retain this controller through
            // its display link or leave a lifted object hidden after the editor goes away.
            clearInkSelection()
            _ = inkLasso?.end()
        }
        typingTimer?.cancel()
        session.dish = nil
        ExternalDisplay.shared.end(for: self)
        anchor.resignFirstResponder()
        IdleTimer.shared.hold(false, by: self)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        let top = view.safeAreaInsets.top
        guard lastBounds != .zero, top != lastSafeTop else { return }
        lastSafeTop = top
        if isPresenting {
            present(page: pendingPage ?? currentPage)
        } else {
            updateInsets()
            scrollView.contentOffset = clamped(scrollView.contentOffset)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0, bounds.size != lastBounds.size else { return }
        let isFirst = lastBounds == .zero
        let top = windowTop
        defer { lastTop = top }
        // The pages keep the reader's place once they are on screen. Presenting, a replay, an open whiteboard and a
        // page shown on its own keep their own.
        if !isFirst, hasAppeared, layout.alone == nil, !isPresenting, replay == nil {
            let old = lastBounds.size
            lastBounds = bounds
            return old.width == bounds.width ? keepPlace(fromHeight: old.height, top: top) : keepPlace(from: old)
        }
        // While presenting or replaying, the page being shown is the session's: a panel comes in beside the pages,
        // and the scroll position is mid-change when the view resizes.
        let page = isFirst ? session.currentPage : isPresenting || replay != nil ? pendingPage ?? session.currentPage : currentPage
        let middle = isFirst || !isSolo ? nil : boardMiddle(of: lastBounds.size)
        if isFirst { opening = openingPlace(at: page) }
        let opening = hasAppeared ? nil : opening.flatMap { place in index(of: place.pageID).map { (place, $0) } }
        lastBounds = bounds
        if isFirst {
            firstInkPage = pages.indices.contains(page) ? pages[page].id : nil
            lastSafeTop = view.safeAreaInsets.top
            if pages.indices.contains(page) {
                if pages[page].isBoard, opening?.0.isBoardOpen ?? true { soloID = pages[page].id }
                singleID = pages[page].id
            }
            rebuildLayout()
        }
        measure()
        layoutZoomPanel()
        if let (place, index) = opening, !isSolo {
            // A place left at Fit Page can be below the smallest zoom; the page's own Fit Page zoom is as far as it goes.
            minimumZoom = max(OwlReadingFlow.minimumZoom, min(minimumZoom, max(place.zoom, fitZoom(.page, page: index))))
        }
        bake(zoom: isSolo ? zoom : opening?.0.zoom ?? zoom)
        if let middle {
            center(on: middle)
        } else if isSolo {
            placeBoard()
        } else if case let (place, index)? = opening {
            let frame = layout.frames[index]
            restore(ReadersPlace(point: CGPoint(x: frame.minX + place.point.x, y: frame.minY + place.point.y),
                                 share: place.share, pageTop: place.isAtPageTop ? index : nil))
            if isFirst { firstInkPage = pages[currentPage].id }
        } else {
            scrollToPage(page, animated: false, centered: isFirst)
        }
        updateWindow(force: true)
        if isPresenting { present(page: page) }
        resizeZoomWindow()
    }

    private var windowTop: CGFloat? { view.window.map { view.convert(CGPoint.zero, to: $0).y } }

    /// The place the tab was left at, if it is on the page the editor opens at.
    private func openingPlace(at page: Int) -> EditorPlace? {
        guard let place = session.initialPlace, !isPresenting, pages.indices.contains(page), pages[page].id == place.pageID else { return nil }
        return place
    }

    /// Only the height changed, as when the tabs, a bar or a keyboard come or go: nothing moves and nothing is laid out again.
    private func keepPlace(fromHeight old: CGFloat, top: CGFloat?) {
        var offset = scrollView.contentOffset
        // When it was the top edge that moved, the pages stay where they were on the screen.
        if let top, let lastTop, abs(top - lastTop) <= abs(view.bounds.height - old) + 0.5 { offset.y += top - lastTop }
        if resizeSettle == nil {
            minimumZoom = max(OwlReadingFlow.minimumZoom, min(smallestZoom, zoom))
            scrollView.minimumZoomScale = minimumZoom / zoom
        }
        layoutZoomPanel()
        updateInsets()
        scrollView.contentOffset = clamped(offset)
        updateWindow()
        resizeZoomWindow()
    }

    /// The width changed, as when the iPad turns or a divider is dragged: the same point of the page stays at the same
    /// spot of the view, at the same zoom. While the width keeps changing the pages are magnified as they are, and laid
    /// out again once it rests or they have grown or shrunk too far.
    private func keepPlace(from old: CGSize) {
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
        let now = CACurrentMediaTime(), ratio = fitScale(forWidth: view.bounds.width) / fitScale
        let dragging = now - lastWidthChange < 0.3, magnifies = dragging && abs(log2(ratio)) < 0.5
        let place = dragging ? held ?? readersPlace(in: old) : readersPlace(in: old)
        lastWidthChange = now
        layoutZoomPanel()
        if magnifies {
            isBaking = true
            scrollView.minimumZoomScale = min(scrollView.minimumZoomScale, ratio)
            scrollView.maximumZoomScale = max(scrollView.maximumZoomScale, ratio)
            scrollView.zoomScale = ratio
            isBaking = false
            updateInsets()
            resizeSettle?.cancel()
            let settle = DispatchWorkItem { [weak self] in self?.settleResize() }
            resizeSettle = settle
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: settle)
        } else {
            measure()
            bake(zoom: zoom)
        }
        restore(place)
        heldPlace = (place, scrollView.contentOffset)
        updateWindow(force: !magnifies)
        resizeZoomWindow()
    }

    /// The width has rested: the pages are laid out at the scale they are already shown at.
    private func settleResize() {
        guard resizeSettle != nil, !scrollView.isZooming else { return }
        let place = held ?? readersPlace(in: view.bounds.size)
        bake(zoom: zoom)
        restore(place)
        heldPlace = nil
        updateWindow(force: true)
    }

    /// The held place, unless something has scrolled since.
    private var held: ReadersPlace? {
        heldPlace.flatMap { $0.offset == scrollView.contentOffset ? $0.place : nil }
    }

    /// Measures the view again if the pages are still magnified from a change of width.
    private func catchUpWithWidth() {
        guard let settle = resizeSettle else { return }
        settle.cancel()
        resizeSettle = nil
        measure()
    }

    /// A point of the stack and where it was in the view, as a share of the view's size; or the top of a page, when
    /// that is where the reader went.
    private struct ReadersPlace {
        let point: CGPoint
        let share: CGPoint
        let pageTop: Int?
    }

    /// What is being worked on, if it shows, else the page being gone to, else the middle of the view.
    private func readersPlace(in size: CGSize) -> ReadersPlace {
        let scale = max(effectiveScale, 0.001), offset = scrollView.contentOffset
        var spot = CGPoint(x: size.width / 2, y: size.height / 2)
        var pageTop: Int?
        if let focus = focusRect.map({ CGPoint(x: $0.midX, y: $0.midY) }), CGRect(origin: .zero, size: size).contains(focus) {
            spot = focus
        } else if let pendingPage, layout.frames.indices.contains(pendingPage) {
            pageTop = pendingPage
        } else if !pages.isEmpty {
            if layout.flow == .horizontal {
                let index = layout.pageIndex(atX: (offset.x + scrollView.contentInset.left) / scale + layout.pageTopInset)
                if abs(offset.x - pageLeftOffset(index)) < 1 { pageTop = index }
            } else {
                let index = layout.pageIndex(atY: (offset.y + scrollView.contentInset.top) / scale + layout.pageTopInset)
                if abs(offset.y - pageTopOffset(index)) < 1 { pageTop = index }
            }
        }
        return ReadersPlace(point: CGPoint(x: (offset.x + spot.x) / scale, y: (offset.y + spot.y) / scale),
                            share: CGPoint(x: spot.x / size.width, y: spot.y / size.height), pageTop: pageTop)
    }

    private func restore(_ place: ReadersPlace) {
        let scale = effectiveScale, size = view.bounds.size
        var offset = CGPoint(x: place.point.x * scale - place.share.x * size.width, y: place.point.y * scale - place.share.y * size.height)
        if let page = place.pageTop, layout.frames.indices.contains(page) {
            if layout.flow == .horizontal { offset.x = pageLeftOffset(page) }
            else { offset.y = pageTopOffset(page) }
        }
        scrollView.contentOffset = clamped(offset)
    }

    /// A text box being typed in, a selection, Find's match or the zoom window's outline, in the view's points.
    private var focusRect: CGRect? {
        let item: UIView? = textView ?? cropView ?? selectionView
        if let item, let slot = item.superview { return view.convert(item.frame, from: slot) }
        if let match = findCurrent, let index = index(of: match.pageID), layout.isLaidOut(index, in: pages) {
            let frame = layout.frames[index]
            return view.convert(match.rect.offsetBy(dx: frame.minX, dy: frame.minY).scaled(by: bakedScale), from: contentView)
        }
        if let zoomTarget, !zoomTarget.isHidden { return view.convert(zoomTarget.frame, from: contentView) }
        if let bounds = inkLasso?.selectionBounds { return view.convert(bounds.scaled(by: bakedScale), from: contentView) }
        return nil
    }

    override var keyCommands: [UIKeyCommand]? {
        guard !isModalShowing else { return [] }
        // While typing, every key belongs to the text box.
        guard textView == nil else { return [UIKeyCommand(title: String(localized: "Done"), action: #selector(finishTyping), input: UIKeyCommand.inputEscape)] }
        var commands = [
            UIKeyCommand(title: String(localized: "Next Page"), action: #selector(nextPage), input: UIKeyCommand.inputPageDown),
            UIKeyCommand(title: String(localized: "Previous Page"), action: #selector(previousPage), input: UIKeyCommand.inputPageUp),
            UIKeyCommand(title: String(localized: "Scroll Down"), action: #selector(lineDown), input: UIKeyCommand.inputDownArrow),
            UIKeyCommand(title: String(localized: "Scroll Up"), action: #selector(lineUp), input: UIKeyCommand.inputUpArrow),
            UIKeyCommand(title: String(localized: "Scroll Down a Screen"), action: #selector(screenDown), input: " "),
            UIKeyCommand(title: String(localized: "Scroll Up a Screen"), action: #selector(screenUp), input: " ", modifierFlags: .shift),
            UIKeyCommand(title: String(localized: "First Page"), action: #selector(firstPage), input: UIKeyCommand.inputUpArrow, modifierFlags: .command),
            UIKeyCommand(title: String(localized: "Last Page"), action: #selector(lastPage), input: UIKeyCommand.inputDownArrow, modifierFlags: .command),
            UIKeyCommand(title: String(localized: "First Page"), action: #selector(firstPage), input: UIKeyCommand.inputHome),
            UIKeyCommand(title: String(localized: "Last Page"), action: #selector(lastPage), input: UIKeyCommand.inputEnd),
            UIKeyCommand(title: isSolo ? String(localized: "Actual Size") : String(localized: "Fit Width"), action: #selector(fitWidth), input: "0", modifierFlags: .command),
            UIKeyCommand(title: isSolo ? String(localized: "Show Everything") : String(localized: "Fit Page"), action: #selector(fitWholePage), input: "9", modifierFlags: .command),
        ]
        // While something is selected the arrows move it, a point or ten with Shift, instead of the page.
        let arrows = [(UIKeyCommand.inputUpArrow, String(localized: "Move Up")), (UIKeyCommand.inputDownArrow, String(localized: "Move Down")),
                      (UIKeyCommand.inputLeftArrow, String(localized: "Move Left")), (UIKeyCommand.inputRightArrow, String(localized: "Move Right"))]
        let nudges = !canNudge ? [] : arrows.flatMap { input, title in
            [UIKeyCommand(title: title, action: #selector(nudge), input: input),
             UIKeyCommand(title: title, action: #selector(nudge), input: input, modifierFlags: .shift)]
        }
        if canNudge { commands.removeAll { $0.action == #selector(lineDown) || $0.action == #selector(lineUp) } }
        // Presenting, and in single flow, the side arrows turn the page too.
        let presenting = !(isPresenting || layout.single != nil) || canNudge ? [] : [
            UIKeyCommand(title: String(localized: "Next Page"), action: #selector(nextPage), input: UIKeyCommand.inputRightArrow),
            UIKeyCommand(title: String(localized: "Previous Page"), action: #selector(previousPage), input: UIKeyCommand.inputLeftArrow),
        ]
        // Ink the lasso caught is deleted and let go the same way. In Select Ink, Escape is the bar's Done.
        let hasInk = session.selection == nil && canNudge
        let selected = session.selection == nil && !hasInk ? [] : cropView != nil ? [
            UIKeyCommand(title: String(localized: "Cancel"), action: #selector(cancelCrop), input: UIKeyCommand.inputEscape),
            UIKeyCommand(title: String(localized: "Done"), action: #selector(keepCrop), input: "\r"),
        ] : [
            UIKeyCommand(title: String(localized: "Delete"), action: #selector(deleteSelectedItem), input: UIKeyCommand.inputDelete),
            UIKeyCommand(action: #selector(deleteSelectedItem), input: "\u{8}"),
        ] + (hasInk && isSelectingInk ? [] : [UIKeyCommand(title: String(localized: "Done"), action: #selector(clearSelection), input: UIKeyCommand.inputEscape)])
        for command in commands + nudges + presenting + selected { command.wantsPriorityOverSystemBehavior = true }
        return commands + nudges + presenting + selected
    }

    /// Something the arrows can move: a selected item that isn't being cropped, or ink the lasso caught.
    private var canNudge: Bool {
        !isPresenting && !document.isReadOnly && (session.selection != nil && cropView == nil || inkLasso != nil && hasLassoSelection)
    }

    /// One undo step per press.
    @objc private func nudge(_ command: UIKeyCommand) {
        guard let input = command.input, let offset = ItemStep.nudge(input, shift: command.modifierFlags.contains(.shift)) else { return }
        if session.selection != nil {
            selectionView?.apply(.move(offset))
        } else {
            moveInkSelection(by: offset, copying: false)
        }
    }

    @objc private func nextPage() { session.step(1) }
    @objc private func previousPage() { session.step(-1) }
    @objc private func lineDown() { scrollBy(viewportFraction: 0.12, animated: true) }
    @objc private func lineUp() { scrollBy(viewportFraction: -0.12, animated: true) }
    @objc private func screenDown() { scrollBy(viewportFraction: 0.9, animated: true) }
    @objc private func screenUp() { scrollBy(viewportFraction: -0.9, animated: true) }
    @objc private func firstPage() { session.go(to: 0) }
    @objc private func lastPage() { session.go(to: pages.count - 1) }
    @objc private func fitWidth() { fit(.width) }
    @objc private func fitWholePage() { fit(.page) }

    // MARK: Layout and zoom

    private var effectiveScale: CGFloat { bakedScale * scrollView.zoomScale }

    /// What a slot is drawn from. Ink hashes change on every save and never need a slot rebuilt.
    private struct SlotKey: Equatable {
        let id: UUID
        let background: PageBackground
        let paperColorRaw: String
        let size: CGSize
        let day: String?
        let styleKey: String
        let extent: OwlPageExtent

        init(_ page: NotebookPage) {
            id = page.id
            background = page.background
            paperColorRaw = page.paperColorRaw
            size = page.size
            day = page.day
            styleKey = page.owlPageStyle.key
            extent = page.extent
        }
    }

    private func bake(zoom newZoom: CGFloat) {
        catchUpWithWidth()
        bakeCount += 1
        zoom = min(max(newZoom, minimumZoom), maximumZoom)
        bakedScale = zoom * fitScale
        paperLevel = 0
        isBaking = true
        scrollView.minimumZoomScale = min(scrollView.minimumZoomScale, 1)
        scrollView.maximumZoomScale = max(scrollView.maximumZoomScale, 1)
        scrollView.zoomScale = 1
        contentView.transform = .identity
        contentView.frame = CGRect(x: 0, y: 0, width: layout.size.width * bakedScale, height: layout.size.height * bakedScale)
        scrollView.contentSize = contentView.frame.size
        scrollView.minimumZoomScale = minimumZoom / zoom
        scrollView.maximumZoomScale = maximumZoom / zoom
        scrollView.pinchGestureRecognizer?.allowedTouchTypes = Self.scrollTouchTypes
        for (id, slot) in slots {
            guard let index = index(of: id) else { continue }
            position(slot, at: index)
            slot.paper?.fit(unit: fitScale, zoom: zoom)
            if let canvas = slot.canvas { place(canvas, in: slot) }
            slot.layoutItems(scale: bakedScale)
            showFind(in: slot)
        }
        showSelection()
        for canvas in canvases.values where !canvas.isInUse { syncTool(canvas) }
        inkLasso?.scale = bakedScale
        textOverlay?.scale = bakedScale
        layoutZoomTarget()
        updateInsets()
        isBaking = false
    }

    private func position(_ slot: PageSlotView, at index: Int) {
        slot.frame = layout.workspaces[index].scaled(by: bakedScale)
        let local = layout.localWorkspace(index)
        slot.bounds = local.scaled(by: bakedScale)
        // In the stack the workspace reaches over the neighbouring papers; the canvas takes touches only
        // between the midpoints of the gaps either side (the whole reach at the stack's ends), so writing
        // on a paper never lands on the page whose workspace overlaps it. A page alone, and a board's
        // card, which no workspace of its own overlaps from inside, take their whole slot.
        if layout.alone == nil, pages.indices.contains(index), !pages[index].isBoard,
           layout.flow != .horizontal {
            // Horizontal neighbours are sideways and their workspaces only
            // meet at the gap, so no band is needed there. In spread the
            // band runs row to row: full reach on the first/last row.
            let half = PageStackLayout.pageGap / 2
            let firstRow = layout.flow == .vertical ? index == 0
                : layout.frames[index].minY <= (layout.frames.first?.minY ?? 0) + 1
            let lastRow = layout.flow == .vertical ? index == pages.count - 1
                : layout.workspaces[index].maxY >= layout.size.height - PageStackLayout.margin - 1
            let top = firstRow ? local.minY : -half
            let bottom = lastRow ? local.maxY : layout.frames[index].height + half
            slot.touchBand = (top * bakedScale)...(bottom * bakedScale)
        } else {
            slot.touchBand = nil
        }
        slot.paperBase.frame = CGRect(origin: .zero, size: layout.frames[index].scaled(by: bakedScale).size)
        if let canvas = slot.canvas {
            applyingDrawing { canvas.setPaperOrigin(CGPoint(x: -local.minX, y: -local.minY)) }
        }
    }

    private func updateInsets() {
        let horizontal = max(0, (scrollView.bounds.width - scrollView.contentSize.width) / 2)
        // On an iPhone a page shorter than the screen sits under the bar rather than in the middle of it.
        let vertical = Device.isPhone && !isPresenting ? 0 : max(0, (scrollView.bounds.height - scrollView.contentSize.height) / 2)
        // Room to centre the first and last page while presenting.
        let slack = isPresenting ? scrollView.bounds.height / 2 : 0
        let panel = zoomPanel.map { view.bounds.maxY - $0.frame.minY } ?? 0
        if !scrollView.isZooming && !scrollView.isZoomBouncing {
            let free = scrollView.bounds.height - view.safeAreaInsets.top - scrollView.contentSize.height - toolsObscured
            addPageRoom = showsAddPage ? max(free, Self.addPageHeight + Space.x3) : 0
        }
        // At the top of the first page there must still be room to pull a
        // newly placed box below its floating tools rather than cover its text.
        let typingHeadroom = textView == nil ? 0 : TypeStrip.height + 12
        scrollView.contentInset = UIEdgeInsets(top: max(vertical + view.safeAreaInsets.top + typingHeadroom, slack), left: horizontal,
                                               bottom: max(vertical, toolsObscured + addPageRoom, slack, panel,
                                                           textView != nil ? typingObscured : isFinding ? keyboardOverlap : 0),
                                               right: horizontal)
        layoutAddPage()
    }

    private static let addPageHeight: CGFloat = 72

    /// Under the last page, which in single flow is there only while it is the page shown.
    private var showsAddPage: Bool {
        layout.flow != .horizontal && Device.isPhone && !isSolo && !isPresenting && !document.isReadOnly && !pages.isEmpty && (layout.single.map { $0 == pages.count - 1 } ?? true)
    }

    /// The card fills the room under the last page down to the tools; it sits out a pinch, which doesn't scale it.
    private func layoutAddPage() {
        guard showsAddPage, addPageRoom > 0, !scrollView.isZooming, let last = layout.frames.last else {
            addPageCard?.isHidden = true
            return
        }
        let card = addPageCard ?? {
            let card = AddPageCard { [weak self] in self?.addPageAtEnd() }
            scrollView.insertSubview(card, belowSubview: endPullView)
            addPageCard = card
            return card
        }()
        card.isHidden = false
        card.frame = CGRect(x: last.minX * bakedScale, y: scrollView.contentSize.height,
                            width: last.width * bakedScale, height: addPageRoom - Space.x3)
    }

    private func clamped(_ offset: CGPoint) -> CGPoint {
        let inset = scrollView.contentInset
        let minX = -inset.left, minY = -inset.top
        let maxX = max(minX, scrollView.contentSize.width + inset.right - scrollView.bounds.width)
        let maxY = max(minY, scrollView.contentSize.height + inset.bottom - scrollView.bounds.height)
        return CGPoint(x: min(max(offset.x, minX), maxX), y: min(max(offset.y, minY), maxY))
    }

    private func index(of id: UUID) -> Int? { pages.firstIndex { $0.id == id } }

    /// The page under a line 30% down the viewport, or the last page once the scroll can't go further,
    /// so a short last page can still become current.
    var currentPage: Int {
        if let alone = layout.alone { return alone }
        guard effectiveScale > 0, !pages.isEmpty else { return 0 }
        let inset = scrollView.adjustedContentInset
        if layout.flow == .horizontal {
            let maxX = scrollView.contentSize.width + inset.right - scrollView.bounds.width
            if maxX > -inset.left + 1, scrollView.contentOffset.x >= maxX - 1 { return pages.count - 1 }
            return layout.pageIndex(atX: (scrollView.contentOffset.x + inset.left + scrollView.bounds.width * 0.3) / effectiveScale)
        }
        let maxY = scrollView.contentSize.height + inset.bottom - scrollView.bounds.height
        if maxY > -inset.top + 1, scrollView.contentOffset.y >= maxY - 1 { return pages.count - 1 }
        return layout.pageIndex(atY: (scrollView.contentOffset.y + scrollView.adjustedContentInset.top + scrollView.bounds.height * 0.3) / effectiveScale)
    }

    func setZoom(_ newZoom: CGFloat) {
        guard !pages.isEmpty else { return }
        let page = currentPage
        if isSolo {
            let middle = boardMiddle()
            bake(zoom: newZoom)
            center(on: middle)
            return updateWindow(force: true)
        }
        bake(zoom: newZoom)
        let frame = layout.frames[page]
        scrollView.contentOffset = clamped(CGPoint(x: (frame.minX + 40) * bakedScale - scrollView.contentInset.left,
                                                   y: (frame.minY + 40) * bakedScale - scrollView.contentInset.top))
        updateWindow(force: true)
    }

    /// The part of the view the pages show in: below the bar, above the zoom window. A whiteboard is kept by the
    /// middle of this, so it stays where it is when the tool tray comes and goes.
    private var pageArea: CGRect {
        var area = view.bounds.inset(by: UIEdgeInsets(top: view.safeAreaInsets.top, left: 0, bottom: 0, right: 0))
        if let zoomPanel { area.size.height = max(min(area.height, zoomPanel.frame.minY - area.minY), 80) }
        return area
    }

    /// The part of it pages can be read in: clear of the tool tray as well. A page is fitted into this.
    private var readableArea: CGRect {
        var area = pageArea
        area.size.height = max(min(area.height, view.bounds.maxY - toolsObscured - area.minY), 80)
        return area
    }

    /// How far below the app's bar the bar for a selected item and the page ribbons reach over the pages.
    private static let barsDepth: CGFloat = 62

    /// What the tool tray takes of the foot of the view while it shows: itself, the gap under it and what it stands on,
    /// the home indicator's margin or the zoom window.
    private var toolsObscured: CGFloat {
        guard session.showsToolTray, !session.toolsInRail else { return 0 }
        let zoom = zoomPanel.map { view.bounds.maxY - $0.frame.minY } ?? 0
        guard session.toolTrayAtFoot else { return zoom }
        return ToolTray.height + ToolTray.gap + max(view.safeAreaInsets.bottom, zoom)
    }

    /// The zoom that fits the current page, not the widest one, so a small page can fill the screen.
    func fitZoom(_ fit: PageFit, page index: Int) -> CGFloat {
        guard layout.frames.indices.contains(index), fitScale > 0 else { return 1 }
        if layout.solo == index {
            guard fit == .page else { return 1 }
            let frame = boardFrame(index), area = readableArea
            return max(min(area.width / (frame.width * fitScale), area.height / (frame.height * fitScale)), minimumZoom)
        }
        let frame = layout.frames[index], area = readableArea, margin = PageStackLayout.margin
        let width = area.width / ((frame.width + margin * 2) * fitScale)
        return fit == .width ? width : min(width, area.height / ((frame.height + margin * 2) * fitScale))
    }

    // Keep the double-tap fit strictly paper-based. This command also includes
    // writing and rotated objects outside the current sheet.
    func fitAllContent() {
        catchUpWithWidth()
        let index = pendingPage ?? currentPage
        guard pages.indices.contains(index), layout.frames.indices.contains(index), fitScale > 0 else { return }
        guard layout.solo != index else { return fit(.page) }
        let page = pages[index], frame = layout.frames[index], area = readableArea
        let ink = document.loadedInk(page.id) ?? PKDrawing()
        guard let content = Whiteboard.contentBounds(of: page, ink: ink) else { return fit(.page) }
        let rect = frame.union(content.offsetBy(dx: frame.minX, dy: frame.minY))
        guard rect.midX.isFinite, rect.midY.isFinite, rect != frame else { return fit(.page) }
        let padded = rect.insetBy(dx: -PageStackLayout.margin, dy: -PageStackLayout.margin)
        let target = min(area.width / padded.width, area.height / padded.height) / fitScale
        guard target.isFinite, target > 0 else { return }
        pendingPage = nil
        minimumZoom = max(OwlReadingFlow.minimumZoom, min(minimumZoom, target))
        bake(zoom: min(target, maximumZoom))
        center(on: CGPoint(x: rect.midX, y: rect.midY), in: area)
        updateWindow(force: true)
        session.pageDidChange(index)
    }

    func fit(_ fit: PageFit) {
        catchUpWithWidth()
        guard !pages.isEmpty, fitScale > 0 else { return }
        let index = pendingPage.flatMap { layout.frames.indices.contains($0) ? $0 : nil } ?? currentPage
        guard pages.indices.contains(index), layout.frames.indices.contains(index) else { return }
        let frame = layout.frames[index], area = readableArea
        if layout.solo == index {
            // A whiteboard has no width to fit: it goes to its actual size about the same middle, or shows all that is on it.
            let shown = boardFrame(index), middle = fit == .page ? CGPoint(x: shown.midX, y: shown.midY) : boardMiddle()
            pendingPage = nil
            bake(zoom: min(fitZoom(fit, page: index), maximumZoom))
            center(on: middle, in: fit == .page ? area : nil)
            updateWindow(force: true)
            return session.pageDidChange(index)
        }
        let line = scrollView.bounds.height * 0.3
        let anchor = (scrollView.contentOffset.y + scrollView.adjustedContentInset.top + line) / effectiveScale
        let target = min(fitZoom(fit, page: index), maximumZoom)
        minimumZoom = max(OwlReadingFlow.minimumZoom, min(minimumZoom, target))
        pendingPage = nil
        bake(zoom: target)
        let y: CGFloat = if fit == .page {
            frame.midY * bakedScale - area.midY
        } else if layout.flow == .horizontal {
            (frame.minY - layout.pageTopInset) * bakedScale - area.minY
        } else if (frame.minY...frame.maxY).contains(anchor) {
            anchor * bakedScale - scrollView.adjustedContentInset.top - line
        } else {
            (frame.minY - layout.pageTopInset) * bakedScale - area.minY
        }
        let x: CGFloat = if layout.flow == .horizontal, fit == .width {
            (frame.minX - layout.pageTopInset) * bakedScale - area.minX
        } else {
            frame.midX * bakedScale - area.midX
        }
        scrollView.contentOffset = clamped(CGPoint(x: x, y: y))
        // A short page centred by Fit Page can sit below the line that picks the current page; it stays current until the next scroll.
        if currentPage != index { pendingPage = index }
        updateWindow(force: true)
        session.pageDidChange(index)
    }

    /// ZoomNotes-style double-tap fit (#30): zooms to the bounding box of visible
    /// ink and items on the current page (with comfortable padding). If the viewport
    /// is already fitted to that content area, or the page has no content, falls back
    /// to fitting the whole page.
    func fitContentOrPage() {
        catchUpWithWidth()
        guard !pages.isEmpty, fitScale > 0 else { return }
        let index = pendingPage.flatMap { layout.frames.indices.contains($0) ? $0 : nil } ?? currentPage
        guard pages.indices.contains(index), layout.frames.indices.contains(index) else { return }
        let page = pages[index], frame = layout.frames[index], area = readableArea
        guard area.width > 0, area.height > 0 else { return fit(.page) }
        var content = CGRect.null
        if let rawInk = document.loadedInk(page.id) {
            let shownInk = OwlLayers.displayInk(rawInk, page: page, notebook: document.id)
            let inkBox = shownInk.bounds
            if !inkBox.isNull, !inkBox.isEmpty, inkBox.minX.isFinite, inkBox.minY.isFinite {
                content = content.union(inkBox)
            }
        }
        let items = OwlLayers.displayedItems(
            of: page,
            masterItems: OwlLayers.masterItems(in: document.pages, notebook: document.id),
            notebook: document.id
        )
        for item in items where item.size.width > 0 && item.size.height > 0 {
            let box = CGRect(x: item.center.x - item.size.width / 2,
                             y: item.center.y - item.size.height / 2,
                             width: item.size.width,
                             height: item.size.height)
            content = content.union(box)
        }
        guard !content.isNull, !content.isEmpty else {
            fit(.page)
            return
        }
        let margin: CGFloat = 24
        let padded = content.insetBy(dx: -margin, dy: -margin)
        let stackRect = padded.offsetBy(dx: frame.minX, dy: frame.minY)
        let pageScale = fitZoom(.page, page: index)
        let contentScale = min(area.width / max(stackRect.width, 1), area.height / max(stackRect.height, 1))
        let target = min(maximumZoom, max(pageScale, contentScale))
        // Toggle back to full page when already centered on the content area.
        let expectedCenter = CGPoint(x: stackRect.midX * bakedScale - area.midX,
                                     y: stackRect.midY * bakedScale - area.midY)
        let clampedExpected = clamped(expectedCenter)
        let scaleClose = abs(effectiveScale - target) / max(target, 0.01) < 0.08
        let offsetClose = hypot(scrollView.contentOffset.x - clampedExpected.x,
                                scrollView.contentOffset.y - clampedExpected.y) < 40
        if scaleClose && offsetClose {
            fit(.page)
            return
        }
        minimumZoom = max(OwlReadingFlow.minimumZoom, min(minimumZoom, target))
        pendingPage = nil
        bake(zoom: target)
        center(on: CGPoint(x: stackRect.midX, y: stackRect.midY), in: area)
        updateWindow(force: true)
        session.pageDidChange(index)
    }

    /// The page an animated scroll is heading for. While it's set, the pages passed on the way don't become current.
    private var pendingPage: Int?

    func scrollToPage(_ index: Int, animated: Bool = false) {
        scopeLayout(to: index)
        scrollToPage(index, animated: animated, centered: false)
    }

    private func scrollToPage(_ index: Int, animated: Bool, centered: Bool) {
        guard layout.frames.indices.contains(index), pages.indices.contains(index) else { return }
        opening = nil
        if pages[index].isBoard { return openBoard(index) }
        let animated = animated && !isSolo
        closeBoard()
        if layout.single != nil {
            if centered { scrollView.contentOffset.x = clamped(CGPoint(x: centeredPaperX(index), y: scrollView.contentOffset.y)).x }
            return turn(to: index, animated: animated)
        }
        let target = layout.flow == .horizontal
            ? clamped(CGPoint(x: pageLeftOffset(index), y: pageTopOffset(index)))
            : clamped(CGPoint(x: centered ? centeredPaperX(index) : scrollView.contentOffset.x, y: pageTopOffset(index)))
        let moves = Motion.slides(animated && (abs(target.y - scrollView.contentOffset.y) > 0.5
                                               || abs(target.x - scrollView.contentOffset.x) > 0.5), fading: scrollView.layer)
        pendingPage = moves ? index : nil
        scrollView.setContentOffset(target, animated: moves)
        if !moves { updateWindow() }
    }

    /// Where the scroll puts a page's top just under the bar.
    private func pageTopOffset(_ index: Int) -> CGFloat {
        (layout.frames[index].minY - layout.pageTopInset) * effectiveScale - scrollView.contentInset.top
    }

    /// Where the scroll puts a page's left edge in horizontal flow.
    private func pageLeftOffset(_ index: Int) -> CGFloat {
        (layout.frames[index].minX - layout.pageTopInset) * effectiveScale - scrollView.contentInset.left
    }

    private func centeredPaperX(_ index: Int) -> CGFloat {
        layout.frames[index].midX * effectiveScale - readableArea.midX
    }

    func scrollBy(viewportFraction: CGFloat, animated: Bool = false) {
        let offset = scrollView.contentOffset
        let visibleBounds = scrollView.bounds.inset(by: scrollView.adjustedContentInset)
        let target = layout.flow == .horizontal
            ? clamped(CGPoint(x: offset.x + viewportFraction * visibleBounds.width, y: offset.y))
            : clamped(CGPoint(x: offset.x, y: offset.y + viewportFraction * visibleBounds.height))
        let animated = Motion.slides(animated && target != offset, fading: scrollView.layer)
        scrollView.setContentOffset(target, animated: animated)
        if !animated { updateWindow() }
    }

    // MARK: Window of live pages

    private func visibleRange() -> ClosedRange<Int>? {
        guard effectiveScale > 0 else { return nil }
        if layout.flow == .horizontal {
            return layout.rangeX(from: scrollView.bounds.minX / effectiveScale,
                                 to: scrollView.bounds.maxX / effectiveScale)
        }
        return layout.range(from: scrollView.bounds.minY / effectiveScale, to: scrollView.bounds.maxY / effectiveScale)
    }

    /// Nothing is built before the first layout, which goes to the page the editor opens at and lays a board out alone.
    private func updateWindow(force: Bool = false) {
        guard isViewLoaded, lastBounds != .zero, !isBaking, let visible = visibleRange() else { return }
        let count = pages.count
        let window = layout.alone.map { $0...$0 } ?? max(0, visible.lowerBound - 1)...min(count - 1, visible.upperBound + 1)
        if force || window != canvasWindow {
            canvasWindow = window
            var keep = Set(pages[window].map(\.id))
            // Normal scrolling must not recycle the live editor or commit its text.
            if let typing, let index = index(of: typing.pageID), layout.isLaidOut(index, in: pages) {
                keep.insert(typing.pageID)
            }
            for id in Array(slots.keys) where !keep.contains(id) { removeSlot(id) }
            for index in window {
                let page = pages[index]
                let slot = slots[page.id] ?? makeSlot(page, at: index)
                if slot.canvas == nil, slot.card == nil { attachCanvas(page, to: slot) }
            }
            orderSlots()
            offerPageActions()
            pinInk()
            let prefetch = isSolo ? window : max(0, visible.lowerBound - 3)...min(count - 1, visible.upperBound + 3)
            document.prefetchInk(pages[prefetch].map(\.id))
        }
        let density = paperDensity()
        for index in canvasWindow ?? window {
            guard let slot = slots[pages[index].id] else { continue }
            if let canvas = slot.canvas { place(canvas, in: slot) }
            if slot.card == nil { updatePaper(in: slot, density: density) }
        }
        let page = currentPage
        if pendingPage == nil, page != session.currentPage {
            session.pageDidChange(page)
            updateLayerPermission()
        }
        updateInkAppearance()
        dimOtherPages()
        mirrorPresentation()
    }

    /// While presenting, the pages either side of the one being shown step back.
    private func dimOtherPages() {
        let shown = pendingPage ?? session.currentPage
        let shownID = isPresenting && pages.indices.contains(shown) ? pages[shown].id : nil
        for (id, slot) in slots {
            let alpha: CGFloat = shownID == nil || id == shownID ? 1 : 0.25
            if slot.alpha != alpha { slot.alpha = alpha }
        }
    }

    /// The tray's pens show ink as the current page will: light on Chalkboard, and on paper that is shown dark.
    private func updateInkAppearance() {
        let index = pendingPage ?? session.currentPage
        guard pages.indices.contains(index) else { return }
        let dark = pages[index].effectivePaperColor.inkAppearance == .dark, turned = pages[index].turnsDark(night)
        if session.inkIsLight != dark { session.inkIsLight = dark }
        if session.paperIsNight != turned { session.paperIsNight = turned }
    }

    @objc private nonisolated func settingsChanged() {
        Task { @MainActor [weak self] in
            self?.updateReadingFlow()
            self?.updateNight()
            self?.zoomPanel?.isLeftHanded = UserDefaults.standard.bool(forKey: SettingsKey.leftHanded)
            self?.updateTopTap()
            self?.updateEvenHighlights()
        }
    }

    /// A reading-flow preference changed (B06): relay the pages in the new
    /// flow at the page being read. Paging snap alone only changes how a
    /// drag settles, no relayout.
    private func updateReadingFlow() {
        let defaults = UserDefaults.standard
        let horizontal = defaults.bool(forKey: "owlFlowHorizontal")
        let spread = defaults.bool(forKey: "owlFlowSpread")
        let cover = defaults.object(forKey: "owlFlowCoverSingle") as? Bool ?? true
        let snap = defaults.object(forKey: "owlFlowPagingSnap") as? Bool ?? true
        if snap != flowPagingSnap {
            flowPagingSnap = snap
            scrollView.decelerationRate = snap && layout.alone == nil ? .fast : .normal
        }
        guard horizontal != flowHorizontal || spread != flowSpread || cover != flowCoverSingle else { return }
        flowHorizontal = horizontal
        flowSpread = spread
        flowCoverSingle = cover
        reflow()
    }

    /// Even Colour was switched: every canvas changes over at once, and no page counts as written on. The pictures of
    /// whiteboards on their cards and of the page on a second screen are drawn again.
    private func updateEvenHighlights() {
        let evens = EvenHighlights.isOn
        guard evens != evensShown else { return }
        evensShown = evens
        for canvas in allCanvases + pool where canvas.evens != evens { applyingDrawing { canvas.evens = evens } }
        for slot in slots.values where slot.card != nil { drawCard(in: slot) }
        mirrorPresentation()
    }

    /// A tap aimed at the bar often lands on the status bar, so that tap scrolls to the first page only where Settings asks.
    private func updateTopTap() {
        scrollView.scrollsToTop = !isSolo && UserDefaults.standard.bool(forKey: SettingsKey.topTapScrolls)
    }

    /// Light paper goes dark with the app, and comes back with it: its pages are made again.
    private func updateNight() {
        let now = PaperNight.isOn(traitCollection)
        guard now != night else { return }
        night = now
        guard isViewLoaded else { return }
        if session.isEditingText { finishTyping() }
        clearInkSelection()
        for (id, slot) in slots where slot.page.turnsDark(true) { removeSlot(id) }
        updateWindow(force: true)
        refreshZoomWindow()
        updateInkAppearance()
    }

    /// Slots in page order, overlays over them all. The workspaces overlap in the stack, so the order is
    /// what puts each paper over the off-paper ink of the page before it, whichever way the window moved
    /// or the pages were rearranged since a slot was made.
    private func orderSlots() {
        for page in pages {
            if let slot = slots[page.id] { contentView.bringSubviewToFront(slot) }
        }
        for overlay in [inkLasso, textOverlay, shapeOverlay, zoomTarget] as [UIView?] {
            if let overlay { contentView.bringSubviewToFront(overlay) }
        }
    }

    private func makeSlot(_ page: NotebookPage, at index: Int) -> PageSlotView {
        let slot = PageSlotView(page: page, night: night)
        slot.notebookID = document.id
        slot.paperBase.alpha = CGFloat(OwlLayers.backgroundOpacity(notebook: document.id))
        slot.paperBase.layer.borderWidth = isSolo ? 0 : 1 / max(traitCollection.displayScale, 1)
        slot.paperBase.layer.borderColor = UIColor.hairline.resolvedColor(with: traitCollection).cgColor
        position(slot, at: index)
        contentView.addSubview(slot)
        if let inkLasso { contentView.bringSubviewToFront(inkLasso) }
        if let textOverlay { contentView.bringSubviewToFront(textOverlay) }
        if let shapeOverlay { contentView.bringSubviewToFront(shapeOverlay) }
        if let zoomTarget { contentView.bringSubviewToFront(zoomTarget) }
        slots[page.id] = slot
        if page.isBoard, !isSolo {
            let card = BoardCardView(frame: slot.bounds)
            card.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            card.onOpen = { [weak self] in
                guard let self, let index = self.index(of: page.id) else { return }
                self.session.go(to: index)
            }
            slot.addSubview(card)
            slot.card = card
            nameCard(in: slot, at: index)
            drawCard(in: slot)
        } else if page.hasItems || !OwlLayers.masterItems(in: document.pages, notebook: document.id).isEmpty {
            syncItems(in: slot)
        }
        showFind(in: slot)
        return slot
    }

    private func removeSlot(_ id: UUID) {
        if session.selection?.pageID == id { select(nil) }
        recycleCanvas(id)
        guard let slot = slots.removeValue(forKey: id) else { return }
        slot.paper?.clear()
        slot.removeFromSuperview()
    }

    private func updatePageEdges() {
        for slot in slots.values { slot.paperBase.layer.borderColor = UIColor.hairline.resolvedColor(with: traitCollection).cgColor }
    }

    /// Pixels per point of paper: exact for the zoom at rest, a power of two off it once a pinch has gone far enough.
    private func paperDensity() -> CGFloat {
        let pinch = log2(max(scrollView.zoomScale, 0.01))
        if abs(pinch - CGFloat(paperLevel)) > 0.6 { paperLevel = Int(pinch.rounded()) }
        return zoom * max(traitCollection.displayScale, 1) * pow(2, CGFloat(paperLevel))
    }

    /// Paper is kept a quarter of the viewport beyond what shows, so a 5× page costs no more than a 1× one.
    private func updatePaper(in slot: PageSlotView, density: CGFloat) {
        let paper = slot.paper ?? PagePaperView(page: slot.page, assets: document.package.assetsDirectory, night: night)
        if slot.paper == nil {
            slot.paperBase.addSubview(paper)
            slot.paper = paper
        }
        paper.fit(unit: fitScale, zoom: zoom)
        let viewport = slot.convert(scrollView.bounds, from: scrollView)
        let keep = viewport.insetBy(dx: -viewport.width / 4, dy: -viewport.height / 4).intersection(slot.paperBase.frame)
        paper.show(near: keep.isNull ? .null : paper.convert(keep, from: slot), density: density)
    }

    // MARK: Canvases

    private func makeCanvas() -> PageCanvasView {
        let canvas = PageCanvasView()
        canvas.layGround()
        for canvas in canvas.both {
            canvas.undoProxy = undoProxy
            canvas.delegate = self
            canvas.isScrollEnabled = false
            canvas.bounces = false
            canvas.bouncesZoom = false
            canvas.showsVerticalScrollIndicator = false
            canvas.showsHorizontalScrollIndicator = false
            canvas.contentInsetAdjustmentBehavior = .never
            canvas.backgroundColor = .clear
            canvas.isOpaque = false
            canvas.clipsToBounds = true
            canvas.scrollsToTop = false
            if #available(iOS 17.0, *) { canvas.maximumSupportedContentVersion = .latest }
        }
        canvas.overrideUserInterfaceStyle = .light
        canvas.evens = EvenHighlights.isOn
        canvas.drawingPolicy = effectivePolicy
        canvas.isAccessibilityElement = true
        canvas.accessibilityTraits = .allowsDirectInteraction
        canvas.pasteAction = { [weak self, weak canvas] in self?.pasteAction(on: canvas) }
        canvas.pressureEraserBegan = { [weak self, weak canvas] in
            if let canvas { self?.canvasViewDidBeginUsingTool(canvas) }
        }
        canvas.pressureEraserFinished = { [weak self, weak canvas] course in
            guard let self else { return false }
            guard let canvas, canErase(on: canvas), canvas.isLoaded, toolbox.choice == .eraser,
                  let id = canvas.pageID, let before = document.loadedInk(id),
                  let page = document.pages.first(where: { $0.id == id }) else { return false }
            // Work on the document's unfaded strokes. Exclude protected ink
            // before clipping, so a miss on a locked layer has no undo entry.
            let layers = OwlLayers.layers(forPage: page, notebook: document.id)
            let map = OwlLayers.inkLayerMap(of: page)
            let current = toolbox.eraser.onlyCurrentLayer
                ? OwlLayers.currentID(notebook: document.id, layers: layers, page: page) : nil
            let erased = PressureEraser.erasing(course, from: before,
                highlightsOnly: toolbox.eraser.highlighterOnly, wholeStrokes: toolbox.eraser.kind == .strokes, eligibleStroke: { stroke in
                    self.toolbox.eraser.effectiveFilter.allows(stroke.ink.inkType) && OwlLayerLogic.mayErase(tagged: map[OwlLayers.strokeKey(stroke)],
                                           in: layers, restrictedTo: current)
                })
            let items = remainingObjects(page, course: course, layers: layers, current: current)
            if let items {
                guard document.updateLasso(ink: erased.map { [id: $0] } ?? [:], items: [id: items],
                                           actionName: "橡皮擦") else { return false }
            } else {
                guard let erased else { return false }
                guard document.updateInk([id: erased], actionName: "橡皮擦") else { return false }
            }
            toolbox.finishEraserRub()
            return true
        }
        return canvas
    }

    /// A new or reused canvas takes the tool in hand.
    private func syncTool(_ canvas: PageCanvasView) {
        let scale = canvas === zoomCanvas ? canvas.pageZoom : bakedScale
        canvas.take(toolbox.canvasTool(zoom: scale),
                    ruler: toolbox.isRulerActive, highlighterOnly: toolbox.eraser.highlighterOnly)
        setDrawingEnabled(paperEditable && canvas.isLoaded, canvas)
    }

    private func configurePressureEraser(_ canvas: PageCanvasView, enabled: Bool) {
        let eraser = toolbox.eraser
        let pressure = enabled && canvas.isLoaded && toolbox.choice == .eraser && (eraser.needsSweep || (eraser.kind == .part && eraser.usesPressure))
        canvas.allowPressureEraser(maximum: pressure ? CGFloat(eraser.pressureWidth) : nil, highlightsOnly: eraser.highlighterOnly)
    }

    private func attachCanvas(_ page: NotebookPage, to slot: PageSlotView) {
        let canvas = pool.popLast() ?? makeCanvas()
        canvas.alpha = 1
        canvas.evens = EvenHighlights.isOn
        syncTool(canvas)
        canvas.pageID = page.id
        if let index = index(of: page.id) {
            let local = layout.localWorkspace(index)
            applyingDrawing { canvas.setPaperOrigin(CGPoint(x: -local.minX, y: -local.minY)) }
        }
        canvas.paperIsDark = page.isDark(night: night)
        canvas.overrideUserInterfaceStyle = page.inkAppearance(night: night)
        nameCanvas(canvas, for: page, at: index(of: page.id) ?? 0)
        place(canvas, in: slot)
        slot.addSubview(canvas)
        slot.canvas = canvas
        canvases[page.id] = canvas
        slot.raiseTape()
        if let selectionView, selectionView.superview === slot { slot.bringSubviewToFront(selectionView) }
        if let cropView, cropView.superview === slot { slot.bringSubviewToFront(cropView) }
        if let textView, textView.superview === slot { slot.bringSubviewToFront(textView) }
        if let findView = slot.findView { slot.bringSubviewToFront(findView) }
        if let ink = document.loadedInk(page.id) {
            show(ink, in: canvas)
        } else {
            setDrawingEnabled(false, canvas)
            let id = page.id
            Task { [weak self] in
                guard let self else { return }
                let ink = await document.ink(id)
                // Ink put on the page since it loaded is on the canvas already.
                if canvas.pageID == id, !canvas.isLoaded { show(document.loadedInk(id) ?? ink, in: canvas) }
            }
        }
        applyingDrawing { for canvas in canvas.both { canvas.wipeOldInk() } }
    }

    /// The ink as its layers show it on this page (hidden strokes at alpha 0, opacity
    /// scaled), same strokes in the same order as the document holds.
    private func layerShown(_ ink: PKDrawing, on pageID: UUID?) -> PKDrawing {
        guard let pageID, let page = document.pages.first(where: { $0.id == pageID }) else { return ink }
        return OwlLayers.displayInk(ink, page: page, notebook: document.id)
    }

    private func show(_ ink: PKDrawing, in canvas: PageCanvasView) {
        applyingDrawing {
            canvas.ink = layerShown(replayed(asTried(withoutHeldInk(ink, on: canvas.pageID), on: canvas.pageID), on: canvas.pageID),
                                    on: canvas.pageID)
            canvas.strokeCount = nil
        }
        canvas.isLoaded = true
        for canvas in canvas.both { canvas.tileChecks = 2 }
        setDrawingEnabled(paperEditable, canvas)
        if !firstInkReported, canvas.pageID == firstInkPage, ink.strokes.isEmpty {
            DispatchQueue.main.async { [weak self] in self?.reportFirstInk() }
        }
    }

    private func setDrawingEnabled(_ enabled: Bool, _ canvas: PageCanvasView) {
        let enabled = enabled && canvas.isLoaded && (toolbox.choice == .eraser ? canErase(on: canvas) : acceptsInk(canvas))
        for canvas in canvas.both { canvas.drawingGestureRecognizer.isEnabled = enabled }
        configurePressureEraser(canvas, enabled: enabled)
    }

    /// Puts ink on a canvas without it being taken for writing.
    private func applyingDrawing(_ body: () -> Void) {
        isApplyingDrawing = true
        defer { isApplyingDrawing = false }
        body()
    }

    private func recycleCanvas(_ id: UUID) {
        guard let canvas = canvases.removeValue(forKey: id) else { return }
        setDrawingEnabled(false, canvas)
        if canvas.both.contains(where: \.isFirstResponder) { anchor.becomeFirstResponder() }
        canvas.removeFromSuperview()
        canvas.pageID = nil
        replayPages[id] = nil
        canvas.isLoaded = false
        canvas.overrideUserInterfaceStyle = .light
        slots[id]?.canvas = nil
        canvas.pageActions = nil
        for canvas in canvas.both where !canvas.drawing.strokes.isEmpty { canvas.mayShowOldInk = true }
        applyingDrawing { canvas.ink = PKDrawing() }
        canvas.paperIsDark = false
        if pool.count < 3 { pool.append(canvas) }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        pool.removeAll()
        document.releaseCleanInk()
    }

    /// Canvases are a viewport-sized window onto their page: PencilKit only backs what can be seen, even at 5×.
    private func place(_ canvas: PageCanvasView, in slot: PageSlotView) {
        let s = bakedScale
        let full = slot.bounds
        let pixel = 1 / max(traitCollection.displayScale, 1)
        let viewport = slot.convert(scrollView.bounds, from: scrollView)
        let width = min(full.width, (viewport.width / pixel).rounded(.up) * pixel)
        let height = min(full.height, (viewport.height / pixel).rounded(.up) * pixel)
        let x = min(max((viewport.minX / pixel).rounded(.down) * pixel, full.minX), full.maxX - width)
        let y = min(max((viewport.minY / pixel).rounded(.down) * pixel, full.minY), full.maxY - height)
        let target = CGRect(x: x, y: y, width: width, height: height)
        let offset = CGPoint(x: x - full.minX, y: y - full.minY)
        canvas.place(frame: target, content: full.size, offset: offset, scale: s, pinch: isPinching ? scrollView.zoomScale : nil)
    }

    // MARK: PKCanvasViewDelegate

    /// The stroke-end path. The workspace and paper save to the same paper-local drawing;
    /// an export crops to the paper rather than discarding workspace content.
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard let canvas = (canvasView as? PageCanvasView)?.owner, canvas.inkDidChange(), !isApplyingDrawing, canvas.isLoaded,
              let id = canvas.pageID else { return }
        // PencilKit draws the tiles again for ink it changes itself.
        (canvasView as? PageCanvasView)?.mayShowGoneInk = false
        canvas.strokeCount = nil
        // Ink written in the zoom window renumbers the strokes the lasso holds on that page.
        if inkSelection[id] != nil || objectSelection[id] != nil { clearInkSelection() }
        let before = document.loadedInk(id)
        let rest = canvas === zoomCanvas ? nil : strokeHold.takeHold(for: canvasView.drawing.strokes.last)
        let drawn = addedStroke(on: canvas, since: before)
        if pencilGesture(on: canvas, pageID: id, before: before, rest: rest) {
            // What a scribble left of handwriting that was waiting to be read still is.
            if !unreadWriting.isEmpty { readWritingAfterARest() }
            return
        }
        if drawn != nil, canvasView.tool is PKInkingTool { toolbox.rememberUsedPen() }
        // Writing that is to become type isn't straightened into shapes on the way, and is read as it was written.
        let typing = noteWriting(on: canvas, pageID: id, before: before)
        let snapped = typing || canvas === zoomCanvas ? nil : shape(of: drawn, on: canvas, rest: rest)
        let landedPen = toolbox.pen
        let erasing = canvasView.tool is PKEraserTool
        let assignedLayerID = erasing ? nil : drawn.flatMap { stroke in
            session.routedLayer(pageID: id, name: landedPen?.assignedLayerName, legacy: landedPen?.assignedLayerID,
                                stroke: OwlLayers.strokeKey(stroke))
        }
        document.canvasDidChangeInk(id, to: canvas.ink,
                                    onlyCurrentLayer: erasing && toolbox.eraser.onlyCurrentLayer,
                                    assignedLayerID: assignedLayerID)
        if erasing, let before, let after = document.loadedInk(id) {
            if before != after { canvas.erasedDuringRub = true }
            // 恢复系统橡皮划过但无权删除的笔迹。
            if canvas.ink != layerShown(after, on: id) {
                if canvas === zoomCanvas { showZoomInk(after, in: canvas) } else { show(after, in: canvas) }
            }
        }
        // #22: if a stroke just landed on a hidden unlocked layer, refresh
        // the display copy so the hidden stroke immediately follows its layer's visibility.
        if drawn != nil, let page = document.pages.first(where: { $0.id == id }) {
            let layers = OwlLayers.layers(forPage: page, notebook: document.id)
            let active = OwlLayers.currentID(notebook: document.id, layers: layers, page: page)
            if let target = OwlLayerLogic.inkTarget(assignedLayerID: assignedLayerID, currentID: active, in: layers),
               !target.visible, let stored = document.loadedInk(id) {
                if canvas === zoomCanvas { showZoomInk(stored, in: canvas) } else { show(stored, in: canvas) }
            }
        }
        if let drawn, canvasView.tool is PKInkingTool, !typing, snapped == nil,
           let guide = OwlRulerGuide.current, guide.snap, guide.kind != .ruler,
           let adjusted = rulerSnapped(drawn, guide: guide, on: canvas) {
            replaceLastStroke(drawn, with: adjusted, on: canvas, pageID: id, actionName: "尺规吸附")
        }
        followStrokeLink(drawn, onPage: id)
        BenchProbes.strokeEnded(document.loadedInk(id)?.strokes.last, file: document.package.inkURL(id))
        mirrorInk(from: canvas, pageID: id)
        tidyAtRest(canvas)
        let straighten = { [weak self, weak canvas] in
            guard let self, let canvas, let drawn, let snapped else { return }
            let frame = stackFrames[id] ?? .zero
            let outline = PencilGestures.points(of: drawn).map { CGPoint(x: $0.x + frame.minX, y: $0.y + frame.minY) }
            replaceLastStroke(drawn, with: snapped.stroke, on: canvas, pageID: id, actionName: String(localized: "Straighten Shape"),
                              announcement: String(localized: "Straightened: \(snapped.shape.displayName)")) { [weak self] in
                self?.session.shapeDisclosure = OwlShapeDisclosure(kind: .shape, outline: outline)
            }
        }
        let readingText = snapHighlighter(on: canvas, pageID: id, before: before, otherwise: straighten)
        if canvas === zoomCanvas { return zoomStrokeEnded(canvas, before: before) }
        if !readingText { straighten() }
    }

    // MARK: Explicit ruler snapping

    /// The stroke with each point pulled onto the guide where it came
    /// near, converted page -> window -> page. Nil when nothing moved.
    private func rulerSnapped(_ stroke: PKStroke, guide: OwlRulerGuide, on canvas: PageCanvasView) -> PKStroke? {
        guard canvas.pageZoom > 0, canvas.window != nil else { return nil }
        let inverse = stroke.transform.inverted()
        var moved = false
        let points = stroke.path.map { point -> PKStrokePoint in
            let page = point.location.applying(stroke.transform)
            let bounds = CGPoint(x: (page.x + canvas.paperOrigin.x) * canvas.pageZoom,
                                 y: (page.y + canvas.paperOrigin.y) * canvas.pageZoom)
            let window = canvas.convert(bounds, to: nil)
            let snappedWindow = guide.snapped(window)
            guard snappedWindow != window else { return point }
            moved = true
            let back = canvas.convert(snappedWindow, from: nil)
            let snappedPage = CGPoint(x: back.x / canvas.pageZoom - canvas.paperOrigin.x,
                                      y: back.y / canvas.pageZoom - canvas.paperOrigin.y)
            return point.owlMoved(to: snappedPage.applying(inverse))
        }
        guard moved else { return nil }
        var result = stroke
        result.path = PKStrokePath(controlPoints: points, creationDate: stroke.path.creationDate)
        return result
    }

    private func tidyAtRest(_ canvas: PageCanvasView) {
        guard canvas.both.contains(where: \.awaitsRedraw) else { return }
        canvas.canvasRest.whenAtRest { [weak self, weak canvas] in
            guard let self, let canvas else { return }
            guard !canvas.isInUse else { return tidyAtRest(canvas) }
            for layer in canvas.both where layer.awaitsRedraw {
                layer.awaitsRedraw = false
                if layer.mayShowGoneInk || layer.hasBlankInkTile { applyingDrawing { layer.redrawTiles() } }
                layer.mayShowGoneInk = false
            }
        }
    }

    // MARK: Handwriting to Text

    /// With Handwriting to Text on, a stroke of a pen waits to be read once the pen has rested. Returns whether it does.
    private func noteWriting(on canvas: PageCanvasView, pageID: UUID, before: PKDrawing?) -> Bool {
        guard toolbox.typesHandwriting, PencilGestures.writes(canvas.tool), !canvas.rulerIsOut, !document.isReadOnly,
              let drawn = addedStroke(on: canvas, since: before) else { return false }
        unreadWriting[pageID, default: []].insert(drawn.path.creationDate)
        readWritingAfterARest()
        return true
    }

    private func readWritingAfterARest() {
        typingTimer?.cancel()
        typingTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(InkTyping.lookAhead))
            guard !Task.isCancelled else { return }
            self?.typeUnreadWriting(after: InkTyping.pause - InkTyping.lookAhead)
        }
    }

    /// Reads the handwriting written since the pen last rested, and sets it as type `rest` seconds on. If writing
    /// goes on meanwhile, the reading is dropped and what was written waits for the next rest.
    private func typeUnreadWriting(after rest: TimeInterval = 0) {
        typingTimer?.cancel()
        typingTimer = nil
        var pieces: [(pageID: UUID, stamps: Set<Date>, ink: PKDrawing)] = []
        for (pageID, stamps) in unreadWriting {
            let written = document.loadedInk(pageID)?.strokes.filter { stamps.contains($0.path.creationDate) } ?? []
            if written.isEmpty { unreadWriting[pageID] = nil } else { pieces.append((pageID, stamps, PKDrawing(strokes: written))) }
        }
        guard !pieces.isEmpty else { return }
        typingTimer = Task { [weak self] in
            let texts = await InkTyping.read(pieces.map(\.ink), handingBackAfter: rest) { InkText.recognize([$0]) }
            guard !Task.isCancelled, let self else { return }
            for (piece, text) in zip(pieces, texts) { setType(text, inPlaceOf: piece.stamps, onPage: piece.pageID) }
        }
    }

    /// Takes the handwriting off the page and types what it read as where it stood, as one undo step: Undo gives the
    /// handwriting back, and it then stays ink. Writing that carries on the text made just before is added to that.
    /// Ink that reads as nothing is left as it is.
    private func setType(_ text: String?, inPlaceOf stamps: Set<Date>, onPage pageID: UUID) {
        unreadWriting[pageID]?.subtract(stamps)
        if unreadWriting[pageID]?.isEmpty == true { unreadWriting[pageID] = nil }
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !document.isReadOnly, let ink = document.loadedInk(pageID), let page = pages.first(where: { $0.id == pageID }) else { return }
        let written = ink.strokes.filter { stamps.contains($0.path.creationDate) }
        guard !written.isEmpty else { return }
        let bounds = PKDrawing(strokes: written).bounds, action = String(localized: "Handwriting to Text")
        guard document.updateInk([pageID: PKDrawing(strokes: ink.strokes.filter { !stamps.contains($0.path.creationDate) })], actionName: action) else { return }
        let lineHeight = bounds.height / CGFloat(max(trimmed.split(separator: "\n").count, 1))
        var typed = InkTyping.Last(pageID: pageID, itemID: UUID(), written: bounds, lineHeight: lineHeight)
        document.updateItems(onPage: pageID, actionName: action) { items in
            if let last = lastTyped, last.pageID == pageID, let index = items.firstIndex(where: { $0.id == last.itemID }),
               let join = InkTyping.join(bounds, after: last.written, lineHeight: last.lineHeight),
               let grown = InkTyping.extended(items[index], with: trimmed, join, pageSize: page.size) {
                items[index] = grown
                typed = InkTyping.Last(pageID: pageID, itemID: grown.id, written: last.written.union(bounds), lineHeight: last.lineHeight)
            } else {
                var item = InkText.box(for: trimmed, replacing: bounds, pageSize: page.size)
                // The typed box stays on the layer the handwriting was on.
                if let first = written.first,
                   let layer = OwlLayers.inkLayerMap(of: page)[OwlLayers.strokeKey(first)] {
                    item.raw["layer"] = .string(layer)
                }
                if case .text(var box) = item.content, let colour = written.first?.ink.color {
                    box.tint = InkTyping.tint(for: colour)
                    item.content = .text(box)
                }
                items.append(item)
                typed.itemID = item.id
            }
        }
        lastTyped = typed
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        LegacyAccessibility.Announcement(String(localized: "Set as text: \(trimmed)")).post()
    }

    /// Circle and hold to select, and scribble to erase. The loop is ink and then a step that takes it off as the
    /// selection starts, so Undo gives it back; a box or triangle round ink is left to Draw and Hold. The scribble
    /// never reaches the document: the erasing is one undo step that brings the ink back without it.
    private func pencilGesture(on canvas: PageCanvasView, pageID: UUID, before: PKDrawing?, rest: TimeInterval?) -> Bool {
        guard let before, let drawn = addedStroke(on: canvas, since: before),
              PencilGestures.writes(canvas.tool), !canvas.rulerIsOut, !document.isReadOnly else { return false }
        // Drawing a loop round ink or objects selects them (ZoomNotes), held or not; a small loop is
        // handwriting (the o in a word), so only a deliberate, roomy circle counts
        // unless the pen rested, which says the loop was meant. C08: what is
        // actually inside decides — selectable content selects, an empty
        // loop is a shape to recognise or keep, never a selection of nothing.
        if PencilGestures.circleSelects, let frame = stackFrames[pageID],
           let outline = LoopRecognizer.outline(PencilGestures.points(of: drawn)),
           (rest ?? 0) >= ShapeSnap.holdDuration || Self.isRoomyLoop(outline) {
            let snapped = ShapeSnap.isEnabled ? ShapeSnap.snapped(drawn) : nil
            // Writing that is to become type isn't straightened, so then a box selects too.
            if !toolbox.typesHandwriting, PencilGestures.keepsFigure(snapped?.shape) { return false }
            let pageItems = pages.first { $0.id == pageID }?.items ?? []
            let boxes = before.strokes.map(\.renderBounds)
                + pageItems.map { CGRect(x: $0.center.x - $0.size.width / 2, y: $0.center.y - $0.size.height / 2,
                                         width: $0.size.width, height: $0.size.height) }
            let inside = OwlLoopDecision.selectableCount(inside: outline, boxes: boxes)
            guard OwlLoopDecision.decide(selectableInside: inside, recognised: snapped?.shape) == .select else {
                return false
            }
            document.canvasDidChangeInk(pageID, to: canvas.ink)
            mirrorInk(from: canvas, pageID: pageID)
            let stack = outline.map { CGPoint(x: $0.x + frame.minX, y: $0.y + frame.minY) }
            replaceLastStroke(drawn, with: nil, on: canvas, pageID: pageID, actionName: String(localized: "Circle to Select")) { [weak self] in
                guard let self else { return }
                let mode = session.mode
                session.selectInk(inside: stack)
                guard session.mode == .selecting else { return }
                registerSelection(inside: stack, from: mode)
                if let snapped, case .ellipse = snapped.shape {
                    heldLoop = (pageID, drawn.path.creationDate, snapped.stroke, snapped.shape.displayName)
                }
                session.shapeDisclosure = OwlShapeDisclosure(kind: .selection, outline: stack)
            }
            return true
        }
        // C08 划删： at least three horizontal passes, and even then it
        // asks first. The scribble itself never lands either way.
        guard OwlScribbleRule.decide(points: PencilGestures.points(of: drawn),
                                     enabled: PencilGestures.scribbleErases) == .promptThenErase,
              let erased = PencilGestures.erasing(drawn, from: before, ScribbleSensitivity.current.thresholds) else { return false }
        applyingDrawing { canvas.ink = layerShown(before, on: pageID) }
        mirrorInk(from: canvas, pageID: pageID)
        NotificationCenter.default.post(name: OwlScribbleRule.promptNote, object: nil,
                                        userInfo: ["count": erased.count])
        let alert = UIAlertController(
            title: String(localized: "划删 \(erased.count) 笔？"),
            message: String(localized: "涂抹达到三次，确认后删除被划到的笔画。"),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "取消"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "删除"), style: .destructive) { [weak self, weak canvas] _ in
            guard let self, let canvas, canvas.pageID == pageID else { return }
            self.document.canvasDidChangeInk(pageID, to: erased.drawing)
            self.document.undoManager.setActionName(String(localized: "Scribble Erase"))
            self.applyingDrawing { canvas.ink = self.layerShown(erased.drawing, on: pageID) }
            self.mirrorInk(from: canvas, pageID: pageID)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            LegacyAccessibility.Announcement(String(localized: "\(erased.count) strokes erased")).post()
        })
        present(alert, animated: true)
        return true
    }

    /// C08 笔触链接： a stroke ending on a link's box follows it (off by
    /// default; `OwlStrokeLink.isEnabled` gates the hit test).
    private func followStrokeLink(_ drawn: PKStroke?, onPage pageID: UUID) {
        guard let drawn, OwlStrokeLink.isEnabled,
              let page = pages.first(where: { $0.id == pageID }) else { return }
        let end = PencilGestures.points(of: drawn).last ?? .zero
        let boxes = page.items.filter { $0.tapLink != nil }.map {
            (id: $0.id, box: CGRect(x: $0.center.x - $0.size.width / 2, y: $0.center.y - $0.size.height / 2,
                                    width: $0.size.width, height: $0.size.height))
        }
        if let id = OwlStrokeLink.hit(end: end, linkBoxes: boxes) {
            activate(ItemSelection(pageID: pageID, itemID: id))
        }
    }

    /// D02 组双击进组内： the group's members become the working set.
    @objc private func groupEnterRequested(_ note: Notification) {
        guard let groupID = note.userInfo?[OwlGroupEnterRequest.groupIDKey] as? UUID else { return }
        for page in pages {
            let members = page.items.filter { $0.owlGroupID == groupID }
            guard members.count > 1 else { continue }
            setInkSelection([:], objects: [page.id: Set(members.map(\.id))])
            session.owlNotice(String(localized: "已进入组内，共 \(members.count) 个对象"))
            return
        }
    }

    /// A page being written in the zoom window has two canvases: whichever was written in, the other shows the same ink.
    private func mirrorInk(from canvas: PageCanvasView, pageID: UUID) {
        let other = canvas === zoomCanvas ? canvases[pageID] : zoomWindow?.pageID == pageID ? zoomCanvas : nil
        guard let other, other.isLoaded else { return }
        if other === zoomCanvas { zoomContinuationStroke = nil }
        applyingDrawing {
            other.ink = canvas.ink
            other.strokeCount = nil
        }
    }

    /// The stroke just drawn, when the canvas holds exactly one more than `before`.
    private func addedStroke(on canvas: PageCanvasView, since before: PKDrawing?) -> PKStroke? {
        let strokes = canvas.ink.strokes
        guard let before, strokes.count == before.strokes.count + 1 else { return nil }
        return strokes.last
    }

    /// A loop big enough to be a deliberate circle round something, not a letter.
    private static func isRoomyLoop(_ outline: [CGPoint]) -> Bool {
        let box = ShapeRecognizer.bounds(of: outline)
        return hypot(box.width, box.height) >= 90
    }

    /// Draw and hold: the line, circle or figure a stroke that ended with the pen at rest looks like, judged as it was drawn.
    /// A big closed figure (triangle, rectangle, ellipse…) is tidied even without the hold,
    /// as in ZoomNotes; lines and open runs still ask for the hold, so underlining and
    /// handwriting are never straightened by surprise. The ⓘ disclosure can undo either.
    private func shape(of drawn: PKStroke?, on canvas: PageCanvasView, rest: TimeInterval?) -> (stroke: PKStroke, shape: SnappedShape)? {
        guard ShapeSnap.isEnabled, canvas.tool is PKInkingTool, !canvas.rulerIsOut, let drawn,
              let snapped = ShapeSnap.snapped(drawn) else { return nil }
        let defaults = UserDefaults.standard
        if case let .line(a, b) = snapped.shape, ShapeRecognizer.distance(a, b) > 18 {
            if defaults.bool(forKey: ZNDisclosureKeys.penAutoConnectShapes),
               let pageID = canvas.pageID, let i = document.index(of: pageID) {
                let page = document.pages[i]
                let layers = OwlLayers.layers(forPage: page, notebook: document.id)
                let shapes = page.items.filter { $0.shape != nil &&
                    !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers) }
                func nearest(_ point: CGPoint) -> (UUID, CGPoint)? {
                    var best: (UUID, CGPoint)?
                    var limit: CGFloat = 18 / max(canvas.pageZoom, 0.1)
                    for item in shapes {
                        let box = LassoObjects.box(of: item)
                        for spot in [CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.5, y: 1), CGPoint(x: 0, y: 0.5)] {
                            let candidate = box.point(spot)
                            let d = ShapeRecognizer.distance(point, candidate)
                            if d < limit { limit = d; best = (item.id, candidate) }
                        }
                    }
                    return best
                }
                if let first = nearest(a), let last = nearest(b), first.0 != last.0 {
                    let shape = SnappedShape.line(first.1, last.1)
                    if let stroke = ShapeGeometry.reshaped(snapped.stroke, as: shape) { return (stroke, shape) }
                }
            }
            if defaults.bool(forKey: ZNDisclosureKeys.penAutoStraightLine) { return snapped }
        }
        if case .arrow = snapped.shape, defaults.bool(forKey: ZNDisclosureKeys.penAutoArrowLine) { return snapped }
        let landed = snapped
        if (rest ?? 0) >= ShapeSnap.holdDuration { return landed }
        switch landed.shape {
        case .polygon, .ellipse:
            return Self.isRoomyLoop(PencilGestures.points(of: drawn)) ? landed : nil
        case .line, .arrow, .polyline:
            return nil
        }
    }

    /// A highlighter stroke drawn along a line of a PDF page's own text is laid over that line: straight, and as tall
    /// as the line. The text is read off the main thread. Returns whether it is being read; `otherwise` runs if there
    /// turns out to be no text under the stroke.
    private func snapHighlighter(on canvas: PageCanvasView, pageID: UUID, before: PKDrawing?, otherwise: @escaping () -> Void) -> Bool {
        guard PDFText.snapsHighlighter, (canvas.tool as? PKInkingTool)?.inkType == .marker, !canvas.rulerIsOut,
              let index = index(of: pageID), case .pdf(let file, let pdfIndex) = pages[index].background,
              let drawn = addedStroke(on: canvas, since: before) else { return false }
        let points = PencilGestures.points(of: drawn)
        guard PDFText.runsAlongALine(points) else { return false }
        let url = document.package.assetURL(file), size = pages[index].size
        Task { [weak self, weak canvas] in
            guard let self else { return }
            let line = await pdfText.line(under: points, file: url, index: pdfIndex, pageSize: size)
            guard let canvas, let line else { return otherwise() }
            // The snapped highlight takes the text line's height, not the
            // pen's width, but a fine pen's drawn ink is clear: its colour
            // comes from the pen.
            let ink = drawn.ink
            replaceLastStroke(drawn, with: TextHighlight.stroke(over: line, ink: ink, replacing: drawn), on: canvas, pageID: pageID,
                              actionName: String(localized: "Snap Highlighter"), announcement: String(localized: "Highlight laid over the text"))
        }
        return true
    }

    /// Puts a tidied stroke in place of the one just drawn, or takes it off, as an undo step of its own, so Undo gives
    /// the hand-drawn one back. For that it has to wait until the stroke's own undo group has closed, which happens at
    /// the end of this pass of the run loop. Nothing is done if the page has been written on since. `then` runs inside
    /// the step.
    private func replaceLastStroke(_ drawn: PKStroke, with tidied: PKStroke?, on canvas: PageCanvasView, pageID: UUID, actionName: String,
                                   announcement: String? = nil, then: (() -> Void)? = nil) {
        let count = canvas.ink.strokes.count, stamp = drawn.path.creationDate
        func apply(tries: Int) {
            var strokes = canvas.ink.strokes
            guard canvas.pageID == pageID, strokes.count == count, strokes.last?.path.creationDate == stamp else { return }
            guard document.undoManager.groupingLevel == 0 || tries == 0 else {
                return DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { apply(tries: tries - 1) }
            }
            if let tidied { strokes[count - 1] = tidied } else { strokes.removeLast() }
            let drawing = PKDrawing(strokes: strokes)
            applyingDrawing { canvas.ink = drawing }
            document.canvasDidChangeInk(pageID, to: drawing)
            mirrorInk(from: canvas, pageID: pageID)
            document.undoManager.setActionName(actionName)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if let announcement { LegacyAccessibility.Announcement(announcement).post() }
            then?()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { apply(tries: 5) }
    }

    /// Undoing the selection a held loop started goes back to writing, and redoing it selects again.
    private func registerSelection(inside outline: [CGPoint], from mode: EditorMode) {
        document.undoManager.registerUndo(withTarget: document) { [weak self] document in
            guard let self else { return }
            if session.mode == .selecting { session.enter(mode) }
            document.undoManager.registerUndo(withTarget: document) { [weak self] _ in
                guard let self else { return }
                session.selectInk(inside: outline)
                if session.mode == .selecting { registerSelection(inside: outline, from: mode) }
            }
        }
    }

    /// Keep Circle: the selection is let go and the loop that started it is straightened, as Draw and Hold would have
    /// done. Undo then gives the loop back as it was drawn.
    func keepHeldLoop() {
        guard let held = heldLoop else { return }
        heldLoop = nil
        guard document.undoManager.undoActionName == String(localized: "Circle to Select") else { return }
        document.undoManager.undo()
        guard let canvas = canvases[held.pageID], canvas.isLoaded, let loop = canvas.ink.strokes.last, loop.path.creationDate == held.stamp else { return }
        replaceLastStroke(loop, with: held.circle, on: canvas, pageID: held.pageID, actionName: String(localized: "Straighten Shape"),
                          announcement: String(localized: "Straightened: \(held.name)"))
    }

    /// Writing anywhere puts a selected picture down.
    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        BenchProbes.touchDown()
        hoverDot.isHidden = true
        (canvasView as? PageCanvasView)?.owner.erasedDuringRub = false
        let canvas = (canvasView as? PageCanvasView)?.owner
        for canvas in canvas?.both ?? [] { canvas.tileChecks = 0 }
        // Writing on puts the ⓘ disclosure away; the reading it offered stands.
        if session.shapeDisclosure != nil { session.shapeDisclosure = nil }
        if session.selection != nil { select(nil) }
        if !unreadWriting.isEmpty { typingTimer?.cancel() }
        guard let canvas, canvas === zoomCanvas else { return }
        session.onTouchDown?()
    }

    /// The Pencil lifted. A temporary eraser (double-tap) has done its one rub, so the pen that was in hand
    /// before it comes back; an eraser picked in the tray stays.
    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        guard canvasView.tool is PKEraserTool, let canvas = (canvasView as? PageCanvasView)?.owner,
              canvas.erasedDuringRub else { return }
        canvas.erasedDuringRub = false
        toolbox.finishEraserRub()
    }

    func canvasViewDidFinishRendering(_ canvasView: PKCanvasView) {
        guard let drawn = canvasView as? PageCanvasView else { return }
        let canvas = drawn.owner
        canvas.didFinishRendering(drawn)
        // The next try is put on once PencilKit is done with this callback: one put on from inside it is never reported drawn.
        if inkTrial?.rendering.remove(ObjectIdentifier(drawn)) != nil { DispatchQueue.main.async { [weak self] in self?.showTriedInk() } }
        // The first render after a drawing came while a landed stroke was drawn live can picture the strokes from before.
        if drawn.mayShowGoneInk, !drawn.awaitsRedraw { redrawTilesAtRest(of: drawn) }
        if drawn.tileChecks > 0 {
            drawn.tileChecks -= 1
            if drawn.hasBlankInkTile { redrawTilesAtRest(of: drawn) } else { drawn.tileChecks = 0 }
        }
        guard !firstInkReported, canvas.pageID == firstInkPage, canvas.isLoaded, !drawn.drawing.strokes.isEmpty else { return }
        reportFirstInk()
    }

    /// A lost tile is drawn again once the page is at rest: that gives the canvas two drawings, and with a touch down the first would cost the stroke being drawn.
    private func redrawTilesAtRest(of drawn: PageCanvasView) {
        drawn.awaitsRedraw = true
        tidyAtRest(drawn.owner)
    }

    private func reportFirstInk() {
        guard !firstInkReported else { return }
        firstInkReported = true
        if let openInterval { signposter.endInterval("Open to first ink", openInterval) }
        BenchProbes.readyForInk()
        #if DEBUG
        SaveInterruption.firstInkShown()
        #endif
        onFirstInk?(CACurrentMediaTime() - openedAt)
    }

    // MARK: InkObserver

    func document(_ document: NotebookDocument, didReplaceInkOf pageID: UUID) {
        if !isMovingInk, !inkSelection.isEmpty { inkWasReplaced(onPage: pageID) }
        guard let ink = document.loadedInk(pageID) else { return }
        replayPages[pageID] = nil
        if zoomWindow?.pageID == pageID, let zoomCanvas { showZoomInk(ink, in: zoomCanvas) }
        if let slot = slots[pageID], slot.card != nil { drawCard(in: slot) }
        guard let canvas = canvases[pageID] else { return }
        show(ink, in: canvas)
    }

    // MARK: Structure

    private func pagesDidChange() {
        let updated = document.pages
        let updatedKeys = updated.map(SlotKey.init), currentKeys = pages.map(SlotKey.init)
        let titles = LinkTitles(editorPages: updated, session: session)
        let renamed = titles != linkTitles
        linkTitles = titles
        guard updatedKeys == currentKeys else {
            if textSelection != nil { setTextSelection(nil) }
            relayout(updated, changed: Self.changedIDs(updatedKeys, currentKeys))
            refreshItems(all: renamed)
            refreshZoomWindow()
            return
        }
        pages = updated
        refreshItems(all: renamed)
        refreshZoomWindow()
    }

    // MARK: Pictures, stickers, text and links

    /// A linked notebook was renamed, deleted or brought back.
    func linksDidChange() {
        let titles = LinkTitles(editorPages: pages, session: session)
        guard titles != linkTitles else { return }
        linkTitles = titles
        mirrored = nil
        refreshItems(all: true)
        mirrorPresentation()
    }

    private func syncItems(in slot: PageSlotView) {
        // Master-layer objects stored on other pages show here too; they are display-only on
        // this page (hit-testing and selection use the page's own objects), and are edited
        // on the page that stores them.
        slot.displayedItems = OwlLayers.displayedItems(of: slot.page, masterItems: OwlLayers.masterItems(in: document.pages, notebook: document.id), notebook: document.id)
        slot.syncItems(assets: document.package.assetsDirectory, scale: bakedScale, links: linkTitles, lifted: session.liftedTapes) { [weak self, weak slot] itemID in
            guard let self, let slot, slot.page.items.contains(where: { $0.id == itemID }) else { return }
            self.activate(ItemSelection(pageID: slot.page.id, itemID: itemID))
        }
        let layers = OwlLayers.layers(forPage: slot.page, notebook: document.id)
        for view in slot.itemViews.values {
            guard slot.page.items.contains(where: { $0.id == view.item.id }),
                  !OwlLayerLogic.isProtected(tagged: view.item.raw["layer"]?.stringValue, in: layers) else {
                view.onActivate = nil
                view.onTick = nil
                view.isUserInteractionEnabled = false
                continue
            }
            guard view.item.text?.list == .check else { continue }
            view.onTick = { [weak self, weak slot] itemID, line in
                guard let self, let slot else { return false }
                return self.toggleCheck(ItemSelection(pageID: slot.page.id, itemID: itemID), line: line)
            }
        }
        if let typing, typing.pageID == slot.page.id { slot.itemViews[typing.itemID]?.isHidden = true }
        for id in liftedObjectIDs[slot.page.id] ?? [] { slot.itemViews[id]?.isHidden = true }
    }

    /// After any change to the pages: slots pick up their page's current items, and the selection follows its item.
    /// A page that moved or was renamed changes what the links to it say, so then every slot is gone over.
    func refreshItemViews() { refreshItems(all: true) }

    private func refreshItems(all: Bool = false) {
        let master = OwlLayers.masterItems(in: document.pages, notebook: document.id)
        for (id, slot) in slots {
            guard let index = index(of: id) else { continue }
            let page = pages[index]
            let changed = slot.page.extra["items"] != page.extra["items"]
                || slot.displayedItems != OwlLayers.displayedItems(of: page, masterItems: master, notebook: document.id)
            slot.page = page
            if let card = slot.card {
                if all { card.shownKey = nil }
                drawCard(in: slot)
            } else if changed || all {
                syncItems(in: slot)
            }
        }
        showSelection()
        if !objectSelection.isEmpty, !isMovingInk {
            let shown = boundLassoObjects.mapValues { Set($0.map(\.id)) }
            if objectSelection != shown { clearInkSelection() }
            else if !holdsInk { inkLasso?.showSelection(lassoBox()) }
        }
    }

    private func item(_ selection: ItemSelection) -> PageItem? {
        slots[selection.pageID]?.page.items.first { $0.id == selection.itemID }
    }

    /// What VoiceOver's double tap does: a link opens its page, tape lifts, anything else is picked up.
    private func layerAllowsSelection(_ selection: ItemSelection) -> Bool {
        guard let index = document.index(of: selection.pageID) else { return false }
        let page = document.pages[index]
        guard let value = session.draftItem(selection.itemID) ?? page.items.first(where: { $0.id == selection.itemID }) else { return false }
        return !OwlLayerLogic.isProtected(tagged: value.raw["layer"]?.stringValue,
                                          in: OwlLayers.layers(forPage: page, notebook: document.id))
    }

    private func activate(_ selection: ItemSelection) {
        guard layerAllowsSelection(selection) else { return }
        if let video = item(selection), video.isLocalVideo {
            noteLocalVideoAnchor(selection)
            session.openOwlLocalVideo?(video)
        } else if let childID = item(selection)?.subpageID {
            session.enterSubpage(childID, from: selection.pageID, entryID: selection.itemID)
        } else if item(selection)?.table != nil {
            select(selection)
            session.tableEditRequest = selection.itemID
        } else if let link = item(selection)?.tapLink {
            session.follow(link, from: selection.pageID, directoryItem: item(selection)?.raw["owlDirectoryHeading"]?.uuidValue)
        } else if item(selection)?.tape != nil {
            if replay == nil, !isSelectingInk { session.toggleTape(selection.itemID) }
        } else if !isLocked, !document.isReadOnly {
            select(selection)
        }
    }

    private func selectedItem() -> (slot: PageSlotView, item: PageItem)? {
        guard let selection = session.selection, layerAllowsSelection(selection), let slot = slots[selection.pageID],
              let item = session.draftItem(selection.itemID) ?? slot.page.items.first(where: { $0.id == selection.itemID }) else { return nil }
        return (slot, item)
    }

    func select(_ selection: ItemSelection?) {
        if let selection, !layerAllowsSelection(selection) { return }
        if selection != nil, hasLassoSelection { clearInkSelection() }
        if textView != nil, selection != typing { endTextEditing() }
        if cropView != nil, selection != session.selection { endCrop(keeping: true) }
        if session.selection != selection { session.selection = selection }
        showSelection()
        if let selection, item(selection)?.subpageID != nil, !UIAccessibility.isReduceMotionEnabled,
           let card = slots[selection.pageID]?.itemViews[selection.itemID] {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = card.layer.opacity * 0.45
            pulse.toValue = card.layer.opacity
            pulse.duration = 0.32
            card.layer.add(pulse, forKey: "subdocument.return")
        }
    }

    /// Puts the stitched outline round the selected item, or takes it away when the item or its page is gone.
    private func showSelection() {
        guard !isLocked, !document.isReadOnly, let (slot, item) = selectedItem() else {
            if textView != nil { endTextEditing() }
            endCrop(keeping: true)
            offerArrangeActions(on: nil)
            selectionView?.removeFromSuperview()
            selectionView = nil
            if session.selection != nil { session.selection = nil }
            return
        }
        let view = selectionView ?? ItemSelectionView(item: item, pageSize: slot.page.size)
        if view.superview !== slot {
            view.removeFromSuperview()
            slot.addSubview(view)
        }
        slot.bringSubviewToFront(view)
        view.pageSize = slot.page.size
        if let index = index(of: slot.page.id) { view.workspace = layout.localWorkspace(index) }
        view.scale = bakedScale
        view.covered = max(0, self.view.safeAreaInsets.top + Self.barsDepth - scrollView.contentInset.top - (slot.frame.minY - slot.bounds.minY))
        view.naturalAspect = { [weak slot, id = item.id] in slot?.itemViews[id]?.naturalAspect }
        if !view.isChanging { view.show(item) }
        view.alignMove = { [weak self, weak slot] item in
            guard let self, let slot, let frame = self.stackFrames[slot.page.id] else { return item }
            let bounds = LassoObjects.box(of: item).bounds.offsetBy(dx: frame.minX, dy: frame.minY)
            let pairs = OwlVideoItemPairs(slot.page.items)
            var excluded: Set<UUID> = [item.id]
            if let other = pairs.companion(of: item.id) { excluded.insert(other) }
            let correction = self.align(bounds, page: slot.page, frame: frame, excluding: excluded)
            var result = item
            result.center.x += correction.width
            result.center.y += correction.height
            return result
        }
        view.endMove = { [weak self] in self?.alignmentGuide.removeFromSuperlayer() }
        view.onChange = { [weak self] item, final in self?.selectedItemChanged(item, final: final) }
        view.onTap = { [weak self] point in self?.tappedSelection(at: point) }
        view.onLongPress = { [weak self, id = item.id] _ in
            guard let self else { return }
            NotificationCenter.default.post(name: OwlObjectLongPress.note, object: self.session,
                                            userInfo: [OwlObjectLongPress.itemIDKey: id])
        }
        view.onLayer = { [weak self] forward in self?.layer(forward: forward) ?? false }
        selectionView = view
        offerArrangeActions(on: slot.itemViews[item.id])
        if let cropView, cropView.item != item || cropView.superview !== slot { endCrop(keeping: false) }
        view.isHidden = cropView != nil
        if let cropView {
            cropView.scale = bakedScale
            slot.bringSubviewToFront(cropView)
        }
        layoutTextEditor()
    }

    /// The selected item offers VoiceOver the selection's actions, and the one selected before gives them up.
    private func offerArrangeActions(on itemView: PageItemView?) {
        guard itemView !== arrangedItemView else { return }
        arrangedItemView?.arrangeActions = []
        itemView?.arrangeActions = selectionView?.arrangeActions ?? []
        arrangedItemView = itemView
    }

    /// Bring Forward or Send Backward from VoiceOver; false when the item is already in front or at the back.
    private func layer(forward: Bool) -> Bool {
        guard let (slot, item) = selectedItem(), let index = slot.page.items.firstIndex(where: { $0.id == item.id }),
              slot.page.items.indices.contains(index + (forward ? 1 : -1)) else { return false }
        session.moveSelection(forward: forward)
        return true
    }

    // MARK: Cropping a picture

    func beginCrop() {
        guard cropView == nil, textView == nil, !isLocked, !document.isReadOnly, let (slot, item) = selectedItem(), item.assetFile != nil else { return }
        let view = ItemCropView(item: item, picture: slot.itemViews[item.id]?.shownPicture, assets: document.package.assetsDirectory, scale: bakedScale)
        view.onChange = { [weak self] crop in self?.session.crop = crop }
        slot.addSubview(view)
        slot.itemViews[item.id]?.isHidden = true
        selectionView?.isHidden = true
        cropView = view
        session.crop = view.crop
        UIAccessibility.post(notification: .layoutChanged, argument: view.accessibilityElements?.first)
    }

    /// Keeping the crop is one undo step, and is only made while the picture is as it was when cropping began.
    func endCrop(keeping: Bool) {
        guard let cropView else { return }
        let slot = cropView.superview as? PageSlotView, item = cropView.item, crop = cropView.crop
        self.cropView = nil
        cropView.removeFromSuperview()
        if session.crop != nil { session.crop = nil }
        slot?.itemViews[item.id]?.isHidden = false
        selectionView?.isHidden = false
        guard keeping, !document.isReadOnly, let slot, slot.page.items.contains(item), crop != (item.crop ?? PageItem.wholePicture) else { return }
        document.updateItems(onPage: slot.page.id, actionName: String(localized: "Crop")) { items in
            guard let current = items.first(where: { $0.id == item.id }) else { return }
            let cropped = current.cropped(to: crop)
            if cropped.source == OwlVideoItemPairs.markSource, cropped.assetFile != nil {
                OwlVideoItemPairs.rememberScreenshotWidth(cropped.size.width)
            }
            let replacements = OwlVideoItemPairs(items).arranging(cropped, in: items)
            OwlVideoItemPairs.apply(replacements, to: &items)
        }
    }

    func resetCrop() { cropView?.reset() }

    @objc private func cancelCrop() { endCrop(keeping: false) }
    @objc private func keepCrop() { endCrop(keeping: true) }

    private func selectedItemChanged(_ item: PageItem, final: Bool) {
        guard let selection = session.selection, let slot = slots[selection.pageID] else { return }
        if textView != nil, typing?.itemID == item.id {
            textGeometry = item
            layoutTextEditor()
            return
        }
        let current = slot.page.items
        let pairs = OwlVideoItemPairs(current)
        let replacements = pairs.arranging(item, in: current)
        // A cancelled gesture restores the original item and companion views
        // even when their tentative geometry had already been shown.
        let updates = replacements.isEmpty ? current.filter {
            $0.id == item.id || $0.id == pairs.companion(of: item.id)
        } : replacements
        for changed in updates {
            slot.itemViews[changed.id]?.update(changed, onDark: slot.page.isDark(night: night), links: linkTitles,
                                               lifted: session.liftedTapes.contains(changed.id))
            slot.itemViews[changed.id]?.layout(scale: bakedScale)
        }
        // Connectors bound to the moving object follow it live, before the
        // drag commits (E01: the arrow stays on the edge while it moves).
        let tentative = current.map { candidate in
            updates.first(where: { $0.id == candidate.id }) ?? candidate
        }
        for connector in OwlConnectorLayout.reconciled(tentative) where connector.connector != nil {
            slot.itemViews[connector.id]?.update(connector, onDark: slot.page.isDark(night: night), links: linkTitles,
                                                 lifted: session.liftedTapes.contains(connector.id),
                                                 notebook: document.id)
            slot.itemViews[connector.id]?.layout(scale: bakedScale)
        }
        // D06 移动图片实时重排： wrap-enabled text reflows round the
        // tentative geometry while the drag is still in hand.
        for candidate in tentative where candidate.text != nil && candidate.owlRich?.wrapEnabled == true {
            let exclusions = OwlTextWrap.exclusions(for: candidate, among: tentative)
            slot.itemViews[candidate.id]?.wrapExclusions = exclusions
        }
        selectionView?.show(item)
        guard final, !replacements.isEmpty else { return }
        if item.source == OwlVideoItemPairs.markSource, item.assetFile != nil,
           let prior = current.first(where: { $0.id == item.id }),
           abs(prior.size.width - item.size.width) > 0.5 || abs(prior.size.height - item.size.height) > 0.5 {
            OwlVideoItemPairs.rememberScreenshotWidth(item.size.width)
        }
        document.updateItems(onPage: selection.pageID, actionName: String(localized: "Arrange")) { items in
            OwlVideoItemPairs.apply(replacements, to: &items)
        }
    }

    /// The topmost thing under a point in the scroll view: tape first, since it lies over the rest.
    private func item(at point: CGPoint, tapeOnly: Bool = false) -> ItemSelection? {
        guard bakedScale > 0 else { return nil }
        // Topmost slot first, as the workspaces overlap: an item above its paper shows over the page
        // before, and an item under a later paper is out of sight and not to be picked through it.
        let stack = contentView.convert(point, from: scrollView)
        let stackPoint = CGPoint(x: stack.x / bakedScale, y: stack.y / bakedScale)
        let covering = layout.alone == nil ? layout.frames.firstIndex { $0.contains(stackPoint) } : nil
        for index in pages.indices.reversed() {
            guard pages[index].hasItems, let slot = slots[pages[index].id], slot.card == nil else { continue }
            if let covering, covering > index { continue }
            let local = slot.convert(point, from: scrollView)
            guard slot.bounds.contains(local) else { continue }
            let onPage = CGPoint(x: local.x / bakedScale, y: local.y / bakedScale)
            let layers = OwlLayers.layers(forPage: slot.page, notebook: document.id)
            let own = Set(slot.page.items.map(\.id))
            let items = slot.displayedItems.filter {
                own.contains($0.id) && !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)
            }
            let hit = items.last { $0.isOverInk && $0.contains(onPage, slop: tapeOnly ? 0 : 6) }
                ?? (tapeOnly ? nil : items.last {
                    $0.content != .unknown && $0.contains(onPage, slop: 6)
                })
            if let hit { return ItemSelection(pageID: slot.page.id, itemID: hit.id) }
        }
        return nil
    }

    // MARK: Study tape

    /// A tap on tape, with a finger or the Pencil, lifts it or puts it back. Nothing is saved: lifting is for looking.
    @objc private func tappedTape(_ gesture: UITapGestureRecognizer) {
        guard let hit = item(at: gesture.location(in: scrollView), tapeOnly: true) else { return }
        session.toggleTape(hit.itemID)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if session.isPlacingText || textView != nil {
            if gestureRecognizer === tapeTap || gestureRecognizer === itemHold || gestureRecognizer === shapePan { return false }
        }
        if gestureRecognizer === shapePan { return !isLocked && !document.isReadOnly && toolbox.pen != nil && currentLayerWritable }
        if gestureRecognizer === lassoPan { return !holdsInk }
        if gestureRecognizer === heldScroll { return lassoMoveOrigin != nil }
        // A hand that rests on the caught ink while the Pencil works is not a finger come to move it, or to shape it.
        if gestureRecognizer === lassoDrag { return !holdsInk && !strokeHold.pencilIsNear() }
        if gestureRecognizer === inkGrip { return !holdsInk && !scrollView.isZooming && !(inkGripIsFinger && !fingersDraw && strokeHold.pencilIsNear()) }
        if gestureRecognizer === checkTap { return typedCheckbox(at: gestureRecognizer.location(in: textView)) != nil }
        if gestureRecognizer === itemDoubleTap {
            // Double-tapping an object edits or opens it; bare paper belongs to
            // FingerTap.doubleTap (#30) and never pops the text keyboard.
            return textView == nil && item(at: gestureRecognizer.location(in: scrollView)) != nil
        }
        if gestureRecognizer === twoFingerDoubleTap {
            return false
        }
        if let tap = fingerTaps.first(where: { $0.recognizer === gestureRecognizer })?.tap { return allowsFingerTap(tap, gestureRecognizer) }
        guard gestureRecognizer === tapeTap else { return true }
        return replay == nil && !isSelectingInk && textOverlay == nil && !isOnSelection(gestureRecognizer) && !isOnCaughtInk(gestureRecognizer)
            && item(at: gestureRecognizer.location(in: scrollView), tapeOnly: true) != nil
    }

    func tapesDidChange() {
        for slot in slots.values where slot.displayedItems.contains(where: \.isOverInk) { slot.showLifted(session.liftedTapes, links: linkTitles) }
        mirrored = nil
        mirrorPresentation()
    }

    private func isOnSelection(_ gesture: UIGestureRecognizer) -> Bool {
        guard let selectionView else { return false }
        return selectionView.point(inside: gesture.location(in: selectionView), with: nil)
    }

    /// A finger tap opens a link or picks up a picture when fingers don't draw; any tap elsewhere puts the selected one down.
    /// While presenting nothing is drawn, so a tap on a link always opens it.
    @objc private func tappedPage(_ gesture: UITapGestureRecognizer) {
        if let textView {
            // A tap elsewhere on the paper isn't a commit or another box.
            if !textView.isFirstResponder, !isModalShowing { textView.becomeFirstResponder() }
            return
        }
        if session.isPlacingText {
            guard !isLocked, bakedScale > 0 else { return }
            for slot in slots.values {
                let point = gesture.location(in: slot)
                guard slot.bounds.contains(point) else { continue }
                session.placeText(onPage: slot.page.id, at: CGPoint(x: point.x / bakedScale, y: point.y / bakedScale))
                return
            }
            return
        }
        guard !isOnSelection(gesture), !isFinding, cropView == nil else { return }
        if replay != nil { return seekReplay(to: gesture.location(in: scrollView)) }
        if isSelectingInk || textOverlay != nil || isOnCaughtInk(gesture) { return }
        let browseTap = UserDefaults.standard.object(forKey: "owlLinkBrowseTap") as? Bool ?? true
        let penFollow = UserDefaults.standard.bool(forKey: "owlLinkPenFollow")
        let allowLinkTap = isPresenting || (!fingersDraw ? browseTap : penFollow)
        let hit = isPresenting || !fingersDraw || penFollow ? item(at: gesture.location(in: scrollView)) : nil
        if let hit, item(hit)?.tape != nil { return }
        // F 浏览点按播放此处： presenting/focus taps on an anchored object
        // play from its bound time.
        if let hit, isPresenting || session.mode == .focus, let anchored = item(hit),
           session.playTimeAnchor?(anchored, hit.pageID) == true { return }
        if let hit, (!fingersDraw || isPresenting), let video = item(hit), video.isLocalVideo {
            noteLocalVideoAnchor(hit)
            session.openOwlLocalVideo?(video)
            return
        }
        if let hit, allowLinkTap, hit != session.selection, let link = item(hit)?.tapLink {
            session.owlLinkReturnStack.push(hit.pageID)
            return session.follow(link, from: hit.pageID, directoryItem: item(hit)?.raw["owlDirectoryHeading"]?.uuidValue)
        }
        if fingersDraw && !isPresenting { return }
        if let hit, let target = item(hit)?.subpageID {
            return session.enterSubpage(target, from: hit.pageID, entryID: hit.itemID)
        }
        if let hit, let line = checklistLine(hit, at: gesture.location(in: scrollView)) { toggleCheck(hit, line: line); return }
        guard !isPresenting, !document.isReadOnly else { return }
        if hit != nil || session.selection != nil { select(hit) }
    }

    /// Double-tap: a sub-page preview drills in, a table opens its editor, a text box is
    /// edited, a link is followed, and any other object gets a text box over it.
    /// Bare paper does nothing here; the finger double-tap action keeps it.
    @objc private func doubleTappedPage(_ gesture: UITapGestureRecognizer) {
        guard textView == nil, !isSelectingInk, textOverlay == nil, cropView == nil,
              session.mode == .writing || session.mode == .focus || session.mode == .presenting else { return }
        guard let hit = item(at: gesture.location(in: scrollView)), let found = item(hit) else { return }
        // C08 连接线编辑： double-tapping a connector drops a routing
        // point where the tap fell along the line.
        if let spec = found.connector, !document.isReadOnly {
            select(hit)
            let point = pagePoint(gesture, onPage: hit.pageID)
            let axis = CGPoint(x: spec.freeEnd.x - spec.freeStart.x, y: spec.freeEnd.y - spec.freeStart.y)
            let length = max(hypot(axis.x, axis.y), 1)
            let along = ((point.x - spec.freeStart.x) * axis.x + (point.y - spec.freeStart.y) * axis.y) / (length * length)
            let offset = (-(point.x - spec.freeStart.x) * axis.y + (point.y - spec.freeStart.y) * axis.x) / length
            session.updateSelectedConnector {
                $0.waypoints.append(CGPoint(x: min(max(along, 0.02), 0.98), y: offset))
                $0.waypoints.sort { $0.x < $1.x }
            }
            session.owlNotice(String(localized: "已在双击处加绕行点，长按连接线删最近的绕行点"))
            return
        }
        if let childID = found.subpageID {
            return session.enterSubpage(childID, from: hit.pageID, entryID: hit.itemID)
        }
        if found.table != nil {
            guard !document.isReadOnly else { return }
            select(hit)
            // The table panel hangs beside the double-tap, in window points.
            PanelTrigger.frame = CGRect(origin: gesture.location(in: nil), size: CGSize(width: 1, height: 1))
            session.tableEditRequest = hit.itemID
            return
        }
        if found.text != nil {
            guard !document.isReadOnly else { return }
            select(hit)
            editText()
            return
        }
        if let link = found.tapLink {
            return session.follow(link, from: hit.pageID, directoryItem: item(hit)?.raw["owlDirectoryHeading"]?.uuidValue)
        }
        guard !document.isReadOnly, found.tape == nil else { return }
        session.beginTextOver(found, onPage: hit.pageID)
    }

    /// The line of a checklist whose box is under a point in the scroll view.
    private func checklistLine(_ selection: ItemSelection, at point: CGPoint) -> Int? {
        guard !isLocked, !document.isReadOnly, bakedScale > 0, let slot = slots[selection.pageID], let item = item(selection),
              let box = item.text, box.list == .check else { return nil }
        let local = slot.convert(point, from: scrollView)
        let dx = local.x / bakedScale - item.center.x, dy = local.y / bakedScale - item.center.y
        let x = dx * cos(-item.rotation) - dy * sin(-item.rotation), y = dx * sin(-item.rotation) + dy * cos(-item.rotation)
        return box.checkbox(at: CGPoint(x: x + item.size.width / 2, y: y + item.size.height / 2), width: item.size.width)
    }

    /// Ticks a line of a checklist, or takes its tick off, as one undo step. A box ticked by hand is no longer a printed agenda.
    @discardableResult
    private func toggleCheck(_ selection: ItemSelection, line: Int) -> Bool {
        guard !isLocked, !document.isReadOnly, let box = item(selection)?.text else { return false }
        let ticking = !box.checked.contains(line)
        document.updateItems(onPage: selection.pageID, actionName: ticking ? String(localized: "Tick") : String(localized: "Untick")) { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }), var box = items[index].text else { return }
            box.toggleCheck(line: line)
            items[index].content = .text(box)
            items[index].raw["agenda"] = nil
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        return true
    }

    /// A tap on the box that is picked up ticks a line of its checklist, or starts typing in it.
    private func tappedSelection(at point: CGPoint) {
        if let selection = session.selection, let child = item(selection)?.subpageID {
            return session.enterSubpage(child, from: selection.pageID, entryID: selection.itemID)
        }
        if let selection = session.selection, let item = item(selection), item.isLocalVideo {
            noteLocalVideoAnchor(selection)
            session.openOwlLocalVideo?(item)
            return
        }
        if let selection = session.selection, let item = item(selection), item.text?.list == .check,
           let line = item.text?.checkbox(at: point, width: item.size.width) {
            toggleCheck(selection, line: line)
            return
        }
        editText()
    }

    /// F 就地播放： remember the cover's window frame so the inline
    /// player anchors on the cover itself.
    private func noteLocalVideoAnchor(_ hit: ItemSelection) {
        guard let slot = slots[hit.pageID], let view = slot.itemViews[hit.itemID] else { return }
        session.owlLocalVideoAnchorRect = view.convert(view.bounds, to: nil)
    }

    /// Touch and hold picks one up with a finger or the Pencil, and drops the dot the hold would have drawn.
    @objc private func heldPage(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, textView == nil, !isLocked, !document.isReadOnly,
              !isOnSelection(gesture), !isOnCaughtInk(gesture), cropView == nil else { return }
        guard let hit = item(at: gesture.location(in: scrollView)) else {
            // F 长按空白： set where the next screenshot/time chip drops,
            // alongside the paste card when the clipboard has something.
            if bakedScale > 0, let owner = layout.ownerIndex(at: stackPoint(gesture)),
               pages.indices.contains(owner) {
                let pageID = pages[owner].id
                session.setNextDropPoint?(pageID, pagePoint(gesture, onPage: pageID))
            }
            return offerPaste(gesture)
        }
        dropDot(onPage: hit.pageID)
        select(hit)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // C08: long-pressing a selected connector deletes its nearest
        // routing point.
        if let found = item(hit), let spec = found.connector, !spec.waypoints.isEmpty {
            let point = pagePoint(gesture, onPage: hit.pageID)
            let axis = CGPoint(x: spec.freeEnd.x - spec.freeStart.x, y: spec.freeEnd.y - spec.freeStart.y)
            let length = max(hypot(axis.x, axis.y), 1)
            let along = ((point.x - spec.freeStart.x) * axis.x + (point.y - spec.freeStart.y) * axis.y) / (length * length)
            if let nearest = spec.waypoints.indices.min(by: {
                abs(spec.waypoints[$0].x - along) < abs(spec.waypoints[$1].x - along)
            }) {
                session.removeConnectorWaypoint(at: nearest)
                session.owlNotice(String(localized: "已删最近的绕行点"))
                return
            }
        }
        // F 书写长按播放此处： the object stays selected; its bound time plays.
        if let anchored = item(hit) {
            _ = session.playTimeAnchor?(anchored, hit.pageID)
        }
    }

    private func dropDot(onPage id: UUID) {
        for canvas in canvases[id]?.both ?? [] where canvas.drawingGestureRecognizer.isEnabled {
            canvas.drawingGestureRecognizer.isEnabled = false
            canvas.drawingGestureRecognizer.isEnabled = true
        }
    }

    /// A finger held on bare paper opens the card that pastes the clipboard's ink or picture there. The Pencil and a pointer, which write, don't.
    private func offerPaste(_ gesture: UILongPressGestureRecognizer) {
        guard itemHoldIsFinger, textView == nil, bakedScale > 0 else { return }
        let point = stackPoint(gesture)
        guard let owner = layout.ownerIndex(at: point), pages.indices.contains(owner) else { return }
        let id = pages[owner].id
        let ink = InkClipboard.hasInk
        let picture = !ink && InkClipboard.pasteboard.hasImages
        let editable = session.owlHasObjectClipboard
        let hasClips = !OwlClipLibrary.shared.index.cards.isEmpty
        guard (ink && pasteTarget(at: point)?.pageID == id) || picture || editable || hasClips else { return }
        dropDot(onPage: id)
        for canvas in canvases[id]?.both ?? [] { LoneFingerHoldGuard.cancelHolds(in: canvas) }
        if lassoTap.isEnabled {
            lassoTap.isEnabled = false
            lassoTap.isEnabled = true
        }
        session.inkMenu = InkMenu(rect: CGRect(origin: gesture.location(in: view), size: .zero),
                                  pastePoint: point, picture: picture,
                                  clipDrop: OwlClipDrop(pageID: id, point: pagePoint(gesture, onPage: id)))
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: Typing in a text box

    /// Puts a text view over the selected text box. The page keeps the old text until typing ends.
    func editText() {
        guard textView == nil, !isLocked, !document.isReadOnly, let selection = session.selection,
              let (slot, item) = selectedItem(), let box = item.text else { return }
        let view = UITextView()
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.text = box.string
        view.delegate = self
        view.accessibilityIdentifier = "page.text.editor"
        view.accessibilityLabel = String(localized: "Text box")
        checkTap.delegate = self
        checkTap.cancelsTouchesInView = false
        checkTap.delaysTouchesEnded = false
        view.addGestureRecognizer(checkTap)
        slot.addSubview(view)
        textView = view
        typing = selection
        textGeometry = nil
        typed = box
        typedTicks = [(box.string, box.checked)]
        let markers = TextMarkersView()
        slot.insertSubview(markers, belowSubview: view)
        typingMarkers = markers
        slot.itemViews[item.id]?.isHidden = true
        selectionView?.isEditing = true
        session.isEditingText = true
        textInputDidChange()
        layoutTextEditor()
        view.becomeFirstResponder()
        // D05 光标恢复： reopening a box whose draft matches puts the
        // caret/selection back where it was left.
        if let draft = OwlTextDraftStore.load(notebook: document.id, item: item.id),
           draft.string == box.string,
           draft.cursorLocation + draft.cursorLength <= (box.string as NSString).length {
            view.selectedRange = NSRange(location: draft.cursorLocation, length: draft.cursorLength)
        } else {
            view.selectedRange = NSRange(location: (view.text as NSString).length, length: 0)
        }
        session.owlTextSelectionRange = view.selectedRange
        revealTextEditor()
    }

    /// The box as it would be saved now: what has been typed, as tall as that needs.
    private func liveTextItem() -> (slot: PageSlotView, item: PageItem)? {
        guard let textView, let (slot, item) = selectedItem(), var box = item.text else { return nil }
        box.string = textView.text
        box.checked = typed?.checked ?? box.checked
        var live = item
        if let geometry = textGeometry {
            live.center = geometry.center
            live.size = geometry.size
            live.minimumTextHeight = geometry.minimumTextHeight
        }
        live.content = .text(box)
        return (slot, live.fittedToText(typed: true))
    }

    private func layoutTextEditor() {
        guard let textView, let (slot, item) = liveTextItem(), let box = item.text else { return }
        let onDark = slot.page.isDark(night: night)
        styleTextEditor(textView, box: box, onDark: onDark)
        textView.placeTurned(bounds: CGRect(x: 0, y: 0, width: item.size.width * bakedScale, height: item.size.height * bakedScale),
                             center: CGPoint(x: item.center.x * bakedScale, y: item.center.y * bakedScale),
                             transform: CGAffineTransform(rotationAngle: item.rotation))
        selectionView?.show(item)
        slot.bringSubviewToFront(textView)
        textView.accessibilityCustomActions = box.list == .check ? typedTickActions(box) : nil
        if let typingMarkers {
            typingMarkers.placeTurned(bounds: textView.bounds, center: textView.center, transform: textView.transform)
            typingMarkers.show(box.list == nil ? nil : box, onDark: onDark, scale: bakedScale)
            slot.insertSubview(typingMarkers, belowSubview: textView)
        }
        // Its hit test passes ordinary text touches through; only its resize handles sit above the editor.
        if let selectionView { slot.bringSubviewToFront(selectionView) }
        noteTextToolbar()
    }

    /// Sets the words being typed as they are drawn on the page. Not while a word is still being composed, which a
    /// change of style would end.
    private func styleTextEditor(_ textView: UITextView, box: TextBox, onDark: Bool) {
        guard textView.markedTextRange == nil else { return }
        let styled = box.editingText(scale: bakedScale, onDark: onDark), storage = textView.textStorage
        guard storage.string == styled.string, !storage.isEqual(to: styled) || storage.length == 0 else { return }
        let selection = textView.selectedRange
        storage.beginEditing()
        styled.enumerateAttributes(in: NSRange(location: 0, length: styled.length)) { attributes, range, _ in
            storage.setAttributes(attributes, range: range)
        }
        storage.endEditing()
        if textView.selectedRange != selection, NSMaxRange(selection) <= storage.length { textView.selectedRange = selection }
        let caret = textView.selectedRange.location, text = storage.string as NSString
        textView.typingAttributes = caret > 0 && caret <= text.length && text.character(at: caret - 1) != 10
            ? storage.attributes(at: caret - 1, effectiveRange: nil) : box.typingAttributes(scale: bakedScale, onDark: onDark)
    }

    /// An edit across several ranges is left to the text view; its ticks are worked out from before and after.
    func textView(_ textView: UITextView, shouldChangeTextInRanges ranges: [NSValue], replacementText text: String) -> Bool {
        guard ranges.count == 1, let range = ranges.first?.rangeValue else {
            pendingEdit = nil
            return true
        }
        return self.textView(textView, shouldChangeTextIn: range, replacementText: text)
    }

    /// Notes each edit so ticks follow their lines exactly. Pasted line breaks of any kind come in as returns.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        let current = (textView.text ?? "") as NSString
        let undoing = textView.undoManager?.isUndoing == true || textView.undoManager?.isRedoing == true
        let breaks = !undoing && textView.markedTextRange == nil && text.unicodeScalars.contains { $0 == "\r" || $0 == "\u{2029}" }
        let clean = breaks ? text.replacingOccurrences(of: "\\r\\n?|\\u2029", with: "\n", options: .regularExpression) : text
        let known = NSMaxRange(range) <= current.length && typed.map { current.isEqual(to: $0.string) } == true
        pendingEdit = known ? (range: range, text: clean, result: current.replacingCharacters(in: range, with: clean)) : nil
        guard breaks, let start = textView.position(from: textView.beginningOfDocument, offset: range.location),
              let end = textView.position(from: start, offset: range.length), let span = textView.textRange(from: start, to: end) else { return true }
        textView.replace(span, withText: clean)
        if let typed, !((textView.text ?? "") as NSString).isEqual(to: typed.string) { textViewDidChange(textView) }
        pendingEdit = nil
        return false
    }

    func textViewDidChange(_ textView: UITextView) {
        let text = textView.text ?? ""
        let undoing = textView.undoManager?.isUndoing == true || textView.undoManager?.isRedoing == true
        if undoing, let ticks = typedTicks.last(where: { $0.text == text })?.ticks {
            typed?.string = text
            typed?.checked = ticks
        } else if let edit = pendingEdit, (text as NSString).isEqual(to: edit.result) {
            typed?.replaceCharacters(in: edit.range, with: edit.text)
        } else {
            typed?.carryChecks(to: text)
        }
        pendingEdit = nil
        if let typed {
            typedTicks.append((typed.string, typed.checked))
            if typedTicks.count > 200 { typedTicks.removeFirst() }
        }
        layoutTextEditor()
        revealTextEditor()
        noteTextDraft(textView)
    }

    /// D05 选区范围报告 + 草稿/光标保存， on every selection move.
    func textViewDidChangeSelection(_ textView: UITextView) {
        session.owlTextSelectionRange = textView.selectedRange
        noteTextDraft(textView)
    }

    private func noteTextDraft(_ textView: UITextView) {
        guard let typing else { return }
        OwlTextDraftStore.save(
            OwlTextDraftStore.Draft(string: textView.text ?? "", richJSON: nil,
                                    cursorLocation: textView.selectedRange.location,
                                    cursorLength: textView.selectedRange.length),
            notebook: document.id, item: typing.itemID)
    }

    /// D07 公式插入点： insert at the caret, replacing the selection.
    @discardableResult
    func insertTextAtCursor(_ text: String) -> Bool {
        guard let textView, session.isEditingText else { return false }
        let range = textView.selectedRange
        guard let selected = textView.selectedTextRange else { return false }
        textView.replace(selected, withText: text)
        textView.selectedRange = NSRange(location: range.location + (text as NSString).length, length: 0)
        if typed?.string != textView.text { textViewDidChange(textView) }
        return true
    }

    /// D05 取消： discard the live editor; nothing typed is committed and
    /// the draft (with its cursor) is cleared. A following finishText
    /// from the strip then naturally does nothing.
    func cancelTextEditing() {
        guard textView != nil else { return }
        if let typing {
            OwlTextDraftStore.clear(notebook: document.id, item: typing.itemID)
        }
        let wasDraft = typing.map { session.draftItem($0.itemID) != nil } ?? false
        discardTextEditor()
        session.clearTextDraft()
        session.owlTextSelectionRange = nil
        if wasDraft { select(nil) }
    }

    @objc private func textCancelRequested() { cancelTextEditing() }

    /// The line of the checklist being typed in whose box is at a point in its text view. Its words start where the box's
    /// room ends, so a tap on them only places the caret.
    private func typedCheckbox(at point: CGPoint) -> Int? {
        guard bakedScale > 0, let (_, item) = liveTextItem(), let box = item.text, box.list == .check else { return nil }
        return box.checkbox(at: CGPoint(x: point.x / bakedScale, y: point.y / bakedScale), width: item.size.width, reach: 0, typed: true)
    }

    /// Only a touch on a box of the checklist being typed in is a tick; every other touch is the text view's.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === fingerTool {
            guard let mode = fingerMode, mode != .pan, mode == .pointer || paperEditable else { return false }
            return !scrollView.isZooming && touch.majorRadius < 28 && !strokeHold.pencilIsNear()
        }
        if touch.type == .pencil {
            let defaults = UserDefaults.standard
            if [lassoPan, lassoDrag, lassoTap, inkGrip].contains(where: { $0 === gestureRecognizer }),
               !defaults.bool(forKey: ZNPencilQuickKeys.useInSelect, default: true) { return false }
            if gestureRecognizer === shapePan && !defaults.bool(forKey: ZNPencilQuickKeys.useInShape, default: true) { return false }
            if session.isPlacingText && !defaults.bool(forKey: ZNPencilQuickKeys.useInText, default: true) { return false }
            if gestureRecognizer === itemDoubleTap {
                guard let hit = item(at: touch.location(in: scrollView)), let found = item(hit) else { return false }
                if found.table != nil { return defaults.bool(forKey: ZNPencilQuickKeys.useInTable, default: true) }
                return found.text != nil && defaults.bool(forKey: ZNPencilQuickKeys.useInText, default: true)
            }
        }
        if gestureRecognizer === lassoPan || gestureRecognizer === lassoDrag { return lassoTakes(touch, for: gestureRecognizer) }
        if gestureRecognizer === inkGrip || gestureRecognizer === lassoTap {
            // A touch on a handle is the handle's alone, and a tap there does nothing.
            let onHandle = !holdsInk && !scrollView.isZooming && isOnInkHandle(touch)
            if gestureRecognizer === inkGrip { inkGripIsFinger = touch.type != .pencil }
            if onHandle != (gestureRecognizer === inkGrip) { return false }
        }
        if gestureRecognizer === lassoTap { lassoTapDraws = touch.type == .pencil || fingersDraw }
        if gestureRecognizer === itemHold { itemHoldIsFinger = touch.type == .direct }
        // Only fingers that land while ink is held, and only once the scroll view can no longer scroll for them.
        if gestureRecognizer === heldScroll { return lassoMoveOrigin != nil && scrollView.panGestureRecognizer.state == .failed }
        return gestureRecognizer !== checkTap || typedCheckbox(at: touch.location(in: textView)) != nil
    }

    @objc private func tappedTypedCheckbox(_ gesture: UITapGestureRecognizer) {
        guard let line = typedCheckbox(at: gesture.location(in: textView)) else { return }
        tickTyped(line: line)
    }

    /// Ticks a line of the checklist being typed in, or takes its tick off. It is saved with what was typed.
    @discardableResult
    private func tickTyped(line: Int) -> Bool {
        guard textView != nil, !isLocked, !document.isReadOnly, liveTextItem()?.item.text?.list == .check, var box = typed else { return false }
        box.toggleCheck(line: line)
        typed = box
        typedTicks = [(box.string, box.checked)]
        layoutTextEditor()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        return true
    }

    /// VoiceOver's Tick and Untick for each item of the checklist being typed in, as the box offers them on the page.
    private func typedTickActions(_ box: TextBox) -> [UIAccessibilityCustomAction] {
        box.lines.enumerated().filter { TextBox.isItem($0.element) }.map { line, text in
            let name = box.checked.contains(line) ? String(localized: "Untick \(text)") : String(localized: "Tick \(text)")
            return UIAccessibilityCustomAction(name: name) { [weak self] _ in self?.tickTyped(line: line) ?? false }
        }
    }

    @objc private func finishTyping() { endTextEditing() }
    func finishText() { endTextEditing() }
    func refreshTextEditor() { layoutTextEditor() }

    /// Saves what was typed as one undo step, a new box's Add included. A box left empty is taken off the page.
    private func endTextEditing() {
        guard let editor = textView, let typing else { return }
        let isNew = session.draftItem(typing.itemID) != nil
        let stored = draftOrStoredText(typing)
        var final = liveTextItem()?.item ?? stored
        if let item = final, var box = item.text {
            box.string = editor.text ?? ""
            box.checked = typed?.checked ?? box.checked
            final?.content = .text(box)
            if box != stored?.text { final?.raw["agenda"] = nil }
        }
        discardTextEditor()
        session.clearTextDraft()
        session.owlTextSelectionRange = nil
        if !isModalShowing, keepsAnchor { anchor.becomeFirstResponder() }
        if let final, let words = final.text?.string, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            document.updateItems(onPage: typing.pageID, actionName: isNew ? EditorSession.addTextAction : String(localized: "Edit Text")) { items in
                if let index = items.firstIndex(where: { $0.id == typing.itemID }) { items[index] = final.fittedToText() }
                else if isNew { items.append(final.fittedToText()) }
            }
            // F: text first landing on the page joins the recording timeline.
            if isNew { session.recorder.stamp(itemIDs: [typing.itemID], pageID: typing.pageID) }
        } else {
            if !isNew {
                document.updateItems(onPage: typing.pageID, actionName: String(localized: "Delete")) { $0.removeAll { $0.id == typing.itemID } }
            }
            if session.selection == typing { select(nil) }
        }
    }

    private func draftOrStoredText(_ selection: ItemSelection) -> PageItem? {
        session.draftItem(selection.itemID)
            ?? document.pages.first(where: { $0.id == selection.pageID })?.items.first(where: { $0.id == selection.itemID })
    }

    private func discardTextEditor() {
        guard let textView else { return }
        self.textView = nil
        textView.delegate = nil
        textView.removeGestureRecognizer(checkTap)
        textView.removeFromSuperview()
        typingMarkers?.removeFromSuperview()
        typingMarkers = nil
        if let typing { slots[typing.pageID]?.itemViews[typing.itemID]?.isHidden = false }
        typing = nil
        session.textToolbar.move(box: nil, keyboardTop: nil)
        textGeometry = nil
        typed = nil
        pendingEdit = nil
        typedTicks = []
        selectionView?.isEditing = false
        // The outline was round the box as the editor held it, and a formula is typed taller or shorter than it is set.
        if let item = selectedItem()?.item { selectionView?.show(item) }
        if session.isEditingText { session.isEditingText = false }
        textInputDidChange()
    }

    @objc private func keyboardChanged(_ note: Notification) {
        guard let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue, let window = view.window else { return }
        let covered = view.convert(frame, from: window.screen.coordinateSpace).intersection(view.bounds)
        keyboardOverlap = covered.isNull ? 0 : max(0, view.bounds.maxY - covered.minY)
        if isFinding { updateInsets() }
        guard textView != nil else { return }
        updateInsets()
        revealTextEditor()
        noteTextToolbar()
    }

    /// The bar now sits on the page side of the editor, not on the keyboard.
    private var typingObscured: CGFloat { keyboardOverlap }

    private func noteTextToolbar() {
        guard let textView, textView.window != nil else { return }
        let frame = textView.convert(textView.bounds, to: nil)
        let foot: CGFloat? = keyboardOverlap > 0
            ? view.convert(CGPoint(x: view.bounds.minX, y: view.bounds.maxY - keyboardOverlap), to: nil).y
            : nil
        session.textToolbar.move(box: frame, keyboardTop: foot)
    }

    /// Shows the box being typed in, or the line the caret is on where the box is too tall to show whole.
    private func revealTextEditor() {
        guard let textView, let slot = textView.superview else { return }
        var rect = scrollView.convert(textView.frame, from: slot)
        let inset = scrollView.contentInset, margin: CGFloat = 24
        if rect.height + margin * 2 > scrollView.bounds.height - inset.top - inset.bottom, let caret = textView.selectedTextRange?.end {
            rect = scrollView.convert(textView.caretRect(for: caret), from: textView)
        }
        let above = max(margin, TypeStrip.height + 20)
        let clearance = CGRect(x: rect.minX, y: rect.minY - above, width: rect.width, height: rect.height + above + margin)
        scrollView.scrollRectToVisible(clearance, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    // MARK: Dropping and pasting pictures

    /// Whether the pages take ink and pictures now: not while the notebook is read-only or the pages are locked.
    private var canDraw: Bool {
        paperEditable && currentLayerWritable
    }

    private var paperEditable: Bool {
        !document.isReadOnly && !isLocked && !session.isPlacingText && textView == nil
    }

    private func canErase(on canvas: PageCanvasView) -> Bool {
        guard paperEditable, let id = canvas.pageID, let i = document.index(of: id) else { return false }
        let page = document.pages[i], layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let restriction = toolbox.eraser.onlyCurrentLayer
            ? OwlLayers.currentID(notebook: document.id, layers: layers, page: page) : nil
        return OwlLayerLogic.canErase(in: layers, restrictedTo: restriction)
    }

    private func acceptsInk(_ canvas: PageCanvasView) -> Bool {
        guard let id = canvas.pageID, let index = document.index(of: id) else { return false }
        let page = document.pages[index], layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let current = OwlLayers.currentID(notebook: document.id, layers: layers, page: page)
        let target = OwlLayerLogic.assigned(name: toolbox.pen?.assignedLayerName, legacy: toolbox.pen?.assignedLayerID, in: layers)
        return OwlLayerLogic.inkTarget(assignedLayerID: target?.locked == false ? target?.id : nil, currentID: current, in: layers) != nil
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        canDraw && session.canLoadObjects(ofClass: UIImage.self)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: canDraw ? .copy : .forbidden)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        let local = contentView.convert(session.location(in: view), from: view)
        guard effectiveScale > 0, let index = layout.ownerIndex(at: CGPoint(x: local.x / bakedScale, y: local.y / bakedScale)) else { return }
        let frame = layout.frames[index]
        // Dropped on a whiteboard's card, a picture goes to the middle of what the board shows once it opens.
        let point = layout.isLaidOut(index, in: pages)
            ? CGPoint(x: local.x / bakedScale - frame.minX, y: local.y / bakedScale - frame.minY) : nil
        session.loadObjects(ofClass: UIImage.self) { [weak self] objects in
            self?.place(objects.compactMap { $0 as? UIImage }, onPage: index, at: point)
        }
    }

    private func place(_ images: [UIImage], onPage index: Int?, at point: CGPoint?) {
        let editor = session
        document.perform {
            for image in images { try? await editor.addPicture(image, onPage: index, at: point) }
        }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)) { return !isModalShowing && (canPasteInk || canDraw && (session.owlHasObjectClipboard || UIPasteboard.general.hasImages)) }
        if action == #selector(copy(_:)) { return (textSelection != nil || hasLassoSelection) && !isModalShowing }
        if action == #selector(cut(_:)) { return hasLassoSelection && !document.isReadOnly && !isModalShowing }
        return super.canPerformAction(action, withSender: sender)
    }

    override func copy(_ sender: Any?) {
        if hasLassoSelection { return session.owlCopyTargets() }
        guard let text = textSelection?.selection.text else { return }
        UIPasteboard.general.string = text
        LegacyAccessibility.Announcement(String(localized: "Copied")).post()
    }

    override func cut(_ sender: Any?) { session.owlCutTargets() }

    /// Copied ink comes with a picture of itself for other apps; here it is pasted as ink.
    override func paste(_ sender: Any?) {
        if session.owlHasObjectClipboard { session.owlPaste(); return }
        if pasteInk() { return }
        guard canDraw, let images = UIPasteboard.general.images, !images.isEmpty else { return }
        place(images, onPage: nil, at: nil)
    }

    @objc private func deleteSelectedItem() {
        if session.selection != nil { session.deleteSelection() } else { deleteInkSelection() }
    }

    @objc private func clearSelection() {
        if session.selection != nil { select(nil) } else { clearInkSelection() }
    }

    /// What's showing of a page, in page points; the whole page when none of it is.
    func workspaceRect(ofPage index: Int) -> CGRect? {
        layout.isLaidOut(index, in: pages) ? layout.localWorkspace(index) : nil
    }

    func visibleRect(ofPage index: Int) -> CGRect? {
        guard layout.isLaidOut(index, in: pages), effectiveScale > 0 else { return nil }
        let frame = layout.frames[index]
        let area = readableArea
        let visible = CGRect(x: (scrollView.contentOffset.x + area.minX) / effectiveScale, y: (scrollView.contentOffset.y + area.minY) / effectiveScale,
                             width: area.width / effectiveScale, height: area.height / effectiveScale).intersection(layout.workspaces[index])
        guard !visible.isNull, !visible.isEmpty else { return CGRect(origin: .zero, size: frame.size) }
        return visible.offsetBy(dx: -frame.minX, dy: -frame.minY)
    }

    /// The middle of what's showing of a page, in page points: where a new picture or sticker lands.
    func visibleCenter(ofPage index: Int) -> CGPoint? {
        visibleRect(ofPage: index).map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    func revealInsertedPhoto(onPage pageID: UUID, frame: CGRect) {
        guard let index = index(of: pageID), layout.isLaidOut(index, in: pages), bakedScale > 0 else { return }
        let page = layout.frames[index]
        let bounds = CGRect(x: (page.minX + frame.minX) * bakedScale, y: (page.minY + frame.minY) * bakedScale,
                            width: frame.width * bakedScale, height: frame.height * bakedScale)
        scrollView.scrollRectToVisible(scrollView.convert(bounds, from: contentView).insetBy(dx: -10, dy: -10),
                                       animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private static func changedIDs(_ updated: [SlotKey], _ current: [SlotKey]) -> Set<UUID> {
        let before = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = Set(current.map(\.id)).subtracting(updated.map(\.id))
        for key in updated where before[key.id] != key { changed.insert(key.id) }
        return changed
    }

    /// What takes a deleted page's place: the nearest page after it that stays, else the nearest before it.
    private func survivor(replacing id: UUID, in updated: [NotebookPage]) -> UUID? {
        let kept = Set(updated.map(\.id))
        guard !kept.contains(id), let old = index(of: id) else { return nil }
        return pages[(old + 1)...].first { kept.contains($0.id) }?.id ?? pages[..<old].last { kept.contains($0.id) }?.id ?? updated.first?.id
    }

    private func relayout(_ updated: [NotebookPage], changed: Set<UUID>) {
        cancelEdgeDrag()
        cancelEndPull()
        let anchorID = pages.indices.contains(currentPage) ? pages[currentPage].id : nil
        let successorID = anchorID.flatMap { survivor(replacing: $0, in: updated) }
        let anchorOffset = anchorID.flatMap { id in index(of: id).map { scrollView.contentOffset.y - layout.frames[$0].minY * effectiveScale } }
        let pendingID = pendingPage.flatMap { pages.indices.contains($0) ? pages[$0].id : nil }
        let wasSolo = layout.solo
        pages = updated
        // A page held current follows itself to its new place, and is let go if it was deleted.
        pendingPage = pendingID.flatMap(index(of:))
        if let wasSolo, soloID.flatMap(index(of:)) == nil {
            // The open whiteboard was deleted: the page that took its place is shown.
            arrange(solo: nil)
            bake(zoom: stackZoom)
            if pages.isEmpty { return updateWindow(force: true) }
            return session.go(to: successorID.flatMap(index(of:)) ?? min(wasSolo, pages.count - 1), animated: false)
        }
        // The page shown on its own that was deleted gives way to the one that takes its place.
        if let wasSingle = layout.single, singleID.flatMap(index(of:)) == nil, !pages.isEmpty { singleID = successorID ?? pages[min(wasSingle, pages.count - 1)].id }
        rebuildLayout()
        for id in changed where slots[id] != nil { removeSlot(id) }
        for (id, slot) in slots {
            guard let index = index(of: id) else { removeSlot(id); continue }
            position(slot, at: index)
            nameCanvas(slot.canvas, for: pages[index], at: index)
            nameCard(in: slot, at: index)
        }
        if layout.single != nil {
            // The page shown alone sets the width it is fitted to.
            measure()
            bake(zoom: zoom)
        } else {
            contentView.frame = CGRect(x: 0, y: 0, width: layout.size.width * effectiveScale, height: layout.size.height * effectiveScale)
            scrollView.contentSize = contentView.frame.size
        }
        if let anchorID, let index = index(of: anchorID), let anchorOffset {
            scrollView.contentOffset = clamped(CGPoint(x: scrollView.contentOffset.x, y: layout.frames[index].minY * effectiveScale + anchorOffset))
        } else {
            scrollView.contentOffset = clamped(scrollView.contentOffset)
        }
        updateInsets()
        updateWindow(force: true)
        if hasLassoSelection {
            setInkSelection(inkSelection.filter { index(of: $0.key) != nil }, turn: inkTurn,
                            objects: objectSelection.filter { index(of: $0.key) != nil })
        }
        if layout.single == nil, let target = successorID.flatMap(index(of:)) {
            // Not scrollToPage, which opens a whiteboard: one that takes a deleted page's place stays a card.
            pendingPage = nil
            scrollView.setContentOffset(clamped(CGPoint(x: scrollView.contentOffset.x, y: pageTopOffset(target))), animated: false)
            updateWindow()
            session.pageDidChange(target)
        }
        if let pendingPage { session.pageDidChange(pendingPage) }
    }

    // MARK: Whiteboards

    private func measure() {
        let bounds = view.bounds
        // A tap on the status bar would send a board to its far corner, and its scroll bars would say nothing.
        updateTopTap()
        scrollView.showsVerticalScrollIndicator = !isSolo
        scrollView.showsHorizontalScrollIndicator = !isSolo
        // A page on its own gives sideways, so a swipe past its edge can turn it. The stack gives at its foot, so a
        // pull past the last page can add one even when every page fits.
        scrollView.alwaysBounceHorizontal = layout.single != nil || layout.flow == .horizontal
        scrollView.alwaysBounceVertical = layout.alone == nil && layout.flow != .horizontal && !Device.isMac
        scrollView.decelerationRate = flowPagingSnap && layout.alone == nil && !isPresenting ? .fast : .normal
        fitScale = fitScale(forWidth: bounds.width)
        // 5% floor (B06), whiteboard included.
        minimumZoom = OwlReadingFlow.minimumZoom
    }

    private func fitScale(forWidth width: CGFloat) -> CGFloat {
        // Frame one paper (horizontal) or one facing row (spread), not the
        // whole row of papers: `fitWidth` carries that width.
        let physical = layout.fitWidth - (isSolo ? 0 : PageStackLayout.side * 2)
        return width / (isSolo ? PageStackLayout.sheetWidth(pages) + PageStackLayout.margin * 2 : physical)
    }

    /// The zoom the tallest page fits the view's height at, if that is below 1.
    private var smallestZoom: CGFloat {
        let tallest = layout.frames.map(\.height).max() ?? 1
        return min(1, view.bounds.height / (tallest + PageStackLayout.margin * 2) / fitScale)
    }

    /// The point of the open whiteboard in the middle of what can be read.
    private func boardMiddle(of size: CGSize? = nil) -> CGPoint {
        var area = pageArea
        if let size {
            area.size.width += size.width - view.bounds.width
            area.size.height += size.height - view.bounds.height
        }
        guard effectiveScale > 0 else { return Whiteboard.center }
        return CGPoint(x: (scrollView.contentOffset.x + area.midX) / effectiveScale, y: (scrollView.contentOffset.y + area.midY) / effectiveScale)
    }

    private func center(on point: CGPoint, in area: CGRect? = nil) {
        let area = area ?? pageArea
        scrollView.contentOffset = clamped(CGPoint(x: point.x * bakedScale - area.midX, y: point.y * bakedScale - area.midY))
    }

    /// What stands in for the whole of a whiteboard: its ink and what is placed on it, with room round them.
    private func boardFrame(_ index: Int) -> CGRect {
        Whiteboard.frame(of: pages[index], ink: document.loadedInk(pages[index].id) ?? PKDrawing())
    }

    /// The part of the stack a presented page takes up.
    private func presentedFrame(_ index: Int) -> CGRect {
        layout.solo == index ? boardFrame(index) : layout.frames[index]
    }

    /// Keeps where the open whiteboard was left, or the zoom the pages were at, for coming back to.
    private func rememberView(evenPresenting: Bool = false) {
        guard lastBounds != .zero, effectiveScale > 0, evenPresenting || !isPresenting else { return }
        if let soloID { boardViews[soloID] = (boardMiddle(), zoom) } else { stackZoom = zoom }
    }

    /// Lays out one whiteboard alone, or the stack of pages again. Whatever was on show is built afresh.
    private func arrange(solo id: UUID?) {
        cancelEdgeDrag()
        cancelEndPull()
        rememberView()
        if zoomPanel != nil {
            closeZoomWindow()
            session.zoomWindowDidClose()
        }
        select(nil)
        clearInkSelection()
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
        if lastBounds != .zero, view.window != nil {
            Motion.crossFade(scrollView.layer)
        }
        for slot in Array(slots.keys) { removeSlot(slot) }
        soloID = id
        rebuildLayout()
        canvasWindow = nil
        pendingPage = nil
        if lastBounds != .zero { measure() }
    }

    private func openBoard(_ index: Int) {
        pendingPage = nil
        guard soloID != pages[index].id else { return }
        arrange(solo: pages[index].id)
        guard lastBounds != .zero else { return }
        placeBoard()
        updateWindow(force: true)
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func closeBoard() {
        guard soloID != nil else { return }
        arrange(solo: nil)
        if lastBounds != .zero { bake(zoom: stackZoom) }
    }

    /// Shows a page among the others, or on its own if it is a whiteboard or the flow is single, without choosing where in it to look.
    private func bring(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        if pages[index].isBoard {
            openBoard(index)
        } else if isSolo || layout.single.map({ $0 != index }) ?? false {
            scrollToPage(index, animated: false)
        }
    }

    /// Where an opened whiteboard starts: where it was left, or on everything that is on it, or its middle while it is empty.
    private func placeBoard() {
        guard let id = soloID, let index = layout.solo else { return }
        if let left = boardViews[id] {
            bake(zoom: left.zoom)
            return center(on: left.center)
        }
        bake(zoom: 1)
        if let ink = document.loadedInk(id) { return showContent(of: index, ink: ink) }
        // A board opened for the first time shows what is on it, or its middle, clear of the tool tray.
        center(on: Whiteboard.contentBounds(of: pages[index], ink: PKDrawing()).map { CGPoint(x: $0.midX, y: $0.midY) } ?? Whiteboard.center, in: readableArea)
        let placed = scrollView.contentOffset
        Task { [weak self] in
            guard let self else { return }
            let ink = await document.ink(id)
            guard soloID == id, zoom == 1, scrollView.contentOffset == placed, !isPresenting, let index = self.index(of: id) else { return }
            showContent(of: index, ink: ink)
            updateWindow(force: true)
        }
    }

    private func showContent(of index: Int, ink: PKDrawing) {
        let area = readableArea
        guard Whiteboard.contentBounds(of: pages[index], ink: ink) != nil else { return center(on: Whiteboard.center, in: area) }
        let frame = Whiteboard.frame(of: pages[index], ink: ink)
        let fits = min(area.width / (frame.width * fitScale), area.height / (frame.height * fitScale))
        bake(zoom: min(max(fits, minimumZoom), 1))
        center(on: CGPoint(x: frame.midX, y: frame.midY), in: area)
    }

    private func canvasLabel(_ page: NotebookPage, number: Int) -> String {
        page.isBoard ? String(localized: "Whiteboard, page \(number), handwriting") : DailyJournal.canvasLabel(page: number, day: page.day)
    }

    private func nameCanvas(_ canvas: PageCanvasView?, for page: NotebookPage, at index: Int) {
        canvas?.accessibilityLabel = canvasLabel(page, number: index + 1)
        canvas?.accessibilityIdentifier = "page.canvas.\(index + 1)"
    }

    private func nameCard(in slot: PageSlotView, at index: Int) {
        slot.card?.accessibilityLabel = String(localized: "Whiteboard, page \(index + 1)")
        slot.card?.accessibilityIdentifier = "page.board.\(index + 1)"
    }

    /// Draws what is on a whiteboard onto its card, off the main thread, when it has changed.
    private func drawCard(in slot: PageSlotView) {
        guard let card = slot.card else { return }
        let page = OwlLayers.exportPage(slot.page, allPages: document.pages, notebook: document.id)
        let id = page.id, assets = document.package.assetsDirectory, titles = linkTitles
        let notebook = document.id
        let width = min(max(slot.bounds.width, 320), 1100), scale = max(traitCollection.displayScale, 1), night = slot.night
        Task { [weak self, weak card] in
            guard let self else { return }
            let rawInk = await document.ink(id), even = EvenHighlights.isOn
            let ink = OwlLayers.exportInk(rawInk, page: page, notebook: notebook)
            let key = "\(page.appearanceKey)-\(NotebookFind.fingerprint(ink))-\(even)-\(OwlLayers.stateFingerprint(notebook: notebook, page: page))"
            guard let card, card.shownKey != key else { return }
            card.shownKey = key
            let image = await Task.detached(priority: .userInitiated) {
                PageRenderer.image(of: page, ink: ink, assets: assets, width: width, scale: scale, links: titles, night: night, evenHighlights: even)
            }.value
            if card.shownKey == key { card.image = image }
        }
    }

    // MARK: EditorCanvasControlling

    func place() -> EditorPlace? {
        guard isViewLoaded, lastBounds != .zero, !isPresenting, effectiveScale > 0, !pages.isEmpty else { return nil }
        let size = view.bounds.size, zoom = effectiveScale / fitScale(forWidth: size.width)
        var boards = boardViews.mapValues { EditorPlace.Board(middle: $0.center, zoom: $0.zoom) }
        if let soloID, isSolo {
            let middle = boardMiddle(), area = pageArea
            boards[soloID] = EditorPlace.Board(middle: middle, zoom: zoom)
            return EditorPlace(pageID: soloID, point: middle, share: CGPoint(x: area.midX / size.width, y: area.midY / size.height),
                               zoom: zoom, isBoardOpen: true, stackZoom: stackZoom, boards: boards)
        }
        let reader = readersPlace(in: size), index = reader.pageTop ?? layout.pageIndex(atY: reader.point.y)
        guard layout.frames.indices.contains(index), pages.indices.contains(index) else { return nil }
        let frame = layout.frames[index]
        return EditorPlace(pageID: pages[index].id, point: CGPoint(x: reader.point.x - frame.minX, y: reader.point.y - frame.minY),
                           share: reader.share, zoom: zoom, isAtPageTop: reader.pageTop != nil, stackZoom: zoom, boards: boards)
    }

    /// Goes back to a saved place (bookmark / view history): its page, point and zoom.
    func restore(place: EditorPlace) {
        // Presenting normally shows the whole page; a bookmark presentation
        // restores each bookmark's own view (zoom included) instead.
        guard isViewLoaded, lastBounds != .zero, !isPresenting || session.bookmarkPlayback != nil,
              let index = index(of: place.pageID) else { return }
        scopeLayout(to: index)
        opening = nil
        pendingPage = nil
        select(nil)
        clearInkSelection()
        if pages[index].isBoard, place.isBoardOpen {
            if soloID != place.pageID { openBoard(index) }
            boardViews[place.pageID] = (place.point, place.zoom)
            minimumZoom = max(OwlReadingFlow.minimumZoom, min(minimumZoom, place.zoom))
            bake(zoom: place.zoom)
            center(on: place.point)
            updateWindow(force: true)
            session.pageDidChange(index)
            return
        }
        if isSolo { closeBoard() }
        if layout.single != nil, layout.single != index {
            // Single flow lays out one page; turn to it first, then put the saved view on it.
            turn(to: index, animated: false)
        }
        guard layout.frames.indices.contains(index) else { return }
        minimumZoom = max(OwlReadingFlow.minimumZoom, min(minimumZoom, max(place.zoom, fitZoom(.page, page: index))))
        bake(zoom: place.zoom)
        let frame = layout.frames[index]
        restore(ReadersPlace(point: CGPoint(x: frame.minX + place.point.x, y: frame.minY + place.point.y),
                             share: place.share, pageTop: place.isAtPageTop ? index : nil))
        updateWindow(force: true)
        session.pageDidChange(index)
    }

    // MARK: Eyedropper

    func setEyedropper(_ armed: Bool) {
        guard isViewLoaded else { return }
        if armed {
            guard eyedropperSheet == nil else { return }
            let sheet = UIView(frame: view.bounds)
            sheet.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            sheet.backgroundColor = .clear
            sheet.isAccessibilityElement = true
            sheet.accessibilityLabel = String(localized: "取色：点页面任意处")
            let tap = UITapGestureRecognizer(target: self, action: #selector(eyedropperTapped))
            tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                     NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            sheet.addGestureRecognizer(tap)
            view.addSubview(sheet)
            eyedropperSheet = sheet
        } else {
            eyedropperSheet?.removeFromSuperview()
            eyedropperSheet = nil
        }
    }

    @objc private func eyedropperTapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: view)
        session.eyedropperPicked(sampleColour(at: point))
    }

    /// The colour showing at a point of the view: the page as drawn there, with any ink stroke
    /// under the point laid over it (a canvas snapshot alone can miss PencilKit ink).
    private func sampleColour(at point: CGPoint) -> UInt32? {
        let inScroll = scrollView.convert(point, from: view)
        var base: (red: CGFloat, green: CGFloat, blue: CGFloat)?
        let side: CGFloat = 15
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side),
                                               format: UIGraphicsImageRendererFormat.preferred())
        let image = renderer.image { _ in
            scrollView.drawHierarchy(in: CGRect(x: -inScroll.x + side / 2, y: -inScroll.y + side / 2,
                                                width: scrollView.bounds.width, height: scrollView.bounds.height),
                                     afterScreenUpdates: false)
        }
        if let cgImage = image.cgImage, cgImage.width > 0, cgImage.height > 0,
           let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            // The middle pixel of the patch, drawn into a 1×1 context.
            let scale = CGFloat(cgImage.width) / side
            context.draw(cgImage, in: CGRect(x: -side / 2 * scale, y: -side / 2 * scale,
                                             width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
            if let data = context.data {
                let bytes = data.bindMemory(to: UInt8.self, capacity: 4)
                base = (CGFloat(bytes[0]) / 255, CGFloat(bytes[1]) / 255, CGFloat(bytes[2]) / 255)
            }
        }
        // Ink over the top: the last stroke whose path passes under the point wins.
        if bakedScale > 0 {
            for slot in slots.values where slot.card == nil {
                let local = slot.convert(point, from: view)
                guard slot.bounds.contains(local), let canvas = slot.canvas, canvas.isLoaded else { continue }
                let onPage = CGPoint(x: local.x / bakedScale, y: local.y / bakedScale)
                for stroke in canvas.ink.strokes.reversed() {
                    guard stroke.renderBounds.insetBy(dx: -4, dy: -4).contains(onPage) else { continue }
                    let hit = stroke.path.interpolatedPoints(by: .distance(2 / stroke.owlTransformScale)).contains { sample in
                        let spot = sample.location.applying(stroke.transform)
                        let reach = max(sample.size.width, sample.size.height) * stroke.owlTransformScale / 2 + 2
                        return hypot(spot.x - onPage.x, spot.y - onPage.y) <= reach
                    }
                    guard hit else { continue }
                    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
                    stroke.ink.color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                    let under = base ?? (1, 1, 1)
                    let mixed = (red: red * alpha + under.red * (1 - alpha),
                                 green: green * alpha + under.green * (1 - alpha),
                                 blue: blue * alpha + under.blue * (1 - alpha))
                    return ToolPreset.bytes(of: UIColor(red: mixed.red, green: mixed.green, blue: mixed.blue, alpha: 1)) | 0xFF
                }
            }
        }
        guard let base else { return nil }
        return ToolPreset.bytes(of: UIColor(red: base.red, green: base.green, blue: base.blue, alpha: 1)) | 0xFF
    }

    // MARK: Layers

    private func updateLayerPermission() {
        let wasWritable = currentLayerWritable
        let target: OwlLayer? = {
            guard let page = session.shownPage else { return nil }
            let layers = OwlLayers.layers(forPage: page, notebook: document.id)
            let active = OwlLayers.currentID(notebook: document.id, layers: layers, page: page)
            if toolbox.choice != .eraser, let layer = OwlLayerLogic.assigned(name: toolbox.pen?.assignedLayerName, legacy: toolbox.pen?.assignedLayerID, in: layers), !layer.locked {
                return layer
            }
            return layers.first(where: { $0.id == active })
        }()
        currentLayerWritable = OwlLayerLogic.isWritable(target)
        if !currentLayerWritable, wasWritable || lastCurrentLayerID != target?.id {
            LegacyAccessibility.Announcement("图层「\(target?.name ?? "")」已锁定，不能写入，请选择可写图层").post()
            session.owlEditNotice = "图层「\(target?.name ?? "")」已锁定，不能写入，请解锁或切换图层"
        }
        lastCurrentLayerID = target?.id
    }

    @objc private func layersChanged(_ note: Notification) {
        guard (note.object as? UUID) == document.id else { return }
        Task { @MainActor [weak self] in self?.applyLayerState() }
    }

    /// Puts the layers' lock / opacity / visibility on the pages at once: ink through the
    /// display transform (hidden strokes vanish, locked stay shown but protected), objects
    /// through their views, paper through the background opacity. Selections that a layer
    /// change just hid or locked are let go.
    func applyLayerState() {
        guard isViewLoaded else { return }
        linksDidChange()
        updateLayerPermission()
        for canvas in allCanvases {
            canvas.alpha = 1
            guard canvas.isLoaded, let pageID = canvas.pageID, let ink = document.loadedInk(pageID) else {
                setDrawingEnabled(paperEditable && canvas.isLoaded, canvas)
                continue
            }
            if canvas === zoomCanvas { showZoomInk(ink, in: canvas) } else { show(ink, in: canvas) }
        }
        let background = CGFloat(OwlLayers.backgroundOpacity(notebook: document.id))
        for slot in slots.values {
            slot.paperBase.alpha = background
            if slot.card != nil { slot.card?.shownKey = nil; drawCard(in: slot) }
        }
        refreshItems(all: true)
        if let selection = session.selection, let i = document.index(of: selection.pageID) {
            let page = document.pages[i], ids = session.owlMultiIDs.union([selection.itemID])
            let layers = OwlLayers.layers(forPage: page, notebook: document.id)
            if !layerAllowsSelection(selection) || page.items.contains(where: {
                ids.contains($0.id) && OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)
            }) {
                select(nil)
                session.inkMenu = nil
            }
        }
        if !inkSelection.isEmpty || !objectSelection.isEmpty {
            var keptInk: InkSelection = [:]
            for (pageID, indices) in inkSelection {
                guard let page = document.pages.first(where: { $0.id == pageID }),
                      let ink = document.loadedInk(pageID) else { continue }
                let kept = indices.filter { index in
                    ink.strokes.indices.contains(index)
                        && !OwlLayers.strokeIsProtected(ink.strokes[index], page: page, notebook: document.id)
                }
                if !kept.isEmpty { keptInk[pageID] = kept }
            }
            var keptObjects: LassoObjectSelection = [:]
            for (pageID, ids) in objectSelection {
                guard let page = document.pages.first(where: { $0.id == pageID }) else { continue }
                let layers = OwlLayers.layers(forPage: page, notebook: document.id)
                let kept = Set(page.items.filter {
                    ids.contains($0.id) && $0.content != .unknown && !$0.isPDFLink && !$0.isOverInk &&
                        !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)
                }.map(\.id))
                if !kept.isEmpty { keptObjects[pageID] = kept }
            }
            if keptInk != inkSelection || keptObjects != objectSelection {
                setInkSelection(keptInk, objects: keptObjects)
            }
        }
        mirrored = nil
        mirrorPresentation()
        refreshZoomWindow()
    }

    /// Puts the lasso-caught ink on a layer, as one undo step. Returns how many strokes moved.
    @discardableResult
    func moveInkSelectionToLayer(_ layerID: UUID) -> Int {
        var keysByPage: [UUID: [String]] = [:]
        var count = 0
        for (pageID, indices) in inkSelection {
            guard let ink = document.loadedInk(pageID), let index = document.index(of: pageID) else { return 0 }
            let page = document.pages[index]
            let layers = OwlLayers.layers(forPage: page, notebook: document.id)
            let map = OwlLayers.inkLayerMap(of: page)
            let keys = indices.compactMap { ink.strokes.indices.contains($0) ? OwlLayers.strokeKey(ink.strokes[$0]) : nil }
            guard keys.count == indices.count,
                  layers.contains(where: { $0.id == layerID && $0.visible && !$0.locked && !$0.isMaster }),
                  keys.allSatisfy({ !OwlLayerLogic.isProtected(tagged: map[$0], in: layers) }) else { return 0 }
            if !keys.isEmpty { keysByPage[pageID] = keys; count += keys.count }
        }
        guard count > 0, count == session.inkSelectionCount else { return 0 }
        document.setInkLayer(keysByPage: keysByPage, to: layerID, actionName: String(localized: "移到图层"))
        applyLayerState()
        return count
    }

    /// The tool tray came or went: the pages make room for it, and "System Setting" is read again.
    func toolTrayDidChange() {
        for canvas in allCanvases where !canvas.isInUse { syncTool(canvas) }
        setDrawingPolicy(drawingPolicy)
        updateShapeOverlay()
        updateInkLasso()
        layoutZoomPanel()
        updateInsets()
        if !isModalShowing, textView == nil { anchor.becomeFirstResponder() }
    }

    func setModalShowing(_ showing: Bool) {
        guard showing != isModalShowing else { return }
        isModalShowing = showing
        if showing { session.dish = nil }
        if !showing {
            if let textView { textView.becomeFirstResponder() }
            else { anchor.becomeFirstResponder() }
        }
    }

    func textInputDidChange() {
        guard isViewLoaded else { return }
        itemTap.allowedTouchTypes = session.isPlacingText
            ? Self.scrollTouchTypes + [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            : [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        for canvas in allCanvases where canvas.isLoaded { setDrawingEnabled(paperEditable, canvas) }
        updateScrollTouches()
        updateShapeOverlay()
        updateInkLasso()
        updateInsets()
    }

    func reclaimKeys() {
        guard textView == nil, view.window?.firstResponderInside == nil else { return }
        anchor.becomeFirstResponder()
    }

    func setDrawingPolicy(_ policy: PKCanvasViewDrawingPolicy) {
        drawingPolicy = policy
        let effective = effectivePolicy
        for canvas in allCanvases + pool where canvas.drawingPolicy != effective { canvas.drawingPolicy = effective }
        updateScrollTouches()
    }

    private var drawingPolicy: PKCanvasViewDrawingPolicy = .default

    /// "System Setting" follows the system's Only Draw with Apple Pencil switch while the tools are out, and leaves
    /// drawing to the Pencil while they are put away. PencilKit only does this for its own tool picker.
    private var effectivePolicy: PKCanvasViewDrawingPolicy {
        if fingerMode != nil { return .pencilOnly }
        return switch drawingPolicy {
        case .anyInput, .pencilOnly: drawingPolicy
        default: session.showsToolTray && !UIPencilInteraction.prefersPencilOnlyDrawing ? .anyInput : .pencilOnly
        }
    }

    /// When a finger can draw, scrolling takes two.
    private func updateScrollTouches() {
        let fingersDraw = switch effectivePolicy {
        case _ where isPresenting: fingersPoint
        case _ where isSelectingInk || textOverlay != nil: true
        case _ where document.isReadOnly || replay != nil || isFinding || session.isPlacingText || textView != nil: false
        case .anyInput: true
        default: false
        }
        self.fingersDraw = fingersDraw
        let ownsFinger = fingerMode.map { $0 != .pan && ($0 == .pointer || paperEditable) } ?? false
        scrollView.panGestureRecognizer.minimumNumberOfTouches = fingersDraw || ownsFinger ? 2 : 1
        heldScroll.minimumNumberOfTouches = fingersDraw ? 2 : 1
        // A shape is drawn by whatever draws.
        let shapePencil = UserDefaults.standard.bool(forKey: ZNPencilQuickKeys.useInShape, default: true)
        shapePan.allowedTouchTypes = shapePencil ? [NSNumber(value: UITouch.TouchType.pencil.rawValue)] + (effectivePolicy == .anyInput ? Self.scrollTouchTypes : []) : Self.scrollTouchTypes
        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        laserGesture.allowedTouchTypes = fingersPoint ? Self.scrollTouchTypes + [pencil] : [pencil]
    }

    /// A finger dragged with a pen in hand: the first time, the editor says why nothing was drawn where only the Pencil
    /// draws, or on an iPhone, where it drew, how to scroll.
    private func fingerDragged() {
        guard session.mode == .writing || session.mode == .focus, !isLocked, !document.isReadOnly, session.selection == nil, cropView == nil,
              textView == nil, zoomTarget == nil, !toolbox.isRulerActive, FingerDrawHint.isAllowed else { return }
        if FingerDrawHint.take(input: session.drawingInput, penInHand: toolbox.pen != nil) {
            document.noteOnlyPencilDraws()
        } else if FingerDrawHint.takeScroll(fingersDraw: fingersDraw, isPhone: Device.isPhone, penInHand: toolbox.pen != nil) {
            document.noteTwoFingersScroll()
        }
    }

    /// This editor's pane was touched while another had the keyboard: key commands and undo come here now.
    func paneBecameActive() {
        if textView == nil, !isModalShowing { anchor.becomeFirstResponder() }
    }

    // MARK: Drawing shapes

    /// The overlay lies over the pages while a shape is picked and the tray is out; the canvases under it see no drags.
    private func updateShapeOverlay() {
        let wanted = toolbox.shape != nil && session.showsToolTray && !document.isReadOnly && !session.isPlacingText && textView == nil
        guard isViewLoaded, wanted != (shapeOverlay != nil) else { return }
        shapeDrag = nil
        guard wanted else {
            shapeOverlay?.removeFromSuperview()
            shapeOverlay = nil
            return
        }
        select(nil)
        let overlay = ShapeOverlay(frame: contentView.bounds)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.passesThrough = { [weak self, weak overlay] point in
            guard let self, let overlay else { return false }
            return ([selectionView, cropView] as [UIView?]).contains { view in view.map { $0.point(inside: overlay.convert(point, to: $0), with: nil) } ?? false }
        }
        overlay.addGestureRecognizer(shapePan)
        contentView.addSubview(overlay)
        for above in [inkLasso, textOverlay, zoomTarget] as [UIView?] { if let above { contentView.bringSubviewToFront(above) } }
        shapeOverlay = overlay
    }

    /// A drag on a page draws the picked shape there in the pen's ink, from where the pen came down to where it is,
    /// kept to the page. Letting go puts it on the page as one undo step.
    @objc private func shapePanned(_ gesture: GripPan) {
        guard let overlay = shapeOverlay, let kind = toolbox.shape, let tool = toolbox.pen?.tool(zoom: bakedScale), bakedScale > 0 else { return }
        let point = stackPoint(gesture)
        switch gesture.state {
        case .began:
            let down = gesture.start(in: contentView), start = CGPoint(x: down.x / bakedScale, y: down.y / bakedScale)
            guard let owner = layout.ownerIndex(at: start), pages.indices.contains(owner),
                  let frame = stackFrames[pages[owner].id], document.loadedInk(pages[owner].id) != nil else {
                shapeDrag = nil
                return
            }
            shapeDrag = (pages[owner].id, CGPoint(x: start.x - frame.minX, y: start.y - frame.minY))
            // As writing does, drawing puts a selected picture down.
            if session.selection != nil { select(nil) }
            fallthrough
        case .changed:
            guard let (shape, frame, _) = draggedShape(kind, to: point, width: tool.width) else { return }
            let points = shape.controlPoints(startingNear: .zero).map { CGPoint(x: ($0.x + frame.minX) * bakedScale, y: ($0.y + frame.minY) * bakedScale) }
            let shownWidth = ShapeSnap.drawnWidth(for: tool)
            // Closed shapes preview their fill; a line previews bare, and
            // its ends snap to a nearby object when let go (E01/E02).
            let fill = kind == .line || kind == .arrow ? nil : shapeColor(tool).withAlphaComponent(0.22)
            overlay.show(points, color: shapeColor(tool), width: shownWidth * bakedScale, fill: fill)
        case .ended:
            overlay.clear()
            defer { shapeDrag = nil }
            // The drag lands as a shape/connector object (E01/E02), not ink:
            // it stays editable, fillable, and a line binds to the objects
            // its ends landed near. Draw-and-hold still tidies ink shapes.
            guard let drag = shapeDrag, let frame = stackFrames[drag.pageID] else { return }
            let end = CGPoint(x: min(max(point.x - frame.minX, 0), frame.width),
                              y: min(max(point.y - frame.minY, 0), frame.height))
            guard hypot(end.x - drag.start.x, end.y - drag.start.y) >= 4 else { return }
            session.addDraggedShape(kind, onPage: drag.pageID, from: drag.start, to: end)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        default:
            overlay.clear()
            shapeDrag = nil
        }
    }

    /// The shape from where the drag began to `point`, in its page's points, with the page's frame in the stack.
    /// Nothing smaller than a tap.
    private func draggedShape(_ kind: ShapeKind, to point: CGPoint, width: CGFloat) -> (SnappedShape, CGRect, UUID)? {
        guard let drag = shapeDrag, let frame = stackFrames[drag.pageID] else { return nil }
        let end = CGPoint(x: min(max(point.x - frame.minX, 0), frame.width), y: min(max(point.y - frame.minY, 0), frame.height))
        guard hypot(end.x - drag.start.x, end.y - drag.start.y) >= 4 else { return nil }
        return (kind.shape(from: drag.start, to: end, width: width), frame, drag.pageID)
    }

    /// The pen's ink as the page shows it: lighter where the page is dark.
    private func shapeColor(_ tool: PKInkingTool) -> UIColor {
        guard let id = shapeDrag?.pageID, let page = pages.first(where: { $0.id == id }), page.inkAppearance(night: night) == .dark else { return tool.color }
        return PKInkingTool.convertColor(tool.color, from: .light, to: .dark)
    }

    // MARK: Selecting ink across pages

    private var stackFrames: [UUID: CGRect] {
        var frames: [UUID: CGRect] = [:]
        for (index, page) in pages.enumerated() where layout.isLaidOut(index, in: pages) { frames[page.id] = layout.frames[index] }
        return frames
    }

    private var workspaceFrames: [UUID: CGRect] {
        var frames: [UUID: CGRect] = [:]
        for (index, page) in pages.enumerated() where layout.isLaidOut(index, in: pages) { frames[page.id] = layout.workspaces[index] }
        return frames
    }

    /// The ink a lasso can reach and a drag can land on: the pages that have a canvas, and those holding what is caught.
    private var liveInk: [UUID: PKDrawing] {
        var result: [UUID: PKDrawing] = [:]
        for id in Set(canvases.keys).union(inkSelection.keys) { result[id] = document.loadedInk(id) }
        return result
    }

    /// The ink kept in memory: the pages on show, the zoom window's, and those holding what is caught, however far they scroll.
    private func pinInk() {
        document.pinInk(Set(slots.keys).union(zoomWindow.map { [$0.pageID] } ?? []).union(inkSelection.keys))
    }

    func setSelectingInk(_ selecting: Bool) {
        guard selecting != isSelectingInk, isViewLoaded else { return }
        isSelectingInk = selecting
        if selecting { select(nil) } else { clearInkSelection() }
        if pageFlow == .single { reflow() }
        lockDidChange()
    }

    /// The overlay lies over the pages while ink is selected as a mode, or while the tray's lasso is in hand and the
    /// pages can be changed. It takes the touches itself: a canvas underneath would hold a drag back for half a second.
    private func updateInkLasso() {
        let wanted = isSelectingInk || toolbox.choice == .lasso && canDraw
        guard isViewLoaded, wanted != (inkLasso != nil) else { return }
        guard wanted else {
            clearInkSelection()
            inkLasso?.removeFromSuperview()
            inkLasso = nil
            return
        }
        let overlay = InkLassoOverlay(frame: contentView.bounds)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.scale = bakedScale
        overlay.passesThrough = { [weak self, weak overlay] point in
            guard let self, let overlay else { return false }
            let above = [selectionView, cropView, textView] as [UIView?] + slots.values.map { $0.card as UIView? }
            return above.contains { view in view.map { $0.point(inside: overlay.convert(point, to: $0), with: nil) } ?? false }
        }
        overlay.hasHandles = !document.isReadOnly
        overlay.onStep = { [weak self] handle, up in self?.stepInk(handle, up: up) }
        overlay.onShapeStep = { [weak self] handle, up in self?.stepShape(handle, up: up) }
        for recognizer in [lassoPan, lassoDrag, lassoTap, inkGrip] { overlay.addGestureRecognizer(recognizer) }
        contentView.addSubview(overlay)
        for above in [textOverlay, zoomTarget] as [UIView?] { if let above { contentView.bringSubviewToFront(above) } }
        inkLasso = overlay
    }

    /// The pages were locked or let go: each canvas takes writing again or stops, and the tray and touches follow.
    private func lockDidChange() {
        for canvas in canvases.values where canvas.isLoaded { setDrawingEnabled(paperEditable, canvas) }
        toolTrayDidChange()
        cancelEndPull()
        offerPageActions()
    }

    /// Re-read current items so deleted/hidden selections do not stay stale.
    /// A hidden companion still moves with its visible partner, but never
    /// appears in the selection outline or the drag image.
    private var boundLassoObjects: [UUID: [PageItem]] {
        var result: [UUID: [PageItem]] = [:]
        for (page, ids) in objectSelection {
            guard let index = index(of: page) else { continue }
            let all = pages[index].items
            let visible = Set(all.filter {
                ids.contains($0.id) && $0.content != .unknown && !$0.isPDFLink && !$0.isOverInk
            }.map(\.id))
            let layers = OwlLayers.layers(forPage: pages[index], notebook: document.id)
            let items = all.filter {
                visible.contains($0.id) && !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)
            }
            if !items.isEmpty { result[page] = items }
        }
        return result
    }

    private var visibleLassoObjects: [UUID: [PageItem]] {
        boundLassoObjects
    }

    private func lassoBox(ink: InkBox? = nil) -> InkBox? {
        guard hasLassoSelection else { return nil }
        if objectSelection.isEmpty, let ink { return ink }
        let frames = stackFrames
        let inkBox = ink ?? InkLasso.box(of: inkSelection, turn: inkTurn, drawings: liveInk, frames: frames)
        guard let items = LassoObjects.bounds(of: visibleLassoObjects, frames: frames, workspaces: workspaceFrames) else { return inkBox }
        let bounds = inkBox.map { items.union($0.bounds) } ?? items
        return InkBox(center: CGPoint(x: bounds.midX, y: bounds.midY), size: bounds.size)
    }

    /// Let go of an ink trial while preserving objects unless a caller explicitly replaces the whole selection.
    private func setInkSelection(_ selection: InkSelection, turn: CGFloat = 0, sameLook: Bool = false,
                                 objects: LassoObjectSelection? = nil) {
        dropInkTrial()
        heldLoop = nil
        // 重做、组合选区及延迟回调都必须重新检查页面当前的锁。
        var safeInk: InkSelection = [:]
        for (id, indices) in selection {
            guard let i = document.index(of: id), let ink = document.loadedInk(id) else { continue }
            let page = document.pages[i], map = OwlLayers.inkLayerMap(of: page)
            let layers = OwlLayers.layers(forPage: page, notebook: document.id)
            let kept = indices.filter { ink.strokes.indices.contains($0) &&
                !OwlLayerLogic.isProtected(tagged: map[OwlLayers.strokeKey(ink.strokes[$0])], in: layers) }
            if !kept.isEmpty { safeInk[id] = kept }
        }
        var safeObjects: LassoObjectSelection = [:]
        for (id, ids) in objects ?? objectSelection {
            guard let i = document.index(of: id) else { continue }
            let page = document.pages[i]
            let kept = Set(page.items.filter { ids.contains($0.id) &&
                LassoObjects.isSelectable($0, notebook: document.id, page: page) }.map(\.id))
            if !kept.isEmpty { safeObjects[id] = kept }
        }
        let next = session.editorSelection.loop(strokes: safeInk, objects: safeObjects)
        let removedFocus = next.hasLasso && session.selection != nil
        if removedFocus {
            if textView != nil { endTextEditing() }
            if cropView != nil { endCrop(keeping: true) }
        }
        session.commitSelection(next)
        if removedFocus { showSelection() }
        inkTurn = inkSelection.isEmpty || abs(turn) < 1e-6 ? 0 : turn
        inkLasso?.hasHandles = !document.isReadOnly && objectSelection.isEmpty
        inkLasso?.showSelection(lassoBox())
        showHeldShape()
        noteCaughtInk(sameLook: sameLook && session.inkLook != nil && !inkSelection.isEmpty)
        pinInk()
    }

    /// Ink was replaced under what is caught, by an undo or a redo. One that only gave it another colour or line
    /// leaves it caught, its box drawn round it again; one that moved strokes about lets it go.
    private func inkWasReplaced(onPage pageID: UUID) {
        dropInkTrial()
        guard let before = caughtPages[pageID] else { return }
        guard !holdsInk, let ink = document.loadedInk(pageID), InkLasso.sameStrokes(before, ink) else { return clearInkSelection() }
        setInkSelection(inkSelection, turn: inkTurn)
    }

    /// Lets go of what the lasso caught, putting back any of it that was being held. What was being tried on it is settled.
    func clearInkSelection() {
        settleInkTrial()
        if lassoMoveOrigin != nil {
            let holder = lassoHolder
            endInkDrag()
            restoreLiftedInk()
            holder?.isEnabled = false
            holder?.isEnabled = true
        }
        if inkShaping != nil || reshaping != nil {
            inkShaping = nil
            reshaping = nil
            restoreLiftedInk()
            inkGrip.isEnabled = false
            inkGrip.isEnabled = true
        }
        session.inkMenu = nil
        setInkSelection([:], objects: [:])
    }

    /// Whether caught ink is off its pages just now: a drag is carrying it, or a handle is shaping it.
    private var holdsInk: Bool { lassoMoveOrigin != nil || inkShaping != nil || reshaping != nil }

    private func stackPoint(_ gesture: UIGestureRecognizer) -> CGPoint {
        let point = gesture.location(in: contentView)
        return CGPoint(x: point.x / bakedScale, y: point.y / bakedScale)
    }

    /// Convert a library drag or a stamp overlay touch into this pane's
    /// own writable workspace, including offsets between facing pages.
    func symbolDrop(at point: CGPoint, in source: UIView) -> OwlClipDrop? {
        guard let window = source.window, window === contentView.window, bakedScale > 0,
              view.bounds.contains(view.convert(point, from: source)) else { return nil }
        let local = contentView.convert(point, from: source)
        let stack = CGPoint(x: local.x / bakedScale, y: local.y / bakedScale)
        guard let index = layout.ownerIndex(at: stack), pages.indices.contains(index),
              layout.frames.indices.contains(index) else { return nil }
        let frame = layout.frames[index]
        return OwlClipDrop(pageID: pages[index].id,
                           point: CGPoint(x: stack.x - frame.minX, y: stack.y - frame.minY))
    }

    /// A gesture's place in a page's own points.
    private func pagePoint(_ gesture: UIGestureRecognizer, onPage pageID: UUID) -> CGPoint {
        let stack = stackPoint(gesture)
        guard let index = index(of: pageID), layout.frames.indices.contains(index) else { return stack }
        let frame = layout.frames[index]
        return CGPoint(x: stack.x - frame.minX, y: stack.y - frame.minY)
    }

    /// D06 两指双击插字 at the tap.
    @objc private func twoFingersDoubleTapped(_ gesture: UITapGestureRecognizer) {
        guard OwlTextInsertRequest.twoFingerEnabled, textView == nil, !document.isReadOnly,
              session.mode == .writing || session.mode == .focus, bakedScale > 0,
              let owner = layout.ownerIndex(at: stackPoint(gesture)),
              pages.indices.contains(owner) else { return }
        let pageID = pages[owner].id
        session.beginTextAt(pagePoint(gesture, onPage: pageID), onPage: pageID)
    }

    /// Whether a point of the stack is on what the lasso caught, with a fingertip's margin on the screen, and not
    /// on one of the box's handles.
    private func isOnInkSelection(_ point: CGPoint) -> Bool {
        guard let overlay = inkLasso, let box = overlay.selectionBox, overlay.handle(at: point) == nil, overlay.shapeTab(at: point) == nil else { return false }
        let scale = max(effectiveScale, 0.01)
        return box.grown(toAtLeast: InkBoxLayout.leastSide / scale).contains(point, margin: 14 / scale)
    }

    /// Whether a touch is on what the lasso caught or on a handle of its box, and so the lasso's and not the page's.
    private func isOnCaughtInk(_ gesture: UIGestureRecognizer) -> Bool {
        guard let overlay = inkLasso, bakedScale > 0 else { return false }
        let point = stackPoint(gesture)
        return isOnInkSelection(point) || overlay.handle(at: point) != nil || overlay.shapeTab(at: point) != nil
    }

    /// Whether a touch lands on a handle of the box round caught ink, or on a tab of a shape held alone.
    private func isOnInkHandle(_ touch: UITouch) -> Bool {
        guard bakedScale > 0, let overlay = inkLasso else { return false }
        let location = touch.location(in: contentView), point = CGPoint(x: location.x / bakedScale, y: location.y / bakedScale)
        return overlay.handle(at: point) != nil || overlay.shapeTab(at: point) != nil
    }

    /// The Pencil lassos, and so does a finger where fingers draw. Where they scroll, a finger only drags what is
    /// caught. A drag under way takes no more touches: they are left to scroll and zoom.
    private func lassoTakes(_ touch: UITouch, for recognizer: UIGestureRecognizer) -> Bool {
        if recognizer.state == .began || recognizer.state == .changed { return false }
        if !holdsInk, isOnInkHandle(touch) { return false }
        if recognizer === lassoPan { return touch.type == .pencil || fingersDraw }
        let point = touch.location(in: contentView)
        return !fingersDraw && bakedScale > 0 && isOnInkSelection(CGPoint(x: point.x / bakedScale, y: point.y / bakedScale))
    }

    /// Where a finger scrolls, one that came down alone on what is caught or on a handle of its box moves or shapes
    /// it, and the pages stay put, as they do while a handle is held. Those drags only take a touch that landed there.
    private func fingerMovesInk(_ pan: UIPanGestureRecognizer) -> Bool {
        if inkShaping != nil || reshaping != nil { return true }
        guard inkLasso != nil, !fingersDraw, lassoMoveOrigin == nil, !strokeHold.pencilIsNear(), pan.numberOfTouches == 1 else { return false }
        return lassoDrag.numberOfTouches == 1 || inkGrip.numberOfTouches == 1
    }

    /// A drag that starts on what is selected moves it; one that starts anywhere else draws a new lasso.
    @objc private func lassoPanned(_ gesture: GripPan) {
        guard let overlay = inkLasso, bakedScale > 0 else { return }
        let point = stackPoint(gesture), holds = lassoMoveOrigin != nil && gesture === lassoHolder
        // Only the lasso's own drag draws a lasso, and not while ink is held.
        let draws = lassoMoveOrigin == nil && gesture === lassoPan
        switch gesture.state {
        case .began:
            settleInkTrial()
            // Where the touch came down decides what it does, not where it had got to when the drag was recognised.
            let down = gesture.start(in: contentView), start = CGPoint(x: down.x / bakedScale, y: down.y / bakedScale)
            // As writing does, the lasso puts a selected picture down.
            if session.selection != nil { select(nil) }
            // 加选/减选 drags always draw, even starting inside the
            // standing selection — that is how a piece of it is subtracted.
            // Only 替换 drags the selection itself.
            if lassoMoveOrigin == nil, OwlLassoCombine.current == .replace,
               isOnInkSelection(start), !document.isReadOnly {
                session.inkMenu = nil
                lassoMoveOrigin = start
                lassoHolder = gesture
                liftInk()
                beginInkDrag()
                trackInkDrag()
            } else if draws {
                session.inkMenu = nil
                // S stays standing while dragging: lift confirms the
                // combination, cancelling restores S untouched (D01).
                overlay.begin(at: start, shape: OwlLassoShape.current,
                              sweepRadius: 24 / max(effectiveScale, 0.01))
                overlay.add(point)
            }
        case .changed:
            if holds { trackInkDrag() } else if draws { overlay.add(point) }
        case .ended:
            if holds, let origin = lassoMoveOrigin {
                let delta = snappedDelta(point, origin: origin)
                endInkDrag()
                moveInkSelection(by: delta, copying: false)
            } else if draws {
                // Complete the last corner even when UIKit coalesces the
                // final movement with touch-up. Freehand closes as drawn.
                overlay.add(point)
                catchInk(inside: overlay.end(), rule: OwlLassoRule.current,
                         shape: OwlLassoShape.current, combine: OwlLassoCombine.current,
                         sweepRadius: overlay.sweepRadius)
            }
        default:
            if holds {
                endInkDrag()
                restoreLiftedInk()
            } else if draws {
                _ = overlay.end()
            }
        }
    }

    /// A tap on what is caught opens its card, and a tap away from it lets it go. With nothing caught, a tap of
    /// whatever lassos offers to paste the clipboard's ink there.
    @objc private func lassoTapped(_ gesture: UITapGestureRecognizer) {
        guard bakedScale > 0 else { return }
        let point = stackPoint(gesture), spot = CGRect(origin: gesture.location(in: view), size: .zero)
        if !hasLassoSelection {
            guard lassoTapDraws, pasteTarget(at: point) != nil, InkClipboard.hasInk else { return }
            session.inkMenu = InkMenu(rect: spot, pastePoint: point)
        } else if isOnInkSelection(point), let box = inkMenuRect() {
            session.inkMenu = InkMenu(rect: box.isNull ? spot : box, hasObjects: !objectSelection.isEmpty)
        } else if OwlLassoCombine.current == .replace {
            // An empty tap clears only in 替换; 加选/减选 keep S standing.
            clearInkSelection()
        }
    }

    /// Where the card on caught ink opens: round as much of the ink's box as shows, in the view's points. Null when none does.
    private func inkMenuRect() -> CGRect? {
        guard bakedScale > 0, let bounds = inkLasso?.selectionBounds else { return nil }
        return view.convert(bounds.scaled(by: bakedScale), from: contentView).insetBy(dx: -8, dy: -8).intersection(view.bounds)
    }

    /// Opens the card on what is caught as a tap on it does, for whoever can't tap the ink itself. With the ink
    /// scrolled out of sight, the card opens in the middle of the pages.
    func showInkMenu() {
        guard hasLassoSelection, !holdsInk, let box = inkMenuRect() else { return }
        let area = readableArea
        session.inkMenu = InkMenu(rect: box.isNull ? CGRect(x: area.midX, y: area.midY, width: 0, height: 0) : box, hasObjects: !objectSelection.isEmpty)
    }

    /// Held near the top or the foot of the pages, ink scrolls them.
    private func beginInkDrag() {
        lassoScroll?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(scrollHeldInk))
        link.add(to: .main, forMode: .common)
        lassoScroll = link
    }

    private func align(_ moving: CGRect, page: NotebookPage, frame: CGRect, excluding ids: Set<UUID>) -> CGSize {
        alignmentGuide.removeFromSuperlayer()
        guard UserDefaults.standard.object(forKey: ZNAlignment.key) as? Bool != false else { return .zero }
        let targets = page.items.compactMap { item -> CGRect? in
            guard !ids.contains(item.id), !OwlLayers.isHidden(item, notebook: document.id, page: page) else { return nil }
            return LassoObjects.box(of: item).bounds.offsetBy(dx: frame.minX, dy: frame.minY)
        }
        let result = ZNAlignment(moving: moving, targets: [frame] + targets, tolerance: 6 / max(effectiveScale, 0.01))
        guard result.x != nil || result.y != nil else { return .zero }
        let path = UIBezierPath()
        if let x = result.x {
            path.move(to: CGPoint(x: x, y: frame.minY))
            path.addLine(to: CGPoint(x: x, y: frame.maxY))
        }
        if let y = result.y {
            path.move(to: CGPoint(x: frame.minX, y: y))
            path.addLine(to: CGPoint(x: frame.maxX, y: y))
        }
        path.apply(CGAffineTransform(scaleX: bakedScale, y: bakedScale))
        CATransaction.withoutActions {
            alignmentGuide.path = path.cgPath
            alignmentGuide.strokeColor = UIColor.systemBlue.cgColor
            alignmentGuide.lineWidth = 1 / max(scrollView.zoomScale, 0.01)
            alignmentGuide.lineDashPattern = [5, 4]
            alignmentGuide.fillColor = nil
            alignmentGuide.zPosition = 100
            contentView.layer.addSublayer(alignmentGuide)
        }
        return result.offset
    }

    private func snappedDelta(_ point: CGPoint, origin: CGPoint) -> CGSize {
        let raw = CGSize(width: point.x - origin.x, height: point.y - origin.y)
        guard let bounds = inkLasso?.selectionBounds, hypot(raw.width, raw.height) * effectiveScale > 2 else {
            alignmentGuide.removeFromSuperlayer()
            return raw
        }
        let moved = bounds.offsetBy(dx: raw.width, dy: raw.height)
        let frames = stackFrames
        guard let id = InkLasso.page(at: CGPoint(x: moved.midX, y: moved.midY), frames: frames),
              let frame = frames[id], let i = document.index(of: id) else { return raw }
        let correction = align(moved, page: document.pages[i], frame: frame, excluding: objectSelection[id] ?? [])
        return CGSize(width: raw.width + correction.width, height: raw.height + correction.height)
    }

    private func endInkDrag() {
        alignmentGuide.removeFromSuperlayer()
        lassoMoveOrigin = nil
        lassoHolder = nil
        lassoScroll?.invalidate()
        lassoScroll = nil
    }

    /// Keeps the held ink under the touch that holds it, or as a handle has shaped it, also while the pages scroll or
    /// zoom under it.
    private func trackInkDrag() {
        guard let origin = lassoMoveOrigin, let holder = lassoHolder, let overlay = inkLasso, bakedScale > 0 else { return trackInkShape() }
        let point = stackPoint(holder)
        let delta = snappedDelta(point, origin: origin)
        overlay.follow(CGAffineTransform(translationX: delta.width, y: delta.height))
    }

    // MARK: Shaping caught ink by its handles

    /// A handle of the box is dragged: the ink is lifted, follows the drag, and is put down changed as one undo step.
    @objc private func inkGripped(_ gesture: GripPan) {
        guard let overlay = inkLasso, bakedScale > 0 else { return }
        switch gesture.state {
        case .began:
            settleInkTrial()
            let down = gesture.start(in: contentView), start = CGPoint(x: down.x / bakedScale, y: down.y / bakedScale)
            if !holdsInk, let handle = overlay.shapeTab(at: start) { return beginReshape(handle, from: start) }
            guard !holdsInk, let handle = overlay.handle(at: start), let box = overlay.selectionBox else { return }
            // As writing does, shaping ink puts a selected picture down.
            if session.selection != nil { select(nil) }
            inkShaping = (handle, box, start, longestInkSide(for: box))
            liftInk()
            trackInkShape()
        case .changed:
            trackInkShape()
        case .ended:
            if reshaping != nil { return endReshape(at: stackPoint(gesture)) }
            guard let shaping = inkShaping else { return }
            let change = shaping.box.change(dragging: shaping.handle, from: shaping.start, to: stackPoint(gesture), most: shaping.most)
            inkShaping = nil
            guard !shaping.box.isLeftAlone(by: change) else { return restoreLiftedInk() }
            changeInkSelection(by: change, actionName: Self.actionName(for: shaping.handle))
        default:
            if reshaping != nil { return cancelReshape() }
            guard inkShaping != nil else { return }
            inkShaping = nil
            restoreLiftedInk()
        }
    }

    /// Keeps the lifted ink as the handle's drag has shaped it so far, also while the pages move under it.
    private func trackInkShape() {
        if reshaping != nil { return trackReshape(to: stackPoint(inkGrip)) }
        guard let shaping = inkShaping, let overlay = inkLasso, bakedScale > 0 else { return }
        overlay.follow(shaping.box.change(dragging: shaping.handle, from: shaping.start, to: stackPoint(inkGrip), most: shaping.most))
    }

    /// A handle makes ink no longer than half as long again as the longer side of the page its middle is on.
    private func longestInkSide(for box: InkBox) -> CGFloat {
        let size = InkLasso.page(at: box.center, frames: stackFrames).flatMap(index(of:)).map { pages[$0].size } ?? .zero
        return max(size.width, size.height, 1) * 1.5
    }

    private static func actionName(for handle: InkHandle) -> String {
        handle == .knob ? String(localized: "Rotate Ink") : String(localized: "Resize Ink")
    }

    /// A step on one of the box's handles from an assistive technology, as one undo step.
    private func stepInk(_ handle: InkHandle, up: Bool) {
        settleInkTrial()
        guard !holdsInk, !document.isReadOnly, let box = inkLasso?.selectionBox else { return }
        let change = box.change(stepping: handle, up: up, most: longestInkSide(for: box))
        guard !box.isLeftAlone(by: change) else { return }
        changeInkSelection(by: change, actionName: Self.actionName(for: handle))
    }

    // MARK: Reshaping a shape held alone

    /// Tabs on the points of a shape the lasso holds alone, in place of the box's handles; none for anything else.
    private func showHeldShape() {
        heldShape = document.isReadOnly || !objectSelection.isEmpty ? nil : ShapeGeometry.heldShape(inkSelection, drawings: liveInk)
        guard let overlay = inkLasso else { return }
        guard let held = heldShape, let frame = stackFrames[held.page] else { return overlay.showShapeTabs([]) }
        // A line, an arrow or a circle is turned by its points, or turning means nothing; the rest keep the box's knob.
        let turns = ![.line, .arrow, .circle].contains(ShapeGeometry.kind(of: held.shape))
        overlay.showShapeTabs(ShapeTab.tabs(of: held.shape, origin: frame.origin), turns: turns)
    }

    /// The page a held shape lies on, in its own points: whiteboards too, at their own size.
    private func pageBounds(_ id: UUID) -> CGRect? {
        index(of: id).map { layout.localWorkspace($0) }
    }

    /// Takes hold of a held shape's tab where a touch came down, in stack points.
    func beginReshape(_ handle: ShapeHandle, from start: CGPoint) {
        guard !holdsInk, let held = heldShape, let strokes = document.loadedInk(held.page)?.strokes, strokes.indices.contains(held.index),
              let page = pages.first(where: { $0.id == held.page }), let bounds = pageBounds(held.page) else { return }
        if session.selection != nil { select(nil) }
        let stroke = strokes[held.index]
        reshaping = ShapeReshaping(handle: handle, shape: held.shape, page: held.page, index: held.index, stroke: stroke, start: start,
                                   color: ShapeReshaping.color(of: stroke, dark: page.inkAppearance(night: night) == .dark),
                                   bounds: bounds)
        snapFeedback.prepare()
        liftInk(pictured: false)
        trackReshape(to: start)
    }

    /// Draws the shape as the tab's drag has changed it so far, with the box, the tabs and the tag following it.
    func trackReshape(to point: CGPoint) {
        guard var shaping = reshaping, let overlay = inkLasso, let frame = stackFrames[shaping.page], bakedScale > 0 else { return }
        let snapped = shaping.follow(point)
        if snapped { snapFeedback.selectionChanged() }
        reshaping = shaping
        let shape = shaping.latest, origin = frame.origin
        let outline = shape.controlPoints(startingNear: .zero).map { CGPoint(x: $0.x + origin.x, y: $0.y + origin.y) }
        let tabs = ShapeTab.tabs(of: shape, origin: origin)
        let dragged = tabs.first { $0.handle.kind == shaping.handle.kind && $0.handle.index == shaping.handle.index }?.at ?? shaping.start
        if let stroke = ShapeGeometry.reshaped(shaping.stroke, as: shape) {
            overlay.showSelection(InkLasso.box(of: [shaping.page: [0]], turn: inkTurn, drawings: [shaping.page: PKDrawing(strokes: [stroke])], frames: stackFrames))
        }
        overlay.showReshape(outline, color: shaping.color, width: ShapeReshaping.width(of: shaping.stroke), tabs: tabs, tag: ShapeReadout.tag(shape), near: dragged)
    }

    /// Puts the shape down where the touch lifted, in stack points, as one undo step.
    func endReshape(at point: CGPoint) {
        trackReshape(to: point)
        guard let shaping = reshaping else { return }
        reshaping = nil
        guard shaping.latest != shaping.shape else {
            restoreLiftedInk()
            return setInkSelection(inkSelection, turn: inkTurn, sameLook: true)
        }
        commitShape(shaping.latest, page: shaping.page, index: shaping.index)
    }

    /// Lets go of a tab's drag, the shape and its box as they were.
    func cancelReshape() {
        guard reshaping != nil else { return }
        reshaping = nil
        restoreLiftedInk()
        setInkSelection(inkSelection, turn: inkTurn, sameLook: true)
    }

    /// A step on a shape's tab from an assistive technology, as one undo step. None that would take the point off its page.
    private func stepShape(_ handle: ShapeHandle, up: Bool) {
        settleInkTrial()
        guard !holdsInk, !document.isReadOnly, let held = heldShape, let shape = ShapeGeometry.stepped(handle, of: held.shape, up: up), shape != held.shape,
              let bounds = pageBounds(held.page), ShapeReshaping.keeps(handle, of: shape, on: bounds) else { return }
        commitShape(shape, page: held.page, index: held.index)
    }

    /// Redraws the held stroke as `shape`, as one undo step, and keeps it caught.
    private func commitShape(_ shape: SnappedShape, page: UUID, index: Int) {
        guard let ink = document.loadedInk(page), ink.strokes.indices.contains(index), let stroke = ShapeGeometry.reshaped(ink.strokes[index], as: shape) else {
            restoreLiftedInk()
            return setInkSelection(inkSelection, turn: inkTurn, sameLook: true)
        }
        var strokes = ink.strokes
        strokes[index] = stroke
        isMovingInk = true
        let done = document.updateInk([page: PKDrawing(strokes: strokes)], actionName: String(localized: "Change Shape"))
        isMovingInk = false
        inkLasso?.drop()
        if !done { restoreLiftedInk() }
        setInkSelection(inkSelection, turn: inkTurn, sameLook: true)
    }

    /// The pages follow the fingers. A pinch moves them itself.
    @objc private func scrolledUnderHeldInk(_ gesture: UIPanGestureRecognizer) {
        let moved = gesture.translation(in: view)
        gesture.setTranslation(.zero, in: view)
        guard gesture.state == .changed, lassoMoveOrigin != nil, !scrollView.isZooming, !isBaking else { return }
        let target = clamped(CGPoint(x: scrollView.contentOffset.x - moved.x, y: scrollView.contentOffset.y - moved.y))
        if target != scrollView.contentOffset { scrollView.contentOffset = target }
    }

    /// How near the top or the foot of the pages held ink starts to scroll them, and how fast at the very edge, in points a second.
    private static let heldInkReach: CGFloat = 56
    private static let heldInkSpeed: CGFloat = 900

    /// Not until the ink has been carried some way, so that picking it up beside an edge scrolls nothing.
    @objc private func scrollHeldInk(_ link: CADisplayLink) {
        guard lassoMoveOrigin != nil, let holder = lassoHolder, !scrollView.isDragging, !scrollView.isZooming, !isBaking else { return }
        let travel = holder.translation(in: view), touch = holder.location(in: view), area = readableArea, reach = Self.heldInkReach
        guard hypot(travel.x, travel.y) >= 24 else { return }
        let depth = touch.y < area.minY + reach ? touch.y - area.minY - reach : touch.y > area.maxY - reach ? touch.y - area.maxY + reach : 0
        guard depth != 0 else { return }
        let step = max(-1, min(1, depth / reach)) * Self.heldInkSpeed * CGFloat(link.targetTimestamp - link.timestamp)
        let target = clamped(CGPoint(x: scrollView.contentOffset.x, y: scrollView.contentOffset.y + step))
        if target != scrollView.contentOffset { scrollView.contentOffset = target }
    }

    /// Selects the ink inside an outline given in the page stack's points, as if a lasso had been drawn there.
    func catchInk(inside outline: [CGPoint]) {
        catchInk(inside: outline, rule: nil)
    }

    /// The catch H is geometry *and* the Select filters (D01): the type
    /// filter and locked-object switch are read from the session here,
    /// so turning a kind off (录音, say) really keeps it out of the
    /// lasso, ink included as its own kind. Hidden/locked layers never
    /// hit, whatever the switches say; 只选当前层 narrows further.
    /// 拖扫 sweeps a disc along the trajectory and is always touching.
    /// H then combines with the standing selection S by `combine`.
    private func catchInk(inside outline: [CGPoint], rule: OwlLassoRule?,
                          shape: OwlLassoShape = .free, combine: OwlLassoCombine = .replace,
                          sweepRadius: CGFloat = 24) {
        guard inkLasso != nil, shape == .sweep ? !outline.isEmpty : outline.count >= 3 else { return }
        settleInkTrial()
        let rule = shape == .sweep ? OwlLassoRule.touching : rule
        let typeFilter = session.owlTypeFilter
        let selectLocked = session.owlSelectLocked
        let currentLayerOnly = session.owlSelectCurrentLayerOnly
        func kindAllowed(_ key: String) -> Bool { typeFilter.isEmpty || typeFilter.contains(key) }
        var caught: InkSelection = [:], objects: LassoObjectSelection = [:]
        let drawn = ShapeRecognizer.bounds(of: outline)
        let box = shape == .sweep ? drawn.insetBy(dx: -sweepRadius, dy: -sweepRadius) : drawn
        for (id, work) in workspaceFrames where work.intersects(box) {
            guard let index = index(of: id) else { continue }
            let owner = pages[index]
            let layers = OwlLayers.layers(forPage: owner, notebook: document.id)
            let current = OwlLayers.currentID(notebook: document.id, layers: layers, page: owner)
            func layerAllowed(_ tag: String?) -> Bool {
                !OwlLayerLogic.isProtected(tagged: tag, in: layers) &&
                (!currentLayerOnly || OwlLayerLogic.resolve(tagged: tag, in: layers)?.id == current)
            }
            func catchAllowed(_ item: PageItem) -> Bool {
                LassoObjects.isSelectable(item, notebook: document.id, page: owner) &&
                kindAllowed(item.owlKindKey) && (selectLocked || !item.owlLocked)
                    && layerAllowed(item.raw["layer"]?.stringValue)
            }
            let frame = layout.frames[index]
            let local = outline.map { CGPoint(x: $0.x - frame.minX, y: $0.y - frame.minY) }
            let area = layout.localWorkspace(index)
            let region = shape == .sweep ? OwlLassoRegion(sweep: local, radius: sweepRadius)
                : rule == nil ? nil : OwlLassoRegion(local)
            if kindAllowed("ink"),
               let ink = document.loadedInk(id), !ink.strokes.isEmpty, let page = document.pages.first(where: { $0.id == id }) {
                let found = if let region, let rule {
                    InkLasso.strokes(in: ink, inside: region, rule: rule, on: area)
                } else {
                    InkLasso.strokes(in: ink, inside: local)
                }
                let inkLayers = OwlLayers.inkLayerMap(of: page)
                caught[id] = found.filter {
                    ink.strokes.indices.contains($0)
                        && layerAllowed(inkLayers[OwlLayers.strokeKey(ink.strokes[$0])])
                }
            }
            guard !document.isReadOnly, let slot = slots[id], slot.card == nil, slot.page.hasItems else { continue }
            let localBounds = box.offsetBy(dx: -frame.minX, dy: -frame.minY)
            let ids = slot.page.items.lazy.filter {
                guard catchAllowed($0) else { return false }
                if let rule, let region { return LassoObjects.catches($0, in: region, rule: rule, page: area) }
                return LassoObjects.catches($0, in: local, bounds: localBounds, page: area)
            }.map(\.id)
            // A screenshot/time-chip pair is one logical object: it joins
            // only when both halves pass the filters, so turning 时间卡
            // off really keeps the pair out instead of the companion
            // riding in behind the screenshot.
            let pairs = OwlVideoItemPairs(slot.page.items)
            let allowed = Set(slot.page.items.filter(catchAllowed).map(\.id))
            objects[id] = pairs.expanded(Set(ids)).filter {
                allowed.contains($0) && (pairs.companion(of: $0).map { allowed.contains($0) } ?? true)
            }
        }
        // S ∘ H: 替换 S=H, 加选 S∪H, 减选 S−H.
        var combinedInk = caught, combinedObjects = objects
        switch combine {
        case .replace:
            break
        case .add:
            combinedInk = inkSelection
            for (page, indices) in caught {
                combinedInk[page] = Array(Set(combinedInk[page] ?? []).union(indices)).sorted()
            }
            combinedObjects = objectSelection
            for (page, ids) in objects { combinedObjects[page, default: []].formUnion(ids) }
        case .subtract:
            combinedInk = inkSelection.mapValues { $0 }
            for (page, indices) in caught {
                combinedInk[page] = (combinedInk[page] ?? []).filter { !indices.contains($0) }
            }
            combinedObjects = objectSelection
            for (page, ids) in objects { combinedObjects[page]?.subtract(ids) }
        }
        setInkSelection(combinedInk, objects: combinedObjects)
        let count = session.inkSelectionCount, items = session.lassoObjectCount
        let announcement = items > 0 ? String(localized: "Selection contains \(count) strokes and \(items) objects")
            : count == 0 ? String(localized: "Nothing selected") : String(localized: "\(count) strokes selected")
        LegacyAccessibility.Announcement(announcement).post()
    }

    /// While it is dragged the selected ink is drawn by the overlay, and the canvases draw their pages without it.
    /// A shape being reshaped is drawn as an outline instead of a picture.
    private func liftInk(pictured: Bool = true) {
        guard let overlay = inkLasso else { return }
        var images: [(image: UIImage, rect: CGRect)] = []
        let frames = stackFrames, screen = traitCollection.displayScale
        for (id, indices) in inkSelection {
            guard let ink = document.loadedInk(id), let frame = frames[id], let page = pages.first(where: { $0.id == id }) else { continue }
            let picked = OwlLayers.displayInk(ink.keepingStrokes(at: Set(indices)), page: page, notebook: document.id)
            let bounds = picked.bounds.insetBy(dx: -2, dy: -2)
            guard pictured, !bounds.isNull, !bounds.isEmpty else {
                if !pictured, let canvas = canvases[id] { applyingDrawing { canvas.ink = layerShown(ink.removingStrokes(at: Set(indices)), on: id) } }
                continue
            }
            var image: UIImage?
            let appearance = page.inkAppearance(night: night)
            UITraitCollection(userInterfaceStyle: appearance).performAsCurrent {
                // Broad lassos on big PDF pages/boards should not allocate a full-size bitmap at maximum zoom.
                let pixelScale = PageItemView.drawingScale(for: bounds.size, screen: min(screen * bakedScale, 6))
                image = Self.picture(of: picked, in: bounds, scale: pixelScale, appearance: appearance)
            }
            if let image { images.append((image, bounds.offsetBy(dx: frame.minX, dy: frame.minY))) }
            if let canvas = canvases[id] {
                applyingDrawing { canvas.ink = layerShown(ink.removingStrokes(at: Set(indices)), on: id) }
            }
        }
        var objects: [(view: UIView, box: InkBox)] = []
        for (id, items) in visibleLassoObjects {
            guard let slot = slots[id], let frame = frames[id] else { continue }
            for item in items {
                guard let original = slot.itemViews[item.id], !original.isHidden,
                      let snapshot = original.snapshotView(afterScreenUpdates: false) else { continue }
                var box = LassoObjects.box(of: item)
                box.center = CGPoint(x: box.center.x + frame.minX, y: box.center.y + frame.minY)
                objects.append((snapshot, box))
                liftedObjectIDs[id, default: []].insert(item.id)
                original.isHidden = true
            }
        }
        overlay.lift(images, objects: objects)
    }

    /// The picture of ink the lasso has lifted. Highlights kept even are laid as they are on the page, each over the
    /// ones before it and all at their strength, with the rest of the ink over them.
    static func picture(of ink: PKDrawing, in bounds: CGRect, scale: CGFloat, appearance: UIUserInterfaceStyle) -> UIImage {
        let strokes = ink.strokes
        guard EvenHighlights.isOn, strokes.contains(where: { $0.ink.inkType == .marker }) else { return ink.image(from: bounds, scale: scale) }
        let marks = EvenHighlights.marks(of: strokes, onDark: true, appearance: appearance)
        let rest = PKDrawing(strokes: strokes.filter { $0.ink.inkType != .marker })
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
            EvenHighlights.draw(marks, in: context.cgContext, onDark: true)
            if !rest.strokes.isEmpty { rest.image(from: bounds, scale: scale).draw(in: bounds) }
        }
    }

    private func restoreLiftedObjects() {
        for (page, ids) in liftedObjectIDs {
            for id in ids {
                if let slot = slots[page], let item = slot.itemViews[id] {
                    item.isHidden = OwlLayerLogic.isHidden(tagged: item.item.raw["layer"]?.stringValue,
                        in: OwlLayers.layers(forPage: slot.page, notebook: document.id))
                }
            }
        }
        liftedObjectIDs = [:]
    }

    private func restoreLiftedInk() {
        restoreLiftedObjects()
        inkLasso?.drop()
        for id in inkSelection.keys {
            if let canvas = canvases[id], let ink = document.loadedInk(id) { show(ink, in: canvas) }
        }
    }

    /// While caught ink is held the overlay draws it, so a canvas made meanwhile shows its page without it.
    private func withoutHeldInk(_ ink: PKDrawing, on pageID: UUID?) -> PKDrawing {
        guard holdsInk, let pageID, let indices = inkSelection[pageID] else { return ink }
        return ink.removingStrokes(at: Set(indices))
    }

    /// Commits a drag, or a copy, as one undo step across every page it touched.
    private func moveInkSelection(by delta: CGSize, copying: Bool) {
        guard copying || delta != .zero else { return restoreLiftedInk() }
        if !objectSelection.isEmpty { return moveLassoObjects(by: delta, copying: copying) }
        changeInkSelection(by: CGAffineTransform(translationX: delta.width, y: delta.height), copying: copying,
                           actionName: copying ? String(localized: "Duplicate Ink") : String(localized: "Move Ink"))
    }

    private func moveLassoObjects(by delta: CGSize, copying: Bool) {
        let pickedAll = boundLassoObjects
        guard !document.isReadOnly, pickedAll.mapValues({ Set($0.map(\.id)) }) == objectSelection
        else { return restoreLiftedInk() }
        let picked = pickedAll
        if !copying, picked.values.contains(where: { $0.contains(where: \.owlLocked) }) {
            session.owlNotice("选区包含锁定对象，未移动。请先解锁或移出选区")
            return restoreLiftedInk()
        }
        let ink = liveInk
        let frames = stackFrames.filter { id, _ in
            inkSelection[id] != nil || picked[id] != nil ||
                (slots[id].map { $0.card == nil } == true && (inkSelection.isEmpty || ink[id] != nil))
        }
        var itemsByPage: [UUID: [PageItem]] = [:]
        for id in frames.keys {
            if let index = index(of: id) { itemsByPage[id] = pages[index].items }
        }
        var offset = delta
        let workspaces = workspaceFrames.filter { frames[$0.key] != nil }
        var placed = LassoObjects.changed(picked, by: offset, copying: copying, pages: itemsByPage, frames: frames, workspaces: workspaces)
        if copying, placed == nil {
            // Near a page edge, try the other side, or leave copies on top rather than off the paper.
            for candidate in [CGSize(width: -delta.width, height: delta.height), CGSize(width: delta.width, height: -delta.height),
                              CGSize(width: -delta.width, height: -delta.height), .zero] {
                placed = LassoObjects.changed(picked, by: candidate, copying: true, pages: itemsByPage, frames: frames, workspaces: workspaces)
                if placed != nil { offset = candidate; break }
            }
        }
        guard var placed else { return restoreLiftedInk() }
        if copying {
            // Copies of locked objects come unlocked, as the Edit Menu's
            // duplicate leaves them.
            var items = placed.items
            for (page, ids) in placed.selection {
                items[page] = items[page]?.map { item in
                    var item = item
                    if ids.contains(item.id) { item.owlLocked = false }
                    return item
                }
            }
            placed = (items: items, selection: placed.selection)
        }
        let movedInk = InkLasso.moved(inkSelection, by: offset, copying: copying, drawings: ink, frames: frames, workspaces: workspaces)
        guard inkSelection.isEmpty || !movedInk.drawings.isEmpty else { return restoreLiftedInk() }
        let action = copying ? String(localized: "Duplicate Selection") : String(localized: "Move Selection")
        restoreLiftedObjects()
        isMovingInk = true
        let done = document.updateLasso(ink: movedInk.drawings, items: placed.items, actionName: action, copiedFrom: movedInk.copiedFrom)
        isMovingInk = false
        inkLasso?.drop()
        if done { setInkSelection(movedInk.selection, turn: inkTurn, sameLook: true, objects: placed.selection) }
        else { restoreLiftedInk() }
    }

    /// Puts caught ink down changed, or a copy of it, as one undo step across every page it touched. Its box keeps
    /// whatever turn the ink has been given.
    private func changeInkSelection(by change: CGAffineTransform, copying: Bool = false, actionName: String) {
        guard !inkSelection.isEmpty else { return restoreLiftedInk() }
        let changed = InkLasso.changed(inkSelection, by: change, copying: copying, drawings: liveInk, frames: stackFrames, workspaces: workspaceFrames)
        guard !changed.drawings.isEmpty else { return restoreLiftedInk() }
        let turn = InkBox(center: .zero, size: CGSize(width: 1, height: 1), turn: inkTurn).applying(change).turn
        isMovingInk = true
        let done = document.updateInk(changed.drawings, actionName: actionName, copiedFrom: changed.copiedFrom)
        isMovingInk = false
        inkLasso?.drop()
        // Ink that was only moved, or copied as it is, looks as it did.
        let moved = change.a == 1 && change.b == 0 && change.c == 0 && change.d == 1
        if done { setInkSelection(changed.selection, turn: turn, sameLook: moved) } else { restoreLiftedInk() }
    }

    /// Move exact positions in each original drawing. A stale catch, a
    /// preview being dragged, or a half-finished style edit is not movable.
    func subdocumentStrokeIndices() -> [UUID: [Int]]? {
        guard !document.isReadOnly, !holdsInk, !isMovingInk, inkTrial == nil,
              session.owlLassoObjects == objectSelection,
              Set(inkSelection.keys) == session.owlInkPageIDs,
              inkSelection.values.reduce(0, { $0 + $1.count }) == session.inkSelectionCount else { return nil }
        for id in inkSelection.keys {
            guard let original = caughtPages[id], let live = document.loadedInk(id),
                  InkLasso.sameStrokes(original, live),
                  original.strokes.map(InkLasso.key) == live.strokes.map(InkLasso.key) else { return nil }
        }
        return inkSelection
    }

    func selectedStrokeIndicesForReplacement(pageID: UUID) -> [Int]? {
        guard !document.isReadOnly, !holdsInk, inkTrial == nil, inkSelection.count == 1,
              let indices = inkSelection[pageID], !indices.isEmpty,
              session.owlLassoObjects == objectSelection,
              indices.count == session.inkSelectionCount else { return nil }
        return indices
    }

    func selectPastedLasso(pageID: UUID, ids: Set<UUID>, strokes: Range<Int>) {
        guard !strokes.isEmpty else { return }
        if inkLasso == nil { toolbox.take(.lasso) }
        setInkSelection([pageID: Array(strokes)], objects: [pageID: ids])
    }

    func duplicateLassoInPlace() {
        guard !document.isReadOnly, !holdsInk else { return }
        settleInkTrial()
        moveInkSelection(by: .zero, copying: true)
    }

    var displayPixelInPage: CGFloat {
        1 / max(0.001, effectiveScale * traitCollection.displayScale)
    }

    func keepOnlySelectedInk() {
        guard !holdsInk, !inkSelection.isEmpty else { return }
        settleInkTrial()
        setInkSelection(inkSelection, turn: inkTurn, sameLook: true, objects: [:])
    }

    func selectPageContents(pageID: UUID, invert: Bool, previous: Set<UUID>) {
        guard !document.isReadOnly, let index = index(of: pageID),
              let drawing = document.loadedInk(pageID), !holdsInk else {
            session.owlNotice("请先回到可编辑的页面，等笔迹载入后再选择")
            return
        }
        settleInkTrial()
        let page = pages[index], layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let current = OwlLayers.currentID(notebook: document.id, layers: layers, page: page)
        let kinds = session.owlTypeFilter
        func accepts(_ tag: String?, kind: String) -> Bool {
            (kinds.isEmpty || kinds.contains(kind))
                && !OwlLayerLogic.isProtected(tagged: tag, in: layers)
                && (!session.owlSelectCurrentLayerOnly || OwlLayerLogic.resolve(tagged: tag, in: layers)?.id == current)
        }
        let previousInk = Set(inkSelection[pageID] ?? [])
        let map = OwlLayers.inkLayerMap(of: page)
        let indices = drawing.strokes.indices.filter { i in
            (!invert || !previousInk.contains(i))
                && accepts(map[OwlLayers.strokeKey(drawing.strokes[i])], kind: "ink")
        }
        let items = page.items
        let pairs = OwlVideoItemPairs(items)
        let allowed = Set(items.filter {
            $0.content != .unknown && !$0.isPDFLink && !$0.isOverInk
                && (session.owlSelectLocked || !$0.owlLocked)
                && accepts($0.raw["layer"]?.stringValue, kind: $0.owlKindKey)
        }.map(\.id))
        let ids = allowed.filter { id in
            (!invert || !previous.contains(id)) && (pairs.companion(of: id).map {
                allowed.contains($0) && (!invert || !previous.contains($0))
            } ?? true)
        }
        if indices.isEmpty && ids.isEmpty {
            if invert { clearInkSelection(); session.owlClearMulti(); select(nil) }
            session.owlNotice(invert ? "反选后没有剩余内容" : "当前筛选条件下没有可选内容")
            return
        }
        if inkLasso == nil { toolbox.take(.lasso); updateInkLasso() }
        guard inkLasso != nil else { session.owlNotice("请先开启套索工具"); return }
        setInkSelection([pageID: indices], objects: [pageID: ids])
        session.owlNotice("已选中 \(indices.count) 笔、\(ids.count) 个对象")
    }

    func nudgeLasso(dx: CGFloat, dy: CGFloat) {
        guard !document.isReadOnly, !holdsInk else { return }
        settleInkTrial()
        moveInkSelection(by: CGSize(width: dx, height: dy), copying: false)
    }

    var lassoSize: CGSize? { lassoBox()?.bounds.size }

    func rotateLasso(radians: CGFloat) {
        guard radians.isFinite else { return }
        transformLasso(angle: radians, action: "旋转选区")
    }

    func scaleLasso(_ factors: CGSize) {
        guard factors.width.isFinite, factors.height.isFinite, factors.width > 0, factors.height > 0 else { return }
        transformLasso(factors: factors, action: "缩放选区")
    }

    func mirrorLasso(horizontal: Bool) {
        transformLasso(mirror: horizontal, action: horizontal ? "水平翻转" : "垂直翻转")
    }

    /// Validate both halves before writing anything. The transform origin is
    /// shared by PencilKit and page objects, in page-stack coordinates.
    private func transformLasso(angle: CGFloat = 0, factors: CGSize = CGSize(width: 1, height: 1),
                                mirror: Bool? = nil, action: String) {
        guard !document.isReadOnly, !holdsInk else { return }
        settleInkTrial()
        let ids = Set(inkSelection.keys).union(objectSelection.keys)
        guard ids.count == 1, let pageID = ids.first, let frame = stackFrames[pageID],
              let room = workspaceFrames[pageID], let pageIndex = index(of: pageID),
              let box = lassoBox() else {
            session.owlNotice("请在同一页变换选区，跨页内容已保留")
            return
        }
        let page = pages[pageIndex]
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let map = OwlLayers.inkLayerMap(of: page)
        if let indices = inkSelection[pageID] {
            guard let ink = document.loadedInk(pageID), indices.allSatisfy({ i in
                ink.strokes.indices.contains(i) &&
                !OwlLayerLogic.isProtected(tagged: map[OwlLayers.strokeKey(ink.strokes[i])], in: layers)
            }) else { session.owlNotice("笔迹已变化或受到保护，未修改"); return }
        }
        let pivot = box.center
        let change = CGAffineTransform(translationX: pivot.x, y: pivot.y)
            .rotated(by: angle)
            .scaledBy(x: mirror == true ? -1 : factors.width,
                      y: mirror == false ? -1 : factors.height)
            .translatedBy(x: -pivot.x, y: -pivot.y)
        let selected = objectSelection[pageID] ?? []
        let original = page.items
        let pairs = OwlVideoItemPairs(original)
        let expanded = pairs.expanded(selected)
        let picked = original.filter { expanded.contains($0.id) }
        guard picked.count == expanded.count, Set(picked.map(\.id)) == expanded,
              picked.allSatisfy({ !$0.owlLocked && !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers) }) else {
            session.owlNotice("选区含锁定或不可用对象，未修改")
            return
        }
        var items = original
        for i in items.indices where selected.contains(items[i].id) {
            let old = items[i].center
            let next = CGPoint(x: old.x + frame.minX, y: old.y + frame.minY).applying(change)
            items[i].center = CGPoint(x: next.x - frame.minX, y: next.y - frame.minY)
            if let mirror { items[i].owlReflect(horizontal: mirror) }
            if angle != 0 { items[i].rotation += angle }
            items[i].owlScaleContent(factors)
        }
        pairs.reconcileGeometry(&items, before: original, selected: selected)
        guard items.allSatisfy({ item in
            !expanded.contains(item.id) || room.contains(CGPoint(x: item.center.x + frame.minX, y: item.center.y + frame.minY))
        }) else { session.owlNotice("变换会将对象移出可编辑范围，已保留原选区"); return }
        let moved = InkLasso.changed(inkSelection, by: change, drawings: liveInk,
                                     frames: [pageID: frame], workspaces: [pageID: room])
        guard inkSelection.isEmpty || (moved.drawings[pageID] != nil &&
                    moved.selection[pageID]?.count == inkSelection[pageID]?.count) else {
            session.owlNotice("变换会将笔迹移出可编辑范围，已保留原选区")
            return
        }
        isMovingInk = true
        let done = document.updateLasso(ink: moved.drawings, items: selected.isEmpty ? [:] : [pageID: items],
                                        actionName: action)
        isMovingInk = false
        if done {
            let turn = selected.isEmpty && mirror == nil && factors.width == factors.height ? inkTurn + angle : 0
            setInkSelection(moved.selection, turn: turn, objects: [pageID: selected])
        }
    }

    func duplicateInkSelection() {
        guard !document.isReadOnly, !holdsInk else { return }
        settleInkTrial()
        moveInkSelection(by: CGSize(width: 18, height: 18), copying: true)
    }

    func deleteInkSelection() {
        settleInkTrial()
        removeInkSelection(actionName: objectSelection.isEmpty ? String(localized: "Delete Ink") : String(localized: "Delete Selection"))
    }

    // MARK: The look of caught ink

    /// What is shown on caught ink without being saved: a line, or a colour.
    private enum InkTry: Equatable {
        case line(InkLine)
        case tint(UInt32)

        var isLine: Bool {
            if case .line = self { true } else { false }
        }
    }

    /// A trial: the newest line or colour asked for, the one the pages show with their ink as it then is, and what
    /// is still being worked out or drawn.
    private struct InkTrial {
        let id: Int
        var tried: InkTry
        var shown: InkTry?
        var pages: [UUID: PKDrawing] = [:]
        var isWorking = false
        /// The canvases still drawing what they were last given. The next try waits for them.
        var rendering: Set<ObjectIdentifier> = []
        /// Whether highlighter, and whether other ink, is caught on each page: which of its two canvases will draw.
        var marks: [UUID: Set<Bool>] = [:]
    }

    /// How long a canvas is waited for before the next try is put on it regardless, in seconds.
    private static let inkTrialPatience = 0.25

    /// Whether what is caught can be given another colour or line just now.
    private var canRestyleInk: Bool { !document.isReadOnly && !inkSelection.isEmpty && !holdsInk }

    /// The pages holding what is caught, as the document has them.
    private func inkUnderSelection() -> [UUID: PKDrawing] {
        var result: [UUID: PKDrawing] = [:]
        for id in inkSelection.keys { result[id] = document.loadedInk(id) }
        return result
    }

    /// Keeps the caught pages as the document now has them, and tells the editor how what is caught looks.
    private func noteCaughtInk(sameLook: Bool = false) {
        caughtPages = inkUnderSelection()
        guard !sameLook else { return }
        let strokes = pages.flatMap { page -> [PKStroke] in
            guard let indices = inkSelection[page.id], let all = caughtPages[page.id]?.strokes else { return [] }
            return indices.compactMap { all.indices.contains($0) ? all[$0] : nil }
        }
        let look = InkRestyle.look(of: strokes)
        if session.inkLook != look { session.inkLook = look }
    }

    /// All of what is caught has one colour now; its lines are as they were.
    private func noteTint(_ tint: UInt32) {
        guard var look = session.inkLook, look.tints != [tint] else { return }
        look.tints = [tint]
        session.inkLook = look
    }

    /// Puts caught ink down looking different, as one undo step. No stroke changes its place.
    private func restyleInk(_ restyled: [UUID: PKDrawing], actionName: String) -> Bool {
        guard !restyled.isEmpty else { return false }
        isMovingInk = true
        let done = document.updateInk(restyled, actionName: actionName)
        isMovingInk = false
        return done
    }

    /// The pages on which a colour changes a caught stroke.
    private nonisolated static func tinted(_ selection: InkSelection, _ tint: UInt32, in ink: [UUID: PKDrawing]) -> [UUID: PKDrawing] {
        InkRestyle.tinted(selection, tint, in: ink).filter { page, _ in
            guard let was = ink[page]?.strokes else { return false }
            return (selection[page] ?? []).contains { was.indices.contains($0) && ToolPreset.bytes(of: was[$0].ink.color) | 0xFF != tint }
        }
    }

    /// The caught ink's pages as a trial shows them, every one of them, reckoned from the ink as the document has it.
    private nonisolated static func pages(trying tried: InkTry, on selection: InkSelection, in ink: [UUID: PKDrawing]) -> [UUID: PKDrawing] {
        switch tried {
        case .line(let line): InkRestyle.lined(selection, line, in: ink)
        case .tint(let tint): ink.merging(tinted(selection, tint, in: ink)) { $1 }
        }
    }

    /// A colour being tried is settled first; a line being tried goes on over the new colour.
    func tintInkSelection(_ tint: UInt32) {
        guard canRestyleInk else { return }
        settleInkTint()
        let tint = tint | 0xFF
        guard restyleInk(Self.tinted(inkSelection, tint, in: inkUnderSelection()), actionName: String(localized: "Change Ink Colour")) else { return }
        heldLoop = nil
        noteCaughtInk(sameLook: true)
        noteTint(tint)
        if let tried = inkTrial?.tried {
            inkTrial = nil
            tryInk(tried)
        }
        LegacyAccessibility.Announcement(String(localized: "Ink colour changed")).post()
    }

    func tryInkLine(_ line: InkLine) { tryInk(.line(line)) }

    func tryInkTint(_ tint: UInt32) { tryInk(.tint(tint | 0xFF)) }

    func settleInkLine() {
        if inkTrial?.tried.isLine == true { settleInkTrial() }
    }

    func settleInkTint() {
        if inkTrial?.tried.isLine == false { settleInkTrial() }
    }

    /// A line and a colour are not tried together: the one that was showing is settled before the other is tried.
    private func tryInk(_ tried: InkTry) {
        guard canRestyleInk else { return }
        if let trial = inkTrial, trial.tried.isLine != tried.isLine { settleInkTrial() }
        if inkTrial == nil {
            inkTrialCount += 1
            inkTrial = InkTrial(id: inkTrialCount, tried: tried)
        }
        inkTrial?.tried = tried
        showTriedInk()
    }

    /// Puts the newest try on the pages once they have drawn the last: PencilKit draws every drawing it is given,
    /// one after another. A large catch is worked out off the main thread, so what slides stays smooth.
    private func showTriedInk() {
        guard let trial = inkTrial, !trial.isWorking, trial.rendering.isEmpty, trial.shown != trial.tried else { return }
        let tried = trial.tried, id = trial.id, selection = inkSelection, ink = inkUnderSelection(), turn = inkTurn, frames = stackFrames
        guard session.inkSelectionCount > inkTrialAtOnce else {
            let pages = Self.pages(trying: tried, on: selection, in: ink)
            return show(pages, in: InkLasso.box(of: selection, turn: turn, drawings: pages, frames: frames), trying: tried, for: id)
        }
        inkTrial?.isWorking = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let pages = PageStackController.pages(trying: tried, on: selection, in: ink)
            let box = InkLasso.box(of: selection, turn: turn, drawings: pages, frames: frames)
            await self?.show(pages, in: box, trying: tried, for: id)
        }
    }

    /// Shows the caught ink as worked out for a trial, in the box that goes round it, unless that trial is over.
    private func show(_ pages: [UUID: PKDrawing], in box: InkBox?, trying tried: InkTry, for id: Int) {
        guard var trial = inkTrial, trial.id == id else { return }
        trial.isWorking = false
        trial.shown = tried
        trial.pages = pages
        for (page, ink) in pages {
            // A canvas that shows this already is given nothing to draw, so there is nothing of its to wait for.
            guard let canvas = canvases[page], canvas.isLoaded, let indices = inkSelection[page], Self.inkDiffers(canvas.ink, ink, at: indices) else { continue }
            applyingDrawing {
                canvas.ink = layerShown(ink, on: page)
                canvas.strokeCount = nil
            }
            // The highlighter's canvas draws only if highlighter was caught, and the page's own only if other ink was.
            let strokes = ink.strokes
            let marks = trial.marks[page] ?? Set(indices.compactMap { strokes.indices.contains($0) ? strokes[$0].ink.inkType == .marker : nil })
            trial.marks[page] = marks
            for layer in canvas.both where layer.window != nil && layer.drawing.strokes.contains(where: { marks.contains($0.ink.inkType == .marker) }) {
                trial.rendering.insert(ObjectIdentifier(layer))
            }
        }
        inkTrial = trial
        inkLasso?.showSelection(lassoBox(ink: box))
        guard !trial.rendering.isEmpty else { return showTriedInk() }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.inkTrialPatience) { [weak self] in
            guard let self, inkTrial?.id == id, inkTrial?.shown == tried, inkTrial?.rendering.isEmpty == false else { return }
            inkTrial?.rendering = []
            showTriedInk()
        }
    }

    /// A page's ink as a trial shows it, for a canvas made or shown again meanwhile. The zoom window shows what is saved.
    private func asTried(_ ink: PKDrawing, on pageID: UUID?) -> PKDrawing {
        guard let trial = inkTrial, trial.shown != nil, let pageID else { return ink }
        return trial.pages[pageID] ?? ink
    }

    /// Puts what is being tried down as one undo step, if it changes anything. No step is taken on while an undo
    /// is being carried out: the trial is let go instead.
    private func settleInkTrial() {
        guard let trial = inkTrial else { return }
        guard canRestyleInk, !document.undoManager.isUndoing, !document.undoManager.isRedoing else { return dropInkTrial() }
        let ink = inkUnderSelection(), tried = trial.tried
        let pages = (trial.shown == tried ? trial.pages : Self.pages(trying: tried, on: inkSelection, in: ink)).filter { page, shown in
            ink[page].map { Self.inkDiffers($0, shown, at: inkSelection[page] ?? []) } ?? false
        }
        guard !pages.isEmpty else { return dropInkTrial() }
        inkTrial = nil
        let done = restyleInk(pages, actionName: tried.isLine ? String(localized: "Change Ink Width") : String(localized: "Change Ink Colour"))
        // A page the try left as it was may still show an earlier one.
        showSavedInk(onPages: inkSelection.keys.filter { !done || pages[$0] == nil })
        setInkSelection(inkSelection, turn: inkTurn, sameLook: done && !tried.isLine)
        guard done else { return }
        if case .tint(let tint) = tried { noteTint(tint) }
        LegacyAccessibility.Announcement(tried.isLine ? String(localized: "Ink width changed") : String(localized: "Ink colour changed")).post()
    }

    @objc private func settleTriedInk() { settleInkTrial() }

    /// Ends a trial with nothing saved: the pages show their ink as the document holds it.
    private func dropInkTrial() {
        guard inkTrial != nil else { return }
        inkTrial = nil
        showSavedInk(onPages: Array(inkSelection.keys))
        inkLasso?.showSelection(lassoBox())
    }

    private func showSavedInk(onPages ids: [UUID]) {
        for id in ids {
            if let canvas = canvases[id], canvas.isLoaded, let ink = document.loadedInk(id) { show(ink, in: canvas) }
        }
    }

    /// Whether any of the strokes at `indices` looks different in the two drawings: a restyle changes a stroke's
    /// colour or the sizes of its points, and nothing else of it.
    private static func inkDiffers(_ one: PKDrawing, _ other: PKDrawing, at indices: [Int]) -> Bool {
        let was = one.strokes, now = other.strokes
        guard was.count == now.count else { return true }
        return indices.contains { index in
            guard was.indices.contains(index) else { return false }
            let before = was[index].path, after = now[index].path
            return was[index].ink.color != now[index].ink.color || before.count != after.count || zip(before, after).contains { $0.size != $1.size }
        }
    }

    private func removeInkSelection(actionName: String) {
        guard !document.isReadOnly, !holdsInk, hasLassoSelection else { return }
        let drawings = liveInk
        guard inkSelection.allSatisfy({ entry in
            guard let drawing = drawings[entry.key], let index = index(of: entry.key) else { return false }
            let page = pages[index], layers = OwlLayers.layers(forPage: page, notebook: document.id)
            let map = OwlLayers.inkLayerMap(of: page)
            return entry.value.allSatisfy { i in
                drawing.strokes.indices.contains(i) && !OwlLayerLogic.isProtected(
                    tagged: map[OwlLayers.strokeKey(drawing.strokes[i])], in: layers)
            }
        }) else { session.owlNotice("笔迹已变化或受保护，未删除"); return }
        let removed = InkLasso.removing(inkSelection, from: drawings)
        let bound = boundLassoObjects
        let items = bound.mapValues { Set($0.map(\.id)) }
        guard items == objectSelection else { session.owlNotice("对象已变化或受保护，未删除"); return }
        if bound.values.contains(where: { $0.contains(where: \.owlLocked) }) {
            session.owlNotice(String(localized: "对象已锁定，先解锁再删除"))
            return
        }
        var changed: [UUID: [PageItem]] = [:]
        for (page, ids) in items {
            if let index = index(of: page) { changed[page] = pages[index].items.filter { !ids.contains($0.id) } }
        }
        isMovingInk = true
        let done = changed.isEmpty ? document.updateInk(removed, actionName: actionName)
            : document.updateLasso(ink: removed, items: changed, actionName: actionName)
        isMovingInk = false
        if done { clearInkSelection() }
    }

    // MARK: Ink on the clipboard

    /// Use the first selected page as the coordinate origin. Paste in
    /// place then works on later pages, while page-to-page spacing survives.
    private func caughtInk() -> PKDrawing? {
        let pieces = selectedInkByPage()
        guard let first = pieces.first, pieces.count == inkSelection.count,
              pieces.reduce(0, { $0 + $1.ink.strokes.count }) == session.inkSelectionCount else { return nil }
        if pieces.count == 1 { return first.ink }
        let frames = stackFrames
        guard let start = frames[first.pageID]?.origin,
              pieces.allSatisfy({ frames[$0.pageID] != nil }) else { return nil }
        let strokes = pieces.flatMap { piece in
            let position = frames[piece.pageID]?.origin ?? start
            let origin = CGPoint(x: position.x - start.x, y: position.y - start.y)
            return piece.ink.strokes.map { stroke in
                var moved = stroke
                moved.transform = stroke.transform.concatenating(CGAffineTransform(translationX: origin.x, y: origin.y))
                return moved
            }
        }
        return strokes.isEmpty ? nil : PKDrawing(strokes: strokes)
    }

    func copyInkSelection() {
        settleInkTrial()
        guard objectSelection.isEmpty, let ink = caughtInk() else { return }
        guard InkClipboard.copy(ink) else { session.owlNotice("未能完整拷贝笔迹，原内容已保留"); return }
        session.owlRememberCopy([], ink: ink)
        LegacyAccessibility.Announcement(String(localized: "Copied")).post()
    }

    func cutInkSelection() {
        settleInkTrial()
        guard objectSelection.isEmpty, !document.isReadOnly, let ink = caughtInk() else { return }
        guard InkClipboard.copy(ink) else { session.owlNotice("未能完整写入剪贴板，未剪切"); return }
        session.owlRememberCopy([], ink: ink)
        removeInkSelection(actionName: String(localized: "Cut Ink"))
        if !hasLassoSelection { LegacyAccessibility.Announcement(String(localized: "Cut")).post() }
    }

    /// The page the clipboard's ink would go on: the one under `point` in the stack, or the one being written on.
    private func pasteTarget(at point: CGPoint?) -> (pageID: UUID, index: Int)? {
        guard !document.isReadOnly, inkLasso != nil || !isLocked else { return nil }
        let index = point.map { layout.ownerIndex(at: $0) ?? layout.pageIndex(atY: $0.y) } ?? pendingPage ?? currentPage
        guard layout.isLaidOut(index, in: pages), document.loadedInk(pages[index].id) != nil else { return nil }
        return (pages[index].id, index)
    }

    var canPasteInk: Bool { pasteTarget(at: nil) != nil && InkClipboard.hasInk }

    /// VoiceOver's Paste on a page, in place of a touch on its bare paper: the ink or the picture goes in the middle of what shows of it.
    private func pasteAction(on canvas: PageCanvasView?) -> UIAccessibilityCustomAction? {
        guard let id = canvas?.pageID, canvas !== zoomCanvas, let index = index(of: id), let middle = visibleCenter(ofPage: index) else { return nil }
        let frame = layout.frames[index], point = CGPoint(x: frame.minX + middle.x, y: frame.minY + middle.y)
        if InkClipboard.hasInk {
            guard pasteTarget(at: point)?.pageID == id else { return nil }
            return UIAccessibilityCustomAction(name: String(localized: "Paste")) { [weak self] _ in self?.pasteInk(at: point) ?? false }
        }
        guard canDraw, InkClipboard.pasteboard.hasImages else { return nil }
        return UIAccessibilityCustomAction(name: String(localized: "Paste Picture")) { [weak self] _ in self?.pastePicture(at: point) ?? false }
    }

    /// Puts the clipboard's pictures on the page under `point` in the stack, about that point, or makes each a page
    /// of its own before or after that one.
    @discardableResult
    func pastePicture(at point: CGPoint, placing: PicturePlacing = .here) -> Bool {
        guard canDraw, !pages.isEmpty,
              let images = InkClipboard.pasteboard.images, !images.isEmpty else { return false }
        let index = layout.ownerIndex(at: point) ?? layout.pageIndex(atY: point.y)
        switch placing {
        case .here:
            let frame = layout.frames[index]
            place(images, onPage: index, at: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY))
        case .pageBefore, .pageAfter:
            let editor = session, position = placing == .pageBefore ? index : index + 1
            document.perform { try? await editor.addPicturePages(images, at: position) }
        }
        return true
    }

    /// Puts the clipboard's ink on the page, about `point` in the stack or the middle of what shows, as one undo
    /// step. It is caught at once, with the lasso taken up if it wasn't in hand, so it can be moved to its place.
    @discardableResult
    func pasteInk(at point: CGPoint? = nil) -> Bool {
        guard let target = pasteTarget(at: point), let pasted = InkClipboard.ink() else { return false }
        settleInkTrial()
        guard let ink = document.loadedInk(target.pageID) else { return false }
        let frame = layout.frames[target.index]
        let center = point.map { CGPoint(x: $0.x - frame.minX, y: $0.y - frame.minY) } ?? visibleCenter(ofPage: target.index) ?? CGPoint(x: frame.width / 2, y: frame.height / 2)
        let placed = InkClipboard.placed(pasted, at: center, in: layout.localWorkspace(target.index))
        guard !placed.isEmpty else { return false }
        let strokes = ink.strokes + InkLasso.independentCopies(placed, avoiding: ink.strokes)
        isMovingInk = true
        let done = document.updateInk([target.pageID: PKDrawing(strokes: strokes)], actionName: String(localized: "Paste Ink"))
        isMovingInk = false
        guard done else { return false }
        if inkLasso == nil { toolbox.take(.lasso) }
        setInkSelection([target.pageID: Array(ink.strokes.count..<strokes.count)], objects: [:])
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        LegacyAccessibility.Announcement(String(localized: "\(session.inkSelectionCount) strokes selected")).post()
        return true
    }

    /// The ink that is selected, page by page from the top, for reading as text.
    func selectedInk() -> [PKDrawing] {
        selectedInkByPage().map(\.ink)
    }

    /// The same ink with the page each piece is on, for cutting a clipping out of the page.
    func selectedInkByPage() -> [(pageID: UUID, ink: PKDrawing)] {
        pages.compactMap { page in
            guard let indices = inkSelection[page.id], let ink = document.loadedInk(page.id) else { return nil }
            let picked = ink.keepingStrokes(at: Set(indices))
            return picked.strokes.isEmpty ? nil : (page.id, picked)
        }
    }

    /// Takes the selected ink off its pages and types `text` where the first of it was, as one undo step.
    func replaceInkSelection(with text: String) -> ItemSelection? {
        settleInkTrial()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard objectSelection.isEmpty, !trimmed.isEmpty, let page = pages.first(where: { inkSelection[$0.id]?.isEmpty == false }),
              let bounds = selectedInk().first?.bounds, !bounds.isNull else { return nil }
        var item = InkText.box(for: trimmed, replacing: bounds, pageSize: page.size)
        if let first = selectedInk().first?.strokes.first,
           let layer = OwlLayers.inkLayerMap(of: page)[OwlLayers.strokeKey(first)] {
            item.raw["layer"] = .string(layer)
        }
        let action = String(localized: "Turn Ink into Text")
        isMovingInk = true
        let done = document.updateInk(InkLasso.removing(inkSelection, from: liveInk), actionName: action)
        isMovingInk = false
        guard done else { return nil }
        document.updateItems(onPage: page.id, actionName: action) { $0.append(item) }
        setInkSelection([:])
        return ItemSelection(pageID: page.id, itemID: item.id)
    }

    // MARK: PDF text

    /// Puts an overlay over the pages that takes the touches: one finger or the Pencil selects, two fingers still scroll.
    func setSelectingText(_ selecting: Bool) {
        guard selecting != (textOverlay != nil), isViewLoaded else { return }
        if selecting {
            select(nil)
            let overlay = TextSelectOverlay(frame: contentView.bounds)
            overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.scale = bakedScale
            overlay.addGestureRecognizer(textPan)
            overlay.addGestureRecognizer(textTap)
            contentView.addSubview(overlay)
            if let zoomTarget { contentView.bringSubviewToFront(zoomTarget) }
            textOverlay = overlay
            let index = pendingPage ?? currentPage
            if pages.indices.contains(index), case .pdf(let file, let pdfIndex) = pages[index].background {
                let url = document.package.assetURL(file)
                Task { [pdfText] in await pdfText.prepare(file: url, index: pdfIndex) }
            }
        } else {
            textOverlay?.removeFromSuperview()
            textOverlay = nil
            textAnchor = nil
            textRequest += 1
            setTextSelection(nil)
        }
        lockDidChange()
    }

    /// The PDF page under a point of the stack, and the point on that page.
    private func pdfPage(at point: CGPoint) -> (index: Int, point: CGPoint)? {
        let index = layout.pageIndex(atY: point.y)
        guard layout.isLaidOut(index, in: pages), layout.frames[index].contains(point), case .pdf = pages[index].background else { return nil }
        return (index, CGPoint(x: point.x - layout.frames[index].minX, y: point.y - layout.frames[index].minY))
    }

    /// A drag selects from the letter it began on to the letter it has reached, the way text is selected anywhere.
    @objc private func textPanned(_ gesture: UIPanGestureRecognizer) {
        guard textOverlay != nil, bakedScale > 0 else { return }
        let point = stackPoint(gesture)
        switch gesture.state {
        case .began:
            let down = textOverlay?.touchDown.map { CGPoint(x: $0.x / bakedScale, y: $0.y / bakedScale) }
            setTextSelection(nil)
            textAnchor = pdfPage(at: down ?? point)
            fallthrough
        case .changed, .ended:
            guard let anchor = textAnchor, layout.isLaidOut(anchor.index, in: pages) else { return }
            let frame = layout.frames[anchor.index]
            let reached = CGPoint(x: min(max(point.x - frame.minX, 0), frame.width), y: min(max(point.y - frame.minY, 0), frame.height))
            requestText(.range(from: anchor.point, to: reached), onPage: anchor.index, announces: gesture.state == .ended)
            if gesture.state == .ended { textAnchor = nil }
        default:
            textAnchor = nil
        }
    }

    /// A tap selects the word under it; a tap anywhere else lets the selection go.
    @objc private func textTapped(_ gesture: UITapGestureRecognizer) {
        guard textOverlay != nil, bakedScale > 0 else { return }
        guard let hit = pdfPage(at: stackPoint(gesture)) else { return setTextSelection(nil) }
        requestText(.word(at: hit.point), onPage: hit.index, announces: true)
    }

    /// Every word on the page being read.
    func selectAllText() {
        let index = pendingPage ?? currentPage
        guard textOverlay != nil, pages.indices.contains(index) else { return }
        requestText(.everything, onPage: index, announces: true)
    }

    /// Reads the text off the main thread. Only the latest answer is shown, so a drag never waits on an earlier one.
    private func requestText(_ request: PDFTextReader.Request, onPage index: Int, announces: Bool) {
        textRequest += 1
        guard pages.indices.contains(index), case .pdf(let file, let pdfIndex) = pages[index].background else {
            setTextSelection(nil)
            if announces { LegacyAccessibility.Announcement(String(localized: "This page has no text to select")).post() }
            return
        }
        let token = textRequest, page = pages[index], url = document.package.assetURL(file)
        Task { [weak self] in
            guard let self else { return }
            let found = await pdfText.select(request, file: url, index: pdfIndex, pageSize: page.size)
            guard token == textRequest, textOverlay != nil else { return }
            setTextSelection(found.map { (page.id, $0) })
            guard announces else { return }
            let words = found?.text.split(whereSeparator: \.isWhitespace).count ?? 0
            LegacyAccessibility.Announcement(words == 0 ? String(localized: "This page has no text to select") : String(localized: "\(words) words selected")).post()
        }
    }

    private func setTextSelection(_ selection: (pageID: UUID, selection: TextSelection)?) {
        textSelection = selection
        var rects: [CGRect] = []
        if let selection, let index = index(of: selection.pageID), layout.isLaidOut(index, in: pages) {
            let frame = layout.frames[index]
            rects = selection.selection.lines.map { $0.offsetBy(dx: frame.minX, dy: frame.minY) }
        }
        textOverlay?.show(rects)
        let text = selection?.selection.text
        if session.selectedText != text { session.selectedText = text }
    }

    /// Lays a highlighter stroke over each line of the selected text, as one undo step. They are ink like any other:
    /// the eraser takes them off.
    func highlightSelectedText(_ color: HighlightColor) {
        guard let selected = textSelection, !document.isReadOnly else { return }
        setTextSelection(nil)
        let ink = PKInk(.marker, color: color.uiColor), document = document
        let strokes = selected.selection.lines.map { TextHighlight.stroke(over: $0, ink: ink) }
        document.perform {
            let drawing = await document.ink(selected.pageID)
            document.updateInk([selected.pageID: PKDrawing(strokes: drawing.strokes + strokes)], actionName: String(localized: "Highlight Text"))
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        LegacyAccessibility.Announcement(String(localized: "Text highlighted")).post()
    }

    // MARK: Find in the notebook

    func setFinding(_ finding: Bool) {
        guard finding != isFinding, isViewLoaded else { return }
        isFinding = finding
        if finding {
            select(nil)
        } else {
            findRects = [:]
            findCurrent = nil
            for slot in slots.values { showFind(in: slot) }
        }
        lockDidChange()
    }

    /// Marks every match on the pages that are showing, and brings the one being shown into view when it changes.
    func showFind(_ matches: [FindMatch], current: FindMatch?) {
        guard isFinding else { return }
        findRects = Dictionary(grouping: matches, by: \.pageID).mapValues { $0.map(\.rect) }
        let moved = current != findCurrent
        findCurrent = current
        for slot in slots.values { showFind(in: slot) }
        if moved, let current { reveal(current) }
    }

    private func showFind(in slot: PageSlotView) {
        let rects = slot.card == nil ? findRects[slot.page.id] ?? [] : []
        guard isFinding, !rects.isEmpty else {
            slot.findView?.removeFromSuperview()
            slot.findView = nil
            return
        }
        let view = slot.findView ?? FindHighlightView()
        if view.superview !== slot { slot.addSubview(view) }
        slot.bringSubviewToFront(view)
        view.frame = slot.bounds
        view.bounds.origin = slot.bounds.origin
        view.show(rects, current: findCurrent?.pageID == slot.page.id ? findCurrent?.rect : nil, scale: bakedScale,
                  onDark: slot.page.isDark(night: night))
        slot.findView = view
    }

    private func reveal(_ match: FindMatch) {
        guard let index = index(of: match.pageID) else { return }
        bring(index)
        session.pageDidChange(index)
        reveal(match.rect, onPage: index, margin: 56)
    }

    /// Scrolls just far enough to bring part of a page into what can be seen, clear of the keyboard and the zoom window.
    private func reveal(_ rect: CGRect, onPage index: Int, margin: CGFloat) {
        guard layout.isLaidOut(index, in: pages), effectiveScale > 0 else { return }
        let frame = layout.frames[index], scale = effectiveScale
        let target = CGRect(x: (frame.minX + rect.minX) * scale, y: (frame.minY + rect.minY) * scale, width: rect.width * scale, height: rect.height * scale)
        var area = readableArea
        area.size.height = max(min(area.height, view.bounds.maxY - keyboardOverlap - area.minY), 80)
        let visible = area.offsetBy(dx: scrollView.contentOffset.x, dy: scrollView.contentOffset.y)
        guard !visible.insetBy(dx: 8, dy: min(margin, max((visible.height - target.height) / 2, 0))).contains(target) else { return }
        let x = visible.minX <= target.minX && target.maxX <= visible.maxX ? scrollView.contentOffset.x : target.midX - area.midX
        let offset = clamped(CGPoint(x: x, y: target.midY - area.midY))
        let moves = Motion.slides(abs(offset.y - scrollView.contentOffset.y) + abs(offset.x - scrollView.contentOffset.x) > 0.5, fading: scrollView.layer)
        pendingPage = moves ? index : nil
        scrollView.setContentOffset(offset, animated: moves)
    }

    // MARK: Zoom window

    private var allCanvases: [PageCanvasView] { Array(canvases.values) + (zoomCanvas.map { [$0] } ?? []) }

    func setZoomWindow(_ open: Bool) {
        guard open != (zoomPanel != nil), isViewLoaded else { return }
        if open { openZoomWindow() } else { closeZoomWindow() }
    }

    private func openZoomWindow() {
        guard !isLocked, !document.isReadOnly, !pages.isEmpty else { return session.zoomWindowDidClose() }
        select(nil)
        let index = pendingPage ?? currentPage
        if !layout.isLaidOut(index, in: pages) { bring(index) }
        let panel = ZoomWindowPanel()
        panel.isLeftHanded = UserDefaults.standard.bool(forKey: SettingsKey.leftHanded)
        panel.onAction = { [weak self] in self?.zoomAction($0) }
        panel.onDockEdgeChange = { [weak self] in self?.layoutZoomPanel() }
        panel.onPinch = { [weak self] scale in
            guard let self, zoomCanvas?.isInUse != true else { return }
            zoomPinch = min(max(zoomPinch * scale, 0.4), 2.5)
            resizeZoomWindow()
            revealZoomTarget()
        }
        panel.onHeight = { [weak self] delta in
            guard let self, zoomCanvas?.isInUse != true else { return }
            zoomPanelExtraHeight = min(max(zoomPanelExtraHeight + delta, -80), 240)
            layoutZoomPanel()
        }
        view.insertSubview(panel, belowSubview: laser)
        zoomPanel = panel
        let canvas = makeCanvas()
        canvas.lassoesItself = true
        canvas.onTouchDown = { [weak self, weak canvas] point in
            guard let self, let canvas else { return }
            zoomStrokeBegan(at: point, on: canvas)
        }
        canvas.accessibilityIdentifier = "zoom.canvas"
        panel.host(canvas)
        zoomCanvas = canvas
        let target = ZoomTargetView()
        target.pan.addTarget(self, action: #selector(zoomTargetPanned))
        target.onStep = { [weak self] in self?.zoomAction($0 > 0 ? .forward : .back) }
        scrollView.panGestureRecognizer.require(toFail: target.pan)
        contentView.addSubview(target)
        zoomTarget = target
        layoutZoomPanel()
        placeZoomWindow(onPage: index, center: visibleCenter(ofPage: index))
        updateInsets()
        revealZoomTarget()
        UIAccessibility.post(notification: .layoutChanged, argument: canvas)
    }

    private func closeZoomWindow() {
        guard zoomPanel != nil else { return }
        if let canvas = zoomCanvas {
            if canvas.both.contains(where: \.isFirstResponder) { anchor.becomeFirstResponder() }
            for canvas in canvas.both { canvas.delegate = nil }
        }
        zoomPanel?.removeFromSuperview()
        zoomTarget?.removeFromSuperview()
        zoomPanel = nil
        zoomCanvas = nil
        zoomPaper = nil
        zoomTarget = nil
        zoomWindow = nil
        session.zoomPanelLift = 0
        updateInsets()
        scrollView.contentOffset = clamped(scrollView.contentOffset)
        updateWindow(force: true)
    }

    /// Flush at the foot of the view by default, the tool tray standing
    /// on it; long-press dragging its button bar docks it flush at the
    /// top instead, and the tray's lift goes away with it. The strip of
    /// paper keeps its height; the row of buttons grows with text size.
    private func layoutZoomPanel() {
        guard let panel = zoomPanel else { return }
        let paper = min(max(view.bounds.height * 0.26 + zoomPanelExtraHeight, 110),
                        max(view.bounds.height * 0.7, 170)) - ZoomWindowPanel.minimumBarHeight
        let height = paper + panel.barHeight(forWidth: view.bounds.width)
        let atTop = ZoomWindowPanel.dockEdge == "top"
        let frame = CGRect(x: 0, y: atTop ? 0 : view.bounds.maxY - height, width: view.bounds.width, height: height)
        let lift = atTop ? 0 : max(height - view.safeAreaInsets.bottom, 0)
        if session.zoomPanelLift != lift { session.zoomPanelLift = lift }
        guard panel.frame != frame else { return }
        let resized = panel.frame.size != frame.size
        panel.frame = frame
        panel.layoutIfNeeded()
        if resized { resizeZoomWindow() }
    }

    /// What the window covers at the current zoom level: the shape of the strip, as wide as that level's share of the page.
    private func zoomSize(onPage index: Int) -> CGSize? {
        guard let area = zoomPanel?.canvasArea.bounds.size, area.width > 0, area.height > 0, pages.indices.contains(index) else { return nil }
        let width = pages[index].sheetSize.width * ZoomWindow.widths[zoomLevel] / zoomPinch
        return CGSize(width: width, height: area.height * width / area.width)
    }

    private func placeZoomWindow(onPage index: Int, center: CGPoint?) {
        guard let size = zoomSize(onPage: index) else { return }
        let page = pages[index]
        zoomWindow = ZoomWindow(pageID: page.id, pageSize: page.size, center: center ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2),
                                size: size, lineHeight: ZoomWindow.paperLineHeight(for: page))
        zoomContinuationStroke = nil
        pinInk()
        showZoomWindow()
    }

    /// The strip changed shape, or the zoom level changed: the window keeps its corner and takes the new size.
    private func resizeZoomWindow() {
        guard var window = zoomWindow, let index = index(of: window.pageID), let size = zoomSize(onPage: index) else { return }
        window.resize(to: size)
        if window != zoomWindow { zoomContinuationStroke = nil }
        zoomWindow = window
        showZoomWindow()
    }

    /// The pages changed under the window: it closes if its page is gone, and otherwise shows the page as it now is.
    private func refreshZoomWindow() {
        guard var window = zoomWindow else { return }
        guard let index = index(of: window.pageID) else {
            closeZoomWindow()
            return session.zoomWindowDidClose()
        }
        window.fit(pageSize: pages[index].size, lineHeight: ZoomWindow.paperLineHeight(for: pages[index]))
        if window != zoomWindow { zoomContinuationStroke = nil }
        zoomWindow = window
        showZoomWindow()
    }

    /// Puts the strip's canvas, the paper behind it and the outline on the page where the window now is.
    private func showZoomWindow() {
        guard let window = zoomWindow, let panel = zoomPanel, let canvas = zoomCanvas, let index = index(of: window.pageID) else { return }
        let page = pages[index], area = panel.canvasArea.bounds
        guard area.width > 0, window.rect.width > 0 else { return }
        let scale = area.width / window.rect.width
        let size = CGSize(width: page.size.width * scale, height: page.size.height * scale)
        let needsTool = canvas.pageID == nil || canvas.pageZoom != scale
        canvas.place(frame: area, content: size, offset: CGPoint(x: window.rect.minX * scale, y: window.rect.minY * scale), scale: scale)
        if needsTool && !canvas.isInUse { syncTool(canvas) }
        canvas.paperIsDark = page.isDark(night: night)
        canvas.overrideUserInterfaceStyle = page.inkAppearance(night: night)
        canvas.accessibilityLabel = String(localized: "Zoom window, page \(index + 1)")
        if canvas.pageID != page.id { loadZoomInk(page.id, into: canvas) }
        panel.setTitle(String(localized: "Zoom Window · Page \(index + 1)"))
        panel.updateContinuation(window, stroke: zoomContinuationStroke)
        let hasNext = !isSolo && pages.indices.contains(index + 1) && !pages[index + 1].isBoard
        panel.setPageEndHint(window.isAtPageEnd && window.isAtLineEnd && hasNext
                             ? "已到页尾，点换行转到下一页" : window.pageEndHint)
        panel.setEnabled(zoomLevel > 0, for: .closer)
        panel.setEnabled(zoomLevel < ZoomWindow.widths.count - 1, for: .further)

        showZoomPaper(page, rect: window.rect, scale: scale, in: panel)
        layoutZoomTarget()
    }

    /// The strip's paper is drawn in pieces off the main thread, like the page's, and the pieces are kept as the window moves.
    private func showZoomPaper(_ page: NotebookPage, rect: CGRect, scale: CGFloat, in panel: ZoomWindowPanel) {
        var look = OwlLayers.exportPage(page, allPages: document.pages, notebook: document.id)
        look.inkHash = nil
        if zoomPaper?.page != look || zoomPaper?.night != night || zoomPaper?.links != linkTitles || zoomPaper?.unit != scale {
            // The paper shown before stays under the new until that is drawn, unless it is another page's.
            if zoomPaper?.page.id != page.id { panel.paper.subviews.forEach { $0.removeFromSuperview() } }
            let paper = PagePaperView(page: look, assets: document.package.assetsDirectory, night: night, items: true, links: linkTitles)
            paper.fit(unit: scale, zoom: 1)
            let previous = panel.paper.subviews
            paper.onDrawn = { [weak paper] in
                previous.forEach { $0.removeFromSuperview() }
                paper?.onDrawn = nil
            }
            panel.paper.addSubview(paper)
            panel.paper.backgroundColor = PageRenderer.paperColor(look.effectivePaperColor, night: look.turnsDark(night))
            zoomPaper = paper
        }
        // On whole pixels, so the pieces are shown as drawn.
        let pixel = max(traitCollection.displayScale, 1)
        for case let paper as PagePaperView in panel.paper.subviews where paper.unit > 0 {
            paper.fit(unit: paper.unit, zoom: scale / paper.unit)
            paper.center = CGPoint(x: (-rect.minX * scale * pixel).rounded() / pixel, y: (-rect.minY * scale * pixel).rounded() / pixel)
        }
        let shown = rect.scaled(by: scale)
        zoomPaper?.show(near: shown.insetBy(dx: -shown.width / 4, dy: 0), density: pixel)
    }

    private func loadZoomInk(_ pageID: UUID, into canvas: PageCanvasView) {
        canvas.pageID = pageID
        if let ink = document.loadedInk(pageID) { return showZoomInk(ink, in: canvas) }
        canvas.isLoaded = false
        setDrawingEnabled(false, canvas)
        Task { [weak self] in
            guard let self else { return }
            let ink = await document.ink(pageID)
            if zoomCanvas === canvas, canvas.pageID == pageID, !canvas.isLoaded { showZoomInk(document.loadedInk(pageID) ?? ink, in: canvas) }
        }
    }

    private func showZoomInk(_ ink: PKDrawing, in canvas: PageCanvasView) {
        zoomContinuationStroke = nil
        applyingDrawing {
            canvas.ink = layerShown(ink, on: canvas.pageID)
            canvas.strokeCount = nil
        }
        canvas.isLoaded = true
        for canvas in canvas.both { canvas.tileChecks = 2 }
        setDrawingEnabled(paperEditable, canvas)
    }

    private func layoutZoomTarget() {
        guard let target = zoomTarget else { return }
        guard let window = zoomWindow, let index = index(of: window.pageID), layout.isLaidOut(index, in: pages) else { return target.isHidden = true }
        let frame = layout.frames[index], scale = bakedScale
        target.isHidden = false
        target.frame = CGRect(x: (frame.minX + window.rect.minX) * scale, y: (frame.minY + window.rect.minY) * scale,
                              width: window.rect.width * scale, height: window.rect.height * scale)
        target.setNeedsLayout()
        target.accessibilityPlace = String(localized: "Page \(index + 1)")
        contentView.bringSubviewToFront(target)
    }

    private func revealZoomTarget() {
        guard let window = zoomWindow, let index = index(of: window.pageID) else { return }
        reveal(window.rect.insetBy(dx: 0, dy: -ZoomTargetView.tabSize.height / max(bakedScale, 0.1)), onPage: index, margin: 12)
    }

    private func zoomAction(_ action: ZoomWindowPanel.Action) {
        guard zoomCanvas?.isInUse != true else { return }
        switch action {
        case .back: moveZoomWindow { $0.back() }
        case .forward: moveZoomWindow(orTurnPage: true) { $0.advance() }
        case .newLine: moveZoomWindow(orTurnPage: true) { $0.newLine() }
        case .autoAdvance:
            ZoomWindow.autoAdvance.toggle()
            zoomPanel?.autoAdvanceOn = ZoomWindow.autoAdvance
            zoomTarget?.showsTrigger = ZoomWindow.autoAdvance
            if !ZoomWindow.autoAdvance { zoomContinuationStroke = nil }
            LegacyAccessibility.Announcement(ZoomWindow.autoAdvance
                ? String(localized: "自动推进已开启，写到末端后从蓝区接写")
                : String(localized: "自动推进关")).post()
        case .here:
            let index = pendingPage ?? currentPage
            if layout.isLaidOut(index, in: pages) { placeZoomWindow(onPage: index, center: visibleCenter(ofPage: index)) }
        case .closer, .further:
            zoomLevel = min(max(zoomLevel + (action == .closer ? -1 : 1), 0), ZoomWindow.widths.count - 1)
            resizeZoomWindow()
            revealZoomTarget()
        case .close:
            closeZoomWindow()
            session.zoomWindowDidClose()
        }
    }

    /// Moves the window. One that can go no further down its page starts at the top of the next, if it is asked to.
    private func moveZoomWindow(orTurnPage: Bool = false, _ change: (inout ZoomWindow) -> Bool) {
        guard var window = zoomWindow else { return }
        zoomContinuationStroke = nil
        if change(&window) {
            zoomWindow = window
            showZoomWindow()
        } else if orTurnPage, window.isAtPageEnd, let index = index(of: window.pageID), !isSolo, pages.indices.contains(index + 1), !pages[index + 1].isBoard {
            bring(index + 1)
            // The new page may have a different size and ruling. Its own
            // margins clamp this corner to the first writable position.
            placeZoomWindow(onPage: index + 1, center: .zero)
        } else {
            return
        }
        revealZoomTarget()
    }

    /// C07 接写区： ink reaching the band only arms the advance. The
    /// window moves when the pen has lifted and the *next* stroke starts
    /// in the band — never mid-stroke, never for pausing.
    private func zoomStrokeEnded(_ canvas: PageCanvasView, before: PKDrawing?) {
        guard ZoomWindow.autoAdvance, let window = zoomWindow, canvas.tool is PKInkingTool,
              let stroke = addedStroke(on: canvas, since: before),
              window.continuation(after: stroke.renderBounds) != nil else {
            zoomContinuationStroke = nil
            return
        }
        zoomContinuationStroke = stroke.renderBounds
    }

    private func zoomStrokeBegan(at point: CGPoint, on canvas: PageCanvasView) {
        guard ZoomWindow.autoAdvance, let stroke = zoomContinuationStroke, var window = zoomWindow,
              canvas.isLoaded, canvas.pageID == window.pageID, canvas.tool is PKInkingTool,
              canvas.pageZoom > 0 else { return }
        zoomContinuationStroke = nil
        let pagePoint = CGPoint(x: point.x / canvas.pageZoom - canvas.paperOrigin.x,
                                y: point.y / canvas.pageZoom - canvas.paperOrigin.y)
        if window.advanceForNextStroke(startingAt: pagePoint, after: stroke) {
            zoomWindow = window
            showZoomWindow()
            revealZoomTarget()
        }
    }

    /// C07 边距/行距： panel settings apply to the open window at once.
    @objc private func zoomSettingsChanged() {
        guard var window = zoomWindow else { return }
        zoomContinuationStroke = nil
        window.applySettings(.current)
        zoomWindow = window
        showZoomWindow()
    }

    @objc private func zoomTargetPanned(_ gesture: UIPanGestureRecognizer) {
        guard var window = zoomWindow, bakedScale > 0,
              zoomCanvas?.isInUse != true else { return }
        switch gesture.state {
        case .began:
            zoomDragOrigin = window.rect.origin
        case .changed, .ended:
            guard let origin = zoomDragOrigin else { return }
            let moved = gesture.translation(in: contentView)
            window.move(to: CGPoint(x: origin.x + moved.x / bakedScale, y: origin.y + moved.y / bakedScale))
            zoomWindow = window
            zoomContinuationStroke = nil
            showZoomWindow()
            if gesture.state == .ended { zoomDragOrigin = nil }
        default:
            zoomDragOrigin = nil
        }
    }

    // MARK: Replaying a recording

    /// Shows the page as it was at `time` into the recording: ink written later is faint. Nil ends the replay.
    func showReplay(_ timeline: ReplayTimeline?, at time: TimeInterval) {
        let changed = (replay == nil) != (timeline == nil)
        replay = timeline.map { ($0, time) }
        if changed {
            undoProxy.isSuspended = replay != nil || isPresenting
            if replay != nil { select(nil) }
            lockDidChange()
        }
        for (id, canvas) in canvases where canvas.isLoaded {
            let written = replay.flatMap { $0.timeline.hasInk(onPage: id) ? $0.timeline.written(onPage: id, by: time) : nil }
            guard written != replayPages[id]?.written, let ink = document.loadedInk(id) else { continue }
            applyingDrawing { canvas.ink = layerShown(replayed(ink, on: id), on: id) }
        }
        if replay == nil { replayPages = [:] }
    }

    private func replayed(_ ink: PKDrawing, on pageID: UUID?) -> PKDrawing {
        guard let pageID else { return ink }
        guard let replay, replay.timeline.hasInk(onPage: pageID) else {
            replayPages[pageID] = nil
            return ink
        }
        return replayPages[pageID, default: ReplayInk.Page(ink, order: replay.timeline.strokes(onPage: pageID))]
            .drawing(written: replay.timeline.written(onPage: pageID, by: replay.time))
    }

    /// A tap on ink written during the recording jumps the sound to when it was written.
    private func seekReplay(to point: CGPoint) {
        guard let replay, bakedScale > 0 else { return }
        let local = contentView.convert(point, from: scrollView)
        let stack = CGPoint(x: local.x / bakedScale, y: local.y / bakedScale)
        guard let owner = layout.ownerIndex(at: stack), pages.indices.contains(owner),
              let slot = slots[pages[owner].id], slot.card == nil else { return }
        let here = slot.convert(local, from: contentView)
        let onPage = CGPoint(x: here.x / bakedScale, y: here.y / bakedScale)
        guard let ink = document.loadedInk(slot.page.id), let stroke = ReplayInk.stroke(at: onPage, in: ink),
              let time = replay.timeline.time(ofStroke: stroke, onPage: slot.page.id) else { return }
        session.seekReplay(to: time)
    }

    // MARK: Single flow

    func setPageFlow(_ flow: PageFlow) {
        guard flow != pageFlow else { return }
        pageFlow = flow
        reflow()
    }

    /// The layout as things stand: the open whiteboard alone, the shown page alone in single flow, or the stack.
    private func rebuildLayout() {
        if isSingle, singleID.flatMap(index(of:)) == nil, !pages.isEmpty { singleID = pages[min(max(session.currentPage, 0), pages.count - 1)].id }
        layout = PageStackLayout(pages: pages, solo: soloID.flatMap(index(of:)),
                                 single: isSingle ? singleID.flatMap(index(of:)) : nil,
                                 flow: readingFlow, coverSingle: flowCoverSingle)
    }

    /// Lays the pages out in the flow that holds now, at the page that is shown. An open whiteboard stays as it is;
    /// the stack behind it follows the flow once it closes.
    /// Do not expose adjacent unrelated pages while drilling in. Keep the
    /// original flow preferences intact for the return trip.
    private func scopeLayout(to index: Int) {
        guard pages.indices.contains(index) else { return }
        let wanted = pages[index].owlSubDocID != nil
        guard wanted != subdocumentOnly else { return }
        subdocumentOnly = wanted
        reflow(destination: index)
    }

    private func reflow(destination: Int? = nil) {
        guard lastBounds != .zero else { return rebuildLayout() }
        if isSolo { return }
        cancelEdgeDrag()
        cancelEndPull()
        let page = destination ?? pendingPage ?? currentPage
        if let window = zoomWindow, index(of: window.pageID) != page {
            closeZoomWindow()
            session.zoomWindowDidClose()
        }
        select(nil)
        clearInkSelection()
        rememberView()
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
        if view.window != nil { Motion.crossFade(scrollView.layer) }
        for slot in Array(slots.keys) { removeSlot(slot) }
        singleID = pages.indices.contains(page) ? pages[page].id : nil
        rebuildLayout()
        canvasWindow = nil
        pendingPage = nil
        measure()
        bake(zoom: zoom)
        scrollToPage(page, animated: false, centered: false)
        updateWindow(force: true)
        revealZoomTarget()
    }

    /// Single flow: shows a page on its own, sliding it in from the side it lies on. The page already shown goes
    /// back to its top, as a page in the stack does.
    private func turn(to index: Int, animated: Bool) {
        guard pages.indices.contains(index), let from = layout.single else { return }
        // Before the first layout the page is only noted; that layout goes to it.
        guard lastBounds != .zero else {
            singleID = pages[index].id
            return rebuildLayout()
        }
        if from == index {
            let target = clamped(CGPoint(x: scrollView.contentOffset.x, y: pageTopOffset(index)))
            let moves = Motion.slides(animated && abs(target.y - scrollView.contentOffset.y) > 0.5, fading: scrollView.layer)
            pendingPage = moves ? index : nil
            scrollView.setContentOffset(target, animated: moves)
            if !moves { updateWindow() }
            return
        }
        let slides = animated && view.window != nil
        let leaving = slides && !UIAccessibility.isReduceMotionEnabled ? scrollView.snapshotView(afterScreenUpdates: false) : nil
        if slides, leaving == nil { Motion.crossFade(scrollView.layer) }
        select(nil)
        clearInkSelection()
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
        for id in Array(slots.keys) where id != pages[index].id { removeSlot(id) }
        singleID = pages[index].id
        rebuildLayout()
        canvasWindow = nil
        pendingPage = nil
        measure()
        bake(zoom: zoom)
        scrollView.contentOffset = clamped(CGPoint(x: centeredPaperX(index), y: pageTopOffset(index)))
        updateWindow(force: true)
        session.pageDidChange(index)
        if let leaving { slide(leaving, forward: index > from) }
    }

    /// The old page's picture slides off while the new page comes in behind it from the other side.
    private func slide(_ leaving: UIView, forward: Bool) {
        let width = view.bounds.width
        leaving.frame = scrollView.frame
        view.insertSubview(leaving, aboveSubview: scrollView)
        scrollView.transform = CGAffineTransform(translationX: forward ? width : -width, y: 0)
        UIView.animate(withDuration: Motion.standardDuration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            leaving.transform = CGAffineTransform(translationX: forward ? -width : width, y: 0)
            self.scrollView.transform = .identity
        } completion: { _ in
            leaving.removeFromSuperview()
        }
    }

    /// Turns to the page before or after the one shown. False at the first and last page, which only bounce.
    @discardableResult
    private func turnPage(by delta: Int) -> Bool {
        guard let shown = layout.single, let next = session.owlAdjacentPage(from: shown, delta: delta), pages.indices.contains(next) else { return false }
        if isPresenting {
            present(page: next)
        } else {
            turn(to: next, animated: true)
        }
        LegacyAccessibility.Announcement(String(localized: "Page \(session.owlPageNumber) of \(session.owlPageCount)")).post()
        return true
    }

    /// The sides of the page the view was at when the last drag began. Within a page wider than the view a drag
    /// pans to a side first; only the next swipe, begun at that side, turns.
    private var edgesAtDragStart: (left: Bool, right: Bool) = (false, false)

    private var sideOffsets: (minX: CGFloat, maxX: CGFloat) {
        let inset = scrollView.contentInset
        let minX = -inset.left
        return (minX, max(minX, scrollView.contentSize.width + inset.right - scrollView.bounds.width))
    }

    private func noteEdges() {
        let (minX, maxX) = sideOffsets, x = scrollView.contentOffset.x
        edgesAtDragStart = (x <= minX + 1, x >= maxX - 1)
    }

    /// A swipe that ended past a side of the page the view was already at turns it: a good way past, or a flick.
    private func swipedTurn() -> Int? {
        guard layout.single != nil, !scrollView.isZooming else { return nil }
        let (minX, maxX) = sideOffsets, x = scrollView.contentOffset.x
        let over = x > maxX && edgesAtDragStart.right ? x - maxX : x < minX && edgesAtDragStart.left ? x - minX : 0
        guard over != 0 else { return nil }
        let speed = scrollView.panGestureRecognizer.velocity(in: scrollView).x
        let flick = over > 0 ? speed < -Self.turnFlick : speed > Self.turnFlick
        guard abs(over) >= Self.turnDistance || (abs(over) >= Self.turnNudge && flick) else { return nil }
        return over > 0 ? 1 : -1
    }

    private static let turnDistance: CGFloat = 60
    private static let turnNudge: CGFloat = 16
    private static let turnFlick: CGFloat = 300

    // MARK: Dragging a page edge to turn

    /// Whether a drag may become an edge drag: writing, nothing selected or being edited,
    /// no whiteboard open. It rides the scroll view's own pan, so where fingers draw a
    /// one-finger drag at the edge still draws and this needs the two-finger scroll drag;
    /// where only the Pencil draws, one finger drags the edge.
    private var canEdgeDrag: Bool {
        layout.flow == .vertical && !isSolo && !isLocked && !isPresenting && !scrollView.isZooming && textView == nil && cropView == nil
            && session.selection == nil && inkLasso == nil && shapeOverlay == nil && !session.isPlacingText
            && (session.mode == .writing || session.mode == .focus)
    }

    private func pageRectOnScreen(_ index: Int) -> CGRect? {
        guard pages.indices.contains(index), let slot = slots[pages[index].id], slot.card == nil else { return nil }
        return slot.convert(slot.paperBase.bounds, to: view)
    }

    /// Notes a possible edge drag as a scroll drag begins. In single flow the drag must begin
    /// at a side the view is already at (the page's edge is the screen's edge there); in
    /// continuous flow it must begin on the current page's left or right edge strip.
    private func beginEdgeDrag() {
        cancelEdgeDrag()
        guard canEdgeDrag else { return }
        let from = layout.single ?? currentPage
        guard pages.indices.contains(from), !pages[from].isBoard, let rect = pageRectOnScreen(from) else { return }
        var drag = EdgeDrag(from: from, startOffset: scrollView.contentOffset, pageRect: rect)
        if layout.single == nil {
            let pan = scrollView.panGestureRecognizer
            let start = CGPoint(x: pan.location(in: view).x - pan.translation(in: view).x,
                                y: pan.location(in: view).y - pan.translation(in: view).y)
            guard start.y >= rect.minY - 24, start.y <= rect.maxY + 24 else { return }
            let toLeft = abs(start.x - rect.minX), toRight = abs(start.x - rect.maxX)
            guard min(toLeft, toRight) <= 40 else { return }
            let forward = toRight <= toLeft
            guard let target = session.owlAdjacentPage(from: from, delta: forward ? 1 : -1),
                  pages.indices.contains(target), !pages[target].isBoard else { return }
            drag.target = target
            drag.forward = forward
            drag.startEdgeX = forward ? rect.maxX : rect.minX
        } else {
            guard edgesAtDragStart.left || edgesAtDragStart.right else { return }
        }
        edgeDrag = drag
    }

    /// Follows the drag: once it is clearly horizontal, the neighbouring page fades in as the
    /// edge approaches the midline and is fully opaque when the edge crosses it.
    private func trackEdgeDrag() {
        guard var drag = edgeDrag, canEdgeDrag else { return }
        let translation = scrollView.panGestureRecognizer.translation(in: view)
        if drag.target == nil {
            // Single flow: the direction picks the neighbour, from the side already reached.
            guard abs(translation.x) > 8 else { return }
            let forward = translation.x < 0
            guard forward ? edgesAtDragStart.right : edgesAtDragStart.left else { edgeDrag = nil; return }
            guard let target = session.owlAdjacentPage(from: drag.from, delta: forward ? 1 : -1),
                  pages.indices.contains(target), !pages[target].isBoard else { edgeDrag = nil; return }
            drag.target = target
            drag.forward = forward
            drag.startEdgeX = forward ? view.bounds.maxX : view.bounds.minX
        }
        guard let target = drag.target, let forward = drag.forward else { return }
        if !drag.engaged {
            guard abs(translation.x) > 12, abs(translation.x) > abs(translation.y) * 1.2 else { edgeDrag = drag; return }
            drag.engaged = true
            cancelEndPull()
            showEdgePreview(target: target, over: drag.pageRect)
        }
        let mid = view.bounds.midX
        let span = max(1, forward ? drag.startEdgeX - mid : mid - drag.startEdgeX)
        let travelled = forward ? -translation.x : translation.x
        drag.progress = min(max(travelled / span, 0), 1)
        edgePreview?.alpha = drag.progress
        edgeDrag = drag
        // In continuous flow the pages themselves stay put while the preview fades in.
        if layout.single == nil, scrollView.contentOffset != drag.startOffset {
            scrollView.contentOffset = drag.startOffset
        }
    }

    /// The finger lifted: past the midline turns the page; short of it, nothing happens and
    /// the preview goes away. Says whether an engaged edge drag handled the lift, so the
    /// older swipe/end-pull turns don't also fire.
    private func finishEdgeDrag() -> Bool {
        guard var drag = edgeDrag else { return false }
        if drag.engaged, let forward = drag.forward {
            let translation = scrollView.panGestureRecognizer.translation(in: view)
            let mid = view.bounds.midX
            let span = max(1, forward ? drag.startEdgeX - mid : mid - drag.startEdgeX)
            drag.progress = min(max((forward ? -translation.x : translation.x) / span, 0), 1)
        }
        let engaged = drag.engaged, target = drag.target, progress = drag.progress
        cancelEdgeDrag()
        guard engaged, let target else { return false }
        guard progress >= 1, scrollView.panGestureRecognizer.state != .cancelled else { return true }
        if layout.single != nil {
            turnPage(by: (target - drag.from).signum())
        } else {
            scrollToPage(target, animated: true, centered: true)
            LegacyAccessibility.Announcement(String(localized: "Page \(target + 1) of \(pages.count)")).post()
        }
        return true
    }

    private func cancelEdgeDrag() {
        edgeDrag = nil
        edgePreview?.removeFromSuperview()
        edgePreview = nil
    }

    /// The neighbouring page, paper, objects (master layer included) and ink, over the current
    /// page at the same place. Display only; it never takes touches.
    private func showEdgePreview(target: Int, over rect: CGRect) {
        edgePreview?.removeFromSuperview()
        guard pages.indices.contains(target) else { return }
        let page = OwlLayers.exportPage(pages[target], allPages: document.pages, notebook: document.id)
        let scale = effectiveScale
        let size = CGSize(width: page.size.width * scale, height: page.size.height * scale)
        let container = UIView(frame: CGRect(x: rect.midX - size.width / 2, y: rect.minY, width: size.width, height: size.height))
        container.isUserInteractionEnabled = false
        container.isAccessibilityElement = false
        container.alpha = 0
        container.layer.shadowColor = UIColor.black.cgColor
        container.layer.shadowOpacity = 0.25
        container.layer.shadowRadius = 12
        container.layer.shadowOffset = CGSize(width: 0, height: 4)
        let paper = PagePaperView(page: page, assets: document.package.assetsDirectory, night: night, items: true, links: linkTitles)
        paper.fit(unit: scale, zoom: 1)
        paper.show(near: paper.bounds, density: max(traitCollection.displayScale, 1))
        container.addSubview(paper)
        let inkView = UIImageView(frame: container.bounds)
        inkView.contentMode = .scaleToFill
        container.addSubview(inkView)
        view.insertSubview(container, aboveSubview: scrollView)
        edgePreview = container
        let pageID = page.id, pageSize = page.size
        if let ink = document.loadedInk(pageID) {
            inkView.image = OwlLayers.exportInk(ink, page: page, notebook: document.id)
                .image(from: CGRect(origin: .zero, size: pageSize), scale: scale)
        } else {
            Task { [weak self, weak inkView] in
                guard let self else { return }
                let ink = await document.ink(pageID)
                guard edgeDrag?.target == target else { return }
                inkView?.image = OwlLayers.exportInk(ink, page: page, notebook: document.id)
                    .image(from: CGRect(origin: .zero, size: pageSize), scale: scale)
            }
        }
    }

    /// VoiceOver turns the page from the page itself in single flow, and adds a page from the last one.
    private func offerPageActions() {
        let turns: [UIAccessibilityCustomAction] = layout.single == nil ? [] : [
            UIAccessibilityCustomAction(name: String(localized: "Next Page")) { [weak self] _ in self?.turnPage(by: 1) ?? false },
            UIAccessibilityCustomAction(name: String(localized: "Previous Page")) { [weak self] _ in self?.turnPage(by: -1) ?? false },
        ]
        let add = UIAccessibilityCustomAction(name: String(localized: "Add Page")) { [weak self] _ in
            guard let self, canAddAtEnd else { return false }
            addPageAtEnd()
            return true
        }
        let lastID = canAddAtEnd ? pages.last?.id : nil
        for (id, slot) in slots {
            let actions = turns + (id == lastID ? [add] : [])
            let wanted = actions.isEmpty ? nil : actions, names = wanted?.map(\.name)
            if let canvas = slot.canvas, canvas.pageActions?.map(\.name) != names { canvas.pageActions = wanted }
            if let card = slot.card, card.accessibilityCustomActions?.map(\.name) != names { card.accessibilityCustomActions = wanted }
        }
    }

    // MARK: Adding a page at the end

    /// Pages can be added from the pages themselves: not while they are locked or read only, or a whiteboard is open.
    private var canAddAtEnd: Bool { !isLocked && !document.isReadOnly && !isSolo && !pages.isEmpty }

    /// The pull also sits out a zoom, typing, ink being held or shaped, and every page but the last in single flow.
    /// It is off on the Mac, where a trackpad's scroll and its momentum haven't been tried with it.
    private var canPullToAdd: Bool {
        layout.flow != .horizontal && !Device.isMac && canAddAtEnd && !scrollView.isZooming && !scrollView.isZoomBouncing && textView == nil
            && lassoMoveOrigin == nil && inkShaping == nil && reshaping == nil && (layout.single.map { $0 == pages.count - 1 } ?? true)
    }

    /// Adds a page like the last one at the end and shows it, saying which page it is.
    private func addPageAtEnd() {
        session.addPageAtEnd()
        LegacyAccessibility.Announcement(String(localized: "Page \(document.pages.count) of \(document.pages.count)")).post()
    }

    /// The scroll along the way the pull goes: down the stack, or sideways past a page on its own.
    private var pullOffset: CGFloat { layout.single == nil ? scrollView.contentOffset.y : scrollView.contentOffset.x }

    /// Where that scroll is at the end of the last page.
    private var pullEnd: CGFloat {
        layout.single == nil ? max(-scrollView.contentInset.top, scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height)
            : sideOffsets.maxX
    }

    /// The view is given the paper and scale as the drag begins, so its paper is drawn before it shows. In single
    /// flow the next page comes in from the right in every language, and so does its sheet.
    private func beginEndPull() {
        endPullLift = 0
        endPull.begin(at: pullOffset, end: pullEnd, allowed: canPullToAdd)
        guard endPull.isPulling else { return }
        endPullFalls = false
        endPullView.side = layout.single == nil ? .below : .trailing
        let direction: UISemanticContentAttribute = layout.single == nil ? .unspecified : .forceLeftToRight
        if endPullView.semanticContentAttribute != direction { endPullView.semanticContentAttribute = direction }
        endPullView.page = document.newPageAtEnd()
        endPullView.scale = effectiveScale
    }

    /// Moves and fills the view as the drag goes; nothing else is laid out.
    private func trackEndPull() {
        if endPullFalls { endPullView.frame = endPullFrame(room: pullOffset - pullEnd) }
        guard endPull.isPulling else { return }
        let offset = pullOffset, room = offset - pullEnd
        if endPull.move(to: offset) { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        guard room > 0 || !endPullView.isHidden else { return }
        endPullView.frame = endPullFrame(room: room)
        endPullView.progress = endPull.progress
        endPullView.isHidden = false
    }

    /// Under the last page and the iPhone's card, or beside the page on its own.
    private func endPullFrame(room: CGFloat) -> CGRect {
        let scale = effectiveScale
        if let single = layout.single {
            return PageEndPullGesture.frame(.trailing, page: layout.frames[single].scaled(by: scale), edge: scrollView.contentSize.width, room: room)
        }
        let card = addPageCard?.isHidden == false ? addPageRoom : 0
        return PageEndPullGesture.frame(.below, page: (layout.frames.last ?? .zero).scaled(by: scale), edge: scrollView.contentSize.height + card, room: room)
    }

    /// The finger lifted: armed and let go rather than flung, the page is added once the scroll has let go; otherwise
    /// the view falls back with the pages. Says whether a page is being added.
    private func finishEndPull() -> Bool {
        let pulled = endPull.isPulling
        let adds = endPull.end(velocity: endPullLift) && scrollView.panGestureRecognizer.state != .cancelled && canPullToAdd
        if pulled { settleEndPull(added: adds) }
        guard adds else { return false }
        let count = pages.count
        DispatchQueue.main.async { [weak self] in
            guard let self, pages.count == count, canAddAtEnd else { return }
            scrollView.setContentOffset(scrollView.contentOffset, animated: false)
            addPageAtEnd()
        }
        return true
    }

    private func cancelEndPull() {
        let pulled = endPull.isPulling
        endPull.cancel()
        if pulled { settleEndPull(added: false) }
        endPullFalls = false
    }

    private func settleEndPull(added: Bool) {
        guard !endPullView.isHidden else { return }
        endPullFalls = !added
        endPullView.settle(added: added) { [weak self] in
            guard let self, !endPull.isPulling else { return }
            endPullFalls = false
            endPullView.isHidden = true
        }
    }

    // MARK: Presenting

    /// While presenting, whatever writes in the editor points instead: the Pencil always, a finger when fingers draw.
    private var fingersPoint: Bool {
        switch drawingPolicy {
        case .anyInput: true
        case .pencilOnly: false
        default: !UIPencilInteraction.prefersPencilOnlyDrawing
        }
    }

    func setPresenting(_ presenting: Bool) {
        guard presenting != isPresenting else { return }
        isPresenting = presenting
        IdleTimer.shared.hold(presenting, by: self)
        laserGesture.isEnabled = presenting
        laser.clear()
        mirrored = nil
        if presenting { ExternalDisplay.shared.begin(for: self) } else { ExternalDisplay.shared.end(for: self) }
        if presenting { select(nil) }
        undoProxy.isSuspended = presenting || replay != nil
        lockDidChange()
        guard isViewLoaded, lastBounds != .zero else { return }
        if presenting {
            rememberView(evenPresenting: true)
            updateInsets()
            present(page: currentPage)
        } else {
            let page = currentPage
            updateInsets()
            if isSolo {
                placeBoard()
            } else {
                bake(zoom: stackZoom)
                scrollToPage(page, animated: false)
            }
            updateWindow(force: true)
        }
    }

    /// Shows one whole page, the way a slide is shown.
    func present(page index: Int) {
        guard pages.indices.contains(index) else { return }
        bring(index)
        pendingPage = index
        fit(.page)
    }

    func setLaserColor(_ color: LaserColor) {
        laser.color = color.uiColor
    }

    @objc private func showPenHover(_ gesture: UIHoverGestureRecognizer) {
        let defaults = UserDefaults.standard
        guard [.began, .changed].contains(gesture.state),
              defaults.bool(forKey: ZNPencilQuickKeys.hoverShown, default: true),
              !isPresenting, !scrollView.isZooming else { hoverDot.isHidden = true; return }
        let size = min(18, max(2, CGFloat(defaults.object(forKey: ZNPencilQuickKeys.hoverSize) as? Double ?? 6)))
        let rgb = defaults.object(forKey: ZNPencilQuickKeys.hoverColorHex) as? Int ?? 0x1B2230
        hoverDot.bounds.size = CGSize(width: size, height: size)
        hoverDot.layer.cornerRadius = size / 2
        hoverDot.backgroundColor = UIColor(hex: UInt32(truncatingIfNeeded: rgb))
        hoverDot.center = gesture.location(in: view)
        hoverDot.isHidden = false
    }

    @objc private func runFingerTool(_ gesture: UIPanGestureRecognizer) {
        guard let mode = fingerMode, mode != .pan, bakedScale > 0 else {
            clearFingerTool()
            return
        }
        let point = gesture.location(in: contentView)
        if mode == .pointer {
            let spot = gesture.location(in: laser)
            switch gesture.state {
            case .began: laser.begin(at: spot)
            case .changed: laser.move(to: spot)
            default: laser.end()
            }
            return
        }
        guard paperEditable, !scrollView.isZooming, gesture.numberOfTouches <= 1 else {
            clearFingerTool()
            return
        }
        switch gesture.state {
        case .began:
            session.onTouchDown?()
            let offset = gesture.translation(in: contentView)
            fingerTrace = [CGPoint(x: point.x - offset.x, y: point.y - offset.y), point]
            fingerPreview.fillColor = nil
            fingerPreview.lineCap = .round
            fingerPreview.lineJoin = .round
            fingerPreview.lineWidth = mode == .eraser ? CGFloat(toolbox.eraser.pressureWidth) * bakedScale : 2
            fingerPreview.strokeColor = UIColor.systemBlue.withAlphaComponent(mode == .eraser ? 0.2 : 0.85).cgColor
            contentView.layer.addSublayer(fingerPreview)
        case .changed:
            fingerTrace.append(point)
        case .ended:
            defer { clearFingerTool() }
            guard !fingerTrace.isEmpty else { return }
            fingerTrace.append(point)
            let outline = fingerTrace.map { CGPoint(x: $0.x / bakedScale, y: $0.y / bakedScale) }
            if mode == .select {
                toolbox.take(.lasso)
                updateInkLasso()
                catchInk(inside: outline, rule: OwlLassoRule.current)
            } else if mode == .eraser {
                eraseFingerTrace(outline)
            }
            return
        default:
            clearFingerTool()
            return
        }
        let path = CGMutablePath()
        path.addLines(between: fingerTrace)
        fingerPreview.path = path
    }

    private func clearFingerTool() {
        fingerTrace.removeAll(keepingCapacity: true)
        fingerPreview.removeFromSuperlayer()
        laser.end()
    }

    private func remainingObjects(_ page: NotebookPage, course: [PressureEraser.Contact], layers: [OwlLayer], current: UUID?) -> [PageItem]? {
        guard toolbox.eraser.eraseObjects, !page.items.isEmpty else { return nil }
        let path = PressureEraser.contour(course).normalized(using: .winding)
        let pairs = OwlVideoItemPairs(page.items)
        let eligible = page.items.filter {
            !$0.owlLocked && LassoObjects.isSelectable($0, notebook: document.id, page: page) &&
            OwlLayerLogic.mayErase(tagged: $0.raw["layer"]?.stringValue, in: layers, restrictedTo: current)
        }
        let allowed = Set(eligible.map(\.id))
        var removed = Set<UUID>()
        for item in eligible {
            let box = LassoObjects.box(of: item)
            let corners = [CGPoint.zero, CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
            guard path.intersects(OwlLassoRegion.polygon(corners.map { box.point($0) })) else { continue }
            let group = pairs.expanded([item.id])
            if group.isSubset(of: allowed) { removed.formUnion(group) }
        }
        return removed.isEmpty ? nil : page.items.filter { !removed.contains($0.id) }
    }

    private func eraseFingerTrace(_ points: [CGPoint]) {
        var items: [UUID: [PageItem]] = [:]
        var updates: [UUID: PKDrawing] = [:]
        let radius = CGFloat(toolbox.eraser.pressureWidth) / 2
        let swept = ShapeRecognizer.bounds(of: points).insetBy(dx: -radius, dy: -radius)
        for (id, canvas) in canvases {
            guard canErase(on: canvas), let frame = stackFrames[id],
                  workspaceFrames[id]?.intersects(swept) == true,
                  let index = document.index(of: id), let drawing = document.loadedInk(id) else { continue }
            let page = document.pages[index]
            let layers = OwlLayers.layers(forPage: page, notebook: document.id)
            let map = OwlLayers.inkLayerMap(of: page)
            let current = toolbox.eraser.onlyCurrentLayer ? OwlLayers.currentID(notebook: document.id, layers: layers, page: page) : nil
            let course = points.map { PressureEraser.Contact(point: CGPoint(x: $0.x - frame.minX, y: $0.y - frame.minY), radius: radius) }
            items[id] = remainingObjects(page, course: course, layers: layers, current: current)
            updates[id] = PressureEraser.erasing(course, from: drawing, highlightsOnly: toolbox.eraser.highlighterOnly,
                wholeStrokes: toolbox.eraser.kind == .strokes, eligibleStroke: {
                    self.toolbox.eraser.effectiveFilter.allows($0.ink.inkType) && OwlLayerLogic.mayErase(tagged: map[OwlLayers.strokeKey($0)], in: layers, restrictedTo: current)
                })
        }
        if document.updateLasso(ink: updates, items: items, actionName: "手指擦除") { toolbox.finishEraserRub() }
    }

    @objc private func pointLaser(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: laser)
        switch gesture.state {
        case .began:
            laser.begin(at: point)
            mirrorLaser(.began(onPresentedPage(point)))
        case .changed:
            laser.move(to: point)
            mirrorLaser(.moved(onPresentedPage(point)))
        default:
            laser.end()
            mirrorLaser(.ended)
        }
    }

    // MARK: The second screen

    private var presentedPage: Int? {
        let index = pendingPage ?? session.currentPage
        return isPresenting && pages.indices.contains(index) ? index : nil
    }

    /// A point in the laser's view as a fraction of the presented page.
    private func onPresentedPage(_ point: CGPoint) -> CGPoint {
        guard let index = presentedPage, effectiveScale > 0 else { return .zero }
        let frame = presentedFrame(index), local = contentView.convert(point, from: laser)
        return CGPoint(x: (local.x / bakedScale - frame.minX) / frame.width, y: (local.y / bakedScale - frame.minY) / frame.height)
    }

    private func mirrorLaser(_ event: LaserEvent) {
        ExternalDisplay.shared.laser(event, color: laser.color, by: self)
    }

    @objc private func secondScreenChanged() {
        mirrored = nil
        mirrorPresentation()
    }

    /// Keeps a second screen on the page being presented, and on the part of it the iPad is zoomed in on.
    private func mirrorPresentation() {
        guard let index = presentedPage, effectiveScale > 0, let pixels = ExternalDisplay.shared.pixelSize(for: self) else { return }
        let frame = presentedFrame(index), area = readableArea
        // A whiteboard is shown as the part of it that has something on it.
        let shownPage = layout.solo == index ? Whiteboard.piece(of: pages[index], in: frame) : pages[index]
        let page = OwlLayers.exportPage(shownPage, allPages: document.pages, notebook: document.id)
        let visible = CGRect(x: (scrollView.contentOffset.x + area.minX) / effectiveScale, y: (scrollView.contentOffset.y + area.minY) / effectiveScale,
                             width: area.width / effectiveScale, height: area.height / effectiveScale).intersection(frame)
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        ExternalDisplay.shared.setViewport(visible.isNull || visible.isEmpty ? whole : CGRect(
            x: (visible.minX - frame.minX) / frame.width, y: (visible.minY - frame.minY) / frame.height,
            width: visible.width / frame.width, height: visible.height / frame.height), by: self)
        let lifted = session.liftedTapes
        let liftedKey = page.hasItems ? page.items.filter { lifted.contains($0.id) }.map(\.id.uuidString).joined() : ""
        let even = EvenHighlights.isOn
        let key = "\(page.id)-\(page.thumbnailKey)-\(Int(pixels.width))x\(Int(pixels.height))-\(liftedKey)-\(page.inkRect)-\(even)-\(OwlLayers.stateFingerprint(notebook: document.id, page: page))"
        guard key != mirrored else { return }
        mirrored = key
        let assets = document.package.assetsDirectory, titles = linkTitles
        let width = PresentationStage.renderWidth(pageSize: page.size, pixels: pixels)
        Task { [weak self] in
            guard let self else { return }
            let ink = OwlLayers.exportInk(await self.document.ink(page.id), page: page, notebook: self.document.id)
            let image = await Task.detached(priority: .userInitiated) {
                PageRenderer.image(of: page, ink: ink, assets: assets, width: width, links: titles, lifted: lifted, evenHighlights: even)
            }.value
            guard self.mirrored == key else { return }
            ExternalDisplay.shared.show(image, pageSize: page.size, by: self)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // More fingers scroll and zoom the pages under ink that is held.
        let pair = [gestureRecognizer, other]
        if lassoMoveOrigin != nil, pair.contains(where: { $0 === lassoHolder || $0 === heldScroll }),
           pair.contains(where: { $0 === scrollView.panGestureRecognizer || $0 === scrollView.pinchGestureRecognizer || $0 === heldScroll }) { return true }
        let doubleTap = fingerTaps.first { $0.tap == .doubleTap }?.recognizer
        return [laserGesture, itemTap, itemDoubleTap, itemHold, strokeHold, tapeTap, checkTap, doubleTap].contains { $0 === gestureRecognizer || $0 === other }
    }

    /// Two fingers are scrolling or zooming, not pointing.
    private func dropLaser() {
        guard isPresenting, laser.isTracking else { return }
        laser.clear()
        mirrorLaser(.cleared)
        laserGesture.isEnabled = false
        laserGesture.isEnabled = true
    }

    // MARK: Tools

    /// Every canvas takes the tool in hand, the ones waiting to be reused as well.
    @objc private func toolChanged() {
        setDrawingPolicy(drawingPolicy)
        updateLayerPermission()
        for canvas in allCanvases + pool {
            syncTool(canvas)
        }
        updateShapeOverlay()
        updateInkLasso()
        if toolbox.typesHandwriting { InkText.warmUp() }
        // Handwriting still waiting when the pen is put down, or the helper turned off, is read there and then.
        if !unreadWriting.isEmpty, !(toolbox.typesHandwriting && PencilGestures.writes(toolbox.tool)) { typeUnreadWriting() }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if #unavailable(iOS 17) { updatePageEdges(); updateNight(); layoutZoomPanel(); updateInsets() }
    }

    // MARK: UIPencilInteractionDelegate

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        if #unavailable(iOS 17.5) {
            perform(.setting(SettingsKey.pencilDoubleTap, default: .eraser), preferred: UIPencilInteraction.preferredTapAction, doubleTap: true, at: nil)
        }
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        perform(.setting(SettingsKey.pencilDoubleTap, default: .eraser), preferred: UIPencilInteraction.preferredTapAction, doubleTap: true, at: tap.hoverPose?.location)
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended else { return }
        perform(.setting(SettingsKey.pencilSqueeze), preferred: UIPencilInteraction.preferredSqueezeAction, at: squeeze.hoverPose?.location)
    }

    @objc private func scriptedSqueeze(_ gesture: UITapGestureRecognizer) {
        perform(.palette, preferred: .ignore, at: gesture.location(in: view))
    }

    // MARK: Finger taps

    /// Two and three fingers tap anywhere, but not while the Pencil writes. One finger's double-tap is only on bare
    /// paper, and only where fingers don't draw, since there it would draw two dots first.
    private func allowsFingerTap(_ tap: FingerTap, _ gesture: UIGestureRecognizer) -> Bool {
        guard tap.action() != .off else { return false }
        if tap.action() != .fitPage && strokeHold.pencilIsNear() { return false }
        guard tap == .doubleTap else { return true }
        return (!fingersDraw || document.isReadOnly) && (!isLocked || tap.action() == .fitPage) && cropView == nil && !isOnSelection(gesture) && item(at: gesture.location(in: scrollView)) == nil
    }

    @objc private func fingersTapped(_ gesture: UITapGestureRecognizer) {
        guard let tap = fingerTaps.first(where: { $0.recognizer === gesture })?.tap else { return }
        perform(tap.action(), preferred: .ignore, doubleTap: tap == .doubleTap, at: gesture.location(in: view))
    }

    /// A double-tap or a squeeze of the Pencil, or a tap of fingers: the action chosen in Settings, or what the
    /// system's own setting asks for. `point` is where the Pencil's tip or the fingers were over the pages, if known.
    private func perform(_ action: GestureAction, preferred: UIPencilPreferredAction, doubleTap: Bool = false, at point: CGPoint?) {
        guard view.window != nil, session.isActivePane(), !isModalShowing, textView == nil,
              !document.isReadOnly || action == .fitPage else { return }
        let mode = session.mode, writing = mode == .writing || mode == .focus
        switch action {
        case .off:
            break
        case .system:
            guard writing else { return }
            switch preferred {
            case .switchEraser:
                if doubleTap { toolbox.gestureEraser() } else { toolbox.switchEraser() }
            case .switchPrevious: toolbox.switchPrevious()
            // The system's palettes were the tool picker's; the ink dish stands in for them.
            case .showColorPalette, .showInkAttributes, .showContextualPalette: toggleDish(at: point)
            default: break
            }
        case .eraser:
            guard writing else { return }
            if doubleTap { toolbox.gestureEraser() } else { toolbox.switchEraser() }
        case .temporaryEraser:
            // One rub, then the pen that was in hand comes back on lifting; a second double-tap returns at once.
            if writing {
                let rubbing = toolbox.toggleTemporaryEraser()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                LegacyAccessibility.Announcement(rubbing ? String(localized: "Temporary eraser. Lift to go back to your pen.")
                                                           : String(localized: "Back to your pen.")).post()
            }
        case .undo:
            if writing || mode == .selecting { undoProxy.undo() }
        case .redo:
            if writing || mode == .selecting { undoProxy.redo() }
        case .selectInk:
            guard writing || mode == .selecting else { return }
            session.enter(writing ? .selecting : .writing)
            LegacyAccessibility.Announcement(writing ? String(localized: "Selecting ink. Draw round ink on any page, then drag it.")
                                                           : String(localized: "Back to writing")).post()
        case .fitPage:
            guard cropView == nil, !holdsInk, !scrollView.isZooming else { return }
            fitContentOrPage()
            LegacyAccessibility.Announcement("已适配内容区域").post()
        case .toggleTools:
            if writing { session.toggleTools() }
        case .palette:
            if writing { toggleDish(at: point) }
        case .zoomWindow:
            if writing { session.setZoomWindow(!session.isZoomWindowOpen) }
        }
    }

    /// Brings the ink dish out at the Pencil's tip, or in the middle of the pages when the tip was too far off to
    /// place; with the dish out already, puts it away.
    private func toggleDish(at point: CGPoint?) {
        if session.dish != nil { return session.dish = nil }
        session.dish = point ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { contentView }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isBaking else { return }
        updateWindow()
        noteTextToolbar()
        trackInkDrag()
        trackEndPull()
        trackEdgeDrag()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        pendingPage = nil
        updateWindow()
        session.noteViewSettled()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        session.noteViewSettled()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        pendingPage = nil
        noteEdges()
        beginEdgeDrag()
        beginEndPull()
        dropLaser()
        if fingersDraw { document.dismissNotices(.twoFingersScroll) }
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        endPullLift = (layout.single == nil ? velocity.y : velocity.x) * 1000
        snapToPage(targetContentOffset)
    }

    /// 分页吸附 (B06): a drag settles with a page's top (or, in horizontal
    /// flow, its left edge) at the bar when it lands near one, instead of
    /// stopping mid-gap. A long fling still travels; only the settle snaps.
    private func snapToPage(_ target: UnsafeMutablePointer<CGPoint>) {
        guard flowPagingSnap, layout.alone == nil, !isPresenting, !pages.isEmpty,
              effectiveScale > 0, !scrollView.isZooming else { return }
        if layout.flow == .horizontal {
            let reach = scrollView.bounds.width * 0.4
            var best: CGFloat?
            for index in pages.indices {
                let candidate = pageLeftOffset(index)
                if best == nil || abs(candidate - target.pointee.x) < abs(best! - target.pointee.x) {
                    best = candidate
                }
            }
            if let best, abs(best - target.pointee.x) <= reach {
                target.pointee.x = clamped(CGPoint(x: best, y: target.pointee.y)).x
            }
        } else {
            let reach = scrollView.bounds.height * 0.4
            var best: CGFloat?
            for index in pages.indices {
                let candidate = pageTopOffset(index)
                if best == nil || abs(candidate - target.pointee.y) < abs(best! - target.pointee.y) {
                    best = candidate
                }
            }
            if let best, abs(best - target.pointee.y) <= reach {
                target.pointee.y = clamped(CGPoint(x: target.pointee.x, y: best)).y
            }
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if finishEdgeDrag() { return }
        if finishEndPull() { return }
        if let delta = swipedTurn() { turnPage(by: delta) }
        if !decelerate { session.noteViewSettled() }
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        isPinching = true
        pendingPage = nil
        cancelEdgeDrag()
        cancelEndPull()
        dropLaser()
        addPageCard?.isHidden = true
        // Quick Zoom: pinching with a writing tool in hand zooms only while the fingers are
        // down. The tool choice is untouched, so lifting restores it; drawing is paused so
        // the first finger can't leave a dot or a stray stroke.
        if session.mode == .writing || session.mode == .focus {
            session.isQuickZooming = true
            for canvas in allCanvases { setDrawingEnabled(false, canvas) }
        }
        if fingersDraw { document.dismissNotices(.twoFingersScroll) }
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard !isBaking else { return }
        updateInsets()
        updateWindow()
        trackInkDrag()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        isPinching = false
        if session.isQuickZooming {
            session.isQuickZooming = false
            for canvas in allCanvases where canvas.isLoaded { setDrawingEnabled(paperEditable, canvas) }
        }
        let before = effectiveScale
        let offset = scrollView.contentOffset
        let inset = scrollView.contentInset
        catchUpWithWidth()
        bake(zoom: before / fitScale)
        let ratio = bakedScale / before
        scrollView.contentOffset = clamped(CGPoint(x: (offset.x + inset.left) * ratio - scrollView.contentInset.left,
                                                   y: (offset.y + inset.top) * ratio - scrollView.contentInset.top))
        updateWindow(force: true)
        trackInkDrag()
        session.noteViewSettled()
    }
}


extension PKStrokePoint {
    /// The same touch of the nib at another place (ruler snapping).
    func owlMoved(to place: CGPoint) -> PKStrokePoint {
        #if OWL_SDK27
        if #available(iOS 27.0, *) {
            return PKStrokePoint(location: place, timeOffset: timeOffset, size: size, opacity: opacity, force: force, azimuth: azimuth, altitude: altitude,
                                 secondaryScale: secondaryScale, threshold: threshold, lateralJitter: lateralJitter)
        }
        #endif
        if #available(iOS 26.0, *) {
            return PKStrokePoint(location: place, timeOffset: timeOffset, size: size, opacity: opacity, force: force, azimuth: azimuth, altitude: altitude,
                                 secondaryScale: secondaryScale, threshold: threshold)
        }
        if #available(iOS 17.0, *) {
            return PKStrokePoint(location: place, timeOffset: timeOffset, size: size, opacity: opacity, force: force, azimuth: azimuth, altitude: altitude,
                                 secondaryScale: secondaryScale)
        }
        return PKStrokePoint(location: place, timeOffset: timeOffset, size: size, opacity: opacity, force: force, azimuth: azimuth, altitude: altitude)
    }
}
