import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One sample of a fine pen's live line, in the canvas's drawing coordinates.
struct FineInkSample {
    var location: CGPoint
    /// Half the line's breadth here, in page points.
    var radius: CGFloat

    /// Keep pressure changes at a stationary tip. Both preview and storage
    /// use the latest valid width at that point, including a single tap.
    static func coalesced(_ samples: [FineInkSample]) -> [FineInkSample] {
        var points: [FineInkSample] = []
        for sample in samples where sample.radius.isFinite && sample.radius > 0 &&
            sample.location.x.isFinite && sample.location.y.isFinite {
            if let last = points.last, hypot(sample.location.x - last.location.x, sample.location.y - last.location.y) < 0.01 {
                points[points.count - 1].radius = sample.radius
            } else {
                points.append(sample)
            }
        }
        return points
    }

    /// Sample the real (never predicted) ribbon by distance. PencilKit resamples
    /// touches, so its point index is not the index in the touch array.
    static func diameters(_ samples: [FineInkSample], along distance: [CGFloat]) -> [CGFloat] {
        let real = coalesced(samples)
        guard let first = real.first, let total = distance.last else { return [] }
        var lengths: [CGFloat] = [0]
        var length: CGFloat = 0
        for (a, b) in zip(real, real.dropFirst()) {
            length += hypot(b.location.x - a.location.x, b.location.y - a.location.y)
            lengths.append(length)
        }
        guard length.isFinite, length > 0.01, total.isFinite, total > 0.01 else {
            return Array(repeating: (real.last ?? first).radius * 2, count: distance.count)
        }
        var index = 1
        return distance.map { mark in
            let target = length * mark / total
            while index + 1 < real.count && lengths[index] < target { index += 1 }
            let low = lengths[index - 1]
            let fraction = min(1, max(0, (target - low) / max(0.0001, lengths[index] - low)))
            let start = real[index - 1].radius
            return 2 * (start + (real[index].radius - start) * fraction)
        }
    }
}
