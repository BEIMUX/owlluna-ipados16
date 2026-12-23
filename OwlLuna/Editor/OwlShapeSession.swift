import SwiftUI

/// Shape objects and connectors (E01/E02): creating them from the shapes
/// strip, joining two objects, restyling, and boolean combination.
extension EditorSession {
    /// A drag with the shapes strip lands as an object, not ink: a closed
    /// shape keeps its fill/stroke editable, and a line or arrow binds to
    /// any object its ends land near (within the snap reach), so it follows
    /// that object afterwards. Ends that land on nothing stay free.
    func addDraggedShape(_ kind: ShapeKind, onPage pageID: UUID, from start: CGPoint, to end: CGPoint) {
        guard !document.isReadOnly, let index = document.index(of: pageID) else { return }
        guard document.writableLayer(on: pageID) != nil else {
            owlEditNotice = "当前图层已锁定或隐藏，不能添加，请在图层里选可写图层"
            return
        }
        let pen = Toolbox.shared.pen
        let color = pen?.color ?? 0x1B22_30FF
        let width = CGFloat(min(max(pen?.width ?? 2, 1), 12))
        let page = document.pages[index]
        var item: PageItem
        switch kind {
        case .line, .arrow:
            var spec = OwlConnectorSpec()
            spec.freeStart = start
            spec.freeEnd = end
            spec.arrowAtEnd = kind == .arrow
            spec.color = color
            spec.width = width
            if let snap = OwlConnectorLayout.snapTarget(for: start, in: page.items) {
                spec.sourceID = snap.item.id
                spec.sourceAnchor = snap.anchor
                spec.freeStart = snap.item.anchorPoint(snap.anchor)
            }
            if let snap = OwlConnectorLayout.snapTarget(for: end, in: page.items),
               snap.item.id != spec.sourceID {
                spec.targetID = snap.item.id
                spec.targetAnchor = snap.anchor
                spec.freeEnd = snap.item.anchorPoint(snap.anchor)
            }
            let box = CGRect(x: min(spec.freeStart.x, spec.freeEnd.x) - OwlConnectorLayout.pad,
                             y: min(spec.freeStart.y, spec.freeEnd.y) - OwlConnectorLayout.pad,
                             width: abs(spec.freeEnd.x - spec.freeStart.x) + OwlConnectorLayout.pad * 2,
                             height: abs(spec.freeEnd.y - spec.freeStart.y) + OwlConnectorLayout.pad * 2)
            item = PageItem(content: .connector(spec),
                            center: CGPoint(x: box.midX, y: box.midY), size: box.size)
        case .circle, .rectangle, .triangle, .diamond, .pentagon, .hexagon:
            var spec = OwlShapeSpec()
            spec.kind = switch kind {
            case .circle: .ellipse
            case .rectangle: .rectangle
            case .triangle: .triangle
            case .diamond: .diamond
            case .pentagon, .hexagon: .polygon
            case .line, .arrow: .rectangle
            }
            spec.sides = kind == .hexagon ? 6 : 5
            spec.stroke = color
            spec.strokeWidth = width
            spec.fill = color
            spec.fillOpacity = 0.22
            let box = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                             width: max(abs(end.x - start.x), 24), height: max(abs(end.y - start.y), 24))
            item = PageItem(content: .shape(spec),
                            center: CGPoint(x: box.midX, y: box.midY), size: box.size)
        }
        guard tagCurrentLayer(&item, onPage: page.id) else { return }
        let placed = item
        document.updateItems(onPage: pageID, actionName: kind == .line || kind == .arrow ? "添加连接线" : "添加形状") {
            $0.append(placed)
        }
        canvas?.select(ItemSelection(pageID: pageID, itemID: placed.id))
        canvas?.refreshItemViews()
        Toolbox.shared.rememberUsedPen()
        let bound = placed.connector.map { ($0.sourceID != nil ? 1 : 0) + ($0.targetID != nil ? 1 : 0) } ?? 0
        LegacyAccessibility.Announcement(
            placed.connector != nil
                ? (bound > 0 ? "连接线已吸附到对象，移动对象时线会跟随" : "自由连接线已添加")
                : "\(placed.shape?.kind.title ?? "形状")已添加，选中后在上方栏改填充和描边").post()
    }

    /// Join the selected object to another object on the same page with an
    /// arrow between their facing edges.
    func connectSelected(to targetID: UUID) {
        guard let selection, let source = selectedItem, source.connector == nil,
              let page = document.pages.first(where: { $0.id == selection.pageID }),
              let target = page.items.first(where: { $0.id == targetID }), target.connector == nil,
              target.id != source.id else { return }
        var spec = OwlConnectorSpec()
        spec.sourceID = source.id
        spec.targetID = target.id
        spec.sourceAnchor = source.edgeAnchor(toward: target.center)
        spec.targetAnchor = target.edgeAnchor(toward: source.center)
        spec.freeStart = source.anchorPoint(spec.sourceAnchor)
        spec.freeEnd = target.anchorPoint(spec.targetAnchor)
        spec.color = Toolbox.shared.pen?.color ?? spec.color
        var item = PageItem(content: .connector(spec), center: .zero, size: CGSize(width: 10, height: 10))
        guard tagCurrentLayer(&item, onPage: page.id) else { return }
        let placed = item
        document.updateItems(onPage: selection.pageID, actionName: "连接对象") { $0.append(placed) }
        canvas?.select(ItemSelection(pageID: selection.pageID, itemID: placed.id))
        canvas?.refreshItemViews()
        owlEditNotice = "已连接，移动或旋转任一对象，箭头都会贴着边跟随"
    }

    /// One undo step restyling the selected shape.
    func updateSelectedShape(_ change: (inout OwlShapeSpec) -> Void) {
        guard let selection else { return }
        document.updateItems(onPage: selection.pageID, actionName: "形状样式") { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }),
                  var spec = items[index].shape else { return }
            change(&spec)
            items[index].content = .shape(spec)
        }
        canvas?.refreshItemViews()
    }

    /// One undo step restyling the selected connector.
    func updateSelectedConnector(_ change: (inout OwlConnectorSpec) -> Void) {
        guard let selection else { return }
        document.updateItems(onPage: selection.pageID, actionName: "连接线样式") { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }),
                  var spec = items[index].connector else { return }
            change(&spec)
            items[index].content = .connector(spec)
        }
        canvas?.refreshItemViews()
    }

    /// Freeze both ends where they stand and drop the binding (E01 断开连接).
    func disconnectSelectedConnector() {
        updateSelectedConnector { spec in
            spec.sourceID = nil
            spec.targetID = nil
            spec.sourceBroken = false
            spec.targetBroken = false
        }
        owlEditNotice = "已断开连接，线留在原地，不再跟随对象"
    }

    enum OwlBooleanOp: String, CaseIterable {
        case union, intersect, subtract
        var title: String {
            switch self {
            case .union: "并集"
            case .intersect: "交集"
            case .subtract: "差集"
            }
        }
    }

    /// Whether the selected shape and `otherID` overlap enough for 交集.
    func booleanIntersectionArea(with otherID: UUID) -> CGFloat {
        guard let selection, let page = document.pages.first(where: { $0.id == selection.pageID }),
              let mine = page.items.first(where: { $0.id == selection.itemID }),
              let other = page.items.first(where: { $0.id == otherID }),
              let a = Self.pageOutline(of: mine), let b = Self.pageOutline(of: other) else { return 0 }
        return abs(OwlShapeSpec.signedArea(of: a.intersection(b)))
    }

    /// Combine the selected shape with another closed shape on the page.
    /// 差集 is the lower shape (earlier in the page's order) minus the upper
    /// one, whichever was selected first; the result is one path shape in
    /// the lower shape's style, and one undo brings both back.
    func booleanSelected(_ op: OwlBooleanOp, with otherID: UUID) {
        guard let selection, let page = document.pages.first(where: { $0.id == selection.pageID }),
              let myIndex = page.items.firstIndex(where: { $0.id == selection.itemID }),
              let otherIndex = page.items.firstIndex(where: { $0.id == otherID }),
              page.items[myIndex].shape != nil, page.items[otherIndex].shape != nil else { return }
        let lower = page.items[min(myIndex, otherIndex)]
        let upper = page.items[max(myIndex, otherIndex)]
        guard let lowerPath = Self.pageOutline(of: lower), let upperPath = Self.pageOutline(of: upper) else { return }
        let combined: CGPath = switch op {
        case .union: lowerPath.union(upperPath)
        case .intersect: lowerPath.intersection(upperPath)
        case .subtract: lowerPath.subtracting(upperPath)
        }
        let contours = OwlShapeSpec.flattenedContours(of: combined)
        guard !contours.isEmpty else {
            owlEditNotice = op == .intersect ? "两个形状没有交集" : "运算结果为空，两个形状保持原样"
            return
        }
        let bounds = combined.boundingBoxOfPath
        guard bounds.width > 1, bounds.height > 1 else {
            owlEditNotice = "运算结果太小，两个形状保持原样"
            return
        }
        var spec = lower.shape ?? OwlShapeSpec()
        spec.kind = .path
        spec.contours = contours.map { contour in
            contour.map { CGPoint(x: ($0.x - bounds.minX) / bounds.width, y: ($0.y - bounds.minY) / bounds.height) }
        }
        var result = lower
        result.id = UUID()
        result.content = .shape(spec)
        result.center = CGPoint(x: bounds.midX, y: bounds.midY)
        result.size = bounds.size
        result.rotation = 0
        let removeIDs: Set<UUID> = [lower.id, upper.id]
        let insertAt = min(myIndex, otherIndex)
        document.updateItems(onPage: selection.pageID, actionName: "形状\(op.title)") { items in
            items.removeAll { removeIDs.contains($0.id) }
            items.insert(result, at: min(insertAt, items.count))
        }
        canvas?.select(ItemSelection(pageID: selection.pageID, itemID: result.id))
        canvas?.refreshItemViews()
        let area = Int(abs(OwlShapeSpec.signedArea(of: combined)).rounded())
        owlEditNotice = "\(op.title)完成，面积约 \(area) 平方页点；撤销可还原两个形状"
    }

    /// A shape's outline in page points, turn included.
    static func pageOutline(of item: PageItem) -> CGPath? {
        guard let spec = item.shape else { return nil }
        var transform = item.placement
        return spec.outline(in: item.size).copy(using: &transform)
    }
}
