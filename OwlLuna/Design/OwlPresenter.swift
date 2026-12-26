import Foundation

enum OwlPDFPickerMode {
    case document, pages, destination
    var allowsMultiple: Bool { self == .document }
}

/// One pending intent per host. Repeated taps must not change the original destination.
/// A token belongs to a single attempt, even if cancel/retry picks the same route.
struct OwlPresenter<Route> {
    private(set) var pending: Route?
    private(set) var token: UUID?

    @discardableResult
    mutating func enqueue(_ route: Route, busy: Bool = false) -> Bool {
        guard !busy, token == nil else { return false }
        pending = route
        token = UUID()
        return true
    }

    mutating func take(_ expected: UUID) -> Route? {
        guard token == expected else { return nil }
        defer { cancel() }
        return pending
    }

    mutating func cancel() {
        pending = nil
        token = nil
    }
}

/// A single ready sample can fall between a menu closing and its dismissal transition.
struct OwlPresentationGate {
    enum Decision { case wait, present, timedOut }
    private var previouslyReady = false
    private var finished = false

    mutating func sample(ready: Bool, elapsed: Duration) -> Decision {
        guard !finished else { return .wait }
        if elapsed >= .seconds(4) {
            finished = true
            return .timedOut
        }
        if ready && previouslyReady {
            finished = true
            return .present
        }
        previouslyReady = ready
        return .wait
    }
}

#if canImport(UIKit) && canImport(SwiftUI)
import UIKit
import SwiftUI

@MainActor
extension View {
    func owlPresenter<Route>(_ queue: Binding<OwlPresenter<Route>>, blocked: Bool,
                             timeout: @escaping @MainActor (Route) -> Void,
                             present: @escaping @MainActor (Route) -> Void) -> some View {
        background {
            OwlPresentationHost(token: queue.wrappedValue.token, blocked: blocked) { id, ready in
                guard let route = queue.wrappedValue.take(id) else { return }
                if ready { present(route) } else { timeout(route) }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onDisappear { queue.wrappedValue.cancel() }
    }
}

/// Observe this window's presenter, not the app's key window. The editor itself
/// can be inside a full-screen cover, so walk parents, not presenting controllers.
private struct OwlPresentationHost: UIViewRepresentable {
    let token: UUID?
    let blocked: Bool
    let finish: @MainActor (UUID, Bool) -> Void

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) {
        marker.blocked = blocked
        marker.finish = finish
        marker.watch(token)
    }

    static func dismantleUIView(_ marker: Marker, coordinator: ()) {
        marker.watch(nil)
        marker.finish = nil
    }

    final class Marker: UIView {
        var blocked = false
        var finish: (@MainActor (UUID, Bool) -> Void)?
        private var token: UUID?
        private var watcher: Task<Void, Never>?

        func watch(_ next: UUID?) {
            guard token != next else { return }
            watcher?.cancel()
            token = next
            guard let next else { return }
            watcher = Task { @MainActor [weak self] in
                let start = ContinuousClock.now
                var gate = OwlPresentationGate()
                var clearedStalePopover = false
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
                    guard let self, self.token == next else { return }
                    let elapsed = start.duration(to: .now)
                    if !clearedStalePopover, !self.blocked, elapsed >= .milliseconds(220) {
                        clearedStalePopover = self.dismissBlockingPopoverIfNeeded()
                    }
                    switch gate.sample(ready: self.ready, elapsed: elapsed) {
                    case .wait: continue
                    case .present: self.finish?(next, true)
                    case .timedOut: self.finish?(next, false)
                    }
                    return
                }
            }
        }

        private func nearestHostController() -> UIViewController? {
            var responder: UIResponder? = self
            while let current = responder, !(current is UIViewController) { responder = current.next }
            return responder as? UIViewController
        }

        private func dismissBlockingPopoverIfNeeded() -> Bool {
            guard let window, var host = nearestHostController() else { return false }
            while host.viewIfLoaded?.window === window {
                if let presented = host.presentedViewController,
                   !presented.isBeingDismissed,
                   presented.modalPresentationStyle == .popover {
                    presented.dismiss(animated: false)
                    return true
                }
                guard let parent = host.parent else { break }
                host = parent
            }
            return false
        }

        private var ready: Bool {
            guard !blocked, let window, let scene = window.windowScene else { return false }
            let state = scene.activationState
            guard state == .foregroundActive || state == .foregroundInactive else { return false }
            guard var host = nearestHostController() else { return false }
            while true {
                guard host.viewIfLoaded?.window === window, !host.isBeingDismissed,
                      !host.isBeingPresented, host.transitionCoordinator == nil,
                      host.presentedViewController == nil else { return false }
                guard let parent = host.parent else { return true }
                host = parent
            }
        }
    }
}
#endif
