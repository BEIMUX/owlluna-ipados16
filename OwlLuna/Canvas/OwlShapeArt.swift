import UIKit

/// Drawing a shape object and a connector, the same on the page, in
/// thumbnails and in exports. `rect` is the item's box in the context's
/// points; `scale` is context points per page point, for line widths.
enum OwlShapeArt {
    static func draw(_ spec: OwlShapeSpec, in ctx: CGContext, rect: CGRect, scale: CGFloat) {
        let local = CGRect(origin: .zero, size: CGSize(width: rect.width / max(scale, 0.001),
                                                       height: rect.height / max(scale, 0.001)))
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: scale, y: scale)
        let path = spec.outline(in: local.size)
        if let fill = spec.fill {
            ctx.addPath(path)
            ctx.setFillColor(ToolPreset.uiColor(fill).withAlphaComponent(CGFloat(min(max(spec.fillOpacity, 0), 1))).cgColor)
            ctx.fillPath(using: .evenOdd)
        }
        if spec.strokeWidth > 0 {
            ctx.addPath(path)
            ctx.setStrokeColor(ToolPreset.uiColor(spec.stroke).cgColor)
            ctx.setLineWidth(spec.strokeWidth)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// A connector inside its own box: the ends are page points, the box is
    /// where the item stands, so the line is drawn between the ends as they
    /// fall inside `rect`.
    static func draw(_ spec: OwlConnectorSpec, item: PageItem, in ctx: CGContext, rect: CGRect, scale: CGFloat) {
        let origin = CGPoint(x: item.center.x - item.size.width / 2, y: item.center.y - item.size.height / 2)
        func local(_ point: CGPoint) -> CGPoint {
            CGPoint(x: rect.minX + (point.x - origin.x) * scale, y: rect.minY + (point.y - origin.y) * scale)
        }
        let start = local(spec.freeStart), end = local(spec.freeEnd)
        let path = route(spec, from: start, to: end)
        ctx.saveGState()
        ctx.setStrokeColor(ToolPreset.uiColor(spec.color).cgColor)
        ctx.setFillColor(ToolPreset.uiColor(spec.color).cgColor)
        ctx.setLineWidth(max(spec.width * scale, 0.5))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if spec.dashed { ctx.setLineDash(phase: 0, lengths: [7 * scale, 5 * scale]) }
        ctx.addPath(path)
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        let head = max(9 * scale, spec.width * scale * 3.5)
        if spec.arrowAtEnd { arrowHead(in: ctx, tip: end, toward: direction(spec, from: start, to: end, atEnd: true), size: head) }
        if spec.arrowAtStart { arrowHead(in: ctx, tip: start, toward: direction(spec, from: start, to: end, atEnd: false), size: head) }
        if spec.sourceBroken { brokenMark(in: ctx, at: start, size: head) }
        if spec.targetBroken { brokenMark(in: ctx, at: end, size: head) }
        if !spec.label.isEmpty {
            drawLabel(spec.label, at: point(on: spec, from: start, to: end, t: CGFloat(min(max(spec.labelPosition, 0), 1))),
                      scale: scale, color: ToolPreset.uiColor(spec.color), in: ctx)
        }
        ctx.restoreGState()
    }

    static func route(_ spec: OwlConnectorSpec, from start: CGPoint, to end: CGPoint) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        switch spec.style {
        case .straight:
            path.addLine(to: end)
        case .elbow:
            let midX = (start.x + end.x) / 2
            path.addLine(to: CGPoint(x: midX, y: start.y))
            path.addLine(to: CGPoint(x: midX, y: end.y))
            path.addLine(to: end)
        case .curve:
            let bend = max(abs(end.x - start.x), abs(end.y - start.y)) * 0.35
            path.addCurve(to: end,
                          control1: CGPoint(x: start.x + bend, y: start.y),
                          control2: CGPoint(x: end.x - bend, y: end.y))
        }
        return path
    }

    /// A point along the route at fraction `t` (arc-length for a curve is
    /// approximated by sampling, so the label does not drift to an end).
    static func point(on spec: OwlConnectorSpec, from start: CGPoint, to end: CGPoint, t: CGFloat) -> CGPoint {
        switch spec.style {
        case .straight:
            return CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
        case .elbow:
            let midX = (start.x + end.x) / 2
            let points = [start, CGPoint(x: midX, y: start.y), CGPoint(x: midX, y: end.y), end]
            return point(along: points, t: t)
        case .curve:
            let bend = max(abs(end.x - start.x), abs(end.y - start.y)) * 0.35
            let c1 = CGPoint(x: start.x + bend, y: start.y), c2 = CGPoint(x: end.x - bend, y: end.y)
            var points: [CGPoint] = []
            for step in 0...40 {
                let u: CGFloat = CGFloat(step) / 40
                let v: CGFloat = 1 - u
                let a: CGFloat = v * v * v
                let b: CGFloat = 3 * v * v * u
                let c: CGFloat = 3 * v * u * u
                let d: CGFloat = u * u * u
                let x: CGFloat = a * start.x + b * c1.x + c * c2.x + d * end.x
                let y: CGFloat = a * start.y + b * c1.y + c * c2.y + d * end.y
                points.append(CGPoint(x: x, y: y))
            }
            return point(along: points, t: t)
        }
    }

    private static func point(along points: [CGPoint], t: CGFloat) -> CGPoint {
        guard points.count > 1 else { return points.first ?? .zero }
        let lengths = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let total = lengths.reduce(0, +)
        guard total > 0 else { return points[0] }
        var remaining = total * min(max(t, 0), 1)
        for (index, length) in lengths.enumerated() {
            if remaining <= length {
                let f = length > 0 ? remaining / length : 0
                return CGPoint(x: points[index].x + (points[index + 1].x - points[index].x) * f,
                               y: points[index].y + (points[index + 1].y - points[index].y) * f)
            }
            remaining -= length
        }
        return points[points.count - 1]
    }

    /// Unit direction the line travels at an end, for its arrow head.
    private static func direction(_ spec: OwlConnectorSpec, from start: CGPoint, to end: CGPoint, atEnd: Bool) -> CGPoint {
        let near = point(on: spec, from: start, to: end, t: atEnd ? 0.92 : 0.08)
        let tip = atEnd ? end : start
        let dx = tip.x - near.x, dy = tip.y - near.y
        let length = max(hypot(dx, dy), 0.001)
        return CGPoint(x: dx / length, y: dy / length)
    }

    private static func arrowHead(in ctx: CGContext, tip: CGPoint, toward direction: CGPoint, size: CGFloat) {
        let back = CGPoint(x: tip.x - direction.x * size, y: tip.y - direction.y * size)
        let side = CGPoint(x: -direction.y, y: direction.x)
        let spread = size * 0.42
        ctx.beginPath()
        ctx.move(to: tip)
        ctx.addLine(to: CGPoint(x: back.x + side.x * spread, y: back.y + side.y * spread))
        ctx.addLine(to: CGPoint(x: back.x - side.x * spread, y: back.y - side.y * spread))
        ctx.closePath()
        ctx.fillPath()
    }

    /// The broken-link mark: a small cross where the object used to be.
    private static func brokenMark(in ctx: CGContext, at point: CGPoint, size: CGFloat) {
        let r = size * 0.55
        ctx.saveGState()
        ctx.setStrokeColor(UIColor.systemRed.cgColor)
        ctx.setLineWidth(max(size * 0.16, 1))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: point.x - r, y: point.y - r))
        ctx.addLine(to: CGPoint(x: point.x + r, y: point.y + r))
        ctx.move(to: CGPoint(x: point.x + r, y: point.y - r))
        ctx.addLine(to: CGPoint(x: point.x - r, y: point.y + r))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawLabel(_ label: String, at point: CGPoint, scale: CGFloat, color: UIColor, in ctx: CGContext) {
        let font = UIFont.systemFont(ofSize: max(13 * scale, 9), weight: .semibold)
        let text = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: color])
        let size = text.size()
        let pill = CGRect(x: point.x - size.width / 2 - 6 * scale, y: point.y - size.height / 2 - 3 * scale,
                          width: size.width + 12 * scale, height: size.height + 6 * scale)
        ctx.saveGState()
        ctx.setFillColor(UIColor.white.withAlphaComponent(0.88).cgColor)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil))
        ctx.fillPath()
        UIGraphicsPushContext(ctx)
        text.draw(at: CGPoint(x: pill.minX + 6 * scale, y: pill.minY + 3 * scale))
        UIGraphicsPopContext()
        ctx.restoreGState()
    }
}
