import SwiftUI
import PencilKit

/// E01/E02 completion: routing points and label placement on connectors,
/// auto-connect from hand-drawn lines, custom point-by-point shapes,
/// flood fill of a closed region, ink-to-shape, image boundary extraction,
/// splitting a shape into erasable segments, and clip-tab / through-window
/// shapes. All of it lands as ordinary page objects in one undo step.
extension EditorSession {

    // MARK: E01 routing, label, rebind, auto-connect

    /// Add a routing point at the label position, pushed off the line.
    func addConnectorWaypoint() {
        guard let spec = selectedItem?.connector else { return }
        let t = min(max(spec.labelPosition, 0.1), 0.9)
        updateSelectedConnector { $0.waypoints.append(CGPoint(x: t, y: 60)) }
        owlEditNotice = "已加绕行点，在面板里调它的位置和偏移"
    }

    func removeConnectorWaypoint(at index: Int) {
        updateSelectedConnector {
            if $0.waypoints.indices.contains(index) { $0.waypoints.remove(at: index) }
        }
    }

    func moveConnectorWaypoint(at index: Int, t: Double?, offset: Double?) {
        updateSelectedConnector { spec in
            guard spec.waypoints.indices.contains(index) else { return }
            if let t { spec.waypoints[index].x = CGFloat(min(max(t, 0.02), 0.98)) }
            if let offset { spec.waypoints[index].y = CGFloat(min(max(offset, -300), 300)) }
        }
    }

    /// Rebind a broken/free end to the nearest object, or free it.
    func rebindConnectorEnd(start: Bool, to targetID: UUID?) {
        guard let selection, let page = document.pages.first(where: { $0.id == selection.pageID })
        else { return }
        updateSelectedConnector { spec in
            if let targetID, let target = page.items.first(where: { $0.id == targetID }) {
                let other = start ? spec.freeEnd : spec.freeStart
                let anchor = target.edgeAnchor(toward: other)
                if start {
                    spec.sourceID = targetID; spec.sourceAnchor = anchor
                    spec.freeStart = target.anchorPoint(anchor); spec.sourceBroken = false
                } else {
                    spec.targetID = targetID; spec.targetAnchor = anchor
                    spec.freeEnd = target.anchorPoint(anchor); spec.targetBroken = false
                }
            } else if start {
                spec.sourceID = nil; spec.sourceBroken = false
            } else {
                spec.targetID = nil; spec.targetBroken = false
            }
        }
        owlEditNotice = targetID == nil ? "这一端已改为自由端" : "已重新绑定，移动对象时线会跟随"
    }

    static var owlAutoConnect: Bool {
        get { UserDefaults.standard.bool(forKey: "owlAutoConnect") }
        set { UserDefaults.standard.set(newValue, forKey: "owlAutoConnect") }
    }

    /// E01 自动连线: hand-drawn straight strokes whose ends land near two
    /// different objects become connectors; the ink stroke is replaced.
    func owlAutoConnectPage() {
        guard let page = shownPage, !document.isReadOnly else { return }
        document.perform {
            let ink = await self.document.ink(page.id)
            guard let i = self.document.index(of: page.id), self.document.pages[i] == page,
                  let destination = self.document.writableLayer(on: page.id), !destination.isMaster else {
                self.owlNotice("请先选择可写的普通图层，原笔迹已保留")
                return
            }
            let layers = OwlLayers.layers(forPage: page, notebook: self.document.id)
            let map = OwlLayers.inkLayerMap(of: page)
            let items = page.items.filter { item in
                !item.owlLocked && !OwlLayerLogic.isProtected(tagged: item.raw["layer"]?.stringValue, in: layers)
            }
            var kept: [PKStroke] = []
            var made: [PageItem] = []
            for stroke in ink.strokes {
                let tag = map[OwlLayers.strokeKey(stroke)]
                guard let source = OwlLayerLogic.resolve(tagged: tag, in: layers),
                      source.visible, !source.locked, !source.isMaster else {
                    kept.append(stroke)
                    continue
                }
                let points = stroke.path.map { $0.location.applying(stroke.transform) }
                guard let first = points.first, let last = points.last,
                      hypot(last.x - first.x, last.y - first.y) > 40,
                      let a = OwlConnectorLayout.snapTarget(for: first, in: items, reach: 36),
                      let b = OwlConnectorLayout.snapTarget(for: last, in: items, reach: 36),
                      a.item.id != b.item.id else {
                    kept.append(stroke)
                    continue
                }
                // Only fairly straight strokes: every point near the chord.
                let dx = last.x - first.x, dy = last.y - first.y
                let length = max(hypot(dx, dy), 0.001)
                let straight = points.allSatisfy { point in
                    abs((point.x - first.x) * dy - (point.y - first.y) * dx) / length < 14
                }
                guard straight else { kept.append(stroke); continue }
                var spec = OwlConnectorSpec()
                spec.sourceID = a.item.id; spec.sourceAnchor = a.anchor
                spec.targetID = b.item.id; spec.targetAnchor = b.anchor
                spec.freeStart = a.item.anchorPoint(a.anchor)
                spec.freeEnd = b.item.anchorPoint(b.anchor)
                var item = PageItem(content: .connector(spec), center: .zero,
                                    size: CGSize(width: 10, height: 10))
                item.raw["layer"] = .string(source.id.uuidString)
                made.append(item)
            }
            guard !made.isEmpty else {
                self.owlEditNotice = "本页没有两端都落在对象边的手绘直线"
                return
            }
            guard self.document.updateLasso(ink: [page.id: PKDrawing(strokes: kept)],
                                            items: [page.id: page.items + made], actionName: "自动连线") else {
                self.owlNotice("页面内容已变化，未转换")
                return
            }
            self.canvas?.refreshItemViews()
            self.owlEditNotice = "已把 \(made.count) 条手绘线改为连接线，移动对象时跟随"
        }
    }

    // MARK: E02 custom shape, flood fill, conversions

    /// A custom closed shape from points tapped in the panel pad,
    /// normalised 0...1; the first point closes it.
    func addCustomShape(points: [CGPoint]) {
        guard points.count >= 3, let page = shownPage else {
            owlEditNotice = "逐点形状至少点 3 个点"
            return
        }
        var spec = OwlShapeSpec()
        spec.kind = .path
        spec.contours = [points]
        spec.stroke = Toolbox.shared.pen?.color ?? spec.stroke
        spec.fill = spec.stroke
        spec.fillOpacity = 0.25
        let centre = canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2)
        var item = PageItem(content: .shape(spec), center: centre,
                            size: CGSize(width: 260, height: 200))
        guard tagCurrentLayer(&item, onPage: page.id) else { return }
        let placed = item
        document.updateItems(onPage: page.id, actionName: "自定义形状") { $0.append(placed) }
        canvas?.select(ItemSelection(pageID: page.id, itemID: placed.id))
        canvas?.refreshItemViews()
        owlEditNotice = "自定义形状已闭合放上页面，可改填充描边、参与布尔运算"
    }

    func addShapeObject(kind: OwlShapeSpec.Kind, sides: Int = 5) {
        guard let page = shownPage else { return }
        var spec = OwlShapeSpec()
        spec.kind = kind
        spec.sides = sides
        spec.stroke = Toolbox.shared.pen?.color ?? spec.stroke
        spec.fill = spec.stroke
        spec.fillOpacity = 0.22
        let centre = canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2)
        var item = PageItem(content: .shape(spec), center: centre,
                            size: CGSize(width: 220, height: 170))
        guard tagCurrentLayer(&item, onPage: page.id) else { return }
        let placed = item
        document.updateItems(onPage: page.id, actionName: "添加形状") { $0.append(placed) }
        canvas?.select(ItemSelection(pageID: page.id, itemID: placed.id))
        canvas?.refreshItemViews()
    }

    /// E02 区域倒色: fill the closed region the selected shape outlines,
    /// or the region enclosed by the selected ink loop. Tolerance decides
    /// whether a small gap still counts as closed; a fill that would cover
    /// most of the page is previewed by its coverage before it lands.
    /// Returns a coverage warning to confirm, or nil when it landed.
    @discardableResult
    func owlFloodFill(tolerance: Double, confirmed: Bool = false) -> String? {
        guard let page = shownPage else { return nil }
        let colour = Toolbox.shared.pen?.color ?? 0x2B5C_E8FF
        if let item = selectedItem, let spec = item.shape {
            let area = abs(spec.area(in: item.size))
            let pageArea = page.size.width * page.size.height
            if area > pageArea * 0.6, !confirmed {
                return "这块填充会覆盖约 \(Int(area / pageArea * 100))% 的页面（可能外溢），确认再倒色"
            }
            updateSelectedShape { shape in
                shape.fill = colour
                shape.fillOpacity = max(shape.fillOpacity, 0.35)
            }
            owlEditNotice = "已倒色（容差 \(Int(tolerance))），撤销可还原"
            return nil
        }
        // Ink loop: the lasso-caught strokes' outline becomes the region.
        let drawings = canvas?.selectedInk() ?? []
        let strokes = drawings.flatMap(\.strokes)
        guard !strokes.isEmpty else {
            owlEditNotice = "先选中一个闭合形状，或用套索圈住闭合笔迹再倒色"
            return nil
        }
        var points: [CGPoint] = []
        for stroke in strokes {
            points += stroke.path.map { $0.location.applying(stroke.transform) }
        }
        guard points.count > 8 else { return nil }
        let bounds = points.reduce(CGRect.null) {
            $0.union(CGRect(x: $1.x, y: $1.y, width: 0.1, height: 0.1))
        }
        // Gap check: first/last of the whole loop within tolerance counts
        // as closed; a bigger gap warns instead of flooding the page.
        let gap = hypot(points[0].x - points[points.count - 1].x,
                        points[0].y - points[points.count - 1].y)
        if gap > tolerance * 4, !confirmed {
            return "笔迹没有闭合（缺口约 \(Int(gap)) 点，容差 \(Int(tolerance))），倒色会外溢到整页；确认仍要填这块范围"
        }
        let pageArea = page.size.width * page.size.height
        if bounds.width * bounds.height > pageArea * 0.6, !confirmed {
            return "这块填充会覆盖约 \(Int(bounds.width * bounds.height / pageArea * 100))% 的页面，确认再倒色"
        }
        var spec = OwlShapeSpec()
        spec.kind = .path
        spec.contours = [points.map {
            CGPoint(x: ($0.x - bounds.minX) / max(bounds.width, 1),
                    y: ($0.y - bounds.minY) / max(bounds.height, 1))
        }]
        spec.stroke = colour
        spec.strokeWidth = 0
        spec.fill = colour
        spec.fillOpacity = 0.4
        var item = PageItem(content: .shape(spec),
                            center: CGPoint(x: bounds.midX, y: bounds.midY),
                            size: bounds.size)
        guard tagCurrentLayer(&item, onPage: page.id) else { return nil }
        let placed = item
        document.updateItems(onPage: page.id, actionName: "区域倒色") { items in
            items.insert(placed, at: 0)
        }
        canvas?.refreshItemViews()
        owlEditNotice = "已生成填充对象（在笔迹下方），可单独撤销/删除，不污染笔迹"
        return nil
    }

    /// E02 笔迹转形状: lasso-caught ink becomes a shape object.
    func owlInkToShape() {
        guard let page = shownPage else { return }
        let strokes = (canvas?.selectedInk() ?? []).flatMap(\.strokes)
        guard !strokes.isEmpty else {
            owlEditNotice = "先用套索选中笔迹，再转形状"
            return
        }
        var contours: [[CGPoint]] = []
        var bounds = CGRect.null
        for stroke in strokes {
            let points = stroke.path.map { $0.location.applying(stroke.transform) }
            guard points.count > 2 else { continue }
            contours.append(points)
            for point in points {
                bounds = bounds.union(CGRect(x: point.x, y: point.y, width: 0.1, height: 0.1))
            }
        }
        guard !contours.isEmpty, bounds.width > 4, bounds.height > 4 else { return }
        var spec = OwlShapeSpec()
        spec.kind = .path
        spec.contours = contours.map { contour in
            contour.map {
                CGPoint(x: ($0.x - bounds.minX) / bounds.width,
                        y: ($0.y - bounds.minY) / bounds.height)
            }
        }
        spec.stroke = Toolbox.shared.pen?.color ?? spec.stroke
        spec.fill = spec.stroke
        spec.fillOpacity = 0.25
        var item = PageItem(content: .shape(spec),
                            center: CGPoint(x: bounds.midX, y: bounds.midY),
                            size: bounds.size)
        guard tagCurrentLayer(&item, onPage: page.id) else { return }
        let placed = item
        document.updateItems(onPage: page.id, actionName: "笔迹转形状") { $0.append(placed) }
        canvas?.select(ItemSelection(pageID: page.id, itemID: placed.id))
        canvas?.refreshItemViews()
        owlEditNotice = "笔迹已转成形状对象（原笔迹保留），可填充、布尔运算"
    }

    /// E02 抽取图片边界: the selected picture's outline (its crop box,
    /// rounded as placed) becomes a shape beside it.
    func owlImageBoundary() {
        guard let selection, let item = selectedItem, item.assetFile != nil else {
            owlEditNotice = "先选中一张图片"
            return
        }
        var spec = OwlShapeSpec()
        spec.kind = .rectangle
        spec.cornerRadius = 8
        spec.stroke = Toolbox.shared.pen?.color ?? spec.stroke
        spec.fill = nil
        var shape = PageItem(content: .shape(spec),
                             center: CGPoint(x: item.center.x + 24, y: item.center.y + 24),
                             size: item.size, rotation: item.rotation)
        guard tagCurrentLayer(&shape, onPage: selection.pageID) else { return }
        let placed = shape
        document.updateItems(onPage: selection.pageID, actionName: "抽取图片边界") { $0.append(placed) }
        canvas?.select(ItemSelection(pageID: selection.pageID, itemID: placed.id))
        canvas?.refreshItemViews()
        owlEditNotice = "已抽取图片边界为形状，可填充或与别的形状布尔运算"
    }

    /// E02 拆可擦线段: the selected shape's outline becomes separate
    /// connector segments, each deletable/erasable on its own.
    func owlSplitShapeToSegments() {
        guard let selection, let item = selectedItem, let spec = item.shape,
              let outline = Self.pageOutline(of: item) else {
            owlEditNotice = "先选中一个形状"
            return
        }
        let contours = OwlShapeSpec.flattenedContours(of: outline)
        var segments: [PageItem] = []
        for contour in contours {
            // Thin dense contours so segments stay grabbable.
            var points: [CGPoint] = []
            for point in contour {
                if let last = points.last, hypot(point.x - last.x, point.y - last.y) < 18 { continue }
                points.append(point)
            }
            guard points.count > 2 else { continue }
            for index in points.indices {
                let from = points[index]
                let to = points[(index + 1) % points.count]
                var line = OwlConnectorSpec()
                line.freeStart = from
                line.freeEnd = to
                line.arrowAtEnd = false
                line.color = spec.stroke
                line.width = max(spec.strokeWidth, 1.5)
                var segment = PageItem(content: .connector(line), center: .zero,
                                       size: CGSize(width: 10, height: 10))
                guard tagCurrentLayer(&segment, onPage: selection.pageID) else { return }
                segments.append(segment)
            }
        }
        guard !segments.isEmpty else { return }
        let made = segments
        document.updateItems(onPage: selection.pageID, actionName: "拆成线段") { items in
            items.removeAll { $0.id == selection.itemID }
            items += made
        }
        canvas?.select(nil)
        canvas?.refreshItemViews()
        owlEditNotice = "已拆成 \(made.count) 条线段，可逐条删除；撤销还原形状"
    }

    /// Swap the selected shape with another in page order, so a boolean
    /// 差集's lower/upper order flips (E02 previewed order).
    func owlSwapShapeOrder(with otherID: UUID) {
        guard let selection else { return }
        document.updateItems(onPage: selection.pageID, actionName: "交换形状次序") { items in
            guard let a = items.firstIndex(where: { $0.id == selection.itemID }),
                  let b = items.firstIndex(where: { $0.id == otherID }) else { return }
            items.swapAt(a, b)
        }
        canvas?.refreshItemViews()
        owlEditNotice = "已交换上下次序，差集方向随之改变"
    }

    /// Boolean result areas for preview, without applying anything.
    func booleanPreviewAreas(with otherID: UUID) -> (union: Int, intersect: Int, subtract: Int)? {
        guard let selection, let page = document.pages.first(where: { $0.id == selection.pageID }),
              let mine = page.items.first(where: { $0.id == selection.itemID }),
              let other = page.items.first(where: { $0.id == otherID }),
              let a = Self.pageOutline(of: mine), let b = Self.pageOutline(of: other)
        else { return nil }
        let myIndex = page.items.firstIndex(where: { $0.id == mine.id }) ?? 0
        let otherIndex = page.items.firstIndex(where: { $0.id == other.id }) ?? 0
        let lower = myIndex < otherIndex ? a : b
        let upper = myIndex < otherIndex ? b : a
        return (Int(abs(OwlShapeSpec.signedArea(of: lower.union(upper))).rounded()),
                Int(abs(OwlShapeSpec.signedArea(of: lower.intersection(upper))).rounded()),
                Int(abs(OwlShapeSpec.signedArea(of: lower.subtracting(upper))).rounded()))
    }

    // MARK: E02 clip tab / through window

    /// Point the selected shape's window at a page (or the previous/next
    /// page for a clip tab), refreshing its preview snapshot.
    func owlSetShapeWindow(kind: String?, pageID: UUID?) {
        guard let selection else { return }
        let pages = document.pages
        let currentIndex = pages.firstIndex(where: { $0.id == selection.pageID }) ?? currentPage
        var target: NotebookPage?
        switch kind {
        case "clipPrev": target = pages.indices.contains(currentIndex - 1) ? pages[currentIndex - 1] : nil
        case "clipNext": target = pages.indices.contains(currentIndex + 1) ? pages[currentIndex + 1] : nil
        case "through": target = pageID.flatMap { id in pages.first(where: { $0.id == id }) }
        default: target = nil
        }
        if kind != nil, target == nil {
            owlEditNotice = kind == "through" ? "先选目标页" : "没有相邻页可作裁切页签"
            return
        }
        let preview = target.map { Self.pagePreviewLines($0, notebook: document.id) } ?? []
        updateSelectedShape { spec in
            if kind != nil { spec.schedule = nil }
            spec.windowKind = kind
            spec.windowPageID = target?.id
            spec.windowPreview = preview
            if kind != "through" { spec.throughWrite = false }
        }
        owlEditNotice = kind == nil ? "已取消窗口，形状恢复普通填充"
            : "窗口已设好，形状内显示目标页内容"
    }

    func owlRefreshShapeWindow() {
        guard let spec = selectedItem?.shape, let targetID = spec.windowPageID,
              let target = document.pages.first(where: { $0.id == targetID }) else {
            owlEditNotice = "窗口目标已丢失，在面板里重新指定或取消窗口"
            return
        }
        let preview = Self.pagePreviewLines(target, notebook: document.id)
        updateSelectedShape { $0.windowPreview = preview }
        owlEditNotice = "窗口预览已刷新"
    }

    /// E07 穿透书写: text written in the window lands on the target page,
    /// never duplicated on this one; a locked/hidden current layer or a
    /// read-only document blocks it with the reason.
    func owlThroughWrite(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let spec = selectedItem?.shape,
              spec.windowKind == "through", let targetID = spec.windowPageID else { return }
        guard spec.throughWrite else {
            owlEditNotice = "穿透书写未开启：先在形状面板打开，写字才会落到目标页"
            return
        }
        guard !document.isReadOnly else {
            owlEditNotice = "文档只读，穿透书写被阻止"
            return
        }
        guard document.writableLayer(on: targetID) != nil else {
            owlEditNotice = "当前图层已锁定或隐藏，穿透书写被阻止；选可写图层再写"
            return
        }
        guard let target = document.pages.first(where: { $0.id == targetID }) else {
            owlEditNotice = "目标页已删除，书写未落下；重新指定目标"
            return
        }
        var box = TextBox(string: trimmed)
        box.fontSize = 17
        var item = PageItem(content: .text(box),
                            center: CGPoint(x: target.size.width / 2, y: target.size.height / 3),
                            size: CGSize(width: 320, height: box.height(width: 320)))
        guard tagCurrentLayer(&item, onPage: targetID) else { return }
        let placed = item
        document.updateItems(onPage: targetID, actionName: "穿透书写") { $0.append(placed) }
        owlRefreshShapeWindow()
        let number = (document.index(of: targetID) ?? 0) + 1
        owlEditNotice = "已写到第 \(number) 页（落笔页），本页没有重复笔迹"
    }

    static func pagePreviewLines(_ page: NotebookPage, notebook: UUID? = nil) -> [String] {
        let layers = notebook.map { OwlLayers.layers(forPage: page, notebook: $0) }
        var lines: [String] = []
        for item in page.items {
            if let layers, OwlLayerLogic.isHidden(tagged: item.raw["layer"]?.stringValue, in: layers) {
                continue
            }
            if let text = item.text?.string.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                lines += text.components(separatedBy: "\n").filter { !$0.isEmpty }
            } else if let table = item.table {
                lines.append(table.typedText.components(separatedBy: "\n").first ?? "表格")
            }
            if lines.count >= 8 { break }
        }
        return Array(lines.prefix(8))
    }
}
