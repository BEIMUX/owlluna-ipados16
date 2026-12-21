import SwiftUI
import PencilKit
import UIKit

/// One pen: its ink as a blot on a paper label, as large as the pen is wide, under the mark of its kind.
/// Like a cover's label, the paper stays cream at night, so the ink is seen as it is on a page.
struct ToolSwatch: View {
    let preset: ToolPreset
    var inUse = false
    /// On Chalkboard the label is the board's green, and the ink as light as it is written there.
    var onDark = false
    /// On paper that Dark Mode shows dark the ink is as light as it is there, on the well.
    var turned = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    static let side: CGFloat = 28
    static let shape = RoundedRectangle.plate
    private static let chalkboard = Color(red: PaperColor.chalkboard.rgb.0, green: PaperColor.chalkboard.rgb.1, blue: PaperColor.chalkboard.rgb.2)

    /// What a pen's ink is shown on: paper by day, a well as dark as the tray at night, Chalkboard's green on a Chalkboard page.
    static func paper(onDark: Bool, night: Bool = false) -> Color { onDark ? chalkboard : night ? Color.well : Color.labelCream }

    /// The light rim that tells ink from the dark it is shown on at night.
    static func rim(_ contrast: ColorSchemeContrast) -> Color { Color.ink.opacity(contrast == .increased ? 0.9 : 0.55) }

    /// The edge of a pen's ink on its label: the light rim at night, a faint one on paper and on Chalkboard.
    static func labelRim(night: Bool, onDark: Bool, contrast: ColorSchemeContrast) -> Color {
        night ? rim(contrast) : (onDark ? Color.white : Color.labelInk).opacity(contrast == .increased ? 0.6 : 0.22)
    }

    /// The check on the pen in hand, standing `offset` out from the corner.
    static func inUseBadge(offset: CGFloat) -> some View {
        Image(systemName: "checkmark")
            .font(.system(size: 8, weight: .heavy))
            .foregroundStyle(Color.onPrimaryCloth)
            .frame(width: 14, height: 14)
            .background(Color.primaryCloth, in: Circle())
            .offset(x: offset, y: offset)
    }

    /// The ink as it is on the page, as faint as the pen is set unless `solid` asks for it at full strength. At
    /// `night` a faint ink lies on a dark well, not on paper, so it is shown as pale as a page would make it. Where
    /// the page has `turned` dark, the well is what it is written on.
    static func ink(_ preset: ToolPreset, onDark: Bool, solid: Bool = false, night: Bool = false, turned: Bool = false) -> Color {
        if night, !onDark, !turned, !solid, preset.opacity < 1 { return onPaper(ToolPreset.uiColor(preset.tint), at: preset.opacity) }
        let color = solid ? ToolPreset.uiColor(preset.tint) : preset.uiColor
        return Color(uiColor: onDark || turned ? PKInkingTool.convertColor(color, from: .light, to: .dark) : color)
    }

    /// A colour as it shows on white paper at `opacity`, with nothing left to show through it.
    static func onPaper(_ color: UIColor, at opacity: Double) -> Color {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let rest = 1 - opacity
        return Color(red: red * opacity + rest, green: green * opacity + rest, blue: blue * opacity + rest)
    }

    var body: some View {
        let shape = Self.shape
        let blot = 8 + 10 * preset.widthFraction
        // At night the label is a well in the tray, as dark as the rest of it, and the ink is told from it by its rim.
        let night = scheme == .dark && !onDark
        let rim = Self.labelRim(night: night, onDark: onDark, contrast: contrast)
        ZStack {
            shape.fill(Self.paper(onDark: onDark, night: night))
            Circle()
                .fill(Self.ink(preset, onDark: onDark, night: night, turned: turned))
                .overlay { Circle().strokeBorder(rim, lineWidth: 1) }
                .frame(width: blot, height: blot)
                .offset(x: 3, y: 3)
            Image(systemName: preset.symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(night ? Color.textSecondary : onDark ? Color.white.opacity(0.8) : Color.labelInkSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(3)
        }
        .frame(width: Self.side, height: Self.side)
        .overlay { shape.strokeBorder(inUse ? Color.accentColor : Color.hairline, lineWidth: inUse ? 2 : 1) }
        .overlay(alignment: .bottomTrailing) { if inUse { Self.inUseBadge(offset: 3) } }
        .accessibilityHidden(true)
    }
}

struct ToolSwatchButtonStyle: ButtonStyle {
    /// In a column, a slot is as wide as a button and as tall as a slot is wide.
    var turned = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: turned ? ToolTray.button : ToolTray.slot, height: turned ? ToolTray.slot : ToolTray.button)
            .opacity(configuration.isPressed ? 0.65 : 1)
            .contentShape(.interaction, Rectangle())
            .contentShape(.hoverEffect, RoundedRectangle.plate.inset(by: 1))
            .hoverEffect(.highlight)
    }
}

/// Shared by every button on one tray: while a hold is in progress (and for a
/// moment after it ends) the button's own tap must not also fire, because the
/// hold either opens the tool's own panel on release or drags the whole tray.
final class TrayHoldGate {
    private var suppressUntil = Date.distantPast
    var tapSuppressed: Bool { Date.now < suppressUntil }
    func holdBegan() { suppressUntil = .distantFuture }
    func holdEnded() { suppressUntil = Date.now.addingTimeInterval(0.4) }
    /// The tray itself moved (a dock drag that began before any button's
    /// hold did): the release at the end of it is not a tap either.
    func trayMoved() { suppressUntil = max(suppressUntil, Date.now.addingTimeInterval(0.4)) }
}

extension View {
    /// Keep the native Button hit recognizer for ordinary taps and accessible
    /// activation. Only a recognized long hold cancels the touch; scrolling
    /// and quick pen changes never wait for a SwiftUI exclusive gesture.
    /// Fires as soon as the hold is recognized. For tray buttons use
    /// `trayHold(gate:_:)`, which waits for the release so the same hold can
    /// turn into a tray drag instead.
    func toolHold(_ action: @escaping () -> Void) -> some View {
        modifier(ToolHoldAction(action: action, gate: nil))
    }

    /// A tray button's hold: hold still and let go for the tool's own panel;
    /// hold and move past the threshold and the tray's dock gesture drags the
    /// whole bar, with no panel and no tap. A quick swipe never reaches the
    /// hold, so the tray still scrolls sideways as before. The button's tap
    /// action must check `gate.tapSuppressed` and do nothing while it is set.
    func trayHold(gate: TrayHoldGate, _ action: @escaping () -> Void) -> some View {
        modifier(ToolHoldAction(action: action, gate: gate))
    }

    /// The whole-bar half of `trayHold` for bars whose buttons carry no
    /// hold of their own, and for the plain surface between buttons:
    /// while the bar is held, ancestor scroll views may not pan under
    /// the same finger, so the dock drag is the only thing that moves.
    /// Fires nothing on a still release.
    func trayDragFreeze() -> some View {
        modifier(TrayDragFreeze())
    }
}

private struct TrayDragFreeze: ViewModifier {
    @State private var gate = TrayHoldGate()
    func body(content: Content) -> some View {
        content.background {
            ToolHoldProbe(held: {}, gate: gate)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct ToolHoldAction: ViewModifier {
    let action: () -> Void
    let gate: TrayHoldGate?
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.background {
            if isEnabled {
                ToolHoldProbe(held: action, gate: gate)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// SwiftUI owns the Button; the noninteractive marker gives UIKit a clipped
/// target for long press without adding any view in front of it.
private struct ToolHoldProbe: UIViewRepresentable {
    let held: () -> Void
    let gate: TrayHoldGate?

    func makeUIView(context: Context) -> Marker {
        let marker = Marker(frame: .zero)
        marker.gate = gate
        return marker
    }
    func updateUIView(_ uiView: Marker, context: Context) {
        uiView.held = held
        uiView.gate = gate
    }
    static func dismantleUIView(_ uiView: Marker, coordinator: ()) { uiView.detach() }

    final class Marker: UIView, UIGestureRecognizerDelegate {
        var held: (() -> Void)?
        var gate: TrayHoldGate?
        /// Past this much travel after the hold, the finger is dragging the tray, not asking for the panel.
        private static let dragThreshold: CGFloat = 12
        private var holdActive = false
        private var movedPastThreshold = false
        private var holdStart: CGPoint?
        private var frozenPans: [UIGestureRecognizer] = []
        private lazy var press: UILongPressGestureRecognizer = {
            let read = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
            // A tray hold starts at the dock gesture's own 0.25s, so the
            // gate is armed and ancestor scroll pans are frozen before
            // the finger can move: at 0.32s the bar's own sideways
            // ScrollView had already claimed the pan and cancelled the
            // dock drag, which read as "the bottom bar cannot move".
            read.minimumPressDuration = gate == nil ? 0.43 : 0.25
            read.allowableMovement = 10
            read.delaysTouchesBegan = false
            read.delaysTouchesEnded = false
            // A tray hold must leave the touch alive for the tray's own dock
            // drag; the gate, not touch cancellation, keeps the tap out.
            read.cancelsTouchesInView = gate == nil
            read.delegate = self
            return read
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            detach()
            window?.addGestureRecognizer(press)
        }

        func detach() {
            press.view?.removeGestureRecognizer(press)
            endHold(fire: false)
        }

        @objc private func pressed(_ recognizer: UILongPressGestureRecognizer) {
            guard let gate else {
                if recognizer.state == .began { held?() }
                return
            }
            switch recognizer.state {
            case .began:
                holdActive = true
                movedPastThreshold = false
                holdStart = recognizer.location(in: window)
                gate.holdBegan()
                freezeScrollPans()
            case .changed:
                guard let holdStart else { return }
                let now = recognizer.location(in: window)
                if hypot(now.x - holdStart.x, now.y - holdStart.y) > Self.dragThreshold {
                    movedPastThreshold = true
                }
            case .ended:
                endHold(fire: !movedPastThreshold)
            case .cancelled, .failed:
                endHold(fire: false)
            default:
                break
            }
        }

        private func endHold(fire: Bool) {
            guard holdActive else { return }
            holdActive = false
            holdStart = nil
            for pan in frozenPans { pan.isEnabled = true }
            frozenPans = []
            gate?.holdEnded()
            if fire { held?() }
        }

        /// While the tray is being held, no ancestor scroll view (the tray's
        /// own strip, the page stack) may also pan under the same finger.
        /// Restored on release, cancellation and dismantling alike.
        private func freezeScrollPans() {
            var ancestor = superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView, scroll.panGestureRecognizer.isEnabled {
                    scroll.panGestureRecognizer.isEnabled = false
                    frozenPans.append(scroll.panGestureRecognizer)
                }
                ancestor = view.superview
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window, let target = touch.view, !bounds.isEmpty,
                  bounds.contains(touch.location(in: self)) else { return false }
            var host: UIResponder? = self
            while let current = host, !(current is UIViewController) { host = current.next }
            if let screen = (host as? UIViewController)?.viewIfLoaded, !target.isDescendant(of: screen) { return false }

            // Ignore pens clipped out of the scrolling shelf or covered by a
            // different pane. A window-level recognizer must not take those.
            let location = touch.location(in: window)
            var ancestor: UIView? = self
            while let view = ancestor {
                if view.isHidden || view.alpha < 0.01 { return false }
                if view.clipsToBounds && !view.bounds.contains(view.convert(location, from: window)) { return false }
                ancestor = view.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// An icon in the tray. The tool in hand, and a helper that is on, wears the frame the pen in hand does.
struct TrayIconStyle: ButtonStyle {
    var isOn = false
    var width = ToolTray.button
    /// Mustard, for a plate whose helpers are changing what the pen does.
    var mustard = false
    var glyphSize: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        Icon(configuration: configuration, isOn: isOn, width: width, mustard: mustard, glyphSize: glyphSize)
    }

    private struct Icon: View {
        let configuration: Configuration
        let isOn: Bool
        let width: CGFloat
        let mustard: Bool
        let glyphSize: CGFloat?
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityShowBorders) private var showBorders

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(glyphSize.map { .system(size: $0, weight: .semibold) } ?? .subheadline.weight(.medium))
                .imageScale(.medium)
                .foregroundStyle(mustard ? Color.onMustard : Color.ink)
                .opacity(isEnabled ? 1 : 0.35)
                .frame(width: ToolSwatch.side, height: ToolSwatch.side)
                .background {
                    if mustard {
                        ToolSwatch.shape.fill(Color.mustard).overlay { if configuration.isPressed { ToolSwatch.shape.fill(Color.black.opacity(0.12)) } }
                    } else if isOn || (configuration.isPressed && isEnabled) || showBorders {
                        ToolSwatch.shape.fill(Color.well)
                    }
                }
                .overlay { if isOn { ToolSwatch.shape.strokeBorder(Color.accentColor, lineWidth: 2) } }
                .frame(width: width, height: ToolTray.button)
                .contentShape(Rectangle())
                .contentShape(.hoverEffect, RoundedRectangle.plate.inset(by: 1))
                .hoverEffect(.highlight)
                // The tray stays one height; its options, opened from here, grow with the text size.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityShowsLargeContentViewer { configuration.label.labelStyle(.titleAndIcon) }
        }
    }
}

