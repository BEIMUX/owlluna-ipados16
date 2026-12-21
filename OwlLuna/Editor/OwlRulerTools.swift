import SwiftUI
import UIKit

/// 尺规 (C08): straight ruler (PencilKit's, already in the toolbox),
/// protractor and compass as guide overlays. Guides live on an overlay
/// above the page, never in the document, so closing the tool leaves
/// nothing in the export. Snapping is its own switch; length/angle are
/// set by number for exact placement; two fingers move/turn the guide.
/// Wiring: stroke-to-guide snapping needs the canvas — the live guide
/// geometry is published in `OwlRulerGuide.current` for PageStack to
/// snap a stroke's points to (protractor ray / compass circle) while
/// `snap` is on.
enum OwlRulerKind: String, CaseIterable, Identifiable {
    case ruler, protractor, compass
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .ruler: "直尺"
        case .protractor: "量角器"
        case .compass: "圆规"
        }
    }
    var symbol: String {
        switch self {
        case .ruler: "ruler"
        case .protractor: "angle"
        case .compass: "circle.dashed"
        }
    }
}

/// The guide currently on the page, in window points, for stroke snapping.
struct OwlRulerGuide: Equatable {
    var kind: OwlRulerKind
    var centre: CGPoint
    /// Protractor ray angle (radians) / compass radius (points).
    var angle: CGFloat
    var radius: CGFloat
    var snap: Bool

    @MainActor static var current: OwlRulerGuide?

    /// The point a stroke point snaps to: onto the protractor's ray, or
    /// onto the compass circle, when snapping is on and it is near.
    func snapped(_ point: CGPoint, reach: CGFloat = 18) -> CGPoint {
        guard snap else { return point }
        switch kind {
        case .ruler:
            return point
        case .protractor:
            let direction = CGPoint(x: cos(angle), y: sin(angle))
            let along = (point.x - centre.x) * direction.x + (point.y - centre.y) * direction.y
            let foot = CGPoint(x: centre.x + direction.x * along, y: centre.y + direction.y * along)
            return hypot(point.x - foot.x, point.y - foot.y) <= reach ? foot : point
        case .compass:
            let dx = point.x - centre.x, dy = point.y - centre.y
            let distance = hypot(dx, dy)
            guard distance > 1, abs(distance - radius) <= reach else { return point }
            return CGPoint(x: centre.x + dx / distance * radius,
                           y: centre.y + dy / distance * radius)
        }
    }
}

enum OwlRulerState {
    static let snapKey = "owlRulerSnap"
    static var snap: Bool {
        get { UserDefaults.standard.object(forKey: snapKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: snapKey) }
    }
}

/// The 尺规 section in the pen panel: three tools, the snap switch, and
/// numeric length/angle for exact placement of the guide.
struct OwlRulerSettings: View {
    @ObservedObject var toolbox: Toolbox
    @AppStorage(OwlRulerState.snapKey) private var snap = true
    @State private var angleText = "30"
    @State private var lengthText = "120"

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("尺规").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            HStack(spacing: Space.x2) {
                Button {
                    toolbox.isRulerActive.toggle()
                } label: {
                    Label("直尺", systemImage: "ruler")
                        .frame(minHeight: 36).padding(.horizontal, Space.x2)
                        .background(toolbox.isRulerActive ? Color.well : Color.clear,
                                    in: RoundedRectangle.plate)
                        .overlay {
                            if toolbox.isRulerActive {
                                RoundedRectangle.plate.strokeBorder(Color.accentColor, lineWidth: 1.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.tools.ruler.straight")
                .accessibilityAddTraits(toolbox.isRulerActive ? .isSelected : [])
                Button {
                    OwlRulerOverlay.show(kind: .protractor,
                                         angle: Double(angleText) ?? 30,
                                         radius: Double(lengthText) ?? 120)
                } label: {
                    Label("量角器", systemImage: "angle")
                        .frame(minHeight: 36).padding(.horizontal, Space.x2)
                        .background(Color.well, in: RoundedRectangle.plate)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.tools.ruler.protractor")
                Button {
                    OwlRulerOverlay.show(kind: .compass,
                                         angle: Double(angleText) ?? 30,
                                         radius: Double(lengthText) ?? 120)
                } label: {
                    Label("圆规", systemImage: "circle.dashed")
                        .frame(minHeight: 36).padding(.horizontal, Space.x2)
                        .background(Color.well, in: RoundedRectangle.plate)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.tools.ruler.compass")
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .buttonStyle(.plain)
            .foregroundStyle(Color.ink)
            HStack(spacing: Space.x2) {
                labelledField("角度°", text: $angleText)
                labelledField("长度/半径", text: $lengthText)
                Toggle("吸附", isOn: $snap)
                    .font(.subheadline)
                    .foregroundStyle(Color.ink)
                    .fixedSize()
                    .accessibilityIdentifier("editor.tools.ruler.snap")
            }
            Text("量角器/圆规是页面上的辅助线：双指移动转向，关掉后不进导出。吸附单独开关。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func labelledField(_ title: String, text: Binding<String>) -> some View {
        HStack(spacing: Space.x1) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.textSecondary)
            TextField(title, text: text)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .font(.subheadline.monospacedDigit())
                .frame(width: 64, height: 36)
                .padding(.horizontal, Space.x1)
                .background(Color.well, in: RoundedRectangle.plate)
                .accessibilityLabel(Text(title))
        }
    }
}

/// The protractor/compass guide over the page. One finger drags the
/// centre; two fingers move and turn it (pinch sets the compass radius);
/// the readout shows the live angle/radius; ✕ closes it.
@MainActor
enum OwlRulerOverlay {
    private static var current: OwlRulerGuideView?

    static func show(kind: OwlRulerKind, angle: Double, radius: Double) {
        current?.close()
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) else { return }
        let view = OwlRulerGuideView(frame: window.bounds, kind: kind,
                                     angleDegrees: angle, radius: radius)
        window.addSubview(view)
        current = view
        view.publish()
    }

    static func hide() {
        current?.close()
        current = nil
    }
}

@MainActor
private final class OwlRulerGuideView: UIView, UIGestureRecognizerDelegate {
    private let kind: OwlRulerKind
    private var centre: CGPoint
    private var angle: CGFloat
    private var radius: CGFloat
    private let readout = UILabel()
    private let closeButton = UIButton(type: .system)

    init(frame: CGRect, kind: OwlRulerKind, angleDegrees: Double, radius: Double) {
        self.kind = kind
        self.centre = CGPoint(x: frame.midX, y: frame.midY)
        self.angle = CGFloat(angleDegrees) * .pi / 180
        self.radius = min(max(CGFloat(radius), 20), 600)
        super.init(frame: frame)
        backgroundColor = .clear
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // Only the guide furniture takes touches; the page under it is
        // still written on (point(inside:) below).
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 2
        addGestureRecognizer(pan)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        addGestureRecognizer(pinch)
        let turn = UIRotationGestureRecognizer(target: self, action: #selector(turned(_:)))
        addGestureRecognizer(turn)
        for recognizer in [pan, pinch, turn] { recognizer.delegate = self }

        readout.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        readout.textColor = .white
        readout.textAlignment = .center
        readout.backgroundColor = UIColor.black.withAlphaComponent(0.62)
        readout.layer.cornerRadius = 8
        readout.clipsToBounds = true
        addSubview(readout)

        var configuration = UIButton.Configuration.filled()
        configuration.title = "关闭尺规"
        configuration.cornerStyle = .capsule
        closeButton.configuration = configuration
        closeButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        addSubview(closeButton)
        accessibilityIdentifier = "editor.ruler.guide"
        refreshReadout()
    }

    required init?(coder: NSCoder) { fatalError() }

    func close() {
        OwlRulerGuide.current = nil
        removeFromSuperview()
    }

    func publish() {
        OwlRulerGuide.current = OwlRulerGuide(kind: kind, centre: centre,
                                              angle: angle, radius: radius,
                                              snap: OwlRulerState.snap)
        setNeedsDisplay()
        refreshReadout()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // The centre handle, the readout row, and a band round the guide
        // take touches; elsewhere the page is written on.
        if closeButton.frame.insetBy(dx: -8, dy: -8).contains(point) { return true }
        if hypot(point.x - centre.x, point.y - centre.y) <= 44 { return true }
        switch kind {
        case .ruler:
            return false
        case .protractor:
            return hypot(point.x - centre.x, point.y - centre.y) <= radius + 24
        case .compass:
            return abs(hypot(point.x - centre.x, point.y - centre.y) - radius) <= 24
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        let moved = gesture.translation(in: self)
        centre = CGPoint(x: centre.x + moved.x, y: centre.y + moved.y)
        gesture.setTranslation(.zero, in: self)
        publish()
    }

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        guard kind == .compass || kind == .protractor else { return }
        radius = min(max(radius * gesture.scale, 20), 900)
        if OwlRulerState.snap { radius = (radius / 10).rounded() * 10 }
        gesture.scale = 1
        publish()
    }

    @objc private func turned(_ gesture: UIRotationGestureRecognizer) {
        angle += gesture.rotation
        if OwlRulerState.snap {
            let step = CGFloat.pi / 12
            angle = (angle / step).rounded() * step
        }
        gesture.rotation = 0
        publish()
    }

    private func refreshReadout() {
        let degrees = angle * 180 / .pi
        readout.text = kind == .protractor
            ? String(format: " 量角器 %.1f°  半径 %.0f ", degrees, radius)
            : String(format: " 圆规 半径 %.0f  直径 %.0f ", radius, radius * 2)
        readout.sizeToFit()
        readout.frame = CGRect(x: centre.x - readout.frame.width / 2 - 6,
                               y: max(safeAreaInsets.top + 8, centre.y - radius - 44),
                               width: readout.frame.width + 12, height: 28)
        closeButton.frame = CGRect(x: readout.frame.maxX + 8, y: readout.frame.minY - 4,
                                   width: 104, height: 36)
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let tint = UIColor.tintColor
        context.setStrokeColor(tint.withAlphaComponent(0.85).cgColor)
        context.setLineWidth(1.5)
        switch kind {
        case .ruler:
            break
        case .protractor:
            // Semicircle, degree ticks every 10°, the set ray, centre.
            context.addArc(center: centre, radius: radius, startAngle: .pi, endAngle: 0, clockwise: false)
            context.strokePath()
            context.move(to: CGPoint(x: centre.x - radius, y: centre.y))
            context.addLine(to: CGPoint(x: centre.x + radius, y: centre.y))
            context.strokePath()
            for degrees in stride(from: 0, through: 180, by: 10) {
                let a = CGFloat(degrees) * .pi / 180
                let inner = radius - (degrees % 30 == 0 ? 14 : 8)
                context.move(to: CGPoint(x: centre.x + inner * cos(a), y: centre.y - inner * sin(a)))
                context.addLine(to: CGPoint(x: centre.x + radius * cos(a), y: centre.y - radius * sin(a)))
            }
            context.strokePath()
            context.setStrokeColor(UIColor.systemOrange.cgColor)
            context.setLineWidth(2.5)
            context.move(to: centre)
            context.addLine(to: CGPoint(x: centre.x + radius * 1.15 * cos(angle),
                                        y: centre.y + radius * 1.15 * sin(angle)))
            context.strokePath()
        case .compass:
            context.addArc(center: centre, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
            context.strokePath()
            context.setStrokeColor(UIColor.systemOrange.cgColor)
            context.move(to: centre)
            context.addLine(to: CGPoint(x: centre.x + radius * cos(angle),
                                        y: centre.y + radius * sin(angle)))
            context.strokePath()
        }
        context.setFillColor(tint.cgColor)
        context.fillEllipse(in: CGRect(x: centre.x - 5, y: centre.y - 5, width: 10, height: 10))
    }
}
