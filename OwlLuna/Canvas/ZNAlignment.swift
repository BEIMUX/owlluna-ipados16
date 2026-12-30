import Foundation

struct ZNAlignment {
    static let key = "znAlignmentGuides"
    var offset = CGSize.zero
    var x: CGFloat?
    var y: CGFloat?

    init(moving: CGRect, targets: [CGRect], tolerance: CGFloat) {
        var dx = tolerance, dy = tolerance
        for rect in targets where !rect.isNull {
            for a in [moving.midX, moving.minX, moving.maxX] {
                for b in [rect.midX, rect.minX, rect.maxX] where abs(a - b) < dx {
                    dx = abs(a - b)
                    offset.width = b - a
                    x = b
                }
            }
            for a in [moving.midY, moving.minY, moving.maxY] {
                for b in [rect.midY, rect.minY, rect.maxY] where abs(a - b) < dy {
                    dy = abs(a - b)
                    offset.height = b - a
                    y = b
                }
            }
        }
    }
}
