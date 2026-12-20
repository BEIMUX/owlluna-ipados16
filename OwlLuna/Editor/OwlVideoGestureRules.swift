import Foundation

/// Classify a gesture once at its start so it cannot turn into a seek when
/// chrome appears, or move the window when chrome hides mid-swipe.
enum OwlVideoGestureRules {
    enum Pan: Equatable { case move, seek, brightness, volume, none }

    static func pan(controlsVisible: Bool, fullscreen: Bool, ready: Bool,
                    originX: Double, width: Double, dx: Double, dy: Double) -> Pan {
        guard width > 0, width.isFinite, originX.isFinite, dx.isFinite, dy.isFinite else { return .none }
        if !controlsVisible { return fullscreen ? .none : .move }
        guard ready else { return .none }
        if abs(dx) >= abs(dy) { return .seek }
        return originX >= width / 2 ? .volume : .brightness
    }

    /// Keep the official embedded controls and their ads, links, settings,
    /// and caption menus in charge of their own taps. The host adds no view
    /// in front of official media and never cancels its underlying touches.
    static func acceptsPictureGesture(y: Double, height: Double) -> Bool {
        guard y.isFinite, height.isFinite, height > 0 else { return false }
        let inset = min(42, height * 0.22)
        return y >= inset && y <= height - inset
    }

    static func seekTarget(start: Double, dx: Double, width: Double, duration: Double?) -> Double {
        guard start.isFinite, dx.isFinite, width.isFinite, width > 0 else { return 0 }
        let maximum = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 315_360_000
        return min(max(start + dx / width * 120, 0), maximum)
    }
}
