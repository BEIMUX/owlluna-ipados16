import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main struct FineInkSampleTests {
    static func main() {
        func tip(_ x: CGFloat, _ radius: CGFloat) -> FineInkSample {
            FineInkSample(location: CGPoint(x: x, y: 3), radius: radius)
        }
        let dot = [tip(0, 0.1), tip(0.005, 0.75), tip(0, 0), tip(.nan, 3), tip(0, .infinity)]
        precondition(FineInkSample.coalesced(dot).count == 1)
        precondition(FineInkSample.diameters(dot, along: [0, 0]) == [1.5, 1.5])
        let line = [tip(0, 0.25), tip(1, 0.4), tip(1, 0.5), tip(3, 1)]
        precondition(FineInkSample.diameters(line, along: [0, 10, 20, 30]) == [0.5, 1, 1.5, 2])
        precondition(FineInkSample.diameters([tip(0, .nan)], along: [0]).isEmpty)
        precondition(FineInkSample.diameters(line, along: []).isEmpty)
        print("Fine ink tap, stationary pressure, malformed input and resampling passed")
    }
}
