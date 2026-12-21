import CoreGraphics
import Foundation

/// The tap is the box's top-left corner, moving inward only where the box would go off the paper.
enum TextPlacement {
    /// Try to stay at the requested edge/position as the window or keyboard changes.
    struct ToolbarDock: Equatable {
        let along: CGPoint
    }

    enum ResizeHandle: String, CaseIterable {
        case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight

        /// -1 moves a leading edge, +1 a trailing edge, 0 neither.
        var direction: CGPoint {
            switch self {
            case .topLeft: CGPoint(x: -1, y: -1)
            case .top: CGPoint(x: 0, y: -1)
            case .topRight: CGPoint(x: 1, y: -1)
            case .left: CGPoint(x: -1, y: 0)
            case .right: CGPoint(x: 1, y: 0)
            case .bottomLeft: CGPoint(x: -1, y: 1)
            case .bottom: CGPoint(x: 0, y: 1)
            case .bottomRight: CGPoint(x: 1, y: 1)
            }
        }

        var unit: CGPoint { CGPoint(x: (direction.x + 1) / 2, y: (direction.y + 1) / 2) }
        var isCorner: Bool { direction.x != 0 && direction.y != 0 }
    }

    struct Resize {
        let size: CGSize
        let holding: CGPoint
        let minimumHeight: CGFloat?
    }

    /// A drag measured in page points, converted into the box's own axes.
    /// The moving handle never changes the type size, and the box won't clip words.
    static func resized(size: CGSize, rotation: CGFloat, handle: ResizeHandle, drag: CGPoint,
                        minimumWidth: CGFloat, minimumSide: CGFloat, maximum: CGSize,
                        minimumHeight: CGFloat?, measuredHeight: (CGFloat) -> CGFloat) -> Resize {
        let direction = handle.direction
        let localX = drag.x * cos(rotation) + drag.y * sin(rotation)
        let localY = -drag.x * sin(rotation) + drag.y * cos(rotation)
        let width = min(max(size.width + direction.x * localX, min(minimumWidth, size.width)), max(maximum.width, size.width))
        let floor = direction.y == 0 ? minimumHeight
            : min(max(size.height + direction.y * localY, min(minimumSide, size.height)), max(maximum.height, size.height))
        let height = max(measuredHeight(width), floor ?? 0)
        let holding = CGPoint(x: (1 - direction.x) / 2, y: direction.y < 0 ? 1 : 0)
        return Resize(size: CGSize(width: width, height: height), holding: holding, minimumHeight: floor)
    }

    static func anchor(at tap: CGPoint, box: CGSize, page: CGSize) -> CGPoint {
        CGPoint(x: max(0, min(tap.x, page.width - box.width)),
                y: max(0, min(tap.y, page.height - box.height)))
    }

    static func anchor(at tap: CGPoint, box: CGSize, in workspace: CGRect) -> CGPoint {
        let local = anchor(at: CGPoint(x: tap.x - workspace.minX, y: tap.y - workspace.minY), box: box, page: workspace.size)
        return CGPoint(x: workspace.minX + local.x, y: workspace.minY + local.y)
    }

    /// A single floating bar above the box, clamped within the canvas and
    /// above the keyboard. A partially scrolled box keeps its controls usable.
    static func toolbarOrigin(box: CGRect?, bar: CGSize, viewport: CGRect, gap: CGFloat = 8) -> CGPoint {
        let walk = toolbarTravel(bar: bar, viewport: viewport, gap: gap)
        let wantedX = (box?.midX ?? viewport.midX) - bar.width / 2
        let wantedY = box.map { $0.minY - gap - bar.height } ?? walk.minY
        return constrained(CGPoint(x: wantedX, y: wantedY), to: walk)
    }

    static func toolbarTravel(bar: CGSize, viewport: CGRect, gap: CGFloat = 8) -> CGRect {
        let x = min(gap, max(0, (viewport.width - bar.width) / 2))
        let y = min(gap, max(0, (viewport.height - bar.height) / 2))
        return CGRect(x: viewport.minX + x, y: viewport.minY + y,
                      width: max(0, viewport.width - bar.width - 2 * x), height: max(0, viewport.height - bar.height - 2 * y))
    }

    static func constrained(_ point: CGPoint, to walk: CGRect) -> CGPoint {
        CGPoint(x: min(walk.maxX, max(walk.minX, point.x)), y: min(walk.maxY, max(walk.minY, point.y)))
    }

    static func resting(_ dock: ToolbarDock, walk: CGRect) -> CGPoint {
        CGPoint(x: walk.minX + dock.along.x * walk.width, y: walk.minY + dock.along.y * walk.height)
    }

    static func landed(origin: CGPoint, finger: CGPoint, walk: CGRect, viewport: CGRect, snap: CGFloat = 28) -> ToolbarDock {
        let bounded = constrained(origin, to: walk)
        func fraction(_ offset: CGFloat, _ finger: CGFloat, _ low: CGFloat, _ high: CGFloat, _ span: CGFloat) -> CGFloat {
            if min(finger - low, high - finger) <= snap {
                return finger - low <= high - finger ? 0 : 1
            }
            return span > 0 ? offset / span : 0.5
        }
        return ToolbarDock(along: CGPoint(
            x: fraction(bounded.x - walk.minX, finger.x, viewport.minX, viewport.maxX, walk.width),
            y: fraction(bounded.y - walk.minY, finger.y, viewport.minY, viewport.maxY, walk.height)))
    }

    /// Closest real vacancy to the requested position. If the viewport is too
    /// small for both toolbars, keep this one usable in the foreground.
    static func avoiding(_ obstacles: [CGRect], near preferred: CGPoint, bar: CGSize, walk: CGRect, gap: CGFloat = 8) -> CGPoint {
        let padded = obstacles.filter { !$0.isEmpty }.map { $0.insetBy(dx: -gap, dy: -gap) }
        let fit = { (origin: CGPoint) in
            let frame = CGRect(origin: origin, size: bar).insetBy(dx: 0.001, dy: 0.001)
            return !padded.contains(where: { $0.intersects(frame) })
        }
        let preferred = constrained(preferred, to: walk)
        guard !fit(preferred) else { return preferred }
        let xs = [preferred.x, walk.minX, walk.maxX] + padded.flatMap { [$0.minX - bar.width, $0.maxX] }
        let ys = [preferred.y, walk.minY, walk.maxY] + padded.flatMap { [$0.minY - bar.height, $0.maxY] }
        return xs.flatMap { x in ys.map { y in constrained(CGPoint(x: x, y: y), to: walk) } }
            .filter(fit)
            .min { hypot($0.x - preferred.x, $0.y - preferred.y) < hypot($1.x - preferred.x, $1.y - preferred.y) }
            ?? preferred
    }
}


extension TextPlacement {
    /// 默认文字宽 (D05): a new text box is 220pt wide.
    /// Wiring: EditorSession.placeText should use this instead of 280.
    static let defaultWidth: CGFloat = 220

    /// The tap is the origin, exactly (D05): at 200% a tap at (120,180)
    /// places the box's top-left within a point of it, even near an
    /// edge — the box may run past the paper rather than the origin
    /// silently moving.
    static func exactAnchor(at tap: CGPoint) -> CGPoint { tap }

    /// A full-page text box (D06 双击空白整页框）.
    static func fullPageBox(page: CGSize, margin: CGFloat = 36) -> CGRect {
        CGRect(x: margin, y: margin,
               width: max(page.width - margin * 2, 40),
               height: max(page.height - margin * 2, 40))
    }
}
