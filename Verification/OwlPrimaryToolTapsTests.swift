import Foundation

@main
struct OwlPrimaryToolTapsTests {
    static func main() {
        var taps = OwlPrimaryToolTaps<String>()
        for key in ["pen1", "pen2", "eraser", "lasso"] {
            precondition(taps.tap(key, active: false, at: 0, tripleEnabled: false) == .select)
            precondition(taps.tap(key, active: true, at: 0.1, tripleEnabled: false) == .settings)
            precondition(taps.key == nil)
            precondition(taps.tap(key, active: false, at: 1, tripleEnabled: true) == .select)
            precondition(taps.tap(key, active: true, at: 1.1, tripleEnabled: true) == .deferSettings)
            precondition(taps.tap(key, active: true, at: 1.2, tripleEnabled: true) == .triple)
            precondition(taps.key == nil)
        }
        for i in 0..<100 {
            let key = i.isMultiple(of: 2) ? "pen" : "eraser"
            precondition(taps.tap(key, active: false, at: Double(i) * 0.1, tripleEnabled: true) == .select)
        }
        // An inactive eraser (temporary) must be pinned before it can open settings.
        precondition(taps.tap("eraser", active: false, at: 10, tripleEnabled: true) == .select)
        precondition(taps.tap("eraser", active: true, at: 10.1, tripleEnabled: true) == .deferSettings)
        precondition(taps.tap("pen", active: true, at: 10.2, tripleEnabled: true) == .deferSettings)
        precondition(taps.tap("pen", active: true, at: 10.3, tripleEnabled: true) == .deferSettings)
        precondition(taps.tap("pen", active: true, at: 10.6, tripleEnabled: true) == .deferSettings)
        taps.cancel()
        precondition(taps.key == nil)
        precondition(taps.tap("pen", active: true, at: 10.7, tripleEnabled: true) == .deferSettings)
        precondition(taps.tap("pen", active: true, at: 10.8, tripleEnabled: true) == .deferSettings)
        precondition(taps.tap("pen", active: true, at: 10.9, tripleEnabled: false) == .settings)
        print("Primary tool taps passed")
    }
}
