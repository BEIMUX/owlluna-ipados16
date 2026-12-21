import Foundation
import CoreGraphics

/// The projected centre stays fixed on the edge's main axis at release.
/// The finger picks the edge, not a new centre (a divider at either end can
/// carry the same bar). Work in the editor's full pane, even beside ribbons.
enum OwlTrayPlacement {
    enum Edge: String, Equatable {
        case top, bottom, leading, trailing

        var horizontal: Bool { self == .top || self == .bottom }
    }

    enum Landing: Equatable {
        case edge(Edge, along: Double)
        case floating(x: Double, y: Double)
    }

    /// Every bar and floating panel lands the same way: on release it
    /// snaps flush to whichever of the four edges its own frame is
    /// nearest, keeping the along-edge place it was let go at. The
    /// finger only validates the drop; a grip at either end of a long
    /// bar must not pull the bar to a side its frame is far from.
    /// (`bar` is the moving frame; callers that do not know it yet get
    /// the centre's nearest edge, which is the same rule for a point.)
    static func landing(finger: CGPoint, movingCentre: CGPoint, room: CGSize,
                        bar: CGSize = .zero) -> Landing? {
        guard finger.x.isFinite, finger.y.isFinite,
              let nearest = nearestEdge(movingCentre: movingCentre, room: room, bar: bar) else { return nil }
        return .edge(nearest.edge, along: nearest.along)
    }

    /// The edge the moving frame is nearest, measured frame-edge to
    /// room-edge, and where along that edge its centre stands.
    static func nearestEdge(movingCentre: CGPoint, room: CGSize, bar: CGSize = .zero) -> (edge: Edge, along: Double)? {
        guard room.width > 0, room.height > 0,
              movingCentre.x.isFinite, movingCentre.y.isFinite else { return nil }
        let halfWidth = min(room.width / 2, max(0, bar.width / 2))
        let halfHeight = min(room.height / 2, max(0, bar.height / 2))
        let gaps: [(Edge, CGFloat)] = [
            (.top, movingCentre.y - halfHeight), (.bottom, room.height - movingCentre.y - halfHeight),
            (.leading, movingCentre.x - halfWidth), (.trailing, room.width - movingCentre.x - halfWidth)
        ]
        guard let (edge, _) = gaps.min(by: { $0.1 < $1.1 }) else { return nil }
        let along = edge.horizontal ? movingCentre.x - room.width / 2 : movingCentre.y - room.height / 2
        return (edge, Double(along))
    }

    /// The centre after snapping flush (no gap) to the nearest edge,
    /// along-edge position preserved. `inset` is only for standing on
    /// another docked surface (the zoom strip, a second lane), never
    /// a decorative gap from the edge itself.
    static func snappedCentre(movingCentre: CGPoint, room: CGSize, bar: CGSize,
                              inset: CGFloat = 0) -> CGPoint {
        guard let nearest = nearestEdge(movingCentre: movingCentre, room: room, bar: bar) else {
            return bounded(movingCentre, room: room, bar: bar)
        }
        return centre(edge: nearest.edge, along: nearest.along, room: room, bar: bar, inset: inset)
    }

    /// Store a fraction of the pane so the bar stays usable after rotation
    /// and split-view resizing; keep the top and bottom within the safe pane.
    static func floatingCentre(x: Double, y: Double, room: CGSize, bar: CGSize) -> CGPoint {
        bounded(CGPoint(x: (x.isFinite ? CGFloat(x) : 0.5) * room.width,
                        y: (y.isFinite ? CGFloat(y) : 0.5) * room.height), room: room, bar: bar)
    }

    static func bounded(_ point: CGPoint, room: CGSize, bar: CGSize) -> CGPoint {
        let halfWidth = min(room.width / 2, max(0, bar.width / 2))
        let halfHeight = min(room.height / 2, max(0, bar.height / 2))
        return CGPoint(x: min(max(point.x, halfWidth), max(halfWidth, room.width - halfWidth)),
                       y: min(max(point.y, halfHeight), max(halfHeight, room.height - halfHeight)))
    }

    static func snap(finger: CGPoint, movingCentre: CGPoint, room: CGSize) -> (edge: Edge, along: Double)? {
        guard room.width > 0, room.height > 0,
              finger.x.isFinite, finger.y.isFinite, movingCentre.x.isFinite, movingCentre.y.isFinite else { return nil }
        let gaps: [(Edge, CGFloat)] = [
            (.top, finger.y), (.bottom, room.height - finger.y),
            (.leading, finger.x), (.trailing, room.width - finger.x)
        ]
        guard let (edge, _) = gaps.min(by: { $0.1 < $1.1 }) else { return nil }
        let along = edge.horizontal ? movingCentre.x - room.width / 2 : movingCentre.y - room.height / 2
        return (edge, Double(along))
    }

    static func centre(edge: Edge, along: Double, room: CGSize, bar: CGSize, inset: CGFloat = 0) -> CGPoint {
        let x = room.width / 2, y = room.height / 2
        let halfWidth = min(x, max(0, bar.width / 2)), halfHeight = min(y, max(0, bar.height / 2))
        let offset = along.isFinite ? CGFloat(along) : 0
        let alongX = min(max(x + offset, halfWidth), max(halfWidth, room.width - halfWidth))
        let alongY = min(max(y + offset, halfHeight), max(halfHeight, room.height - halfHeight))
        switch edge {
        case .top: return CGPoint(x: alongX, y: min(halfHeight + inset, room.height - halfHeight))
        case .bottom: return CGPoint(x: alongX, y: max(halfHeight, room.height - halfHeight - inset))
        case .leading: return CGPoint(x: min(halfWidth + inset, room.width - halfWidth), y: alongY)
        case .trailing: return CGPoint(x: max(halfWidth, room.width - halfWidth - inset), y: alongY)
        }
    }
}
