import UIKit
import SwiftUI
import PencilKit

/// The part of a page the zoom window magnifies, and how it moves along as a line is written.
struct ZoomWindow: Equatable {
    /// How much of the page's width the window shows, from closest in to furthest out.
    static let widths: [CGFloat] = [0.3, 0.42, 0.6]
    /// The right fifth arms a continuation. The next downstroke in the
    /// highlighted strip is the only gesture that consumes it.
    static let advanceZone: CGFloat = 0.8
    static let stride: CGFloat = 0.55
    static let autoAdvanceKey = "owlZoomAutoAdvance"
    static var autoAdvance: Bool {
        get { UserDefaults.standard.object(forKey: autoAdvanceKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: autoAdvanceKey) }
    }

    /// Margins and line spacing the reader set in the panel (C07 边距/
    /// 行距可设）, persisted across openings. Margins are page points
    /// from the page edges; the right margin may sit mid-page, and
    /// lines wrap there. Reversed margins are refused with a notice.
    struct Settings: Equatable {
        var leftMargin: CGFloat = 0
        var rightMargin: CGFloat = 0
        var topMargin: CGFloat = 0
        var bottomMargin: CGFloat = 0
        /// 0 = follow the paper's own line height.
        var lineSpacing: CGFloat = 0

        static let key = "owlZoomWindowSettings"
        static var current: Settings {
            get {
                let d = UserDefaults.standard
                return Settings(leftMargin: CGFloat(d.double(forKey: key + ".left")),
                                rightMargin: CGFloat(d.double(forKey: key + ".right")),
                                topMargin: CGFloat(d.double(forKey: key + ".top")),
                                bottomMargin: CGFloat(d.double(forKey: key + ".bottom")),
                                lineSpacing: CGFloat(d.double(forKey: key + ".spacing")))
            }
            set {
                let d = UserDefaults.standard
                d.set(Double(newValue.leftMargin), forKey: key + ".left")
                d.set(Double(newValue.rightMargin), forKey: key + ".right")
                d.set(Double(newValue.topMargin), forKey: key + ".top")
                d.set(Double(newValue.bottomMargin), forKey: key + ".bottom")
                d.set(Double(newValue.lineSpacing), forKey: key + ".spacing")
            }
        }

        static func parse(left: String, right: String, top: String, bottom: String, spacing: String) -> Settings? {
            func read(_ raw: String) -> CGFloat? {
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "。", with: ".")
                guard let value = Double(text), value.isFinite, (0...2000).contains(value) else { return nil }
                return CGFloat(value)
            }
            guard let l = read(left), let r = read(right), let t = read(top),
                  let b = read(bottom), let gap = read(spacing) else { return nil }
            return Settings(leftMargin: l, rightMargin: r, topMargin: t, bottomMargin: b, lineSpacing: gap)
        }

        func isUsable(on page: CGSize) -> Bool {
            [leftMargin, rightMargin, topMargin, bottomMargin, lineSpacing]
                .allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 2000 }
                && leftMargin + rightMargin < page.width - 40
                && topMargin + bottomMargin < page.height - 10
        }

        // Settings are shared. A narrow page must not destroy preferences
        // saved for a larger sheet, or leave its own writing surface empty.
        func fitted(to page: CGSize) -> Settings {
            isUsable(on: page) ? self : Settings()
        }
    }

    /// Posted when the panel's margin/spacing settings change; the page
    /// stack applies them to the open window.
    /// Wiring: PageStack observes this and calls `applySettings`.
    static let settingsChanged = Notification.Name("owlluna.zoomWindow.settings")

    let pageID: UUID
    private(set) var pageSize: CGSize
    private(set) var settings: Settings
    private(set) var rect = CGRect.zero
    private var requestedSize: CGSize
    private var paperSpacing: CGFloat
    var lineStart: CGFloat { settings.leftMargin }
    var rightEdge: CGFloat { pageSize.width - settings.rightMargin }
    var bottomEdge: CGFloat { pageSize.height - settings.bottomMargin }
    var lineHeight: CGFloat {
        if settings.lineSpacing > 0 { return max(8, settings.lineSpacing) }
        return paperSpacing > 0 ? paperSpacing : rect.height
    }

    init(pageID: UUID, pageSize: CGSize, center: CGPoint, size: CGSize,
         lineHeight: CGFloat, settings: Settings = .current) {
        self.pageID = pageID
        self.pageSize = pageSize
        self.settings = settings.fitted(to: pageSize)
        self.requestedSize = size
        self.paperSpacing = lineHeight
        resize(to: size)
        move(to: CGPoint(x: center.x - rect.width / 2, y: center.y - rect.height / 2))
    }

    private func clamped(_ origin: CGPoint) -> CGPoint {
        CGPoint(x: max(lineStart, min(origin.x, rightEdge - rect.width)),
                y: max(settings.topMargin, min(origin.y, bottomEdge - rect.height)))
    }

    mutating func applySettings(_ new: Settings) {
        guard new.isUsable(on: pageSize) else { return }
        settings = new
        resize(to: requestedSize)
    }

    mutating func move(to origin: CGPoint) {
        rect.origin = clamped(origin)
    }

    mutating func resize(to size: CGSize) {
        requestedSize = size
        // Keep the viewport aspect ratio: PageStack uses a single scale for
        // paper, ink and the main-page outline, including on narrow columns.
        let w = max(size.width, 1), h = max(size.height, 1)
        let factor = min(1, max(1, rightEdge - lineStart) / w,
                         max(1, bottomEdge - settings.topMargin) / h)
        rect.size = CGSize(width: w * factor, height: h * factor)
        move(to: rect.origin)
    }

    mutating func fit(pageSize size: CGSize, lineHeight: CGFloat, settings new: Settings = .current) {
        pageSize = size
        paperSpacing = lineHeight
        settings = new.fitted(to: size)
        resize(to: requestedSize)
    }

    var isAtLineEnd: Bool { rect.maxX >= rightEdge - 0.001 }
    var isAtPageEnd: Bool { rect.maxY + lineHeight > bottomEdge + 0.001 }
    var pageEndHint: String? {
        isAtPageEnd && isAtLineEnd ? "已到页尾，可继续写到纸外或新建一页" : nil
    }

    var advanceBand: CGRect {
        CGRect(x: rect.minX + rect.width * Self.advanceZone, y: rect.minY,
               width: rect.width * (1 - Self.advanceZone), height: rect.height)
    }

    func reachesAdvanceBand(_ bounds: CGRect) -> Bool {
        !bounds.isNull && !bounds.isEmpty && bounds.intersects(advanceBand)
    }

    /// The next viewport and where the continuation can land. On the last
    /// short horizontal step, shift the blue strip by the overlap so a
    /// stroke never jumps back into the previous word. Both views use
    /// page points until the panel converts the strip to screen fractions.
    func continuation(after stroke: CGRect) -> (origin: CGPoint, band: CGRect)? {
        guard reachesAdvanceBand(stroke) else { return nil }
        var next = self
        let bandX: CGFloat
        if isAtLineEnd {
            guard next.newLine() else { return nil }
            bandX = rect.minX
        } else {
            let end = min(stroke.maxX, rect.maxX)
            next.move(to: CGPoint(x: end, y: rect.minY))
            bandX = rect.minX + max(0, end - next.rect.minX)
        }
        let band = CGRect(x: bandX, y: rect.minY, width: min(advanceBand.width, rect.maxX - bandX), height: rect.height)
        return (next.rect.origin, band)
    }

    @discardableResult
    mutating func advanceForNextStroke(startingAt point: CGPoint, after stroke: CGRect) -> Bool {
        guard let next = continuation(after: stroke), next.band.contains(point) else { return false }
        rect.origin = next.origin
        return true
    }

    @discardableResult
    mutating func advance() -> Bool {
        if isAtLineEnd { return newLine() }
        let old = rect.origin
        move(to: CGPoint(x: rect.minX + rect.width * Self.stride, y: rect.minY))
        return old != rect.origin
    }

    @discardableResult
    mutating func back() -> Bool {
        let old = rect.origin
        move(to: CGPoint(x: rect.minX - rect.width * Self.stride, y: rect.minY))
        return old != rect.origin
    }

    @discardableResult
    mutating func newLine() -> Bool {
        // Never shift left on the same baseline when there is no space.
        guard !isAtPageEnd else { return false }
        move(to: CGPoint(x: lineStart, y: rect.minY + lineHeight))
        return true
    }
}

extension ZoomWindow {
    /// Zero means follow the visible window height, including after a pinch.
    static func paperLineHeight(for page: NotebookPage) -> CGFloat {
        let gap = page.template?.lineGap ?? 0
        guard gap > 0 else { return 0 }
        if let spacing = page.owlPageStyle.lineSpacing, spacing > 0 { return CGFloat(spacing) }
        return gap * page.sheetSize.width / 800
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
    var showsTrigger = ZoomWindow.autoAdvance {
        didSet { band.isHidden = !showsTrigger }
    }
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
        band.isHidden = !showsTrigger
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
    private var bandRange: CGRect?
    private var pageSize: CGSize = .zero

    func updateContinuation(_ window: ZoomWindow, stroke: CGRect?) {
        pageSize = window.pageSize
        if let stroke, window.rect.width > 0, let next = window.continuation(after: stroke) {
            bandRange = CGRect(x: (next.band.minX - window.rect.minX) / window.rect.width, y: 0,
                               width: next.band.width / window.rect.width, height: 1)
            bandLabel.text = window.isAtLineEnd ? "下一行" : "接写区"
        } else {
            bandRange = nil
        }
        band.isHidden = !autoAdvanceOn || bandRange == nil
        setNeedsLayout()
    }
    private let bar = UIStackView()
    private let title = UILabel()
    private let rule = UIView()
    private var buttons: [Action: UIButton] = [:]
    private var barLeading: NSLayoutConstraint?
    private var barTrailing: NSLayoutConstraint?
    var onAction: ((Action) -> Void)?
    /// 双指倍率 (C07): pinch on the writing area reports the scale step.
    /// Wiring: PageStack scales the window rect by it.
    var onPinch: ((CGFloat) -> Void)?
    /// 拖分隔调窗高 (C07): dragging the divider reports the height delta.
    /// Wiring: PageStack resizes the panel/window by it.
    var onHeight: ((CGFloat) -> Void)?
    private let settingsButton = UIButton(type: .system)
    private let bandLabel = UILabel()
    private let pageEndLabel = UILabel()
    private let grip = UIView()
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
        // 边距/行距 settings (C07), beside the action keys.
        var settingsConfiguration = UIButton.Configuration.plain()
        settingsConfiguration.image = UIImage(systemName: "slider.horizontal.3",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium, scale: .large))
        settingsButton.configuration = settingsConfiguration
        settingsButton.accessibilityLabel = "边距与行距"
        settingsButton.accessibilityIdentifier = "zoom.settings"
        settingsButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        settingsButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        settingsButton.addAction(UIAction { [weak self] _ in self?.showSettings() }, for: .touchUpInside)
        bar.addArrangedSubview(settingsButton)
        arrange()
        refreshAutoAdvance()

        bandLabel.text = "接写区"
        bandLabel.accessibilityIdentifier = "zoom.continuation"
        bandLabel.adjustsFontSizeToFitWidth = true
        bandLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        bandLabel.textColor = .tintColor
        bandLabel.textAlignment = .center
        band.addSubview(bandLabel)

        pageEndLabel.font = .preferredFont(forTextStyle: .footnote).bold()
        pageEndLabel.textColor = .ink
        pageEndLabel.backgroundColor = .board
        pageEndLabel.layer.cornerRadius = 8
        pageEndLabel.clipsToBounds = true
        pageEndLabel.isHidden = true
        pageEndLabel.accessibilityIdentifier = "zoom.pageEndHint"
        pageEndLabel.isUserInteractionEnabled = false

        grip.backgroundColor = .hairline
        grip.layer.cornerRadius = 2.5
        grip.isUserInteractionEnabled = true
        addSubview(grip)
        let gripPan = UIPanGestureRecognizer(target: self, action: #selector(gripDragged(_:)))
        grip.addGestureRecognizer(gripPan)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        canvasArea.addGestureRecognizer(pinch)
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
        canvasArea.addSubview(pageEndLabel)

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
        let moves = Action.allCases.filter { $0 != .close }.compactMap { buttons[$0] } + [settingsButton]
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

    /// 页尾提示 (C07): shown when the window reaches the page end.
    func setPageEndHint(_ hint: String?) {
        pageEndLabel.text = hint.map { " \($0) " }
        pageEndLabel.isHidden = hint == nil
        setNeedsLayout()
    }

    @objc private func gripDragged(_ recognizer: UIPanGestureRecognizer) {
        let delta = recognizer.translation(in: self).y
        recognizer.setTranslation(.zero, in: self)
        // Docked at the bottom, dragging up grows the window; at the top,
        // dragging down does.
        onHeight?(Self.dockEdge == "top" ? delta : -delta)
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.scale > 0 else { return }
        onPinch?(recognizer.scale)
        recognizer.scale = 1
    }

    private func showSettings() {
        guard pageSize.width > 0, pageSize.height > 0 else { return }
        let host = UIHostingController(rootView: ZoomWindowSettingsView(pageSize: pageSize))
        host.modalPresentationStyle = .popover
        host.preferredContentSize = CGSize(width: 320, height: 380)
        if let popover = host.popoverPresentationController {
            popover.sourceView = settingsButton
            popover.sourceRect = settingsButton.bounds
            popover.permittedArrowDirections = [.up, .down]
        }
        var presenter: UIViewController? = window?.rootViewController
        while let presented = presenter?.presentedViewController { presenter = presented }
        presenter?.present(host, animated: true)
    }

    /// How tall the row of buttons is at `width`: taller when the title wraps at large text sizes.
    func barHeight(forWidth width: CGFloat) -> CGFloat {
        let room = CGSize(width: max(width - Space.x4 - Space.x2 - safeAreaInsets.left - safeAreaInsets.right, 100), height: UIView.layoutFittingCompressedSize.height)
        let fitted = bar.systemLayoutSizeFitting(room, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        return max(fitted.rounded(.up), Self.minimumBarHeight)
    }

    func setEnabled(_ enabled: Bool, for action: Action) { buttons[action]?.isEnabled = enabled }

    private func refreshAutoAdvance() {
        band.isHidden = !autoAdvanceOn || bandRange == nil
        guard let button = buttons[.autoAdvance] else { return }
        button.isSelected = autoAdvanceOn
        button.accessibilityValue = autoAdvanceOn ? String(localized: "开") : String(localized: "关")
        button.accessibilityHint = String(localized: "写到末端后，从蓝色接写区落笔继续，行尾换行")
        button.setNeedsUpdateConfiguration()
    }

    /// The canvas goes over the paper and under the tint of the band that moves the window on.
    func host(_ canvas: UIView) {
        canvasArea.insertSubview(canvas, belowSubview: band)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        paper.frame = canvasArea.bounds
        let range = bandRange ?? .zero
        band.frame = CGRect(x: canvasArea.bounds.width * range.minX, y: 0,
                            width: canvasArea.bounds.width * range.width, height: canvasArea.bounds.height)
        bandLabel.frame = CGRect(x: 0, y: 2, width: band.bounds.width, height: 16)
        pageEndLabel.sizeToFit()
        pageEndLabel.frame = CGRect(x: Space.x2, y: Space.x2,
                                    width: max(0, min(pageEndLabel.frame.width + 12, canvasArea.bounds.width - Space.x4)),
                                    height: 28)
        let gripY = Self.dockEdge == "top" ? bounds.height - 9 : 4
        grip.frame = CGRect(x: bounds.midX - 32, y: gripY, width: 64, height: 5)
        bringSubviewToFront(grip)
    }
}

extension ZoomWindowPanel: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

private extension UIFont {
    func bold() -> UIFont {
        fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? self
    }
}


/// 边距与行距 (C07): left/right/top/bottom margins and line spacing,
/// in page points. The right margin may sit mid-page; reversed margins
/// are refused with a notice and the old values kept.
struct ZoomWindowSettingsView: View {
    let pageSize: CGSize
    @Environment(\.dismiss) private var dismiss
    @State private var left: String
    @State private var right: String
    @State private var top: String
    @State private var bottom: String
    @State private var spacing: String
    @State private var notice: String?

    init(pageSize: CGSize) {
        self.pageSize = pageSize
        let saved = ZoomWindow.Settings.current.fitted(to: pageSize)
        func text(_ value: CGFloat) -> String { String(format: "%.12g", Double(value)) }
        _left = State(initialValue: text(saved.leftMargin))
        _right = State(initialValue: text(saved.rightMargin))
        _top = State(initialValue: text(saved.topMargin))
        _bottom = State(initialValue: text(saved.bottomMargin))
        _spacing = State(initialValue: text(saved.lineSpacing))
    }

    var body: some View {
        PanelChrome(fill: Color.board, done: { dismiss() }) {
            Text("放大窗 · 边距与行距")
        } content: {
        VStack(spacing: Space.x2) {
            HStack {
                Button("取消") { dismiss() }.frame(minHeight: 44)
                Spacer()
                Button("应用") { apply() }.frame(minHeight: 44).accessibilityIdentifier("zoom.apply")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x2) {
                    if let notice {
                        Text(notice).font(.footnote).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    field("左边距", value: $left)
                    field("右边距", value: $right)
                    field("上边距", value: $top)
                    field("下边距", value: $bottom)
                    field("行距（0 跟随纸线）", value: $spacing)
                    Text("写到窗口右侧 20% 后，抬笔从蓝区接写。到右边距时，蓝区会提示换行。空白纸默认下移一个窗高。")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(Space.x3)
        .frame(maxWidth: 340)
        }
    }

    private func apply() {
        guard let next = ZoomWindow.Settings.parse(left: left, right: right, top: top,
                                                   bottom: bottom, spacing: spacing) else {
            notice = "边距与行距应在 0 到 2000 点之间，请检查空白和小数。"
            return
        }
        guard next.isUsable(on: pageSize) else {
            notice = "边距过大，请为当前纸张留出超过 40 点宽、10 点高的书写区。已保留原值。"
            return
        }
        ZoomWindow.Settings.current = next
        NotificationCenter.default.post(name: ZoomWindow.settingsChanged, object: nil)
        dismiss()
    }

    private func field(_ title: String, value: Binding<String>) -> some View {
        HStack(spacing: Space.x2) {
            Text(title).font(.subheadline).foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            TextField(title, text: value)
            .keyboardType(.numbersAndPunctuation)
            .multilineTextAlignment(.trailing)
            .font(.subheadline.monospacedDigit())
            .frame(width: 84, height: 44)
            .padding(.horizontal, Space.x1)
            .background(Color.well, in: RoundedRectangle.plate)
            .accessibilityLabel(Text(title))
        }
    }
}
