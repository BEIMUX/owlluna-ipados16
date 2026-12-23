import Foundation

/// Classify a gesture once at its start so it cannot turn into a seek when
/// chrome appears, or move the window when chrome hides mid-swipe.
enum OwlVideoGestureRules {
    enum Pan: Equatable { case move, seek, brightness, volume, none }

    /// A permanently visible progress indicator isn't a seek control
    /// until a completed picture tap has armed the controls.
    static func barAction(armed: Bool, fullscreen: Bool, ready: Bool, duration: Double?) -> Pan {
        guard armed else { return fullscreen ? .none : .move }
        guard ready, let duration, duration.isFinite, duration > 0 else { return .none }
        return .seek
    }

    static func pan(controlsVisible: Bool, fullscreen: Bool, ready: Bool,
                    originX: Double, width: Double, dx: Double, dy: Double) -> Pan {
        guard width > 0, width.isFinite, originX.isFinite, dx.isFinite, dy.isFinite else { return .none }
        if !controlsVisible { return fullscreen ? .none : .move }
        guard ready else { return .none }
        // Axis lock (F05/J03): horizontal must dominate 1.4x before it
        // becomes a seek, so a diagonal brightness/volume swipe cannot
        // turn into a progress jump halfway through.
        if abs(dx) >= abs(dy) * 1.4 { return .seek }
        return originX >= width / 2 ? .volume : .brightness
    }

    /// Whether our pan recognizer should take this touch at all.
    /// Controls hidden: dragging the picture moves the window in every
    /// mode (native, Bilibili original, YouTube), fullscreen aside.
    /// Controls shown: the swipe is seek/volume/brightness once the
    /// player is ready; before that (loading, consent, login) and while
    /// browsing the Bilibili page with controls up, the page keeps the
    /// drag so it can scroll. Browsing with controls hidden still moves
    /// the window — that was the dead-drag case.
    static func panActs(controlsVisible: Bool, fullscreen: Bool,
                        ready: Bool, browsingPage: Bool) -> Bool {
        if !controlsVisible { return !fullscreen }
        if browsingPage { return false }
        return ready
    }

    /// Taps only: keep the official player's own top/bottom control
    /// bars in charge of their taps. Pans and pinches are not banded —
    /// once a drag is judged a move/swipe it cancels the web touch.
    static func acceptsPictureGesture(y: Double, height: Double) -> Bool {
        guard y.isFinite, height.isFinite, height > 0 else { return false }
        let inset = min(42, height * 0.22)
        return y >= inset && y <= height - inset
    }

    static func seekTarget(start: Double, dx: Double, width: Double, duration: Double?) -> Double {
        guard start.isFinite, dx.isFinite, width.isFinite, width > 0 else { return 0 }
        let maximum = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 315_360_000
        // Full-width horizontal swipe previews +-90 s (F05), not +-120.
        return min(max(start + dx / width * 90, 0), maximum)
    }
}
