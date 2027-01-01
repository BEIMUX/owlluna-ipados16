import Foundation
import CoreGraphics

/// A closed shape placed on a page as an object (ZoomNotes E02): it can be
/// moved, turned, resized, filled and stroked after it is drawn, unlike a
/// shape baked into ink. Geometry is the item's own box; `contours` only
/// carries a boolean/custom outline, normalised to that box (0...1).
struct OwlShapeSpec: Sendable, Hashable {
    enum Kind: String, Sendable, CaseIterable {
        case rectangle, ellipse, triangle, diamond, polygon, path
        var title: String {
            switch self {
            case .rectangle: "矩形"
            case .ellipse: "椭圆"
            case .triangle: "三角形"
            case .diamond: "菱形"
            case .polygon: "多边形"
            case .path: "组合形状"
            }
        }
    }

    var kind: Kind = .rectangle
    /// Polygon side count (3...12); ignored by the other kinds.
    var sides: Int = 5
    /// Corner radius in page points for rectangle/diamond.
    var cornerRadius: CGFloat = 0
    var profile = OwlShapeProfile()
    var schedule: OwlShapeSchedule?
    /// Stroke colour, RGBA bytes packed as ToolPreset packs a pen colour.
    var stroke: UInt32 = 0x1B22_30FF
    var strokeWidth: CGFloat = 2
    /// Fill colour packed the same way; nil is no fill.
    var fill: UInt32?
    var fillOpacity: Double = 0.35
    /// Normalised outline contours for `.path` (boolean results). More than
    /// one contour is drawn even-odd, so a hole stays a hole.
    var contours: [[CGPoint]] = []
    /// E02 tiled fill: a pattern repeated across the shape instead of a
    /// flat colour. `tileAxis` is "both", "h" (repeat across) or "v".
    var fillPattern: String?
    var tileScale: CGFloat = 18
    var tileAxis: String = "both"
    /// E02 clip tab / through window: the shape shows another page inside
    /// its outline. `windowKind` is nil, "clipPrev", "clipNext" or
    /// "through"; the preview lines are a snapshot refreshed from the
    /// target page, and `throughWrite` lets writing land on that page.
    var windowKind: String?
    var windowPageID: UUID?
    var windowPreview: [String] = []
    var throughWrite = false

    var isClosed: Bool { true }

    /// The outline in a box of `size`, origin at its top left.
    func outline(in size: CGSize) -> CGPath {
        let rect = CGRect(origin: .zero, size: size)
        let path = CGMutablePath()
        switch kind {
        case .rectangle:
            let vertices = profile.vertices(size)
            addCorners(vertices, to: path)
        case .ellipse:
            path.addEllipse(in: rect)
        case .triangle:
            path.addLines(between: [CGPoint(x: rect.midX, y: rect.minY),
                                    CGPoint(x: rect.maxX, y: rect.maxY),
                                    CGPoint(x: rect.minX, y: rect.maxY)])
            path.closeSubpath()
        case .diamond:
            addCorners([CGPoint(x: rect.midX, y: rect.minY),
                        CGPoint(x: rect.maxX, y: rect.midY),
                        CGPoint(x: rect.midX, y: rect.maxY),
                        CGPoint(x: rect.minX, y: rect.midY)], to: path)
        case .polygon:
            let count = min(max(sides, 3), 12)
            let points = (0..<count).map { index -> CGPoint in
                let angle = -CGFloat.pi / 2 + CGFloat(index) * 2 * .pi / CGFloat(count)
                return CGPoint(x: rect.midX + cos(angle) * rect.width / 2,
                               y: rect.midY + sin(angle) * rect.height / 2)
            }
            path.addLines(between: points)
            path.closeSubpath()
        case .path:
            for contour in contours where contour.count > 2 {
                path.addLines(between: contour.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
                path.closeSubpath()
            }
        }
        return path
    }

    private func addCorners(_ points: [CGPoint], to path: CGMutablePath) {
        let first = points[0], last = points[3]
        path.move(to: CGPoint(x: (first.x + last.x) / 2, y: (first.y + last.y) / 2))
        for i in points.indices {
            let a = points[(i + 3) % 4], b = points[i], c = points[(i + 1) % 4]
            let u = CGVector(dx: a.x - b.x, dy: a.y - b.y)
            let v = CGVector(dx: c.x - b.x, dy: c.y - b.y)
            let m = hypot(u.dx, u.dy), n = hypot(v.dx, v.dy)
            let dot = u.dx * v.dx + u.dy * v.dy
            let tangent = sqrt(max(0, m * n - dot) / max(0.000001, m * n + dot))
            let radius = min(profile.radius(i, base: cornerRadius), min(m, n) * tangent / 2)
            if radius > 0 { path.addArc(tangent1End: b, tangent2End: c, radius: radius) }
            else { path.addLine(to: b) }
        }
        path.closeSubpath()
    }

    /// Signed area of the outline at `size`; holes count against the total.
    func area(in size: CGSize) -> CGFloat {
        Self.signedArea(of: outline(in: size))
    }

    static func signedArea(of path: CGPath) -> CGFloat {
        var total: CGFloat = 0
        var start: CGPoint?, previous: CGPoint?
        path.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                start = points[0]; previous = points[0]
            case .addLineToPoint:
                if let previous { total += previous.x * points[0].y - points[0].x * previous.y }
                previous = points[0]
            case .addQuadCurveToPoint, .addCurveToPoint:
                let end = element.pointee.type == .addQuadCurveToPoint ? points[1] : points[2]
                if let previous { total += previous.x * end.y - end.x * previous.y }
                previous = end
            case .closeSubpath:
                if let previous, let start { total += previous.x * start.y - start.x * previous.y }
                previous = start
            @unknown default:
                break
            }
        }
        return total / 2
    }

    /// Flattened contours of a path, curves subdivided, in page points.
    static func flattenedContours(of path: CGPath) -> [[CGPoint]] {
        var contours: [[CGPoint]] = []
        var current: [CGPoint] = []
        var start: CGPoint?, previous: CGPoint?
        func finish() {
            if current.count > 2 { contours.append(current) }
            current = []
        }
        path.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                finish()
                start = points[0]; previous = points[0]; current = [points[0]]
            case .addLineToPoint:
                current.append(points[0]); previous = points[0]
            case .addQuadCurveToPoint:
                if let from = previous {
                    for step in 1...16 {
                        let t: CGFloat = CGFloat(step) / 16
                        let u: CGFloat = 1 - t
                        let a: CGFloat = u * u
                        let b: CGFloat = 2 * u * t
                        let c: CGFloat = t * t
                        let x: CGFloat = a * from.x + b * points[0].x + c * points[1].x
                        let y: CGFloat = a * from.y + b * points[0].y + c * points[1].y
                        current.append(CGPoint(x: x, y: y))
                    }
                }
                previous = points[1]
            case .addCurveToPoint:
                if let from = previous {
                    for step in 1...24 {
                        let t: CGFloat = CGFloat(step) / 24
                        let u: CGFloat = 1 - t
                        let a: CGFloat = u * u * u
                        let b: CGFloat = 3 * u * u * t
                        let c: CGFloat = 3 * u * t * t
                        let d: CGFloat = t * t * t
                        let x: CGFloat = a * from.x + b * points[0].x + c * points[1].x + d * points[2].x
                        let y: CGFloat = a * from.y + b * points[0].y + c * points[1].y + d * points[2].y
                        current.append(CGPoint(x: x, y: y))
                    }
                }
                previous = points[2]
            case .closeSubpath:
                finish()
                previous = start
            @unknown default:
                break
            }
        }
        finish()
        return contours
    }
}

/// A line joining two objects, or ending free (ZoomNotes E01). A bound end
/// stores the object's ID and where on it the line lands, normalised to the
/// object's own box, so moving, turning or resizing the object carries the
/// end with it. `freeStart`/`freeEnd` always hold the last page points the
/// ends stood at: deleting a bound object leaves the line standing there,
/// marked broken, and undoing the deletion binds it again.
struct OwlConnectorSpec: Sendable, Hashable {
    enum Style: String, Sendable, CaseIterable {
        case straight, elbow, curve
        var title: String {
            switch self {
            case .straight: "直线"
            case .elbow: "折线"
            case .curve: "曲线"
            }
        }
    }

    var sourceID: UUID?
    var targetID: UUID?
    /// Normalised anchor on the source/target object (0...1 across its box).
    var sourceAnchor = CGPoint(x: 1, y: 0.5)
    var targetAnchor = CGPoint(x: 0, y: 0.5)
    var freeStart = CGPoint.zero
    var freeEnd = CGPoint(x: 100, y: 0)
    var style: Style = .straight
    var arrowAtStart = false
    var arrowAtEnd = true
    var dashed = false
    var color: UInt32 = 0x1B22_30FF
    var width: CGFloat = 2
    var label = ""
    /// Where along the line the label sits, 0 at the start, 1 at the end.
    var labelPosition: Double = 0.5
    /// E01 routing points between the ends: x is the share along the
    /// start->end axis, y the perpendicular offset in page points, so a
    /// routed line keeps its shape when either object moves.
    var waypoints: [CGPoint] = []
    /// Label runs along the line's direction instead of staying horizontal.
    var labelAlong = false
    /// Label offset perpendicular to the line, page points.
    var labelOffset: CGFloat = 0
    /// A bound object is gone; the end is frozen at its last place.
    var sourceBroken = false
    var targetBroken = false

    var isBroken: Bool { sourceBroken || targetBroken }

    /// Page points the line passes through: ends plus routing points.
    func routedPoints(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        guard !waypoints.isEmpty else { return [start, end] }
        let dx = end.x - start.x, dy = end.y - start.y
        let length = max(hypot(dx, dy), 0.001)
        let perp = CGPoint(x: -dy / length, y: dx / length)
        let mids = waypoints.sorted { $0.x < $1.x }.map { point in
            CGPoint(x: start.x + dx * point.x + perp.x * point.y,
                    y: start.y + dy * point.x + perp.y * point.y)
        }
        return [start] + mids + [end]
    }
}

extension PageItem {
    var shape: OwlShapeSpec? {
        if case .shape(let spec) = content { return spec }
        return nil
    }

    var connector: OwlConnectorSpec? {
        if case .connector(let spec) = content { return spec }
        return nil
    }

    /// The page point a normalised anchor on this item stands at, turn included.
    func anchorPoint(_ anchor: CGPoint) -> CGPoint {
        CGPoint(x: anchor.x * size.width, y: anchor.y * size.height).applying(placement)
    }

    /// A page point as a normalised anchor on this item, clamped to its box.
    func anchor(forPagePoint point: CGPoint) -> CGPoint {
        let local = point.applying(placement.inverted())
        return CGPoint(x: min(max(local.x / max(size.width, 1), 0), 1),
                       y: min(max(local.y / max(size.height, 1), 0), 1))
    }

    /// The anchor on this item's edge nearest `point` (page points): the
    /// point is clamped into the box, then pushed to its nearest edge, so a
    /// connector lands on the border rather than inside the object.
    func edgeAnchor(toward point: CGPoint) -> CGPoint {
        var anchor = anchor(forPagePoint: point)
        let distances: [(CGFloat, () -> Void)] = [
            (anchor.x, { anchor.x = 0 }), (1 - anchor.x, { anchor.x = 1 }),
            (anchor.y, { anchor.y = 0 }), (1 - anchor.y, { anchor.y = 1 }),
        ]
        distances.min { $0.0 < $1.0 }?.1()
        return anchor
    }
}

/// Connector geometry kept true against the objects on the page.
enum OwlConnectorLayout {
    static let pad: CGFloat = 18

    /// Every connector in `items` with its ends, box and broken flags brought
    /// up to date. Bound ends follow their object; a missing object freezes
    /// the end where it last stood and marks it broken. Other items pass
    /// through untouched, so this is safe to run on every commit.
    static func reconciled(_ items: [PageItem]) -> [PageItem] {
        let needsWork = items.contains {
            $0.connector != nil || $0.owlCellBinding != nil || $0.owlChart?.sourceTableID != nil
        }
        guard needsWork else { return items }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return items.map { item in
            // E03: an object bound into a table cell follows the table
            // (move, resize, separator drag) at its stored cell offset.
            if let binding = item.owlCellBinding,
               let tableItem = byID[binding.tableID], let table = tableItem.table,
               binding.row < table.rows, binding.col < table.cols {
                var copy = item
                let cell = table.cellRect(row: binding.row, col: binding.col, in: tableItem.size)
                let local = CGPoint(x: cell.midX + CGFloat(binding.dx) * cell.width,
                                    y: cell.midY + CGFloat(binding.dy) * cell.height)
                copy.center = local.applying(tableItem.placement)
                return copy
            }
            // E03: a bound chart whose source cells changed (or vanished)
            // is marked stale; it is never silently redrawn.
            if var chart = item.owlChart, let sourceID = chart.sourceTableID {
                let current: [Double]? = byID[sourceID]?.table.flatMap { table in
                    var values: [Double] = []
                    for id in chart.sourceCellIDs {
                        guard let pos = table.position(ofCellID: id),
                              let value = OwlNumberReading.parse(table.cell(row: pos.row, col: pos.col))
                        else { return nil }
                        values.append(value)
                    }
                    return values
                }
                var copy = item
                copy.owlChartStale = current != chart.snapshot
                if copy.owlChartStale != item.owlChartStale { return copy }
                _ = chart
            }
            guard var spec = item.connector else { return item }
            if let sourceID = spec.sourceID {
                if let source = byID[sourceID], source.id != item.id {
                    spec.freeStart = source.anchorPoint(spec.sourceAnchor)
                    spec.sourceBroken = false
                } else {
                    spec.sourceBroken = true
                }
            }
            if let targetID = spec.targetID {
                if let target = byID[targetID], target.id != item.id {
                    spec.freeEnd = target.anchorPoint(spec.targetAnchor)
                    spec.targetBroken = false
                } else {
                    spec.targetBroken = true
                }
            }
            var copy = item
            copy.content = .connector(spec)
            let routed = spec.routedPoints(from: spec.freeStart, to: spec.freeEnd)
            let xs = routed.map(\.x), ys = routed.map(\.y)
            let labelPad = pad + abs(spec.labelOffset)
            let box = CGRect(x: (xs.min() ?? spec.freeStart.x) - labelPad,
                             y: (ys.min() ?? spec.freeStart.y) - labelPad,
                             width: ((xs.max() ?? spec.freeEnd.x) - (xs.min() ?? spec.freeStart.x)) + labelPad * 2,
                             height: ((ys.max() ?? spec.freeEnd.y) - (ys.min() ?? spec.freeStart.y)) + labelPad * 2)
            copy.center = CGPoint(x: box.midX, y: box.midY)
            copy.size = box.size
            copy.rotation = 0
            return copy
        }
    }

    /// Copies made together keep their joins: a connector whose ends are both
    /// among the copies is rebound to the copies; a lone connector copy, or
    /// one whose other end was not copied, becomes a free line where it lies.
    static func retargeted(_ item: PageItem, copyIDs: [UUID: UUID], offset: CGSize) -> PageItem {
        var copy = item
        guard var spec = item.connector else { return copy }
        spec.freeStart = CGPoint(x: spec.freeStart.x + offset.width, y: spec.freeStart.y + offset.height)
        spec.freeEnd = CGPoint(x: spec.freeEnd.x + offset.width, y: spec.freeEnd.y + offset.height)
        if let sourceID = spec.sourceID {
            if let mapped = copyIDs[sourceID] { spec.sourceID = mapped } else { spec.sourceID = nil }
            spec.sourceBroken = false
        }
        if let targetID = spec.targetID {
            if let mapped = copyIDs[targetID] { spec.targetID = mapped } else { spec.targetID = nil }
            spec.targetBroken = false
        }
        copy.content = .connector(spec)
        return copy
    }

    /// The nearest object a dragged line end can bind to: within `reach` page
    /// points of its edge. Returns the object and the edge anchor.
    static func snapTarget(for point: CGPoint, in items: [PageItem], reach: CGFloat = 30) -> (item: PageItem, anchor: CGPoint)? {
        var best: (PageItem, CGPoint, CGFloat)?
        for item in items where item.connector == nil && item.content != .unknown {
            let anchor = item.edgeAnchor(toward: point)
            let landing = item.anchorPoint(anchor)
            let distance = hypot(landing.x - point.x, landing.y - point.y)
            if distance <= reach, best.map({ distance < $0.2 }) ?? true {
                best = (item, anchor, distance)
            }
        }
        return best.map { ($0.0, $0.1) }
    }
}
