import UIKit
import PencilKit

/// The part of a page the zoom window magnifies, and how it moves along as a line is written.
struct ZoomWindow: Equatable {
    /// How much of the page's width the window shows, from closest in to furthest out.
    static let widths: [CGFloat] = [0.3, 0.42, 0.6]
    /// Writing that reaches this far across the window moves it on once the pen rests.
    static let advanceZone: CGFloat = 0.7
    /// How far it moves on, as a fraction of its width: what was just written stays in view on the left.
    static let stride: CGFloat = 0.55
    /// How long the pen rests before the window moves on.
    static let rest: TimeInterval = 0.8
    /// Auto-advance (ZoomNotes): writing into the band moves the window along the line,
    /// and at the line's end down to the next. On unless turned off in the panel.
    static let autoAdvanceKey = "owlZoomAutoAdvance"
    static var autoAdvance: Bool {
        get { UserDefaults.standard.object(forKey: autoAdvanceKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: autoAdvanceKey) }
    }

    let pageID: UUID
    private(set) var pageSize: CGSize
    /// The magnified area, in page points.
    private(set) var rect: CGRect
    /// Where lines start: the left edge the window goes back to for a new line.
    private(set) var lineStart: CGFloat
    private(set) var lineHeight: CGFloat

    init(pageID: UUID, pageSize: CGSize, center: CGPoint, size: CGSize, lineHeight: CGFloat) {
        self.pageID = pageID
        self.pageSize = pageSize
        self.lineHeight = max(lineHeight, 8)
        rect = .zero
        lineStart = 0
        resize(to: size)
        move(to: CGPoint(x: center.x - rect.width / 2, y: center.y - rect.height / 2))
    }

    /// The gap between the lines of ruled, squared and dotted paper; half the window's height on anything else.
    static func lineHeight(for page: NotebookPage, windowHeight: CGFloat) -> CGFloat {
        let gap = page.template?.lineGap ?? 0
        guard gap > 0 else { return windowHeight * 0.5 }
        // The page's own line spacing, where the reader set one, is the line.
        if let spacing = page.owlPageStyle.lineSpacing { return max(CGFloat(spacing), 8) }
        return gap * page.sheetSize.width / 800
    }

    private func clamped(_ origin: CGPoint) -> CGPoint {
        CGPoint(x: min(max(origin.x, 0), max(pageSize.width - rect.width, 0)), y: min(max(origin.y, 0), max(pageSize.height - rect.height, 0)))
    }

    /// Placed by hand: lines now start here.
    mutating func move(to origin: CGPoint) {
        rect.origin = clamped(origin)
        lineStart = rect.minX
    }

    /// A new size about the same top-left corner, never larger than the page.
    mutating func resize(to size: CGSize) {
        rect.size = CGSize(width: min(max(size.width, 20), pageSize.width), height: min(max(size.height, 10), pageSize.height))
        rect.origin = clamped(rect.origin)
        lineStart = min(lineStart, rect.minX)
    }

    mutating func fit(pageSize size: CGSize) {
        pageSize = size
        resize(to: rect.size)
    }

    var isAtLineEnd: Bool { rect.maxX >= pageSize.width - 0.5 }
    var isAtPageEnd: Bool { rect.maxY >= pageSize.height - 0.5 }

    /// The band on the right of the window: ink that reaches it moves the window on.
    var advanceBand: CGRect {
        CGRect(x: rect.minX + rect.width * Self.advanceZone, y: rect.minY, width: rect.width * (1 - Self.advanceZone), height: rect.height)
    }

    func reachesAdvanceBand(_ bounds: CGRect) -> Bool {
        !bounds.isNull && bounds.maxX > advanceBand.minX && bounds.intersects(rect.insetBy(dx: 0, dy: -rect.height))
    }

    /// Along the line; at the end of it, down to the start of the next. Returns whether it moved.
    @discardableResult
    mutating func advance() -> Bool {
        if isAtLineEnd { return newLine() }
        rect.origin.x = clamped(CGPoint(x: rect.minX + rect.width * Self.stride, y: rect.minY)).x
        return true
    }

    @discardableResult
    mutating func back() -> Bool {
        let x = clamped(CGPoint(x: rect.minX - rect.width * Self.stride, y: rect.minY)).x
        defer { rect.origin.x = x }
        return x != rect.minX
    }

    @discardableResult
    mutating func newLine() -> Bool {
        let origin = clamped(CGPoint(x: lineStart, y: rect.minY + lineHeight))
        defer { rect.origin = origin }
        return origin != rect.origin
    }
}

/// The outline on the page of what the zoom window is showing. Only its tab takes touches: the page under the
/// outline is still written on.
final class ZoomTargetView: UIView {
    static let tabSize = CGSize(width: 48, height: 30)

    /// VoiceOver's swipe up and down on the tab move the window along the line.
    private final class Tab: UIView {
        var onStep: ((Int) -> Void)?
        override func accessibilityIncrement() { onStep?(1) }
        override func accessibilityDecrement() { onStep?(-1) }
    }

    private let outline = CAShapeLayer()
    private let band = CALayer()
    private let tab = Tab()
    let pan = UIPanGestureRecognizer()
    var onStep: ((Int) -> Void)? {
        get { tab.onStep }
        set { tab.onStep = newValue }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = false
        band.backgroundColor = UIColor.tintColor.withAlphaComponent(0.08).cgColor
        layer.addSublayer(band)
        outline.fillColor = nil
        outline.lineWidth = 2
        layer.addSublayer(outline)

        tab.layer.cornerRadius = Radius.plate
        tab.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        let icon = UIImageView(image: UIImage(systemName: "arrow.up.and.down.and.arrow.left.and.right",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)))
        icon.tintColor = .white
        icon.contentMode = .center
        icon.frame = CGRect(origin: .zero, size: Self.tabSize)
        tab.addSubview(icon)
        tab.addGestureRecognizer(pan)
        tab.isAccessibilityElement = true
        tab.accessibilityLabel = String(localized: "Zoom area")
        tab.accessibilityHint = String(localized: "Drag to choose the part of the page the zoom window shows. Swipe up or down to move it along the line.")
        tab.accessibilityTraits = .adjustable
        tab.accessibilityIdentifier = "zoom.target"
        addSubview(tab)
        applyColors()
        if #available(iOS 17, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (self: Self, _) in self.applyColors() }
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if #unavailable(iOS 17) { applyColors() }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func applyColors() {
        let tint = UIColor.tintColor.resolvedColor(with: traitCollection)
        outline.strokeColor = tint.cgColor
        tab.backgroundColor = tint
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        applyColors()
    }

    var accessibilityPlace: String? {
        get { tab.accessibilityValue }
        set { tab.accessibilityValue = newValue }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.withoutActions {
            outline.frame = bounds
            outline.path = CGPath(roundedRect: bounds.insetBy(dx: -1, dy: -1), cornerWidth: 3, cornerHeight: 3, transform: nil)
            band.frame = CGRect(x: bounds.width * ZoomWindow.advanceZone, y: 0, width: bounds.width * (1 - ZoomWindow.advanceZone), height: bounds.height)
        }
        // Above the outline, or below it when the outline is at the top of the page.
        let above = frame.minY >= Self.tabSize.height
        tab.frame = CGRect(x: 0, y: above ? -Self.tabSize.height : bounds.height, width: Self.tabSize.width, height: Self.tabSize.height)
        tab.layer.maskedCorners = above ? [.layerMinXMinYCorner, .layerMaxXMinYCorner] : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        tab.frame.insetBy(dx: -6, dy: -6).contains(point)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        self.point(inside: point, with: event) ? tab : nil
    }

    override var accessibilityElements: [Any]? {
        get { [tab] }
        set {}
    }
}

/// The strip at the bottom of the editor: the magnified part of the page, written in at a comfortable size, under a
/// row of buttons that move it.
final class ZoomWindowPanel: UIView {
    static let minimumBarHeight: CGFloat = 48

    enum Action: CaseIterable {
        case back, forward, newLine, autoAdvance, here, closer, further, close

        var symbol: String {
            switch self {
            case .back: "chevron.left"
            case .forward: "chevron.right"
            case .newLine: "return"
            case .autoAdvance: "text.line.first.and.arrowtriangle.forward"
            case .here: "scope"
            case .closer: "plus.magnifyingglass"
            case .further: "minus.magnifyingglass"
            case .close: "xmark"
            }
        }

        var title: String {
            switch self {
            case .back: String(localized: "Move Back Along the Line")
            case .forward: String(localized: "Move Along the Line")
            case .newLine: String(localized: "Next Line")
            case .autoAdvance: String(localized: "自动推进")
            case .here: String(localized: "Bring the Zoom Area to This Page")
            case .closer: String(localized: "Zoom In")
            case .further: String(localized: "Zoom Out")
            case .close: String(localized: "Close Zoom Window")
            }
        }

        var identifier: String {
            switch self {
            case .back: "zoom.back"
            case .forward: "zoom.forward"
            case .newLine: "zoom.newline"
            case .autoAdvance: "zoom.autoAdvance"
            case .here: "zoom.here"
            case .closer: "zoom.closer"
            case .further: "zoom.further"
            case .close: "zoom.close"
            }
        }
    }

    let canvasArea = UIView()
    /// Holds the page's paper, drawn by the page stack and placed where the window is.
    let paper = UIView()
    private let band = UIView()
    private let bar = UIStackView()
    private let title = UILabel()
    private let rule = UIView()
    private var buttons: [Action: UIButton] = [:]
    private var barLeading: NSLayoutConstraint?
    private var barTrailing: NSLayoutConstraint?
    var onAction: ((Action) -> Void)?
    /// The strip is a full-width writing surface, so it docks to the
    /// top or bottom edge only: long-press its button bar and drag,
    /// release snaps flush to the nearer of the two. The page stack
    /// relayouts (and the tray's lift follows) on this callback.
    var onDockEdgeChange: (() -> Void)?
    static let dockEdgeKey = "owlZoomPanelEdge"
    static var dockEdge: String {
        get { UserDefaults.standard.string(forKey: dockEdgeKey) ?? "bottom" }
        set { UserDefaults.standard.set(newValue, forKey: dockEdgeKey) }
    }
    private var dockDragStartY: CGFloat?
    private var dockDragTouchY: CGFloat?
    /// Whether writing into the band moves the window on by itself.
    var autoAdvanceOn = ZoomWindow.autoAdvance {
        didSet { refreshAutoAdvance() }
    }
    /// The buttons keep to the side the writing hand is on, the close button outermost. The title takes the rest.
    var isLeftHanded = false {
        didSet { if isLeftHanded != oldValue { arrange() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .board
        rule.backgroundColor = .hairline

        title.font = .preferredFont(forTextStyle: .subheadline).bold()
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .ink
        title.numberOfLines = 0
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.accessibilityTraits = .header
        title.accessibilityIdentifier = "zoom.title"
        bar.axis = .horizontal
        bar.alignment = .center
        bar.spacing = 2
        bar.addArrangedSubview(title)
        bar.addInteraction(UILargeContentViewerInteraction())
        for action in Action.allCases {
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(systemName: action.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium, scale: .large))
            configuration.cornerStyle = .fixed
            configuration.background.cornerRadius = Radius.thumb
            configuration.background.backgroundInsets = NSDirectionalEdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 3)
            let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.onAction?(action) })
            button.configurationUpdateHandler = { button in
                button.configuration?.baseForegroundColor = button.isSelected ? .tintColor
                    : button.isEnabled ? .ink : UIColor.ink.withAlphaComponent(0.35)
                let pressed = button.isHighlighted && button.isEnabled
                button.configuration?.background.backgroundColor = pressed || button.isSelected
                    || UIAccessibility.buttonShapesEnabled ? .well : .clear
            }
            button.accessibilityLabel = action.title
            button.accessibilityIdentifier = action.identifier
            button.showsLargeContentViewer = true
            button.largeContentTitle = action.title
            button.scalesLargeContentImage = true
            button.isPointerInteractionEnabled = true
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
            bar.addArrangedSubview(button)
            buttons[action] = button
        }
        arrange()
        refreshAutoAdvance()
        let dockDrag = UILongPressGestureRecognizer(target: self, action: #selector(dockDragged(_:)))
        dockDrag.minimumPressDuration = 0.25
        dockDrag.allowableMovement = 14
        bar.addGestureRecognizer(dockDrag)

        canvasArea.clipsToBounds = true
        canvasArea.backgroundColor = .white
        paper.isUserInteractionEnabled = false
        paper.isAccessibilityElement = false
        canvasArea.addSubview(paper)
        band.isUserInteractionEnabled = false
        band.backgroundColor = UIColor.tintColor.withAlphaComponent(0.08)
        canvasArea.addSubview(band)

        // The row of buttons is as tall as its title needs; the paper takes the rest.
        for view in [bar, canvasArea, rule] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let barLeading = bar.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: Space.x4)
        let barTrailing = bar.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -Space.x2)
        self.barLeading = barLeading
        self.barTrailing = barTrailing
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: topAnchor),
            barLeading,
            barTrailing,
            bar.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumBarHeight),
            canvasArea.topAnchor.constraint(equalTo: bar.bottomAnchor),
            canvasArea.leadingAnchor.constraint(equalTo: leadingAnchor),
            canvasArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            canvasArea.bottomAnchor.constraint(equalTo: bottomAnchor),
            rule.topAnchor.constraint(equalTo: topAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor),
            rule.heightAnchor.constraint(equalToConstant: 1),
        ])
        accessibilityIdentifier = "zoom.panel"
        NotificationCenter.default.addObserver(self, selector: #selector(buttonShapesChanged),
                                               name: UIAccessibility.buttonShapesEnabledStatusDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Hold still and let go: nothing fires (the recogniser cancels
    /// the button's touch). Hold and move: the strip follows, whole.
    @objc private func dockDragged(_ recognizer: UILongPressGestureRecognizer) {
        guard let superview else { return }
        let touchY = recognizer.location(in: superview).y
        switch recognizer.state {
        case .began:
            dockDragStartY = frame.origin.y
            dockDragTouchY = touchY
        case .changed:
            guard let startY = dockDragStartY, let startTouch = dockDragTouchY,
                  abs(touchY - startTouch) > 12 else { return }
            frame.origin.y = min(max(0, startY + touchY - startTouch),
                                 max(0, superview.bounds.height - frame.height))
        case .ended:
            if let startTouch = dockDragTouchY, abs(touchY - startTouch) > 12 {
                Self.dockEdge = frame.midY < superview.bounds.midY ? "top" : "bottom"
                onDockEdgeChange?()
            }
            dockDragStartY = nil
            dockDragTouchY = nil
        default:
            dockDragStartY = nil
            dockDragTouchY = nil
            onDockEdgeChange?()
        }
    }

    private func arrange() {
        guard let close = buttons[.close] else { return }
        let moves = Action.allCases.filter { $0 != .close }.compactMap { buttons[$0] }
        let order: [UIView] = isLeftHanded ? [close] + moves + [title] : [title] + moves + [close]
        for (index, view) in order.enumerated() {
            bar.insertArrangedSubview(view, at: index)
            bar.setCustomSpacing(UIStackView.spacingUseDefault, after: view)
        }
        bar.setCustomSpacing(Space.x3, after: isLeftHanded ? close : moves.last ?? title)
        if isLeftHanded, let last = moves.last { bar.setCustomSpacing(Space.x3, after: last) }
        // The buttons' own insets stand in for some of the margin on their side.
        barLeading?.constant = isLeftHanded ? Space.x2 : Space.x4
        barTrailing?.constant = isLeftHanded ? -Space.x4 : -Space.x2
    }

    @objc private func buttonShapesChanged() {
        buttons.values.forEach { $0.setNeedsUpdateConfiguration() }
    }

    func setTitle(_ text: String) { title.text = text }

    /// How tall the row of buttons is at `width`: taller when the title wraps at large text sizes.
    func barHeight(forWidth width: CGFloat) -> CGFloat {
        let room = CGSize(width: max(width - Space.x4 - Space.x2 - safeAreaInsets.left - safeAreaInsets.right, 100), height: UIView.layoutFittingCompressedSize.height)
        let fitted = bar.systemLayoutSizeFitting(room, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        return max(fitted.rounded(.up), Self.minimumBarHeight)
    }

    func setEnabled(_ enabled: Bool, for action: Action) { buttons[action]?.isEnabled = enabled }

    private func refreshAutoAdvance() {
        band.isHidden = !autoAdvanceOn
        guard let button = buttons[.autoAdvance] else { return }
        button.isSelected = autoAdvanceOn
        button.accessibilityValue = autoAdvanceOn ? String(localized: "开") : String(localized: "关")
        button.accessibilityHint = String(localized: "写到右侧区域时自动沿行推进，行尾换行")
        button.setNeedsUpdateConfiguration()
    }

    /// The canvas goes over the paper and under the tint of the band that moves the window on.
    func host(_ canvas: UIView) {
        canvasArea.insertSubview(canvas, belowSubview: band)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        paper.frame = canvasArea.bounds
        band.frame = CGRect(x: canvasArea.bounds.width * ZoomWindow.advanceZone, y: 0, width: canvasArea.bounds.width * (1 - ZoomWindow.advanceZone),
                            height: canvasArea.bounds.height)
    }
}

private extension UIFont {
    func bold() -> UIFont {
        fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? self
    }
}
