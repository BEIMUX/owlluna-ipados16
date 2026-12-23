import Foundation

@main struct OwlVideoGestureTests {
    static func main() {
        typealias Rule = OwlVideoGestureRules
        func pan(_ shown: Bool, _ fullscreen: Bool = false, _ ready: Bool = true,
                 _ x: Double = 100, _ dx: Double = 5, _ dy: Double = 40) -> Rule.Pan {
            Rule.pan(controlsVisible: shown, fullscreen: fullscreen, ready: ready,
                     originX: x, width: 400, dx: dx, dy: dy)
        }
        precondition(pan(false) == .move)
        precondition(pan(false, false, true, 399, 900, 0) == .move)
        for duration: Double? in [nil, 0, -1, .infinity, .nan, 200] {
            precondition(Rule.barAction(armed: false, fullscreen: false, ready: true, duration: duration) == .move)
            precondition(Rule.barAction(armed: false, fullscreen: true, ready: true, duration: duration) == .none)
            precondition(Rule.barAction(armed: true, fullscreen: false, ready: false, duration: duration) == .none)
            let expected: Rule.Pan = duration == 200 ? .seek : .none
            precondition(Rule.barAction(armed: true, fullscreen: false, ready: true, duration: duration) == expected)
        }
        precondition(pan(false, false, false, 380, 20, 48) == .move)
        precondition(pan(false, true) == .none)
        precondition(pan(true, true, false) == .none)
        precondition(pan(true) == .brightness)
        precondition(pan(true, false, true, 300, 1, -30) == .volume)
        precondition(pan(true, true, true, 300, -45, 10) == .seek)
        // Axis lock: dx must dominate dy 1.4x, else it stays vertical.
        precondition(pan(true, false, true, 100, 30, 25) == .brightness)
        precondition(pan(true, false, true, 300, 30, 25) == .volume)
        precondition(pan(true, false, true, 100, 35, 25) == .seek)
        precondition(!Rule.acceptsPictureGesture(y: 25, height: 260))
        precondition(!Rule.acceptsPictureGesture(y: 235, height: 260))
        precondition(Rule.acceptsPictureGesture(y: 130, height: 260))
        precondition(Rule.seekTarget(start: 15, dx: 300, width: 400, duration: 50) == 50)
        precondition(Rule.seekTarget(start: 15, dx: -400, width: 400, duration: 50) == 0)
        // Full-width swipe = +-90 s (F05): 80/400 of the width is 18 s.
        precondition(abs(Rule.seekTarget(start: 20, dx: 80, width: 400, duration: nil) - 38) < 0.0001)
        precondition(abs(Rule.seekTarget(start: 100, dx: 400, width: 400, duration: nil) - 190) < 0.0001)
        precondition(abs(Rule.seekTarget(start: 100, dx: -400, width: 400, duration: nil) - 10) < 0.0001)
        print("PASS: hidden video moves, revealed video swipes, official control zones preserved")
    }
}
