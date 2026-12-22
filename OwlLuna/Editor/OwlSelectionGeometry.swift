import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Shared by the edit menu, image panel and ink+object selections.
/// A locked ratio follows the last edited axis, even if both fields contain text.
enum OwlSelectionGeometry {
    enum Axis { case width, height }

    static func factors(from size: CGSize, width: CGFloat?, height: CGFloat?,
                        locked: Bool, last: Axis = .width) -> CGSize? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              width != nil || height != nil else { return nil }
        let x = width.map { $0 / size.width }, y = height.map { $0 / size.height }
        let chosen = last == .height ? (y ?? x) : (x ?? y)
        let sx = locked ? (chosen ?? 1) : (x ?? 1)
        let sy = locked ? (chosen ?? 1) : (y ?? 1)
        guard sx.isFinite, sy.isFinite, sx > 0.01, sy > 0.01, sx < 100, sy < 100,
              max(size.width * sx, size.height * sy) <= 100_000 else { return nil }
        return CGSize(width: sx, height: sy)
    }

    static func display(_ number: CGFloat) -> String {
        guard number.isFinite else { return "" }
        return Double(number).formatted(.number.grouping(.never).precision(.fractionLength(0...3)))
    }
}
