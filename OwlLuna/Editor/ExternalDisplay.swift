import Combine
import UIKit

extension Notification.Name {
    static let owlLunaExternalDisplayChanged = Notification.Name("owlLunaExternalDisplayChanged")
}

enum LaserEvent {
    /// Where the laser is on the presented page, as a fraction of its width and height.
    case began(CGPoint), moved(CGPoint)
    case ended, cleared
}

/// Where a page sits on the second screen so that the part showing on the iPad fills it.
enum PresentationStage {
    /// `viewport` is the part of the page to show, as fractions of the page. The result is the whole page's frame.
    static func pageFrame(pageSize: CGSize, viewport: CGRect, in bounds: CGSize) -> CGRect {
        guard pageSize.width > 0, pageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let shown = viewport.width > 0.01 && viewport.height > 0.01 ? viewport : CGRect(x: 0, y: 0, width: 1, height: 1)
        let scale = min(bounds.width / (shown.width * pageSize.width), bounds.height / (shown.height * pageSize.height))
        let size = CGSize(width: pageSize.width * scale, height: pageSize.height * scale)
        return CGRect(x: bounds.width / 2 - shown.midX * size.width, y: bounds.height / 2 - shown.midY * size.height, width: size.width, height: size.height)
    }

    /// How wide to render a page for a screen of `pixels`: twice what fits, for zooming in, within a sensible memory budget.
    static func renderWidth(pageSize: CGSize, pixels: CGSize) -> CGFloat {
        guard pageSize.width > 0, pageSize.height > 0 else { return 1 }
        let fit = min(pixels.width / pageSize.width, pixels.height / pageSize.height)
        let budget = (12_000_000 / (pageSize.width * pageSize.height)).squareRoot()
        return (pageSize.width * min(fit * 2, budget)).rounded()
    }
}

/// A screen the iPad is plugged into or sending to. OwlLuna only takes it over while a notebook is being presented:
/// then it shows the page and the laser, and nothing else. The rest of the time it is left to mirror the iPad.
@MainActor
final class ExternalDisplay: ObservableObject {
    static let shared = ExternalDisplay()

    @Published private(set) var isConnected = false
    /// True while a presentation is on the second screen.
    @Published private(set) var isShowing = false
    private var scenes: [UIWindowScene] = []
    private var window: UIWindow?
    private var stage: PresentationStageController?
    private weak var presenter: AnyObject?

    func connect(_ scene: UIWindowScene) {
        guard !scenes.contains(scene) else { return }
        scenes.append(scene)
        isConnected = true
        if presenter != nil { open() }
    }

    func disconnect(_ scene: UIScene) {
        scenes.removeAll { $0 === scene }
        isConnected = !scenes.isEmpty
        if window?.windowScene === scene || window?.windowScene == nil {
            close()
            if presenter != nil { open() }
        }
    }

    /// The pixels the page is rendered for, or nil when there is no second screen to show it on.
    func pixelSize(for presenter: AnyObject) -> CGSize? {
        guard presenter === self.presenter, let stage, let scene = window?.windowScene else { return nil }
        let scale = scene.screen.scale
        return CGSize(width: stage.view.bounds.width * scale, height: stage.view.bounds.height * scale)
    }

    func begin(for presenter: AnyObject) {
        self.presenter = presenter
        open()
    }

    func end(for presenter: AnyObject) {
        guard presenter === self.presenter else { return }
        self.presenter = nil
        close()
    }

    func show(_ image: UIImage, pageSize: CGSize, by presenter: AnyObject) {
        guard presenter === self.presenter else { return }
        stage?.show(image, pageSize: pageSize)
    }

    func setViewport(_ viewport: CGRect, by presenter: AnyObject) {
        guard presenter === self.presenter else { return }
        stage?.viewport = viewport
    }

    func laser(_ event: LaserEvent, color: UIColor, by presenter: AnyObject) {
        guard presenter === self.presenter else { return }
        stage?.laser(event, color: color)
    }

    private func open() {
        guard window == nil else { return }
        let stage = PresentationStageController()
        let window: UIWindow
        if let scene = scenes.first {
            window = UIWindow(windowScene: scene)
        } else {
            #if DEBUG
            guard let inset = SecondScreenInset.window() else { return }
            window = inset
            #else
            return
            #endif
        }
        // Occlusion is in place before the first external frame, so a
        // covered answer can never flash out (spec G06).
        stage.occlusions = occlusions
        window.rootViewController = stage
        window.isHidden = false
        self.window = window
        self.stage = stage
        isShowing = true
        NotificationCenter.default.post(name: .owlLunaExternalDisplayChanged, object: nil)
    }

    private func close() {
        window?.isHidden = true
        window = nil
        stage = nil
        guard isShowing else { return }
        isShowing = false
        NotificationCenter.default.post(name: .owlLunaExternalDisplayChanged, object: nil)
    }
}

final class ExternalDisplaySceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        ExternalDisplay.shared.connect(scene)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        ExternalDisplay.shared.disconnect(scene)
    }
}

/// What the audience sees: the page on black, and the laser.
final class PresentationStageController: UIViewController {
    private let pageView = UIImageView()
    private let trail = LaserTrailView()
    private let maskLayer = CAShapeLayer()
    /// Solid masks over the page (teacher sees them translucent at home).
    var occlusions: [OwlOcclusion] = [] { didSet { place() } }
    private var pageSize = CGSize.zero
    var viewport = CGRect(x: 0, y: 0, width: 1, height: 1) {
        didSet { if viewport != oldValue { place() } }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.clipsToBounds = true
        view.accessibilityIdentifier = "presentation.stage"
        pageView.contentMode = .scaleToFill
        pageView.accessibilityIdentifier = "presentation.stage.page"
        view.addSubview(pageView)
        maskLayer.fillColor = UIColor.black.cgColor
        view.layer.addSublayer(maskLayer)
        trail.frame = view.bounds
        trail.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(trail)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // A dot sized for a tablet at arm's length is lost on a projector.
        trail.weight = max(1, min(view.bounds.width, view.bounds.height) / 480)
        place()
    }

    func show(_ image: UIImage, pageSize: CGSize) {
        loadViewIfNeeded()
        self.pageSize = pageSize
        pageView.image = image
        place()
    }

    private func place() {
        guard isViewLoaded else { return }
        pageView.frame = PresentationStage.pageFrame(pageSize: pageSize, viewport: viewport, in: view.bounds.size)
        // Masks follow the page frame through rotation/resize in the same
        // layout pass, so there is no frame where the answer shows.
        let frame = pageView.frame
        let path = CGMutablePath()
        for mask in occlusions {
            path.addRect(CGRect(x: frame.minX + mask.rect.minX * frame.width,
                                y: frame.minY + mask.rect.minY * frame.height,
                                width: mask.rect.width * frame.width,
                                height: mask.rect.height * frame.height))
        }
        CATransaction.withoutActions { maskLayer.path = occlusions.isEmpty ? nil : path }
    }

    func laser(_ event: LaserEvent, color: UIColor) {
        loadViewIfNeeded()
        trail.color = color
        let frame = pageView.frame
        func point(_ unit: CGPoint) -> CGPoint { CGPoint(x: frame.minX + unit.x * frame.width, y: frame.minY + unit.y * frame.height) }
        switch event {
        case .began(let unit): trail.begin(at: point(unit))
        case .moved(let unit): trail.move(to: point(unit))
        case .ended: trail.end()
        case .cleared: trail.clear()
        }
    }
}

// MARK: - G06 mirror/independent, per-layer visibility, occlusion, film

/// How the second screen is used (spec G06 外接显示）.
enum OwlExternalMode: String, Codable, CaseIterable {
    case mirror, pageOnly, independent
    var title: String {
        switch self {
        case .mirror: "镜像"
        case .pageOnly: "仅页面"
        case .independent: "独立画面"
        }
    }
}

/// Answer occlusion （遮挡）: semi-transparent on the teacher's screen, solid
/// on the external screen. Locked once a writing tool is picked, so writing
/// behind it never reveals it; applied before the first external frame and
/// kept through rotation, so the answer never flashes out.
struct OwlOcclusion: Codable, Equatable {
    /// In page fractions (0...1), so rotation/resize keep it over the answer.
    var rect: CGRect
    var locked = false
    var teacherAlpha: CGFloat = 0.45
    mutating func move(by delta: CGPoint, in pageSize: CGSize) {
        guard !locked, pageSize.width > 0, pageSize.height > 0 else { return }
        rect.origin.x = min(max(rect.origin.x + delta.x / pageSize.width, 0), 1 - rect.width)
        rect.origin.y = min(max(rect.origin.y + delta.y / pageSize.height, 0), 1 - rect.height)
    }
    mutating func resize(by delta: CGPoint, in pageSize: CGSize) {
        guard !locked, pageSize.width > 0, pageSize.height > 0 else { return }
        rect.size.width = min(max(rect.width + delta.x / pageSize.width, 0.05), 1 - rect.minX)
        rect.size.height = min(max(rect.height + delta.y / pageSize.height, 0.05), 1 - rect.minY)
    }
    /// Switching to a writing tool locks the mask in place.
    mutating func toolChanged(isWriting: Bool) { if isWriting { locked = true } }
}

/// A film clip on the presentation timeline (spec G06 影片通道）.
struct OwlFilmClip: Codable, Identifiable, Equatable {
    var id = UUID()
    var fileName: String
    var start: Double = 0        // timeline start, seconds
    var duration: Double = 5
    var loops = false
    var volume: Double = 1
    /// Chroma key: nil off; otherwise RGB/HSV target + threshold.
    var keyMode: String?         // "rgb" / "hsv"
    var keyColorHex: String?
    var keyThreshold: Double = 0.3
    var missing: Bool = false
    /// What export does when the file is gone: still frame or cancel.
    var missingStillFrame = true
}

enum OwlSoundMode: String, Codable, CaseIterable {
    case silent, sequential, inFrame
    var title: String {
        switch self {
        case .silent: "无声"
        case .sequential: "全部顺播"
        case .inFrame: "框内可见录音"
        }
    }
}

/// Output-clock rendering plan (spec G06 声音与输出）: total duration with
/// stay extension so sound/film are never cut, frame-accurate at `fps`.
struct OwlOutputPlan: Equatable {
    var totalSeconds: Double
    var fps: Double
    var frames: Int { Int((totalSeconds * fps).rounded()) }
    static func plan(stays: [Double], clips: [OwlFilmClip], recordings: [Double],
                     sound: OwlSoundMode, extendStay: Bool, fps: Double = 30) -> OwlOutputPlan {
        var total = stays.reduce(0, +)
        let filmEnd = clips.map { $0.start + $0.duration }.max() ?? 0
        total = max(total, filmEnd)
        if extendStay, sound != .silent {
            total = max(total, recordings.reduce(0, +))
        }
        return OwlOutputPlan(totalSeconds: total, fps: fps)
    }
    /// In-frame recordings play top-to-bottom, left-to-right.
    static func inFrameOrder(_ rects: [(id: UUID, rect: CGRect)]) -> [UUID] {
        rects.sorted { (abs($0.rect.minY - $1.rect.minY) > 8 ? $0.rect.minY < $1.rect.minY
                                                              : $0.rect.minX < $1.rect.minX) }
            .map(\.id)
    }
}

extension ExternalDisplay {
    /// Chosen mode, persisted; mirror leaves the screen to the system.
    var mode: OwlExternalMode {
        get { OwlExternalMode(rawValue: UserDefaults.standard.string(forKey: "owlExternalMode") ?? "") ?? .pageOnly }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "owlExternalMode") }
    }
    /// Per-layer external visibility (layerID -> shown outside). Default shown.
    func layerShownOutside(_ layerID: UUID) -> Bool {
        let map = UserDefaults.standard.dictionary(forKey: "owlExternalLayers") as? [String: Bool] ?? [:]
        return map[layerID.uuidString] ?? true
    }
    func setLayerShownOutside(_ shown: Bool, layerID: UUID) {
        var map = UserDefaults.standard.dictionary(forKey: "owlExternalLayers") as? [String: Bool] ?? [:]
        map[layerID.uuidString] = shown
        UserDefaults.standard.set(map, forKey: "owlExternalLayers")
    }
    /// Occlusion masks for the current page, drawn solid outside.
    var occlusions: [OwlOcclusion] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "owlOcclusions") else { return [] }
            return (try? JSONDecoder().decode([OwlOcclusion].self, from: data)) ?? []
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: "owlOcclusions")
            }
            stage?.occlusions = newValue
        }
    }
}
