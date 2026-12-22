import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main struct OwlSelectionGeometryTests {
    static func main() {
        let size = CGSize(width: 320, height: 80)
        func factors(_ w: CGFloat?, _ h: CGFloat?, _ locked: Bool, _ axis: OwlSelectionGeometry.Axis) -> CGSize? {
            OwlSelectionGeometry.factors(from: size, width: w, height: h, locked: locked, last: axis)
        }
        precondition(factors(320, 40, true, .height) == CGSize(width: 0.5, height: 0.5))
        precondition(factors(640, 80, true, .width) == CGSize(width: 2, height: 2))
        precondition(factors(640, 40, false, .width) == CGSize(width: 2, height: 0.5))
        precondition(factors(nil, 40, true, .width) == CGSize(width: 0.5, height: 0.5))
        precondition(factors(nil, 40, false, .height) == CGSize(width: 1, height: 0.5))
        precondition(factors(.nan, 40, true, .width) == nil)
        precondition(factors(0, 80, false, .height) == nil)
        precondition(factors(nil, nil, true, .height) == nil)
        precondition(factors(1_000_000, 40, true, .width) == nil)
        precondition(OwlSelectionGeometry.display(.infinity).isEmpty)
        print("Selection sizing: last edited axis, aspect ratio, partial fields and invalid input passed")
    }
}
