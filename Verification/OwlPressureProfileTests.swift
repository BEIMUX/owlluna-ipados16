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
        for value in [Double.nan, -.infinity, 0, 0.1, 88.8, 500, .infinity] {
            let range = Profile.bounds(width: value, minimum: 100, gamma: value, ceiling: 240)
            precondition((0.1...240).contains(range.width) && range.minimum <= range.width)
            precondition((0.2...4).contains(range.gamma))
        }
        print("PASS: eraser pressure and speed, finger scrolling, non-pressure pencil and min/max validation")
    }
}
