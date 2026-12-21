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
            if let pattern = spec.fillPattern {
                drawPattern(pattern, spec: spec, path: path, size: local.size, in: ctx)
            }
        }
        if spec.windowKind != nil {
            drawWindow(spec, path: path, size: local.size, in: ctx)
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
            let at = point(on: spec, from: start, to: end, t: CGFloat(min(max(spec.labelPosition, 0), 1)))
            let near = point(on: spec, from: start, to: end,
                             t: CGFloat(min(max(spec.labelPosition, 0), 1)) + 0.02)
            let dx = near.x - at.x, dy = near.y - at.y
            let length = max(hypot(dx, dy), 0.001)
            let direction = CGPoint(x: dx / length, y: dy / length)
            // A short line carries its label outside, clear of the ends.
            let lineLength = hypot(end.x - start.x, end.y - start.y)
            let offset = spec.labelOffset * scale
                + (lineLength < 70 * scale ? 22 * scale : 0)
            let labelPoint = CGPoint(x: at.x - direction.y * offset,
                                     y: at.y + direction.x * offset)
            drawLabel(spec.label, at: labelPoint, scale: scale,
                      color: ToolPreset.uiColor(spec.color), in: ctx,
                      angle: spec.labelAlong ? atan2(direction.y, direction.x) : 0)
        }
        ctx.restoreGState()
    }

    static func route(_ spec: OwlConnectorSpec, from start: CGPoint, to end: CGPoint) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        if !spec.waypoints.isEmpty {
            // Routed line: through the routing points, curved when the
            // style is curve, straight segments otherwise.
            let points = spec.routedPoints(from: start, to: end)
            if spec.style == .curve, points.count > 2 {
                for index in 1..<points.count {
                    let from = points[index - 1], to = points[index]
                    let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
                    if index == 1 {
                        path.addLine(to: mid)
                    } else {
                        path.addQuadCurve(to: mid, control: from)
                    }
                    if index == points.count - 1 { path.addLine(to: to) }
                }
            } else {
                for point in points.dropFirst() { path.addLine(to: point) }
            }
            return path
        }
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
        if !spec.waypoints.isEmpty {
            return point(along: spec.routedPoints(from: start, to: end), t: t)
        }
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

    private static func drawLabel(_ label: String, at point: CGPoint, scale: CGFloat, color: UIColor,
                                  in ctx: CGContext, angle: CGFloat = 0) {
        let font = UIFont.systemFont(ofSize: max(13 * scale, 9), weight: .semibold)
        let text = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: color])
        let size = text.size()
        let pill = CGRect(x: point.x - size.width / 2 - 6 * scale, y: point.y - size.height / 2 - 3 * scale,
                          width: size.width + 12 * scale, height: size.height + 6 * scale)
        ctx.saveGState()
        if angle != 0 {
            ctx.translateBy(x: point.x, y: point.y)
            ctx.rotate(by: angle)
            ctx.translateBy(x: -point.x, y: -point.y)
        }
        ctx.setFillColor(UIColor.white.withAlphaComponent(0.88).cgColor)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil))
        ctx.fillPath()
        UIGraphicsPushContext(ctx)
        text.draw(at: CGPoint(x: pill.minX + 6 * scale, y: pill.minY + 3 * scale))
        UIGraphicsPopContext()
        ctx.restoreGState()
    }

    /// E02 tiled fill, clipped to the outline: dots, diagonal lines, grid
    /// or crosses repeated at `tileScale`, across and/or down.
    private static func drawPattern(_ pattern: String, spec: OwlShapeSpec,
                                    path: CGPath, size: CGSize, in ctx: CGContext) {
        let step = min(max(spec.tileScale, 6), 120)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip(using: .evenOdd)
        ctx.setStrokeColor(ToolPreset.uiColor(spec.stroke).withAlphaComponent(0.55).cgColor)
        ctx.setFillColor(ToolPreset.uiColor(spec.stroke).withAlphaComponent(0.55).cgColor)
        ctx.setLineWidth(max(spec.strokeWidth * 0.7, 0.8))
        let xs: [CGFloat] = spec.tileAxis == "v" ? [size.width / 2]
            : Array(stride(from: step / 2, through: size.width, by: step))
        let ys: [CGFloat] = spec.tileAxis == "h" ? [size.height / 2]
            : Array(stride(from: step / 2, through: size.height, by: step))
        switch pattern {
        case "dots":
            for x in xs { for y in ys {
                ctx.fillEllipse(in: CGRect(x: x - 2, y: y - 2, width: 4, height: 4))
            } }
        case "lines":
            ctx.beginPath()
            for x in stride(from: -size.height, through: size.width, by: step) {
                ctx.move(to: CGPoint(x: x, y: size.height))
                ctx.addLine(to: CGPoint(x: x + size.height, y: 0))
            }
            ctx.strokePath()
        case "grid":
            ctx.beginPath()
            for x in xs { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: size.height)) }
            for y in ys { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: size.width, y: y)) }
            ctx.strokePath()
        default: // crosses
            ctx.beginPath()
            for x in xs { for y in ys {
                ctx.move(to: CGPoint(x: x - 4, y: y)); ctx.addLine(to: CGPoint(x: x + 4, y: y))
                ctx.move(to: CGPoint(x: x, y: y - 4)); ctx.addLine(to: CGPoint(x: x, y: y + 4))
            } }
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// E02 clip tab / through window: the target page's snapshot lines
    /// inside the outline, with a tab naming what it shows. A missing
    /// target keeps the outline and says so (repair lives in the panel).
    private static func drawWindow(_ spec: OwlShapeSpec, path: CGPath,
                                   size: CGSize, in ctx: CGContext) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip(using: .evenOdd)
        ctx.setFillColor(UIColor.white.withAlphaComponent(0.92).cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        let title: String = switch spec.windowKind {
        case "clipPrev": "裁切页签 · 前一页"
        case "clipNext": "裁切页签 · 后一页"
        default: spec.throughWrite ? "穿透窗口 · 可写" : "穿透窗口"
        }
        let lines = spec.windowPageID == nil && spec.windowKind == "through"
            ? ["目标已丢失", "在形状面板里重新指定"] : spec.windowPreview
        UIGraphicsPushContext(ctx)
        let titleFont = UIFont.systemFont(ofSize: 11, weight: .semibold)
        NSAttributedString(string: title, attributes: [
            .font: titleFont, .foregroundColor: UIColor.systemBlue,
        ]).draw(at: CGPoint(x: 8, y: 6))
        let bodyFont = UIFont.systemFont(ofSize: 12)
        var y: CGFloat = 26
        for line in lines.prefix(8) where y < size.height - 16 {
            NSAttributedString(string: line, attributes: [
                .font: bodyFont, .foregroundColor: UIColor.label,
            ]).draw(with: CGRect(x: 8, y: y, width: max(size.width - 16, 1), height: 16),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            y += 17
        }
        if lines.isEmpty {
            NSAttributedString(string: "（目标页暂无文字）", attributes: [
                .font: bodyFont, .foregroundColor: UIColor.secondaryLabel,
            ]).draw(at: CGPoint(x: 8, y: y))
        }
        UIGraphicsPopContext()
        ctx.restoreGState()
    }
}
