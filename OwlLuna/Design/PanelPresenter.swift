import SwiftUI

/// Closes the panel a control stands in, then does what was asked for once it has gone.
struct PanelClose {
    fileprivate let close: (_ then: (() -> Void)?) -> Void

    func callAsFunction(then action: (() -> Void)? = nil) { close(action) }
}

private struct PanelPinKey: EnvironmentKey {
    static let defaultValue: Binding<Bool>? = nil
}

extension EnvironmentValues {
    var panelPin: Binding<Bool>? {
        get { self[PanelPinKey.self] }
        set { self[PanelPinKey.self] = newValue }
    }

    /// Set inside a panel, so what it holds can close it.
    var panelClose: PanelClose? {
        get { self[LegacyPanelCloseKey.self] }
        set { self[LegacyPanelCloseKey.self] = newValue }
    }
    /// The least height a card's control is taken to have. A title in a bar is short; with this its card hangs as low as the bar's others.
    var panelAnchorHeight: CGFloat {
        get { self[LegacyPanelAnchorHeightKey.self] }
        set { self[LegacyPanelAnchorHeightKey.self] = newValue }
    }
    /// Set down a rail at the screen's side, where a card opens beside its control rather than under it.
    var panelsOpenBeside: Bool {
        get { self[LegacyPanelsOpenBesideKey.self] }
        set { self[LegacyPanelsOpenBesideKey.self] = newValue }
    }
    /// The window-space Y no floating panel, popover or indicator may rise
    /// above: the bottom edge of the docked chrome (the top toolbar row,
    /// the notebook tab row, and a pen or collection tray docked to the
    /// top, measured live by the editor). The docked rows are not part of
    /// the middle display area, so everything functional hangs below this
    /// line. Zero where there is no docked chrome (the library).
    var panelTopInset: CGFloat {
        get { self[LegacyPanelTopInsetKey.self] }
        set { self[LegacyPanelTopInsetKey.self] = newValue }
    }
    /// Set by `PanelStage` inside a floating panel: the shared
    /// hold-then-drag gesture its header band carries, so every panel
    /// (layers, symbols, table, edit menu, …) moves and snaps to the
    /// nearest edge the same way the bars do. Nil in a native popover
    /// or sheet, where the system owns the frame.
    var panelDragGesture: OwlDockGesture? {
        get { self[LegacyPanelDragGestureKey.self] }
        set { self[LegacyPanelDragGestureKey.self] = newValue }
    }
}

/// A panel's header band: hold and move to drag the panel, hold
/// still and let go for nothing (the band's own buttons keep their
/// taps, gated so a drag's release cannot fire them).
struct PanelDragSurface: ViewModifier {
    @Environment(\.panelDragGesture) private var gesture
    @ViewBuilder func body(content: Content) -> some View {
        if let gesture {
            content.simultaneousGesture(gesture).trayDragFreeze()
        } else {
            content
        }
    }
}

/// The one clamp every floating surface goes through: custom panels
/// (`PanelPlacement`), native popovers (`dockedPopover`), notices and the
/// editor's top indicators all keep their top edge at or below the docked
/// chrome's bottom edge (`panelTopInset`, window-space Y). Nothing may
/// straddle the gap between the tab row and a top-docked tray.
enum DockedChrome {
    /// Breathing room between the docked rows and a panel under them.
    static let gap: CGFloat = 2
    /// The least room a panel keeps from the window's other edges.
    static let margin: CGFloat = 8
    /// Below this much room on the preferred side, a popover flips to the
    /// other side of its anchor instead of being squeezed into the dock.
    static let leastRoom: CGFloat = 160

    /// The floor in a stage's own coordinates. `topInset` is window-space;
    /// a stage that does not start at the window's top (a split pane, a
    /// stacked notebook) must not inherit the whole window offset.
    static func floor(topInset: CGFloat, stageMinY: CGFloat) -> CGFloat {
        guard topInset > 0 else { return margin }
        return max(margin, topInset - stageMinY)
    }

    /// A panel top `y` (stage coordinates) clamped into the middle area:
    /// never above `floor`, never so low its height leaves the stage.
    static func clampedTop(_ y: CGFloat, floor: CGFloat, height: CGFloat, stageHeight: CGFloat) -> CGFloat {
        min(max(y, floor), max(floor, stageHeight - margin - height))
    }

    /// How a native popover is anchored so its top stays below the floor.
    /// UIKit owns the final frame, so the clamp is expressed the only way
    /// it accepts: move the attachment rect down to the floor when the
    /// anchor stands in the docked rows (the arrow then points at the
    /// floor line under its button, still pointing up), pick the arrow
    /// edge that opens into the middle area, and cap the height to the
    /// room on that side so a tall card cannot grow back into the dock.
    struct PopoverPlan: Equatable {
        /// Attachment rect in the anchor view's own coordinates; nil keeps
        /// the whole anchor view.
        var anchorRect: CGRect?
        var arrowEdge: Edge
        /// Height cap for the popover's content; nil leaves it uncapped.
        var maxHeight: CGFloat?
    }

    static func popoverPlan(anchor: CGRect, floor: CGFloat, windowHeight: CGFloat,
                            preferred: Edge?) -> PopoverPlan {
        let fallback = PopoverPlan(anchorRect: nil, arrowEdge: preferred ?? .top, maxHeight: nil)
        guard floor > 0, windowHeight > 0, !anchor.isEmpty, !anchor.isNull, !anchor.isInfinite else {
            return fallback
        }
        // Opening below the anchor: the popover's top sits under whichever
        // is lower, the anchor's bottom or the docked rows' bottom.
        let belowTop = max(anchor.maxY, floor)
        let roomBelow = windowHeight - margin - belowTop - gap
        // Opening above the anchor: its top must still clear the floor.
        let roomAbove = anchor.minY - gap - floor
        func below() -> PopoverPlan {
            PopoverPlan(anchorRect: anchor.maxY < floor
                            ? CGRect(x: 0, y: floor - anchor.minY, width: anchor.width, height: 1)
                            : nil,
                        arrowEdge: .top,
                        maxHeight: max(120, roomBelow))
        }
        func above() -> PopoverPlan {
            PopoverPlan(anchorRect: nil, arrowEdge: .bottom, maxHeight: max(120, roomAbove))
        }
        switch preferred {
        case .top:
            return below()
        case .bottom:
            // A bottom-chrome button (video captions) opens upward, unless
            // the player itself stands so high that upward is the dock.
            return roomAbove >= leastRoom ? above() : below()
        case .leading, .trailing:
            // Beside a side-docked tray. If the button stands in the docked
            // rows, slide the attachment down to the floor so the card
            // beside it starts in the middle area too.
            let rect = anchor.maxY < floor
                ? CGRect(x: 0, y: floor - anchor.minY, width: anchor.width, height: 1)
                : nil
            return PopoverPlan(anchorRect: rect, arrowEdge: preferred!,
                               maxHeight: max(120, windowHeight - margin - floor))
        case nil:
            if anchor.maxY <= floor { return below() }
            if roomBelow < leastRoom, roomAbove >= leastRoom { return above() }
            return below()
        }
    }
}

extension View {
    /// A native popover clamped below the docked chrome, through
    /// `DockedChrome.popoverPlan`. Use this instead of `.popover` for
    /// every anchored card in the editor: a plain popover flips above a
    /// top-docked tray button when its card is tall, which is how pen
    /// settings ended up wedged between the tab row and the tray row.
    /// `arrowEdge` is the side the card prefers to open towards, as the
    /// tray's dock dictates; nil lets the plan choose by room.
    /// `anchorFrame` is the trigger button's window-space frame when the
    /// popover cannot hang from the button itself (a fallback presenter
    /// for a menu row): the arrow then points at that button, not at the
    /// fallback view. Nil anchors to this view, as usual.
    func dockedPopover<Panel: View>(isPresented: Binding<Bool>, arrowEdge: Edge? = nil,
                                    anchorFrame: CGRect? = nil,
                                    @ViewBuilder panel: @escaping () -> Panel) -> some View {
        modifier(DockedPopover(isPresented: isPresented, preferred: arrowEdge,
                               anchorFrame: anchorFrame, panel: panel))
    }
}

private struct DockedPopover<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    var preferred: Edge?
    var anchorFrame: CGRect?
    @ViewBuilder var panel: () -> Panel
    @Environment(\.panelTopInset) private var topInset
    @State private var anchor = CGRect.zero
    @State private var windowHeight: CGFloat = 0

    func body(content: Content) -> some View {
        // An explicit trigger frame plans and points at the button; the
        // plan's rect is in that button's coordinates, so shift it into
        // this view's for the attachment anchor.
        let trigger = anchorFrame.flatMap { $0.isEmpty || $0.isNull || $0.isInfinite ? nil : $0 }
        let plan = DockedChrome.popoverPlan(anchor: trigger ?? anchor, floor: topInset,
                                            windowHeight: windowHeight, preferred: preferred)
        let attachment: CGRect? = trigger.map { frame in
            let rect = plan.anchorRect.map { $0.offsetBy(dx: frame.minX, dy: frame.minY) } ?? frame
            return rect.offsetBy(dx: -anchor.minX, dy: -anchor.minY)
        } ?? plan.anchorRect
        content
            .background {
                DockedAnchorProbe { frame, height in
                    if anchor != frame { anchor = frame }
                    if windowHeight != height { windowHeight = height }
                }
            }
            .popover(isPresented: $isPresented,
                     attachmentAnchor: attachment.map { .rect(.rect($0)) } ?? .rect(.bounds),
                     arrowEdge: plan.arrowEdge) {
                panel().frame(maxHeight: plan.maxHeight)
            }
    }
}

/// Reports where its view stands in its window, and how tall that window
/// is, so a popover plan can be made in window coordinates. Re-measured on
/// every update, so docking or undocking a tray re-plans an open card.
private struct DockedAnchorProbe: UIViewRepresentable {
    let report: (CGRect, CGFloat) -> Void

    func makeUIView(context: Context) -> PanelMarker {
        let marker = PanelMarker()
        marker.isUserInteractionEnabled = false
        return marker
    }

    func updateUIView(_ marker: PanelMarker, context: Context) {
        // After layout, not during it: reporting writes SwiftUI state.
        DispatchQueue.main.async {
            guard let window = marker.window, !marker.bounds.isEmpty else { return }
            report(marker.convert(marker.bounds, to: nil), window.bounds.height)
        }
    }
}

/// The last panel trigger touched, in window coordinates. Panels opened
/// through shared state (the editor's table / symbols / edit-menu panel,
/// layers from a shortcut, recordings or the video list from a menu row)
/// cannot hang from their button directly, so the button records where it
/// stands on touch-down — before its action runs — and the presenter is
/// handed that frame as its anchor. A panel opened with no recorded
/// trigger (keyboard, VoiceOver) falls back to its presenter's place.
@MainActor
enum PanelTrigger {
    static var frame: CGRect?
}

extension View {
    /// Records this control's window frame as the panel trigger when a
    /// touch lands on it. The probe never takes the touch: it only reads
    /// where the control stands, so taps, holds and tray drags are as
    /// they were.
    func recordsPanelTrigger() -> some View {
        background { PanelTriggerProbe().allowsHitTesting(false).accessibilityHidden(true) }
    }
}

private struct PanelTriggerProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ marker: Marker, context: Context) {}
    static func dismantleUIView(_ marker: Marker, coordinator: ()) { marker.detach() }

    final class Marker: UIView, UIGestureRecognizerDelegate {
        private lazy var watch: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(touched))
            tap.cancelsTouchesInView = false
            tap.delaysTouchesBegan = false
            tap.delaysTouchesEnded = false
            tap.delegate = self
            return tap
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            detach()
            window?.addGestureRecognizer(watch)
        }

        func detach() { watch.view?.removeGestureRecognizer(watch) }

        /// Never receives the touch; being asked is the touch-down signal,
        /// which lands before the button's action can open its panel.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // Only touches on this control's own screen count: a tap inside
            // an open panel over the button must not re-record it.
            if window != nil, !bounds.isEmpty, bounds.contains(touch.location(in: self)),
               let screen = hostScreen, touch.view?.isDescendant(of: screen) == true {
                PanelTrigger.frame = convert(bounds, to: nil)
            }
            return false
        }

        @objc private func touched() {}
    }
}

// MARK: Opening

/// The view behind a control that says where it stands. It holds what to do when it has moved, so that goes when the control does.
final class PanelMarker: UIView {
    var moved: (() -> Void)?
}

/// Where a control stands in its window. A bar making its buttons again has two markers for a moment, so the one on show is asked.
@MainActor
final class PanelSpot {
    private struct Kept { weak var marker: PanelMarker? }
    private var markers: [Kept] = []
    private var observer: CFRunLoopObserver?
    private var seen: CGRect?
    /// A pointer, or a Pencil held over the screen, is on the control.
    var pointerOn = false
    /// How long the control is given to drop its highlight, and then the system to take it down.
    static let beat = Duration.milliseconds(50)

    func keep(_ marker: PanelMarker) {
        markers.removeAll { $0.marker == nil }
        if !markers.contains(where: { $0.marker === marker }) { markers.append(Kept(marker: marker)) }
    }

    var isInWindow: Bool { markers.contains { $0.marker?.window != nil } }

    /// The control's frame in its window, from the newest marker that is in one and laid out; nil while none is.
    var frame: CGRect? {
        let marker = markers.last { $0.marker?.window != nil && $0.marker?.bounds.isEmpty == false }?.marker
        return marker.map { $0.convert($0.bounds, to: nil) }
    }

    /// While `on`, tells the newest marker when the frame has changed by the time the main thread rests, which is after layout.
    func watch(_ on: Bool) {
        guard on != (observer != nil) else { return }
        if let observer {
            CFRunLoopObserverInvalidate(observer)
            self.observer = nil
            return
        }
        seen = frame
        observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { [weak self] observer, _ in
            MainActor.assumeIsolated {
                if let self { self.look() } else { CFRunLoopObserverInvalidate(observer) }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func look() {
        let now = frame
        guard now != seen else { return }
        seen = now
        // The run loop is about to rest, so what this sets off starts a turn of its own.
        Task { markers.last { $0.marker != nil }?.marker?.moved?() }
    }

    /// What a card hangs from: `within` its control when given, taken as at least `least` tall. Nil while the control is not on show.
    static func anchor(for frame: CGRect?, within: CGRect?, least: CGFloat) -> CGRect? {
        guard let frame else { return nil }
        let place = within.map { $0.offsetBy(dx: frame.minX, dy: frame.minY) } ?? frame
        return place.insetBy(dx: 0, dy: min(0, (place.height - least) / 2))
    }
}

private struct PanelProbe: UIViewRepresentable {
    let spot: PanelSpot
    let moved: () -> Void
    /// The stage to stand over the window, nil while no panel is up.
    let stage: AnyView?
    let host: PanelHost
    let onDismiss: () -> Void

    func makeUIView(context: Context) -> PanelMarker {
        let marker = PanelMarker()
        marker.isUserInteractionEnabled = false
        spot.keep(marker)
        return marker
    }

    func updateUIView(_ marker: PanelMarker, context: Context) {
        marker.moved = moved
        spot.keep(marker)
        host.sync(stage, from: marker, onDismiss: onDismiss)
    }

}

/// What a card is asked for: whether it is wanted, and what of its control it hangs from.
private struct PanelAsk: Equatable {
    let shown: Bool
    let within: CGRect?
    let least: CGFloat
    let anchorFrame: CGRect?
}

/// Presents a panel over the window without taking the window away.
///
/// This used to be a SwiftUI `fullScreenCover` with a clear background. A full-screen cover
/// removes the presenting view from the hierarchy once it is up, so the clear stage showed the
/// window's white backing instead of the editor: opening the notebook title menu turned every
/// other floating panel white. `.overFullScreen` keeps the presenting view in place, so the
/// editor — trays, rail, page — stays exactly as it was under the card.
@MainActor
final class PanelHost {
    private weak var controller: UIHostingController<AnyView>?
    private weak var marker: UIView?
    private var wanted: AnyView?
    private var busy = false
    private var wasPresented = false
    private var onDismiss: (() -> Void)?

    /// The panel that should be up now (nil for none), from the control's marker view.
    func sync(_ content: AnyView?, from marker: UIView, onDismiss: @escaping () -> Void) {
        self.marker = marker
        self.onDismiss = onDismiss
        wanted = content
        reconcile()
    }

    private func reconcile() {
        if let wanted {
            if let controller {
                controller.rootView = wanted
                return
            }
            guard !busy else { return }
            guard let presenter = presenter() else {
                // The control is between hierarchies (a bar being rebuilt). Try again next turn;
                // if the panel is closed meanwhile, `wanted` goes nil and nothing is presented.
                DispatchQueue.main.async { [weak self] in self?.reconcile() }
                return
            }
            let host = UIHostingController(rootView: wanted)
            host.modalPresentationStyle = .overFullScreen
            host.view.backgroundColor = .clear
            host.view.isOpaque = false
            controller = host
            wasPresented = true
            busy = true
            presenter.present(host, animated: false) { [weak self] in
                self?.busy = false
                self?.reconcile()
            }
        } else if let controller {
            guard !busy else { return }
            busy = true
            controller.dismiss(animated: false) { [weak self] in
                guard let self else { return }
                self.controller = nil
                self.busy = false
                let finish = self.onDismiss
                self.onDismiss = nil
                if self.wasPresented {
                    self.wasPresented = false
                    finish?()
                }
                self.reconcile()
            }
        } else if wasPresented, !busy {
            // Asked to close before it ever got up: still run the close-out once.
            wasPresented = false
            let finish = onDismiss
            onDismiss = nil
            finish?()
        }
    }

    /// The view controller to present from: the marker's own, then up past anything it already
    /// presents (a menu opened from a row of another panel presents from that panel).
    private func presenter() -> UIViewController? {
        guard let marker, marker.window != nil else { return nil }
        var responder: UIResponder? = marker
        while let current = responder, !(current is UIViewController) { responder = current.next }
        guard var top = responder as? UIViewController, top.viewIfLoaded?.window != nil else { return nil }
        while let presented = top.presentedViewController, presented !== controller {
            if presented.isBeingDismissed { return nil }
            top = presented
        }
        return top.isBeingDismissed ? nil : top
    }
}

/// Covers the window with a clear layer and stands the panel on it, with no animation of the system's.
struct PanelPresenter<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    var beside = false
    /// A menu opened from a row of another closes that one with it.
    var chained = false
    /// The part of the view the panel hangs from, in the view's own points; all of it when nil.
    var within: CGRect?
    /// The trigger button's window-space frame, for a panel whose presenter
    /// is not the button (the editor's shared panel anchor): the card then
    /// hangs beside that button instead of beside the presenter. Nil hangs
    /// from this view itself.
    var anchorFrame: CGRect?
    @ViewBuilder var panel: () -> Panel
    @State private var spot = PanelSpot()
    @State private var host = PanelHost()
    @State private var covering = false
    @State private var anchor = CGRect.zero
    @State private var pending: (() -> Void)?
    @State private var lowered = false
    @State private var lowering: Task<Void, Never>?
    @State private var waitingForAnchor: Task<Void, Never>?
    @Environment(\.panelClose) private var outer
    /// Carried into the hosted stage, which is no longer in this view's hierarchy:
    /// environment objects and values the panel reads come with it, as they did under a cover.
    @Environment(\.self) private var environment
    @Environment(\.panelAnchorHeight) private var least
    @Environment(\.panelsOpenBeside) private var opensBeside
    @Environment(\.panelTopInset) private var topInset

    func body(content: Content) -> some View {
        content.legacyHoverDisabled(lowered).onContinuousHover { phase in
            if case .active = phase { spot.pointerOn = true } else { spot.pointerOn = false }
        }
        .background {
            PanelProbe(spot: spot, moved: settle,
                       stage: covering ? AnyView(stage
                           .environment(\.self, environment)
                           .appModels()) : nil,
                       host: host, onDismiss: finish)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .legacyOnChange(of: PanelAsk(shown: isPresented, within: within, least: least, anchorFrame: anchorFrame), initial: true) { settle() }
        }
    }

    /// Opens the card under its control, keeps it there as the control moves, and closes it. With no control on show it waits.
    private func settle() {
        if isPresented, !covering {
            if lowering != nil { return }
            // The Mac draws no highlight under its pointer, so its cards don't wait.
            if !lowered, spot.pointerOn, !Device.isMac { return lower() }
        } else if !isPresented {
            waitingForAnchor?.cancel()
            waitingForAnchor = nil
            lowering?.cancel()
            lowering = nil
            lowered = false
        }
        spot.watch(isPresented)
        guard isPresented else { return cover(false) }
        guard let place = explicitAnchor ?? PanelSpot.anchor(for: spot.frame, within: within, least: least),
              !place.isEmpty, !place.isInfinite, !place.isNull else {
            // A recycled button may have been removed between the tap and
            // layout. Don't leave its presentation binding set permanently.
            if !covering, waitingForAnchor == nil {
                waitingForAnchor = Task { @MainActor in
                    do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
                    waitingForAnchor = nil
                    if isPresented, !covering {
                        if let found = explicitAnchor ?? PanelSpot.anchor(for: spot.frame, within: within, least: least),
                           !found.isEmpty, !found.isInfinite, !found.isNull {
                            settle()
                        } else {
                            spot.watch(false)
                            isPresented = false
                        }
                    }
                }
            }
            return
        }
        waitingForAnchor?.cancel()
        waitingForAnchor = nil
        if place != anchor { anchor = place }
        cover(true)
    }

    /// The trigger's frame as given, taken as at least `least` tall like a
    /// probed control; nil when none was given or it is not a real place.
    private var explicitAnchor: CGRect? {
        guard let anchorFrame, !anchorFrame.isEmpty, !anchorFrame.isNull, !anchorFrame.isInfinite else { return nil }
        return anchorFrame.insetBy(dx: 0, dy: min(0, (anchorFrame.height - least) / 2))
    }

    /// Takes the pointer's highlight off the control before its card covers it: one left up under a card is never taken down.
    private func lower() {
        lowered = true
        lowering = Task { @MainActor in
            // Hover is already disabled on this anchor. Give it one layout
            // pass rather than walking/invalidation of the entire window.
            do { try await Task.sleep(for: PanelSpot.beat) } catch { return }
            lowering = nil
            settle()
        }
    }

    private func cover(_ shown: Bool) {
        guard shown != covering else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { covering = shown }
    }

    @ViewBuilder
    private var stage: some View {
        PanelStage(anchor: anchor, beside: beside || opensBeside, topInset: topInset, close: close, panel: panel)
    }

    private func close(then action: (() -> Void)?) {
        pending = action
        isPresented = false
    }

    private func finish() {
        let action = pending
        pending = nil
        waitingForAnchor?.cancel()
        waitingForAnchor = nil
        lowering?.cancel()
        lowering = nil
        spot.watch(false)
        lowered = false
        // Under the card the control may never have heard the pointer leave.
        spot.pointerOn = false
        if chained, let outer { outer(then: action) } else { action?() }
    }
}

/// 只观察本窗口触点，不抢首笔、不拦截滚动。弹出下一层时不关闭下层卡片。
struct OwlOutsideTouch: UIViewRepresentable {
    let dismiss: () -> Void
    func makeUIView(context: Context) -> Observer { Observer() }
    func updateUIView(_ view: Observer, context: Context) { view.dismiss = dismiss }
    static func dismantleUIView(_ view: Observer, coordinator: ()) { view.detach() }

    final class Observer: UIView, UIGestureRecognizerDelegate {
        var dismiss: (() -> Void)?
        private let watch = UITapGestureRecognizer()
        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard let window else { return }
            isUserInteractionEnabled = false
            watch.delegate = self
            watch.cancelsTouchesInView = false
            watch.delaysTouchesBegan = false
            watch.delaysTouchesEnded = false
            window.addGestureRecognizer(watch)
        }
        func detach() { watch.view?.removeGestureRecognizer(watch) }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard window != nil, !bounds.isEmpty, !bounds.contains(touch.location(in: self)) else { return false }
            var owner: UIResponder? = next
            while let item = owner, !(item is UIViewController) { owner = item.next }
            guard let host = owner as? UIViewController, host.presentedViewController == nil,
                  !host.isBeingDismissed else { return false }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.dismiss?()
            }
            return false
        }
    }
}

/// Forward outside touches to the same window. Never probe another
/// window or a covered controller. The hosting view itself stays modal.
private struct PanelCanvasAccess: UIViewRepresentable {
    var card: CGRect
    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ view: Surface, context: Context) { view.card = card }

    final class Surface: UIView {
        var card = CGRect.zero
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard let window, bounds.contains(point), !card.isEmpty,
                  !card.contains(convert(point, to: window)) else { return nil }
            var owner: UIResponder? = next
            while let current = owner, !(current is UIViewController) { owner = current.next }
            guard let host = owner as? UIViewController, host.presentedViewController == nil,
                  let canvas = host.presentingViewController?.viewIfLoaded,
                  canvas.window === window, !isDescendant(of: canvas) else { return nil }
            return canvas.hitTest(convert(point, to: canvas), with: event)
        }
    }
}

private struct PanelStage<Panel: View>: View {
    let anchor: CGRect
    let beside: Bool
    var topInset: CGFloat = 0
    let close: (_ then: (() -> Void)?) -> Void
    @ViewBuilder var panel: () -> Panel
    @Environment(\.layoutDirection) private var direction
    /// Where the header drag has taken the panel from its anchored
    /// place; on release it snaps flush to the nearest edge of the
    /// middle area, along-edge place kept. Reopening returns to the
    /// anchor, as a popover does.
    @State private var dragOffset: CGSize = .zero
    @GestureState private var translation: CGSize = .zero
    @State private var restingCentre: CGPoint?
    @State private var panelSize: CGSize = .zero
    @State private var pinned = false
    @State private var cardFrame = CGRect.zero

    var body: some View {
        GeometryReader { proxy in
            // The floor is window-space; the placement works in stage
            // coordinates, so convert it the same way the anchor is.
            let floor = DockedChrome.floor(topInset: topInset,
                                           stageMinY: proxy.frame(in: .global).minY)
            let room = CGRect(x: 0, y: floor, width: proxy.size.width,
                              height: max(0, proxy.size.height - floor))
            PanelPlacement(anchor: place(in: proxy), beside: beside, topInset: floor) {
                panel()
                    // 在复制来源环境之后注入本卡的关闭动作。否则从顶栏打开的卡
                    // 会读到编辑器的 dismiss，子卡还可能误关上一级。
                    .environment(\.panelClose, PanelClose(close: close))
                    .environment(\.panelDragGesture, dragGesture(room: room))
                    .environment(\.panelPin, topInset > 0 ? $pinned : nil)
                    .background {
                        if !pinned { OwlOutsideTouch { if !pinned { close(nil) } } }
                    }
                    .offset(effectiveOffset(room: room))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        // Only the resting frame is recorded; mid-drag
                        // frames would chase the finger.
                        guard translation == .zero, frame.width > 0 else { return }
                        cardFrame = frame
                        let stage = proxy.frame(in: .global)
                        restingCentre = CGPoint(x: frame.midX - stage.minX, y: frame.midY - stage.minY)
                        panelSize = frame.size
                    }
            }
        }
        .background {
            PanelCanvasAccess(card: cardFrame).ignoresSafeArea()
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { close(nil) }
    }

    /// The drag follows the finger with the whole panel kept inside
    /// the middle area, never shrunk.
    private func effectiveOffset(room: CGRect) -> CGSize {
        guard let restingCentre, panelSize.width > 0 else {
            return CGSize(width: dragOffset.width + translation.width,
                          height: dragOffset.height + translation.height)
        }
        let moved = CGPoint(x: restingCentre.x + translation.width - room.minX,
                            y: restingCentre.y + translation.height - room.minY)
        let bounded = OwlTrayPlacement.bounded(moved, room: room.size, bar: panelSize)
        return CGSize(width: dragOffset.width + bounded.x + room.minX - restingCentre.x,
                      height: dragOffset.height + bounded.y + room.minY - restingCentre.y)
    }

    private func dragGesture(room: CGRect) -> OwlDockGesture {
        OwlBarDock.gesture(drag: $translation) { value in
            guard let restingCentre, panelSize.width > 0 else { return }
            let moved = CGPoint(x: restingCentre.x + value.translation.width - room.minX,
                                y: restingCentre.y + value.translation.height - room.minY)
            let snapped = OwlTrayPlacement.snappedCentre(movingCentre: moved, room: room.size, bar: panelSize)
            dragOffset = CGSize(width: dragOffset.width + snapped.x + room.minX - restingCentre.x,
                                height: dragOffset.height + snapped.y + room.minY - restingCentre.y)
        }
    }

    /// The control's place on the stage. Right to left the stage is laid out mirrored, so its place is mirrored too.
    private func place(in proxy: GeometryProxy) -> CGRect {
        let stage = proxy.frame(in: .global)
        var place = anchor.offsetBy(dx: -stage.minX, dy: -stage.minY)
        if direction == .rightToLeft { place.origin.x = stage.width - place.maxX }
        return place
    }
}

/// Puts a panel under the control it opened from, or over it, and keeps all of it on the screen.
private struct PanelPlacement: Layout {
    let anchor: CGRect
    let beside: Bool
    var topInset: CGFloat = 0

    private static let margin: CGFloat = 8
    private static let gap: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let panel = subviews.first else { return }
        let margin = Self.margin, gap = Self.gap
        // The middle area starts under the docked chrome, beside a rail
        // included: a card beside the top of a side tray still hangs
        // below the top rows, it does not straddle them.
        let floor = max(margin, topInset)
        let width = min(panel.sizeThatFits(.unspecified).width, max(0, bounds.width - margin * 2))
        var height = OwlChromeMetrics.panelHeight(panel.sizeThatFits(ProposedViewSize(width: width, height: nil)).height,
                                                 floor: floor, bottom: bounds.height - margin)
        var x = anchor.minX, y = max(anchor.maxY + gap, floor)
        if beside {
            x = anchor.maxX - Space.x2
            if x + width > bounds.width - margin { x = anchor.minX + Space.x2 - width }
            y = max(anchor.minY, floor)
        } else {
            if x + width > bounds.width - margin { x = anchor.maxX - width }
            let below = bounds.height - margin - y
            // Room above the anchor counts only down to the floor: flipping
            // a tall card over a top-row button is what wedged it between
            // the tab row and the tray row. There it shrinks and scrolls
            // under the dock instead.
            let above = anchor.minY - gap - floor
            if height > below {
                if height <= above || above > below, above >= 200 {
                    height = min(height, above)
                    y = anchor.minY - gap - height
                } else if below >= 120 {
                    height = below
                }
            }
        }
        x = min(max(x, margin), bounds.width - margin - width)
        y = DockedChrome.clampedTop(y, floor: floor, height: height, stageHeight: bounds.height)
        height = OwlChromeMetrics.panelHeight(height, floor: y, bottom: bounds.height - margin)
        panel.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(width: width, height: height))
    }
}

extension UIView {
    /// The root view of the screen this view is on: that of the nearest view controller up its responder chain.
    var hostScreen: UIView? {
        var responder = next
        while let current = responder, !(current is UIViewController) { responder = current.next }
        return (responder as? UIViewController)?.viewIfLoaded
    }
}

// MARK: The card

/// What menus and popovers are cut from: a board ruled in ink, under a cloth band that names it.
struct PanelChrome<Title: View, Content: View>: View {
    var fill = Color.surface
    /// A large panel has a way out on its band as well as round it.
    var done: (() -> Void)?
    var showsDefaultPinFooter = true
    var progressiveTools = false
    @AppStorage(ZNDisclosureKeys.allMode) private var allTools = true
    @ViewBuilder var title: Title
    @ViewBuilder var content: Content
    @Environment(\.panelPin) private var pin

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.x2) {
                title
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: OwlChromeMetrics.hit, alignment: .leading)
                    .contentShape(Rectangle())
                    .modifier(PanelDragSurface())
                    .accessibilityAddTraits(.isHeader)
                if let done {
                    Button(action: done) {
                        Text("Done")
                            .padding(.horizontal, Space.x2)
                            .frame(minWidth: 52, minHeight: OwlChromeMetrics.hit)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("panel.done")
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.onPrimaryCloth)
            .padding(.leading, Space.x3)
            .padding(.trailing, Space.x2)
            .frame(minHeight: OwlChromeMetrics.hit)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(2)
            .background { Rectangle().fill(Color.primaryCloth).clothWeave(in: Rectangle()) }
            content
            if progressiveTools {
                ZNPanelFooter(onSwitch: { allTools.toggle() })
            } else if showsDefaultPinFooter, let pin, done != nil {
                Divider()
                HStack(spacing: 0) {
                    Button { pin.wrappedValue.toggle() } label: {
                        Label(pin.wrappedValue ? "已固定（点画布不关）" : "固定面板",
                              systemImage: pin.wrappedValue ? "pin.fill" : "pin")
                            .padding(.horizontal, Space.x3)
                            .frame(minWidth: OwlChromeMetrics.hit, minHeight: OwlChromeMetrics.hit)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(pin.wrappedValue ? Color.accentColor : Color.ink)
                    .accessibilityIdentifier("panel.pin")
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        Text("拖动")
                            .font(.caption2)
                            .foregroundStyle(Color.textSecondary)
                        Image(systemName: "line.3.horizontal")
                    }
                    .padding(.horizontal, Space.x3)
                    .frame(minWidth: 64, minHeight: OwlChromeMetrics.hit)
                    .contentShape(Rectangle())
                    .modifier(PanelDragSurface())
                    .accessibilityLabel(Text("长按拖动面板"))
                }
                .font(.footnote.weight(.semibold)).foregroundStyle(Color.ink)
                .background(Color.well.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            }
        }
        .clipShape(RoundedRectangle.plate)
        .plate(in: RoundedRectangle.plate, fill: fill)
        .contentShape(Rectangle())
    }
}

extension View {
    /// Opens a card under this view while `isPresented` is true. One that `adapts` has Done on its band, and is a sheet
    /// where there is no room beside things.
    func panel<Content: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, adapts: Bool = false,
                              @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(AdaptingPanel(title: Text(title), isPresented: isPresented, adapts: adapts, content: content))
    }

    func panel<Item: Identifiable, Content: View>(_ title: LocalizedStringKey, item: Binding<Item?>, adapts: Bool = false,
                                                  @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        panel(title, isPresented: Binding(isPresent: item), adapts: adapts) {
            if let value = item.wrappedValue { content(value) }
        }
    }
}

private struct AdaptingPanel<Panel: View>: ViewModifier {
    let title: Text
    @Binding var isPresented: Bool
    let adapts: Bool
    @ViewBuilder var content: () -> Panel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.panelTopInset) private var topInset

    func body(content anchor: Content) -> some View {
        // A system sheet cannot be clamped below the docked chrome, so
        // where docked rows stand (the editor) even a compact pane keeps
        // the middle-area card; the sheet is only for places with no
        // docked rows to cover (the library).
        if adapts, sizeClass == .compact, topInset <= 0 {
            anchor.sheet(isPresented: $isPresented) {
                content().presentationBackground(Color.surface).presentationCornerRadius(Radius.sheet).appModels()
            }
        } else {
            anchor.modifier(PanelPresenter(isPresented: $isPresented) {
                PanelChrome(done: adapts ? { isPresented = false } : nil) { title } content: { content() }
            })
        }
    }
}

private struct LegacyPanelCloseKey: EnvironmentKey {
    static var defaultValue: PanelClose? { nil }
}

private struct LegacyPanelAnchorHeightKey: EnvironmentKey {
    static var defaultValue: CGFloat { 0 }
}

private struct LegacyPanelsOpenBesideKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

private struct LegacyPanelTopInsetKey: EnvironmentKey {
    static var defaultValue: CGFloat { 0 }
}

private struct LegacyPanelDragGestureKey: EnvironmentKey {
    static var defaultValue: OwlDockGesture? { nil }
}
