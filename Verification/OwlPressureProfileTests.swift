import Foundation

@main
struct OwlPressureProfileTests {
    static func main() {
        typealias Profile = OwlPressureProfile
        for (p, d) in [(0.0, 0.1), (0.5, 50.1), (1.0, 100.1)] {
            precondition(abs(Profile.diameter(minimum: 0.1, maximum: 100.1, gamma: 1, pressure: p) - d) < 1e-8)
            precondition(abs(Profile.width(base: 100.1, speed: CGFloat(p * 1400)) - CGFloat(d)) < 1e-8)
        }
        precondition(Profile.input(pencil: false, fingersDraw: false, speedMode: true, force: 1, limit: 1, estimating: false) == .native)
        precondition(Profile.input(pencil: false, fingersDraw: true, speedMode: true, force: 1, limit: 1, estimating: false) == .speed)
        precondition(Profile.input(pencil: true, fingersDraw: false, speedMode: true, force: 0, limit: 1, estimating: false) == .speed)
        precondition(Profile.input(pencil: true, fingersDraw: false, speedMode: false, force: 0, limit: 1, estimating: false) == .native)
        precondition(Profile.input(pencil: true, fingersDraw: false, speedMode: true, force: 0, limit: 4, estimating: true) == .pressure)
        precondition(Profile.input(pencil: true, fingersDraw: false, speedMode: false, force: 0, limit: 4, estimating: false) == .pressure)
        precondition(Profile.input(pencil: true, fingersDraw: false, speedMode: true, force: 1, limit: 4, estimating: false) == .pressure)
        for base: CGFloat in [0.1, 2, 24, 100, 240] {
            var last: CGFloat = 0
            for step in 0...100 {
                let f = CGFloat(step) / 25
                let diameter = Profile.width(base: base, force: f, limit: 4)
                precondition(diameter >= last && diameter <= base + 1e-8)
                last = diameter
            }
            precondition(abs(last - base) < 1e-8)
            // A stale minimum from a larger eraser must not enlarge a new small tip.
            precondition(Profile.width(base: base, force: 1, limit: 4, minimumWidth: 120) <= base + 1e-8)
            precondition(Profile.width(base: base, speed: 900, minimumWidth: 120) <= base + 1e-8)
        }
        for value in [Double.nan, -.infinity, 0, 0.1, 88.8, 500, .infinity] {
            let range = Profile.bounds(width: value, minimum: 100, gamma: value, ceiling: 240)
            precondition((0.1...240).contains(range.width) && range.minimum <= range.width)
            precondition((0.2...4).contains(range.gamma))
        }
        print("PASS: eraser pressure and speed, finger scrolling, non-pressure pencil and min/max validation")
    }
}
