// Platform adapters for the original OwlLuna interface on iPadOS 16.6.
import SwiftUI
import UIKit

/// Reproduces the new two-value/initial onChange semantics without requiring iPadOS 17.
private struct LegacyChange<Value: Equatable>: ViewModifier {
    var value: Value
    var initial: Bool
    var action: (Value, Value) -> Void
    @State private var previous: Value?
    @State private var appeared = false

    func body(content: Content) -> some View {
        content.onAppear {
            if !appeared {
                appeared = true
                previous = value
                if initial { action(value, value) }
            }
        }
        .onChange(of: value, perform: { next in
            let old = previous ?? value
            previous = next
            action(old, next)
        })
    }
}

enum LegacyAccessibility {
    struct Announcement {
        let text: String
        init(_ text: String) { self.text = text }
        @MainActor func post() {
            if #available(iOS 17, *) { AccessibilityNotification.Announcement(text).post() }
            else { UIAccessibility.post(notification: .announcement, argument: text) }
        }
    }
}

struct LegacyCorners: InsettableShape {
    var topLeadingRadius: CGFloat
    var bottomLeadingRadius: CGFloat
    var bottomTrailingRadius: CGFloat
    var topTrailingRadius: CGFloat
    var style: RoundedCornerStyle
    private var insetAmount: CGFloat = 0

    init(topLeadingRadius: CGFloat = 0, bottomLeadingRadius: CGFloat = 0,
         bottomTrailingRadius: CGFloat = 0, topTrailingRadius: CGFloat = 0,
         style: RoundedCornerStyle = .continuous) {
        self.topLeadingRadius = topLeadingRadius
        self.bottomLeadingRadius = bottomLeadingRadius
        self.bottomTrailingRadius = bottomTrailingRadius
        self.topTrailingRadius = topTrailingRadius
        self.style = style
    }

    func inset(by amount: CGFloat) -> Self {
        var result = self
        result.insetAmount += amount
        return result
    }

    func path(in bounds: CGRect) -> Path {
        let rect = bounds.insetBy(dx: insetAmount, dy: insetAmount)
        guard rect.width > 0, rect.height > 0 else { return Path() }
        func radius(_ r: CGFloat) -> CGFloat { min(max(0, r - insetAmount), min(rect.width, rect.height) / 2) }
        let tl = radius(topLeadingRadius), bl = radius(bottomLeadingRadius)
        let br = radius(bottomTrailingRadius), tr = radius(topTrailingRadius)
        if #available(iOS 17, *) {
            return UnevenRoundedRectangle(topLeadingRadius: tl, bottomLeadingRadius: bl,
                                          bottomTrailingRadius: br, topTrailingRadius: tr, style: style).path(in: rect)
        }
        let x0 = rect.minX, x1 = rect.maxX, y0 = rect.minY, y1 = rect.maxY
        return Path { p in
            p.move(to: CGPoint(x: x0 + tl, y: y0))
            p.addLine(to: CGPoint(x: x1 - tr, y: y0))
            p.addQuadCurve(to: CGPoint(x: x1, y: y0 + tr), control: CGPoint(x: x1, y: y0))
            p.addLine(to: CGPoint(x: x1, y: y1 - br))
            p.addQuadCurve(to: CGPoint(x: x1 - br, y: y1), control: CGPoint(x: x1, y: y1))
            p.addLine(to: CGPoint(x: x0 + bl, y: y1))
            p.addQuadCurve(to: CGPoint(x: x0, y: y1 - bl), control: CGPoint(x: x0, y: y1))
            p.addLine(to: CGPoint(x: x0, y: y0 + tl))
            p.addQuadCurve(to: CGPoint(x: x0 + tl, y: y0), control: CGPoint(x: x0, y: y0))
            p.closeSubpath()
        }
    }
}

struct LegacyScrollGeometry {
    let contentOffset: CGPoint
    let contentSize: CGSize
    let containerSize: CGSize
    let contentInsets: EdgeInsets
}

extension View {
    @ViewBuilder
    func legacyOnChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping (V, V) -> Void) -> some View {
        if #available(iOS 17, *) { onChange(of: value, initial: initial, action) }
        else { modifier(LegacyChange(value: value, initial: initial, action: action)) }
    }

    func legacyOnChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping () -> Void) -> some View {
        legacyOnChange(of: value, initial: initial) { _, _ in action() }
    }

    @ViewBuilder
    func legacyNumericText(_ value: Double, reduced: Bool) -> some View {
        if #available(iOS 17, *) { contentTransition(reduced ? .opacity : .numericText(value: value)) }
        else { contentTransition(.opacity) }
    }

    @ViewBuilder
    func legacyBounce<V: Equatable>(value: V) -> some View {
        if #available(iOS 17, *) { symbolEffect(.bounce, value: value) }
        else { self }
    }

    @ViewBuilder
    func legacyBreathe(active: Bool) -> some View {
        if #available(iOS 18, *) { symbolEffect(.breathe, options: .repeating, isActive: active) }
        else { self }
    }

    @ViewBuilder
    func legacySymbolReplace() -> some View {
        if #available(iOS 17, *) { contentTransition(.symbolEffect(.replace)) }
        else { contentTransition(.opacity) }
    }

    @ViewBuilder
    func legacyZoom<ID: Hashable>(sourceID: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18, *) { navigationTransition(.zoom(sourceID: sourceID, in: namespace)) }
        else { self }
    }

    @ViewBuilder
    func legacyZoomSource<ID: Hashable>(id: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18, *) { matchedTransitionSource(id: id, in: namespace) }
        else { self }
    }

    @ViewBuilder
    func legacyRepeat() -> some View {
        if #available(iOS 17, *) { buttonRepeatBehavior(.enabled) }
        else { self }
    }

    @ViewBuilder
    func legacyFlashScroll() -> some View {
        if #available(iOS 17, *) { scrollIndicatorsFlash(onAppear: true) }
        else { self }
    }

    @ViewBuilder
    func legacyHover(_ effect: HoverEffect, enabled: Bool) -> some View {
        if enabled { hoverEffect(effect) }
        else { self }
    }

    func legacySelectionHaptic<T: Equatable>(_ trigger: T) -> some View {
        legacyOnChange(of: trigger) { UISelectionFeedbackGenerator().selectionChanged() }
    }

    func legacyImpactHaptic<T: Equatable>(_ trigger: T) -> some View {
        legacyOnChange(of: trigger) { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }

    func legacyAlignmentHaptic<T: Equatable>(_ trigger: T, when: @escaping (T, T) -> Bool) -> some View {
        legacyOnChange(of: trigger) { old, new in
            if when(old, new) { UISelectionFeedbackGenerator().selectionChanged() }
        }
    }

    @ViewBuilder
    func legacyHideSidebarToggle(_ hide: Bool = true) -> some View {
        if #available(iOS 17, *) { toolbar(removing: hide ? .sidebarToggle : nil) }
        else { self }
    }

    @ViewBuilder
    func legacyScrollChange<Value: Equatable>(for type: Value.Type,
        _ transform: @escaping (LegacyScrollGeometry) -> Value, action: @escaping (Value, Value) -> Void) -> some View {
        if #available(iOS 18, *) {
            onScrollGeometryChange(for: type) { geometry in
                transform(LegacyScrollGeometry(contentOffset: geometry.contentOffset, contentSize: geometry.contentSize,
                    containerSize: geometry.containerSize, contentInsets: geometry.contentInsets))
            } action: { old, new in action(old, new) }
        } else {
            overlay { LegacyScrollObserver(transform: transform, action: action).allowsHitTesting(false).accessibilityHidden(true) }
        }
    }
}

/// The old ScrollView geometry comes from its own UIScrollView. No delegates are changed.
private struct LegacyScrollObserver<Value: Equatable>: UIViewRepresentable {
    let transform: (LegacyScrollGeometry) -> Value
    let action: (Value, Value) -> Void

    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {
        view.report = { [weak view] geometry in
            guard let view else { return }
            let next = transform(geometry)
            let old = view.previous
            view.previous = next
            if old != next { action(old ?? next, next) }
        }
        view.schedule()
    }

    final class Probe: UIView {
        var report: ((LegacyScrollGeometry) -> Void)?
        var previous: Value?
        private weak var scroll: UIScrollView?
        private var observers: [NSKeyValueObservation] = []
        private var pending = false
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { observers = []; scroll = nil }
            else { schedule() }
        }
        override func layoutSubviews() { super.layoutSubviews(); schedule() }

        func schedule() {
            guard !pending else { return }
            pending = true
            DispatchQueue.main.async { [weak self] in self?.updateReading() }
        }

        private func updateReading() {
            pending = false
            guard window != nil else { return }
            if scroll == nil, let resolved = findScrollView() {
                scroll = resolved
                observers = [
                    resolved.observe(\.contentOffset) { [weak self] _, _ in DispatchQueue.main.async { self?.schedule() } },
                    resolved.observe(\.contentSize) { [weak self] _, _ in DispatchQueue.main.async { self?.schedule() } },
                    resolved.observe(\.bounds) { [weak self] _, _ in DispatchQueue.main.async { self?.schedule() } },
                ]
            }
            guard let scroll else { return }
            let i = scroll.adjustedContentInset
            report?(LegacyScrollGeometry(contentOffset: scroll.contentOffset, contentSize: scroll.contentSize,
                containerSize: scroll.bounds.size, contentInsets: EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)))
        }

        private func findScrollView() -> UIScrollView? {
            var node = superview
            for _ in 0..<6 {
                guard let current = node, !(current is UIWindow) else { return nil }
                if let scroll = current as? UIScrollView { return scroll }
                var queue = current.subviews
                var scanned = 0
                while !queue.isEmpty, scanned < 80 {
                    let child = queue.removeFirst()
                    scanned += 1
                    if let view = child as? UIScrollView, !bounds.isEmpty {
                        let frame = convert(view.bounds, from: view)
                        if abs(frame.width - bounds.width) < 16, abs(frame.height - bounds.height) < 16 { return view }
                    }
                    queue.append(contentsOf: child.subviews)
                }
                node = current.superview
            }
            return nil
        }
    }
}

extension View {
    @ViewBuilder func legacyPageSheet() -> some View {
        if #available(iOS 18, *) { self.presentationSizing(.page) } else { self }
    }
    @ViewBuilder func legacyHoverDisabled(_ disabled: Bool) -> some View {
        if #available(iOS 17, *) { self.hoverEffectDisabled(disabled) } else { self }
    }
    @ViewBuilder func legacySpringLoading() -> some View {
        if #available(iOS 17, *) { self.springLoadingBehavior(.enabled) } else { self }
    }
    @ViewBuilder func legacyRemoveSymbolEffects(_ remove: Bool) -> some View {
        if #available(iOS 17, *) { self.symbolEffectsRemoved(remove) } else { self }
    }
    @ViewBuilder func legacyTabBarTraits() -> some View {
        if #available(iOS 17, *) { self.accessibilityAddTraits(.isTabBar) } else { self }
    }
    @ViewBuilder func legacyAccessibilityID(_ id: String, isEnabled: Bool) -> some View {
        if isEnabled { self.accessibilityIdentifier(id) } else { self }
    }
}

extension Color {
    func legacyMix(with other: Color, by t: Double) -> Color {
        if #available(iOS 18, *) { return mix(with: other, by: t) }
        return Color(uiColor: UIColor { traits in
            let a = UIColor(self).resolvedColor(with: traits)
            let b = UIColor(other).resolvedColor(with: traits)
            var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
            var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
            guard a.getRed(&ar, green: &ag, blue: &ab, alpha: &aa), b.getRed(&br, green: &bg, blue: &bb, alpha: &ba) else { return a }
            return UIColor(red: ar + (br-ar)*t, green: ag + (bg-ag)*t, blue: ab + (bb-ab)*t, alpha: aa + (ba-aa)*t)
        })
    }
}

@MainActor
func legacyWithCompletion(_ animation: Animation, seconds: Double, _ changes: () -> Void, completion: @escaping () -> Void) {
    if #available(iOS 17, *) {
        withAnimation(animation, changes, completion: completion)
    } else {
        withAnimation(animation, changes)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: completion)
    }
}

/// Carries one measured geometry value up from a background `GeometryReader`.
private struct LegacyGeometryChangeKey<Value: Equatable>: PreferenceKey {
    static var defaultValue: Value? { nil }
    static func reduce(value: inout Value?, nextValue: () -> Value?) {
        if let next = nextValue() { value = next }
    }
}

extension View {
    /// Backport of the iOS 18 `onGeometryChange(for:of:action:)` for the 16.6 deployment target.
    /// Same signature as the system one, so every call site binds here; a background reader the
    /// size of the view measures it, and the action runs with the first value and on each change.
    /// The background takes no part in layout, and equal values don't re-fire, so no layout loop.
    func onGeometryChange<T: Equatable>(for type: T.Type,
                                        of transform: @escaping (GeometryProxy) -> T,
                                        action: @escaping (T) -> Void) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: LegacyGeometryChangeKey<T>.self, value: transform(proxy))
            }
        }
        .onPreferenceChange(LegacyGeometryChangeKey<T>.self) { value in
            if let value { action(value) }
        }
    }
}
