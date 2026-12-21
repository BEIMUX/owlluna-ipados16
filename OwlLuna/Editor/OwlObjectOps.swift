import Foundation
import CoreGraphics

/// 对象操作 (D04): split a shape into its edges, turn text into
/// personal-handwriting training samples, mirror about the page axis,
/// nudge by one display pixel, and the cross-layer ordering rule.
/// Wiring: OwlEditMenu's 更多 menu calls these and applies the results
/// through the session; the maths and stores live here.
enum OwlObjectOps {
    /// 几何拆边： a closed shape becomes one connector item per edge,
    /// each independently movable/deletable, in the shape's stroke.
    /// Ellipses split into arc segments approximated by chords.
    static func splitIntoEdges(_ item: PageItem) -> [PageItem] {
        guard case .shape(let spec) = item.content else { return [] }
        let points = outlinePoints(of: spec, size: item.size)
        guard points.count >= 2 else { return [] }
        let cosR = cos(item.rotation), sinR = sin(item.rotation)
        func place(_ point: CGPoint) -> CGPoint {
            let local = CGPoint(x: point.x - item.size.width / 2,
                                y: point.y - item.size.height / 2)
            return CGPoint(x: item.center.x + local.x * cosR - local.y * sinR,
                           y: item.center.y + local.x * sinR + local.y * cosR)
        }
        var edges: [PageItem] = []
        for index in points.indices {
            let a = place(points[index])
            let b = place(points[(index + 1) % points.count])
            guard hypot(b.x - a.x, b.y - a.y) > 0.5 else { continue }
            var connector = OwlConnectorSpec()
            connector.freeStart = a
            connector.freeEnd = b
            connector.color = spec.stroke
            connector.width = spec.strokeWidth
            connector.arrowAtEnd = false
            var edge = PageItem(content: .connector(connector),
                                center: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2),
                                size: CGSize(width: max(abs(b.x - a.x), 1),
                                             height: max(abs(b.y - a.y), 1)))
            edge.raw = item.raw
            edge.raw["owlSplitEdge"] = .bool(true)
            edges.append(edge)
        }
        return edges
    }

    private static func outlinePoints(of spec: OwlShapeSpec, size: CGSize) -> [CGPoint] {
        let rect = CGRect(origin: .zero, size: size)
        switch spec.kind {
        case .rectangle:
            return [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                    CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        case .triangle:
            return [CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
                    CGPoint(x: rect.minX, y: rect.maxY)]
        case .diamond:
            return [CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
                    CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY)]
        case .polygon:
            let count = min(max(spec.sides, 3), 12)
            return (0..<count).map { index in
                let angle = -CGFloat.pi / 2 + CGFloat(index) * 2 * .pi / CGFloat(count)
                return CGPoint(x: rect.midX + cos(angle) * rect.width / 2,
                               y: rect.midY + sin(angle) * rect.height / 2)
            }
        case .ellipse:
            return (0..<24).map { index in
                let angle = CGFloat(index) * 2 * .pi / 24
                return CGPoint(x: rect.midX + cos(angle) * rect.width / 2,
                               y: rect.midY + sin(angle) * rect.height / 2)
            }
        case .path:
            return spec.contours.first?.map {
                CGPoint(x: $0.x * size.width, y: $0.y * size.height)
            } ?? []
        }
    }

    /// 绕页中轴镜像： mirror about the page's vertical (or horizontal)
    /// centre line — distinct from flipping about the object's own
    /// centre, which keeps it in place.
    static func mirrored(_ item: PageItem, pageSize: CGSize, verticalAxis: Bool = true) -> PageItem {
        var copy = item
        if verticalAxis {
            copy.center.x = pageSize.width - item.center.x
            copy.rotation = -item.rotation
        } else {
            copy.center.y = pageSize.height - item.center.y
            copy.rotation = .pi - item.rotation
        }
        return copy
    }

    /// 微移一显示像素： one display pixel at the current zoom/scale.
    static func nudge(_ item: PageItem, dx: Int, dy: Int,
                      displayScale: CGFloat, zoom: CGFloat) -> PageItem {
        var copy = item
        let step = 1 / max(displayScale * zoom, 0.01)
        copy.center.x += CGFloat(dx) * step
        copy.center.y += CGFloat(dy) * step
        return copy
    }

    /// 跨层排序禁止： bring-forward/send-backward inside one layer only;
    /// crossing layers is the explicit move-to-layer command's job.
    /// Returns the refusal to show, or nil when the reorder may proceed.
    static func reorderRefusal(itemLayer: UUID?, neighbourLayer: UUID?) -> String? {
        itemLayer == neighbourLayer ? nil
            : "不能跨层排序；要换层请用「移到图层」。"
    }
}

/// 文本转个人手写训练 (D04): the words of a text box become training
/// samples for the personal handwriting model, and the store can be
/// cleared. Samples persist locally; nothing leaves the device.
enum OwlHandwritingTraining {
    private static let key = "owlHandwritingTrainingSamples"

    static var samples: [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    /// Adds a text box's non-empty lines as samples. Returns how many.
    @discardableResult
    static func train(from text: String) -> Int {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return 0 }
        var all = samples
        for line in lines where !all.contains(line) { all.append(line) }
        UserDefaults.standard.set(all, forKey: key)
        return lines.count
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
