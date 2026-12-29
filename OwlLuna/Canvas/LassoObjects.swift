import CoreGraphics
import Foundation

/// Item UUIDs stay stable through reordering; a relocation across a page changes only its page and centre.
typealias LassoObjectSelection = [UUID: Set<UUID>]

enum OwlLassoRule: String, CaseIterable, Identifiable {
    case touching, enclosed
    var id: Self { self }
    static let key = "owlLassoRule"
    static var current: Self { UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .touching }
}

enum OwlLassoShape: String, CaseIterable, Identifiable {
    case free, rectangle, sweep
    var id: Self { self }
    static let key = "owlLassoShape"
    static var current: Self { UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .free }

    func outline(from first: CGPoint, to last: CGPoint) -> [CGPoint] {
        [first, CGPoint(x: last.x, y: first.y), last, CGPoint(x: first.x, y: last.y)]
    }
}

/// How a new catch H combines with the standing selection S (D01):
/// replace makes S = H, add makes S = S ∪ H, subtract makes S = S − H.
/// H is what passes the geometry and the type/locked/layer filters.
enum OwlLassoCombine: String, CaseIterable, Identifiable {
    case replace, add, subtract
    var id: Self { self }
    static let key = "owlLassoCombine"
    static var current: Self { UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .replace }
}

/// Page-local nonzero fill path, after converting a hand-drawn self-crossing
/// outline's original even-odd interior into a stable region.
struct OwlLassoRegion {
    let area: CGPath
    let bounds: CGRect

    init(_ outline: [CGPoint]) {
        area = Self.polygon(outline).normalized(using: .evenOdd)
        bounds = area.boundingBoxOfPath
    }

    /// 拖扫 (D01): the union of discs of `radius` swept along the drag
    /// trajectory. Sweeping is always "touching" — a disc either reaches
    /// an object or it does not — so callers pair this with `.touching`
    /// whatever the range setting says.
    init(sweep trajectory: [CGPoint], radius: CGFloat) {
        var swept = CGPath(rect: .zero, transform: nil)
        let radius = max(radius, 1)
        let points = trajectory.filter { $0.x.isFinite && $0.y.isFinite }
        func disc(_ centre: CGPoint) -> CGPath {
            CGPath(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                     width: radius * 2, height: radius * 2), transform: nil)
        }
        if let first = points.first {
            swept = disc(first)
            // Step along each leg at half a radius so the union has no
            // waist between discs however fast the drag was sampled.
            for (from, to) in zip(points, points.dropFirst()) {
                let length = hypot(to.x - from.x, to.y - from.y)
                let steps = min(64, max(1, Int((length / (radius / 2)).rounded(.up))))
                for step in 1...steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    swept = swept.union(disc(CGPoint(x: from.x + (to.x - from.x) * t,
                                                     y: from.y + (to.y - from.y) * t)))
                }
            }
        }
        area = swept
        bounds = area.boundingBoxOfPath
    }

    static func polygon(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard points.count >= 3, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return path }
        path.addLines(between: points)
        path.closeSubpath()
        return path
    }

    func catches(_ content: CGPath, rule: OwlLassoRule) -> Bool {
        guard !area.isEmpty, !content.isEmpty, bounds.intersects(content.boundingBoxOfPath) else { return false }
        switch rule {
        case .touching: return content.intersects(area)
        case .enclosed:
            return bounds.contains(content.boundingBoxOfPath) && content.subtracting(area).isEmpty
        }
    }
}

enum LassoObjects {
    /// Whether the lasso may hold this object at all: PDF annotations and
    /// the study-tape mask are left to their existing tools, and
    /// hidden/locked-layer objects are never caught (spec E05/D01: lock
    /// the background, lasso only moves the foreground; a hidden layer
    /// never hits). Type filtering, locked objects and current-layer-only
    /// are *catch* filters, applied in `catchInk` from the session — not
    /// here, so editing the filter afterwards cannot make an already
    /// caught selection unbound or invisible.
    static func isSelectable(_ item: PageItem, notebook: UUID, page: NotebookPage) -> Bool {
        item.content != .unknown && !item.isPDFLink && !item.isOverInk
            && !OwlLayers.isHidden(item, notebook: notebook, page: page) && !OwlLayers.isLocked(item, notebook: notebook, page: page)
    }

    static func box(of item: PageItem) -> InkBox {
        InkBox(center: item.center, size: item.size, turn: item.rotation)
    }

    static func catches(_ item: PageItem, in outline: [CGPoint], bounds: CGRect, page: CGRect) -> Bool {
        let box = box(of: item)
        guard bounds.intersects(box.bounds), page.intersects(box.bounds) else { return false }
        // A 3x3 grid in the actual rotated item. Catch most of the visible item, not a corner of its
        // bounding rectangle or every large picture behind a small annotation.
        var shown = 0, caught = 0
        let samples: [CGFloat] = [0.2, 0.5, 0.8]
        for x in samples {
            for y in samples {
                let point = box.point(CGPoint(x: x, y: y))
                guard page.contains(point) else { continue }
                shown += 1
                if InkLasso.contains(outline, point) { caught += 1 }
            }
        }
        return shown > 0 && caught * 2 > shown
    }

    static func catches(_ item: PageItem, in region: OwlLassoRegion, rule: OwlLassoRule, page: CGRect) -> Bool {
        let box = box(of: item)
        guard region.bounds.intersects(box.bounds), page.intersects(box.bounds) else { return false }
        let corners = [CGPoint.zero, CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)].map { box.point($0) }
        // Touching operates on the visible footprint; full enclosure must
        // contain the full object, not merely its centre or a few samples.
        let shape = OwlLassoRegion.polygon(corners)
        let visible = rule == .touching && !page.contains(box.bounds) ? shape.intersection(CGPath(rect: page, transform: nil)) : shape
        return region.catches(visible, rule: rule)
    }

    static func bounds(of selected: [UUID: [PageItem]], frames: [UUID: CGRect], workspaces: [UUID: CGRect]? = nil) -> CGRect? {
        var combined = CGRect.null
        for (page, objects) in selected {
            guard let frame = frames[page] else { continue }
            for object in objects {
                let rect = box(of: object).bounds.offsetBy(dx: frame.minX, dy: frame.minY).intersection(workspaces?[page] ?? frame)
                combined = combined.union(rect)
            }
        }
        return combined.isNull ? nil : combined
    }

    /// All or nothing: an object may cross a page edge, but cannot be dropped with its centre in the
    /// gutter or outside the stack. Its underlying picture/audio file is never copied, moved or removed.
    static func changed(_ selected: [UUID: [PageItem]], by delta: CGSize, copying: Bool,
                        pages: [UUID: [PageItem]], frames: [UUID: CGRect], workspaces: [UUID: CGRect]? = nil)
        -> (items: [UUID: [PageItem]], selection: LassoObjectSelection)? {
        var updates: [UUID: [PageItem]] = [:]
        var arrivals: [UUID: [PageItem]] = [:]
        var selection: LassoObjectSelection = [:]
        for (page, objects) in selected {
            guard let source = frames[page], let all = pages[page] else { return nil }
            let pairs = OwlVideoItemPairs(all)
            let selectedIDs = Set(objects.map(\.id))
            let ids = pairs.expanded(selectedIDs)
            let picked = all.filter { ids.contains($0.id) }
            guard picked.count == ids.count else { return nil }
            var copyIDs: [UUID: UUID] = [:]
            if copying { for id in ids { copyIDs[id] = UUID() } }
            var kept = all
            var targets: [UUID: UUID] = [:]
            for object in picked {
                let anchorID = pairs.anchor(for: object.id)
                let target: UUID
                if let known = targets[anchorID] {
                    target = known
                } else {
                    let anchor = anchorID == object.id ? object : picked.first { $0.id == anchorID }
                    guard let anchor else { return nil }
                    let point = CGPoint(x: source.minX + anchor.center.x + delta.width, y: source.minY + anchor.center.y + delta.height)
                    let hit = workspaces?.first { $0.value.contains(point) }?.key
                    let fallback = source.contains(point) ? page : InkLasso.page(at: point, frames: frames)
                    guard let pageID = workspaces == nil ? fallback : hit,
                          let region = (workspaces ?? frames)[pageID], region.contains(point) else { return nil }
                    targets[anchorID] = pageID
                    target = pageID
                }
                // The companion may hang over a page edge (as it would during
                // a direct drag). Their separation is in stack coordinates.
                guard let destination = frames[target], pages[target] != nil,
                      let index = kept.firstIndex(where: { $0.id == object.id }) else { return nil }
                var relocated = pairs.retargeted(object, copyIDs: copying ? copyIDs : nil)
                relocated.center = CGPoint(x: source.minX + object.center.x + delta.width - destination.minX,
                                           y: source.minY + object.center.y + delta.height - destination.minY)
                selection[target, default: []].insert(relocated.id)
                if !copying && target == page {
                    kept[index] = relocated
                } else {
                    if !copying { kept.remove(at: index) }
                    arrivals[target, default: []].append(relocated)
                }
            }
            if kept != all { updates[page] = kept }
        }
        for (page, placed) in arrivals {
            guard let base = updates[page] ?? pages[page] else { return nil }
            updates[page] = base + placed
        }
        return (updates, selection)
    }
}
