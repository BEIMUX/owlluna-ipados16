import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Pure 90-degree page rotation geometry shared by objects, free connectors,
/// and PencilKit stroke transforms (spec B02 / B05).
enum OwlPageRotation {
    static func rotatedPoint(_ point: CGPoint, pageSize: CGSize, clockwise: Bool) -> CGPoint {
        clockwise
            ? CGPoint(x: pageSize.height - point.y, y: point.x)
            : CGPoint(x: point.y, y: pageSize.width - point.x)
    }

    static func rotatedSize(_ pageSize: CGSize) -> CGSize {
        CGSize(width: pageSize.height, height: pageSize.width)
    }
}

/// Pure Foundation partition & collision planner for G02 Insert Gap.
///
/// Guarantees:
/// - Items belonging to the same atomic unit (grouped objects, comments,
///   video screenshot + timecard pairs) move together or stay together:
///   if any member is above/crossing `boundaryY` or immovable (locked /
///   protected layer / master / PDF link / note-bound), the whole unit stays.
/// - Strokes on protected (hidden/locked) or master layers never move and
///   never affect movable stroke counts.
/// - Compression (`delta < 0 && !allowOverlap`) stops cleanly before colliding
///   with unmoved content above or at `boundaryY`.
enum OwlGapPartition {
    struct ItemSpan: Equatable, Sendable {
        var id: UUID
        var minY: CGFloat
        var maxY: CGFloat
        var movable: Bool
        /// Connected-component key; objects sharing a key stay together.
        var unitKey: UUID
    }

    struct StrokeSpan: Equatable, Sendable {
        var index: Int
        var minY: CGFloat
        var maxY: CGFloat
        var movable: Bool
    }

    struct Outcome: Equatable, Sendable {
        var requested: CGFloat
        var applied: CGFloat
        var crossingItemIDs: [UUID]
        var movedItemIDs: [UUID]
        var movedStrokeIndices: [Int]
        var stoppedAtCollision: Bool
        var beyondPaper: Bool
    }

    static func compute(
        items: [ItemSpan],
        strokes: [StrokeSpan],
        pageHeight: CGFloat,
        boundaryY: CGFloat,
        delta: CGFloat,
        allowOverlap: Bool
    ) -> Outcome {
        var units: [UUID: [ItemSpan]] = [:]
        for item in items { units[item.unitKey, default: []].append(item) }

        var crossingSet: Set<UUID> = []
        var movedSet: Set<UUID> = []

        for (_, members) in units {
            let anyCrossing = members.contains { $0.minY < boundaryY && $0.maxY > boundaryY }
            let anyAbove = members.contains { $0.maxY <= boundaryY }
            let anyBelow = members.contains { $0.minY >= boundaryY }
            let allMovable = members.allSatisfy(\.movable)

            if anyCrossing || (anyAbove && anyBelow) {
                // Unit straddles the boundary line: keep entire unit together and highlight it.
                for m in members { crossingSet.insert(m.id) }
            } else if anyBelow && !anyAbove && allMovable {
                for m in members { movedSet.insert(m.id) }
            }
        }

        let movedItemIDs = items.filter { movedSet.contains($0.id) }.map(\.id)
        let crossingItemIDs = items.filter { crossingSet.contains($0.id) }.map(\.id)
        let movedStrokeIndices = strokes.filter { $0.movable && $0.minY >= boundaryY }.map(\.index)
        let movedStrokeSet = Set(movedStrokeIndices)

        var applied = delta
        var stoppedAtCollision = false

        if delta < 0 && !allowOverlap {
            let movedTopItem = items.filter { movedSet.contains($0.id) }.map(\.minY).min() ?? .greatestFiniteMagnitude
            let movedTopStroke = strokes.filter { movedStrokeSet.contains($0.index) }.map(\.minY).min() ?? .greatestFiniteMagnitude
            let movedTop = min(movedTopItem, movedTopStroke)

            let aboveBottomItem = items.filter { !movedSet.contains($0.id) && $0.maxY <= boundaryY }.map(\.maxY).max()
            let aboveBottomStroke = strokes.filter { !movedStrokeSet.contains($0.index) && $0.maxY <= boundaryY }.map(\.maxY).max()
            let aboveBottom = [aboveBottomItem, aboveBottomStroke].compactMap { $0 }.max() ?? boundaryY

            if movedTop.isFinite {
                let room = movedTop - aboveBottom
                if -delta > room {
                    applied = -max(room, 0)
                    stoppedAtCollision = true
                }
            }
        }

        let lowestItem = items.filter { movedSet.contains($0.id) }.map(\.maxY).max() ?? 0
        let lowestStroke = strokes.filter { movedStrokeSet.contains($0.index) }.map(\.maxY).max() ?? 0
        let lowest = max(lowestItem, lowestStroke)
        let beyondPaper = (!movedItemIDs.isEmpty || !movedStrokeIndices.isEmpty) && (lowest + applied > pageHeight)

        return Outcome(
            requested: delta,
            applied: applied,
            crossingItemIDs: crossingItemIDs,
            movedItemIDs: movedItemIDs,
            movedStrokeIndices: movedStrokeIndices,
            stoppedAtCollision: stoppedAtCollision,
            beyondPaper: beyondPaper
        )
    }
}
