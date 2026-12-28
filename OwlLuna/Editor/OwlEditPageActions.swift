import SwiftUI
import PencilKit
import CoreImage
import Vision
import PhotosUI
import PDFKit

// MARK: - Rendering the pick, and baking picture edits into files

extension EditorSession {
    /// The pick drawn on transparency, at twice page size.
    nonisolated static func owlRender(items: [PageItem], bounds: CGRect, assets: URL, ink: PKDrawing? = nil,
                                      maximumPixels: CGFloat = 2400) -> UIImage? {
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 1, bounds.height > 1 else { return nil }
        let scale = min(2, maximumPixels / max(bounds.width, bounds.height))
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let format = UIGraphicsImageRendererFormat(scale: 1, opaque: false)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            ctx.translateBy(x: -bounds.minX * scale, y: -bounds.minY * scale)
            ctx.scaleBy(x: scale, y: scale)
            // The context already maps page points into this crop. Keep
            // free connector ends, table anchors and centres in page space.
            PageItemRenderer.draw(items, pageSize: bounds.size, assets: assets, in: ctx, size: bounds.size)
            if let ink { ink.image(from: bounds, scale: scale).draw(in: bounds) }
            if items.contains(where: \.isOverInk) {
                PageItemRenderer.draw(items, pageSize: bounds.size, assets: assets, in: ctx, size: bounds.size, overInk: true)
            }
        }
    }

    func owlRenderTargets(_ done: @escaping (UIImage?) -> Void) {
        guard let (_, items) = owlTargets() else { done(nil); return }
        let bounds = items.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
        let assets = document.package.assetsDirectory
        Task.detached(priority: .userInitiated) {
            let image = Self.owlRender(items: items, bounds: bounds, assets: assets)
            await MainActor.run { done(image) }
        }
    }

    static func owlFlipped(_ image: UIImage, horizontal: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat(scale: image.scale, opaque: false)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            let ctx = context.cgContext
            if horizontal {
                ctx.translateBy(x: image.size.width, y: 0)
                ctx.scaleBy(x: -1, y: 1)
            } else {
                ctx.translateBy(x: 0, y: image.size.height)
                ctx.scaleBy(x: 1, y: -1)
            }
            image.draw(at: .zero)
        }
    }

    /// Rewrites a picture item's file through `change`, keeping its place and crop
    /// cleared (the new file already shows what was shown).
    func owlBakeImage(itemID: UUID, actionName: String = String(localized: "编辑图片"),
                      _ change: @escaping (UIImage) -> UIImage?) {
        guard let (pageID, items) = owlTargets(),
              let item = items.first(where: { $0.id == itemID }) ?? selectedItem,
              let file = item.assetFile, !item.owlLocked else { return }
        let url = document.package.assetURL(file)
        let crop = item.crop
        document.perform {
            let baked = await Task.detached(priority: .userInitiated) { () -> Data? in
                guard var image = UIImage(contentsOfFile: url.path(percentEncoded: false)) else { return nil }
                if let crop, let cg = image.cgImage,
                   let cut = cg.cropping(to: PageItemRenderer.pixels(of: crop, width: cg.width, height: cg.height)) {
                    image = UIImage(cgImage: cut, scale: image.scale, orientation: image.imageOrientation)
                }
                guard let changed = change(image) else { return nil }
                return changed.pngData()
            }.value
            guard let baked, let newFile = try? await self.document.package.writeAsset(baked, ext: "png") else {
                self.owlNotice(String(localized: "图片处理失败"))
                return
            }
            self.document.updateItems(onPage: pageID, actionName: actionName) { items in
                guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
                items[index].content = .image(file: newFile)
                items[index].crop = nil
            }
            self.canvas?.refreshItemViews()
        }
    }

    func owlBakeSelectedImage(actionName: String = String(localized: "编辑图片"),
                              _ change: @escaping (UIImage) -> UIImage?) {
        guard let item = selectedItem, item.assetFile != nil else {
            owlNotice(String(localized: "先选中一张图片"))
            return
        }
        owlBakeImage(itemID: item.id, actionName: actionName, change)
    }

    /// Merge to image / group to image / replace with image (ZoomNotes): the pick
    /// becomes one picture where it stood. Group-to-image keeps the group mark.
    func owlMergeTargetsToImage(grouped: Bool = false) {
        guard let (pageID, items) = owlTargets() else { return }
        let bounds = items.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
        let ids = Set(items.filter { !$0.owlLocked }.map(\.id))
        guard !ids.isEmpty else { owlNotice(String(localized: "对象已锁定，先解锁")); return }
        owlRenderTargets { image in
            guard let image, let data = image.pngData() else { return }
            self.document.perform {
                guard let file = try? await self.document.package.writeAsset(data, ext: "png") else { return }
                var picture = PageItem(content: .image(file: file),
                                       center: CGPoint(x: bounds.midX, y: bounds.midY), size: bounds.size)
                if grouped { picture.owlGroupID = UUID() }
                guard self.tagCurrentLayer(&picture, onPage: pageID) else {
                    try? FileManager.default.removeItem(at: self.document.package.assetURL(file))
                    return
                }
                self.document.updateItems(onPage: pageID, actionName: String(localized: "合并为图片")) { items in
                    items.removeAll { ids.contains($0.id) }
                    items.append(picture)
                }
                self.owlReselect(pageID: pageID, ids: [picture.id])
                self.canvas?.refreshItemViews()
            }
        }
    }

    /// Make shadow / extrusion image: the pick's silhouette offset behind itself.
    func owlShadowImage(extrusion: Bool) {
        guard let (pageID, items) = owlTargets() else { return }
        let bounds = items.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
            .insetBy(dx: -24, dy: -24)
        owlRenderTargets { image in
            guard let image else { return }
            let format = UIGraphicsImageRendererFormat(scale: 1, opaque: false)
            let canvas = CGSize(width: image.size.width + 48, height: image.size.height + 48)
            let composed = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
                let ctx = context.cgContext
                let steps = extrusion ? 10 : 1
                for step in stride(from: steps, through: 1, by: -1) {
                    ctx.saveGState()
                    ctx.setShadow(offset: CGSize(width: step * 2, height: step * 2),
                                  blur: extrusion ? 1 : 8,
                                  color: UIColor.black.withAlphaComponent(extrusion ? 0.35 : 0.45).cgColor)
                    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                    image.draw(at: CGPoint(x: 24, y: 24))
                    ctx.endTransparencyLayer()
                    ctx.restoreGState()
                }
                image.draw(at: CGPoint(x: 24, y: 24))
            }
            guard let data = composed.pngData() else { return }
            self.document.perform {
                guard let file = try? await self.document.package.writeAsset(data, ext: "png") else { return }
                var picture = PageItem(content: .image(file: file),
                                       center: CGPoint(x: bounds.midX, y: bounds.midY), size: bounds.size)
                guard self.tagCurrentLayer(&picture, onPage: pageID) else {
                    try? FileManager.default.removeItem(at: self.document.package.assetURL(file))
                    return
                }
                self.document.updateItems(onPage: pageID,
                                          actionName: extrusion ? String(localized: "生成挤出图片") : String(localized: "生成投影图片")) {
                    $0.append(picture)
                }
                self.owlReselect(pageID: pageID, ids: [picture.id])
                self.canvas?.refreshItemViews()
            }
            _ = items
        }
    }

    /// Calculate length: the pick's outlines added up, in page points.
    func owlCalculateLength() {
        guard let (_, items) = owlTargets() else { return }
        let total = items.reduce(CGFloat(0)) { $0 + 2 * ($1.size.width + $1.size.height) }
        let text = String(format: "%.0f pt", total)
        UIPasteboard.general.string = text
        owlNotice(String(localized: "选中对象轮廓总长约 \(text)（已拷到剪贴板）"))
    }

    // MARK: Comment

    /// Adds or edits the comment on the selected object: a bubble text box beside
    /// it (so it shows on the page and in HTML export), tied to the object.
    func owlSetComment(_ text: String) {
        guard let selection = owlSingleTarget, let item = selectedItem else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        document.updateItems(onPage: selection.pageID, actionName: String(localized: "评论")) { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
            items[index].owlComment = trimmed
            items.removeAll { $0.raw["owlCommentFor"]?.uuidValue == selection.itemID }
            guard !trimmed.isEmpty else { return }
            var box = TextBox(string: "💬 " + trimmed)
            box.fontSize = 14
            box.highlight = .yellow
            let width: CGFloat = 220
            var bubble = PageItem(content: .text(box),
                                  center: CGPoint(x: item.center.x + item.size.width / 2 + width / 2 + 12,
                                                  y: item.center.y - item.size.height / 2 + 20),
                                  size: CGSize(width: width, height: box.height(width: width)))
            bubble.raw["owlCommentFor"] = .string(selection.itemID.uuidString)
            bubble.raw["layer"] = items[index].raw["layer"]
            items.append(bubble)
        }
        canvas?.refreshItemViews()
    }

    // MARK: Symbols from the pick

    /// Overwrite symbol: the pick replaces a saved symbol's stored object.
    func owlOverwriteSymbol(_ symbolID: UUID) {
        guard let (_, items) = owlTargets(), items.count == 1,
              let data = try? items[0].json.serialized(pretty: false) else {
            owlNotice(String(localized: "覆盖符号需要只选中一个对象"))
            return
        }
        OwlSymbolSets.overwrite(symbolID: symbolID, itemJSON: String(decoding: data, as: UTF8.self))
        owlNotice(String(localized: "符号已更新"))
    }

    // MARK: Text and table operations

    func owlMergeSelectedText() {
        guard !document.isReadOnly, !document.isSetAside,
              let (pageID, items) = owlTargets(),
              let pageIndex = document.index(of: pageID) else { return }
        let layers = OwlLayers.layers(forPage: document.pages[pageIndex], notebook: document.id)
        let boxes = items.compactMap { item in item.text.map { (item, $0) } }
        guard boxes.count > 1 else { owlNotice(String(localized: "先选中两个以上文字框")); return }
        guard boxes.allSatisfy({ !$0.0.owlLocked && !OwlLayerLogic.isProtected(tagged: $0.0.raw["layer"]?.stringValue, in: layers) }) else {
            owlNotice(String(localized: "选中的文字框包含已锁定或受保护图层项，未合并"))
            return
        }
        let ids = Set(boxes.map { $0.0.id })
        var merged = boxes[0].1
        merged.string = boxes.map { $0.1.string }.joined(separator: "\n")
        let bounds = boxes.map { $0.0.owlBounds }.reduce(CGRect.null) { $0.union($1) }
        var item = boxes[0].0
        item.id = UUID()
        item.content = .text(merged)
        item.center = CGPoint(x: bounds.midX, y: bounds.midY)
        item.size = CGSize(width: bounds.width, height: merged.height(width: bounds.width))
        document.updateItems(onPage: pageID, actionName: String(localized: "合并文字")) { items in
            items.removeAll { ids.contains($0.id) }
            items.append(item)
        }
        owlReselect(pageID: pageID, ids: [item.id])
        canvas?.refreshItemViews()
    }

    /// Writing into cells turns Has text on, so the words show on the page.
    func owlTurnTableTextOn() {
        guard let selection = owlSingleTarget, let item = selectedItem, item.table != nil,
              !OwlTableStyle(item: item).hasText else { return }
        var style = OwlTableStyle(item: item)
        style.hasText = true
        updateSelectedTableStyle(style)
    }

    /// Numbers the pick holds: table cells (Has text on) and text boxes.
    private func owlSelectedNumbers() -> [Double] {
        guard let (_, items) = owlTargets() else { return [] }
        var numbers: [Double] = []
        for item in items {
            if let table = item.table, OwlTableStyle(item: item).hasText {
                numbers += table.cells.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            } else if let box = item.text {
                numbers += box.string.split(whereSeparator: { $0.isWhitespace || $0 == "," })
                    .compactMap { Double($0) }
            }
        }
        return numbers
    }

    func owlSumSelectedNumbers() {
        owlSumNumbersE()
    }

    /// Plot selected numbers: a chart object with axis, labels, palette
    /// and data binding; a pie refuses negative/all-zero data.
    func owlPlotSelectedNumbers(kind: String) {
        owlCreateChart(kind: OwlChartSpec.Kind(rawValue: kind) ?? .bar)
    }

    /// Number table cells: header row untouched; start/layout choices
    /// live in the E03 section of the Edit Menu.
    func owlNumberTableCells(dates: Bool) {
        owlNumberTableE(start: 1, dates: dates, startDate: .now,
                        byColumn: false, calendar: false)
    }

    /// Extract table text: each filled cell becomes a text box over the table.
    func owlExtractTableText() {
        guard let selection = owlSingleTarget, let item = selectedItem, let table = item.table else {
            owlNotice(String(localized: "先选中一张表格"))
            return
        }
        guard OwlTableStyle(item: item).hasText else {
            owlNotice(String(localized: "这张表关了「文字入表」，先在表格面板打开再提取"))
            return
        }
        let cellW = item.size.width / CGFloat(table.cols)
        let cellH = item.size.height / CGFloat(table.rows)
        var boxes: [PageItem] = []
        for row in 0..<table.rows {
            for col in 0..<table.cols {
                let text = table.cell(row: row, col: col)
                guard !text.isEmpty else { continue }
                var box = TextBox(string: text)
                box.fontSize = 14
                var placed = PageItem(content: .text(box),
                                      center: CGPoint(x: item.center.x - item.size.width / 2 + cellW * (CGFloat(col) + 0.5),
                                                      y: item.center.y - item.size.height / 2 + cellH * (CGFloat(row) + 0.5)),
                                      size: CGSize(width: cellW, height: box.height(width: cellW)))
                tagCurrentLayer(&placed)
                boxes.append(placed)
            }
        }
        guard !boxes.isEmpty else { owlNotice(String(localized: "表格里没有文字")); return }
        document.updateItems(onPage: selection.pageID, actionName: String(localized: "提取表格文字")) { $0 += boxes }
        owlReselect(pageID: selection.pageID, ids: Set(boxes.map(\.id)))
        canvas?.refreshItemViews()
    }

    /// Insert table text: text boxes overlapping the selected table move into its cells.
    func owlInsertTableText() {
        guard let (pageID, items) = owlTargets(),
              let tableItem = items.first(where: { $0.table != nil }),
              var table = tableItem.table,
              let page = document.pages.first(where: { $0.id == pageID }) else {
            owlNotice(String(localized: "先选中表格和要放入的文字"))
            return
        }
        let cellW = tableItem.size.width / CGFloat(table.cols)
        let cellH = tableItem.size.height / CGFloat(table.rows)
        var consumed: Set<UUID> = []
        for item in page.items where item.id != tableItem.id {
            guard let box = item.text, tableItem.owlBounds.contains(item.center) else { continue }
            let col = min(max(Int((item.center.x - (tableItem.center.x - tableItem.size.width / 2)) / cellW), 0), table.cols - 1)
            let row = min(max(Int((item.center.y - (tableItem.center.y - tableItem.size.height / 2)) / cellH), 0), table.rows - 1)
            let existing = table.cell(row: row, col: col)
            table.setCell(row: row, col: col, existing.isEmpty ? box.string : existing + "\n" + box.string)
            consumed.insert(item.id)
        }
        guard !consumed.isEmpty else { owlNotice(String(localized: "表格上没有重叠的文字框")); return }
        owlTurnTableTextOn()
        let filled = table
        document.updateItems(onPage: pageID, actionName: String(localized: "文字入表")) { items in
            items.removeAll { consumed.contains($0.id) }
            if let index = items.firstIndex(where: { $0.id == tableItem.id }) {
                items[index].content = .table(filled)
            }
        }
        owlReselect(pageID: pageID, ids: [tableItem.id])
        canvas?.refreshItemViews()
    }

    // MARK: Style: use style of selected / apply style to selected

    /// Use style of selected: the pen in hand takes the selected text's colour
    /// and a width from its type size (ZoomNotes Style).
    func owlUseStyleOfSelected() {
        guard let item = selectedItem, let box = item.text else {
            owlNotice(String(localized: "选中文字框后可取它的样式到当前笔"))
            return
        }
        let toolbox = Toolbox.shared
        guard let pen = toolbox.pen else {
            owlNotice(String(localized: "先拿起一支笔"))
            return
        }
        let rgb: (CGFloat, CGFloat, CGFloat) = switch box.tint {
        case .ink: (0.11, 0.13, 0.19)
        case .slate: (0.43, 0.45, 0.49)
        case .brown: (0.48, 0.32, 0.19)
        case .tomato: (0.85, 0.25, 0.18)
        case .orange: (0.85, 0.42, 0.08)
        case .mustard: (0.66, 0.48, 0.04)
        case .moss: (0.30, 0.55, 0.30)
        case .teal: (0.08, 0.48, 0.47)
        case .cobalt: (0.15, 0.35, 0.85)
        case .sky: (0.18, 0.50, 0.72)
        case .plum: (0.50, 0.25, 0.55)
        case .pink: (0.76, 0.26, 0.49)
        }
        let colour = UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        toolbox.changePen(pen.id) { preset in
            preset.setTint(ToolPreset.bytes(of: colour))
            preset.width = min(max(Double(box.fontSize) / 6, 0.5), 24)
        }
        owlNotice(String(localized: "当前笔已取用选中文字的样式"))
    }

    /// Apply style to selected: the pen's colour (nearest text tint) and width
    /// land on the selected text / table line colour.
    func owlApplyStyleToSelected() {
        guard let pen = Toolbox.shared.pen else {
            owlNotice(String(localized: "先拿起一支笔"))
            return
        }
        let colour = ToolPreset.uiColor(pen.tint)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        colour.getRed(&r, green: &g, blue: &b, alpha: &a)
        let tints: [(TextBox.Tint, (CGFloat, CGFloat, CGFloat))] = [
            (.ink, (0.11, 0.13, 0.19)), (.slate, (0.43, 0.45, 0.49)),
            (.brown, (0.48, 0.32, 0.19)), (.tomato, (0.85, 0.25, 0.18)),
            (.orange, (0.85, 0.42, 0.08)), (.mustard, (0.66, 0.48, 0.04)),
            (.moss, (0.30, 0.55, 0.30)), (.teal, (0.08, 0.48, 0.47)),
            (.cobalt, (0.15, 0.35, 0.85)), (.sky, (0.18, 0.50, 0.72)),
            (.plum, (0.50, 0.25, 0.55)), (.pink, (0.76, 0.26, 0.49)),
        ]
        let nearest = tints.min {
            pow($0.1.0 - r, 2) + pow($0.1.1 - g, 2) + pow($0.1.2 - b, 2)
                < pow($1.1.0 - r, 2) + pow($1.1.1 - g, 2) + pow($1.1.2 - b, 2)
        }?.0 ?? .ink
        owlMutateTargets(String(localized: "应用当前样式")) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                if case .text(var box) = items[index].content {
                    box.tint = nearest
                    box.fontSize = min(max(CGFloat(pen.width) * 6, TextBox.fontSizes.lowerBound),
                                       TextBox.fontSizes.upperBound)
                    items[index].content = .text(box)
                    items[index] = items[index].fittedToText()
                } else if items[index].table != nil {
                    items[index].raw["owlTableLine"] = .string(String(format: "%08X", pen.tint))
                }
            }
        }
    }

    // MARK: Page operations

    /// Clear page: everything not locked (directly or by layer) goes.
    func owlClearPage() {
        guard let page = shownPage, !document.isReadOnly else { return }
        // Never schedule a destructive edit after loading: the user could
        // switch pages or start writing between the request and completion.
        guard let ink = document.loadedInk(page.id) else {
            owlNotice(String(localized: "墨迹仍在加载，请稍后重试"))
            return
        }
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let map = OwlLayers.inkLayerMap(of: page)
        let allowed = PageItem.owlPageEditIDs(page.items, layers: layers)
        let kept = ink.strokes.filter {
            OwlLayerLogic.resolve(tagged: map[OwlLayers.strokeKey($0)], in: layers)?.acceptsPageEdits != true
        }
        let remaining = page.items.filter { !allowed.contains($0.id) }
        guard !allowed.isEmpty || kept.count < ink.strokes.count else {
            owlNotice(String(localized: "本页没有可清除的内容"))
            return
        }
        owlClearMulti()
        canvas?.select(nil)
        canvas?.clearInkSelection()
        guard document.updateLasso(
            ink: kept.count == ink.strokes.count ? [:] : [page.id: PKDrawing(strokes: kept)],
            items: allowed.isEmpty ? [:] : [page.id: remaining],
            actionName: String(localized: "清空本页")
        ) else { return }
        canvas?.refreshItemViews()
        owlNotice(kept.isEmpty && remaining.isEmpty
            ? String(localized: "本页已清空（对象与墨迹，可撤销）")
            : String(localized: "已清除可编辑内容，其余内容保留"))
    }

    func owlResetHidden() {
        guard let page = shownPage, !document.isReadOnly else { return }
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let current = OwlLayers.currentID(notebook: document.id, layers: layers, page: page)
        guard layers.contains(where: { $0.id == current && $0.acceptsPageEdits }) else {
            owlNotice(String(localized: "请先选中可见、未锁定的普通图层"))
            return
        }
        let ids = PageItem.owlPageEditIDs(page.items, layers: layers, hiddenOnly: true)
        guard !ids.isEmpty else {
            owlNotice(String(localized: "本页没有可恢复的隐藏对象"))
            return
        }
        document.updateItems(onPage: page.id, actionName: String(localized: "恢复隐藏对象")) { items in
            for index in items.indices where ids.contains(items[index].id) {
                items[index].raw["layer"] = .string(current.uuidString)
            }
        }
        canvas?.refreshItemViews()
        owlNotice(String(localized: "已恢复 \(ids.count) 个隐藏对象"))
    }

    /// Copy properties to pages: this page's paper lands on every template page.
    func owlCopyPagePropertiesToAll() {
        guard let page = shownPage, let template = page.template else {
            owlNotice(String(localized: "当前页不是模板页，无法复制页面属性"))
            return
        }
        guard !document.isReadOnly, !page.isBoard else { return }
        document.undoManager.beginUndoGrouping()
        defer { document.undoManager.endUndoGrouping() }
        for target in document.pages where target.id != page.id && !target.isBoard && target.template != nil {
            document.setPaper(template: template, color: page.paperColor, forPage: target.id)
            document.setPageSize(page.size, forPage: target.id)
            for key in NotebookDocument.owlStyleKeys {
                document.setPageStyleValue(page.extra[key], key: key, forPage: target.id)
            }
        }
        owlNotice(String(localized: "页面属性已复制到全部模板页"))
    }

    private func transferableSelection() -> (Int, [PageItem])? {
        guard !document.isReadOnly, inkSelectionCount == 0,
              let (id, items) = owlTargets(), let index = document.index(of: id) else {
            owlNotice("迁移需要同页的页面对象。请先筛选对象，笔迹和原选区已保留")
            return nil
        }
        let page = document.pages[index]
        guard let (_, moving) = owlTransferTargets(), moving.count >= items.count else {
            owlNotice("包含受保护的关联对象，未迁移")
            return nil
        }
        guard !moving.contains(where: { if case .subpage = $0.content { return true }; return false }) else {
            owlNotice("请在页面栏调整子页层级，以免出现循环引用")
            return nil
        }
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        guard moving.allSatisfy({ !$0.owlLocked && !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers) }) else {
            owlNotice("选区或关联对象已锁定，未迁移")
            return nil
        }
        return (index, moving)
    }

    func owlMigrateTargets(toPage pageID: UUID) {
        guard let (source, moving) = transferableSelection(),
              let destination = document.index(of: pageID), source != destination else { return }
        let page = document.pages[source]
        let ids = Set(moving.map(\.id))
        let target = document.pages[destination].items
        let layers = OwlLayers.layers(forPage: document.pages[destination], notebook: document.id)
        guard moving.allSatisfy({ !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers) }) else {
            owlNotice("目标页的对应图层不可写，未迁移")
            return
        }
        guard target.allSatisfy({ !ids.contains($0.id) }) else { owlNotice("目标页已包含相同对象，未迁移"); return }
        guard document.updateLasso(ink: [:], items: [
            page.id: page.items.filter { !ids.contains($0.id) }, pageID: target + moving
        ], actionName: "迁移到另一页") else { owlNotice("页面已变化，未迁移"); return }
        canvas?.clearInkSelection()
        owlClearMulti()
        canvas?.select(nil)
        go(to: destination)
        canvas?.refreshItemViews()
    }

    /// Import other pages: another page's objects copy onto this (board) page.
    func owlImportPageItems(fromPage pageID: UUID) {
        guard let page = shownPage, let source = document.pages.first(where: { $0.id == pageID }) else { return }
        let copies = source.items.map { item -> PageItem in
            var item = item
            item.id = UUID()
            item.center = CGPoint(x: item.center.x + 40, y: item.center.y + 40)
            return item
        }
        guard !copies.isEmpty else { owlNotice(String(localized: "那一页没有对象")); return }
        document.updateItems(onPage: page.id, actionName: String(localized: "导入其他页内容")) { $0 += copies }
        owlReselect(pageID: page.id, ids: Set(copies.map(\.id)))
        canvas?.refreshItemViews()
    }

    /// Create page / bookmark / heading index: a column of links on this page.
    func owlCreateIndex(kind: String) {
        guard let page = shownPage, !document.isReadOnly else { return }
        var entries: [(String, UUID)] = []
        switch kind {
        case "bookmark":
            for (index, target) in document.pages.enumerated() where target.bookmark != nil {
                entries.append((target.bookmarkTitle(number: index + 1), target.id))
            }
        case "heading":
            for target in document.pages {
                for item in target.items where item.text?.isBold == true {
                    if let text = item.text?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                       !text.isEmpty {
                        entries.append((String(text.prefix(40)), target.id))
                    }
                }
            }
        default:
            entries = document.pages.enumerated().map { (String(localized: "第 \($0.offset + 1) 页"), $0.element.id) }
        }
        guard !entries.isEmpty else {
            owlNotice(String(localized: "没有可生成索引的内容"))
            return
        }
        let centre = canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2)
        var links: [PageItem] = []
        for (index, entry) in entries.prefix(60).enumerated() {
            var link = PageItem(content: .link(PageLink(target: entry.1, label: entry.0)),
                                center: CGPoint(x: centre.x, y: centre.y + CGFloat(index) * 44),
                                size: CGSize(width: 260, height: 36))
            guard tagCurrentLayer(&link, onPage: page.id) else { return }
            links.append(link)
        }
        document.updateItems(onPage: page.id, actionName: String(localized: "生成索引")) { $0 += links }
        owlReselect(pageID: page.id, ids: Set(links.map(\.id)))
        canvas?.refreshItemViews()
    }

    /// Add tabbed pages: a sub-page preview, the tabbed page of this app.
    func owlAddTabbedPage() {
        addSubpage(title: String(localized: "标签页"))
    }

    /// Goto date: the planner page for today, when the notebook has one.
    func owlGoToToday() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: .now)
        if let index = document.pages.firstIndex(where: { $0.day == today }) {
            go(to: index)
        } else {
            owlNotice(String(localized: "本笔记本没有今天的日期页"))
        }
    }

    // MARK: Ink-level page operations

    /// Highlight to back: marker strokes go behind the rest of this page's ink.
    func owlHighlightToBack() {
        guard let page = shownPage else { return }
        document.perform {
            let ink = await self.document.ink(page.id)
            let markers = ink.strokes.filter { $0.ink.inkType == .marker }
            guard !markers.isEmpty, markers.count < ink.strokes.count else {
                self.owlNotice(String(localized: "本页没有荧光笔笔迹"))
                return
            }
            let rest = ink.strokes.filter { $0.ink.inkType != .marker }
            _ = self.document.updateInk([page.id: PKDrawing(strokes: markers + rest)],
                                        actionName: String(localized: "荧光笔置底"))
            self.owlNotice(String(localized: "荧光笔已移到最底层"))
        }
    }

    /// Reset pencil ink pressure: pencil strokes redrawn at even force.
    func owlResetPencilPressure() {
        guard let page = shownPage else { return }
        document.perform {
            let ink = await self.document.ink(page.id)
            var changed = false
            let strokes = ink.strokes.map { stroke -> PKStroke in
                guard stroke.ink.inkType == .pencil else { return stroke }
                changed = true
                let points = stroke.path.map { point in
                    PKStrokePoint(location: point.location, timeOffset: point.timeOffset,
                                  size: point.size, opacity: point.opacity, force: 1,
                                  azimuth: point.azimuth, altitude: point.altitude)
                }
                return PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: points, creationDate: .now),
                                transform: stroke.transform, mask: stroke.mask, randomSeed: stroke.randomSeed)
            }
            guard changed else {
                self.owlNotice(String(localized: "本页没有铅笔笔迹"))
                return
            }
            _ = self.document.updateInk([page.id: PKDrawing(strokes: strokes)],
                                        actionName: String(localized: "重置铅笔压感"))
            self.owlNotice(String(localized: "铅笔压感已重置"))
        }
    }

    // MARK: Picture operations (ZoomNotes Image class)

    func owlSetOpacity(_ opacity: Double) {
        guard opacity.isFinite else { return }
        guard inkSelectionCount == 0, owlTargets() != nil else {
            owlNotice("对象透明度只适用于页面对象，请先筛选对象")
            return
        }
        owlMutateTargets("透明度") { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                items[index].owlOpacity = opacity
            }
        }
    }

    /// Trim edges: transparent borders come off the picture file.
    func owlTrimImageEdges() {
        owlBakeSelectedImage(actionName: String(localized: "裁掉透明边")) { image in
            guard let cg = image.cgImage else { return nil }
            let width = cg.width, height = cg.height
            guard width > 2, height > 2,
                  let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
            let bytesPerRow = cg.bytesPerRow
            let bytesPerPixel = max(cg.bitsPerPixel / 8, 1)
            let alphaOffset = cg.alphaInfo == .premultipliedFirst || cg.alphaInfo == .first ? 0 : bytesPerPixel - 1
            func opaque(_ x: Int, _ y: Int) -> Bool {
                bytes[y * bytesPerRow + x * bytesPerPixel + alphaOffset] > 8
            }
            var minX = width, minY = height, maxX = -1, maxY = -1
            for y in 0..<height {
                for x in 0..<width where opaque(x, y) {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            guard maxX >= minX, maxY >= minY,
                  let cut = cg.cropping(to: CGRect(x: minX, y: minY,
                                                    width: maxX - minX + 1, height: maxY - minY + 1))
            else { return nil }
            return UIImage(cgImage: cut, scale: image.scale, orientation: image.imageOrientation)
        }
    }

    /// Reduce image resolution / compress: the file shrinks to fit its place.
    func owlReduceImageResolution(compressOnly: Bool = false) {
        guard let item = selectedItem, item.assetFile != nil else {
            owlNotice(String(localized: "先选中一张图片"))
            return
        }
        let longest = compressOnly ? CGFloat.greatestFiniteMagnitude : max(item.size.width, item.size.height) * 2
        owlBakeImage(itemID: item.id,
                     actionName: compressOnly ? String(localized: "压缩图片") : String(localized: "降低图片分辨率")) { image in
            let scale = min(1, longest / max(image.size.width, image.size.height))
            guard scale < 1 else { return image }
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat(scale: 1, opaque: false)
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }

    /// Compress images: every picture in the notebook re-encoded smaller.
    func owlCompressAllImages() {
        var files: Set<String> = []
        for page in document.pages {
            for item in page.items {
                if let file = item.assetFile, !item.isLocalVideo { files.insert(file) }
            }
        }
        guard !files.isEmpty else { owlNotice(String(localized: "笔记本里没有图片")); return }
        let assets = document.package.assetsDirectory
        document.perform {
            var saved = 0
            for file in files {
                let url = assets.appending(path: file)
                guard let image = UIImage(contentsOfFile: url.path(percentEncoded: false)),
                      let jpeg = image.jpegData(compressionQuality: 0.72) else { continue }
                let before = (try? Data(contentsOf: url).count) ?? 0
                if jpeg.count < before, (try? jpeg.write(to: url, options: .atomic)) != nil {
                    saved += before - jpeg.count
                }
            }
            self.canvas?.refreshItemViews()
            self.owlNotice(String(localized: "图片已压缩，省下 \(ByteCountFormatter.string(fromByteCount: Int64(saved), countStyle: .file))"))
        }
    }

    /// Recognise text (OCR) on the selected picture: words land as a text box.
    func owlRecogniseImageText() {
        guard let item = selectedItem, let file = item.assetFile else {
            owlNotice(String(localized: "先选中一张图片"))
            return
        }
        let url = document.package.assetURL(file)
        document.perform {
            let text = await Task.detached(priority: .userInitiated) { () -> String? in
                guard let image = UIImage(contentsOfFile: url.path(percentEncoded: false)),
                      let cg = image.cgImage else { return nil }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["zh-Hans", "en-US"]
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                try? handler.perform([request])
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                return lines.isEmpty ? nil : lines.joined(separator: "\n")
            }.value
            guard let text else {
                self.owlNotice(String(localized: "图片里没认出文字"))
                return
            }
            UIPasteboard.general.string = text
            var box = TextBox(string: text)
            box.fontSize = 15
            self.addItem(.text(box), size: CGSize(width: 300, height: box.height(width: 300)),
                         actionName: String(localized: "识别图片文字"))
            self.owlNotice(String(localized: "已识别文字并放上页面（也拷到了剪贴板）"))
        }
    }

    /// Create / clear page background image: the page's objects flatten into one
    /// picture at the back, or that picture comes off again.
    func owlPageBackgroundImage(create: Bool) {
        guard let page = shownPage, !document.isReadOnly else { return }
        if !create {
            document.updateItems(onPage: page.id, actionName: String(localized: "清除页面背景图")) { items in
                items.removeAll { $0.raw["owlPageBackground"]?.boolValue == true }
            }
            canvas?.refreshItemViews()
            return
        }
        let definitions = OwlLayers.layers(forPage: page, notebook: document.id)
        let items = page.items.filter { !$0.owlLocked && !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: definitions) }
        guard !items.isEmpty else { owlNotice(String(localized: "本页没有可压平的对象")); return }
        let bounds = CGRect(origin: .zero, size: page.size)
        let assets = document.package.assetsDirectory
        Task.detached(priority: .userInitiated) {
            let image = Self.owlRender(items: items, bounds: bounds, assets: assets)
            await MainActor.run {
                guard let image, let data = image.pngData() else { return }
                self.document.perform {
                    guard let file = try? await self.document.package.writeAsset(data, ext: "png") else { return }
                    var background = PageItem(content: .image(file: file),
                                              center: CGPoint(x: bounds.midX, y: bounds.midY), size: bounds.size)
                    background.raw["owlPageBackground"] = .bool(true)
                    background.owlLocked = true
                    let ids = Set(items.map(\.id))
                    self.document.updateItems(onPage: page.id, actionName: String(localized: "生成页面背景图")) { items in
                        items.removeAll { ids.contains($0.id) }
                        items.insert(background, at: 0)
                    }
                    self.owlClearMulti()
                    self.canvas?.select(nil)
                    self.canvas?.refreshItemViews()
                }
            }
        }
    }

    /// Update web image: a picture that came from the web reloads from its address.
    func owlUpdateWebImage() {
        guard let item = selectedItem, item.assetFile != nil,
              let source = item.raw["owlWebSource"]?.stringValue,
              let url = URL(string: source) else {
            owlNotice(String(localized: "这张图片没有记录网络来源"))
            return
        }
        document.perform {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data) else {
                self.owlNotice(String(localized: "网络图片更新失败"))
                return
            }
            self.owlBakeImage(itemID: item.id, actionName: String(localized: "更新网络图片")) { _ in image }
        }
    }

    /// Correct scan / distort image: four corners, perspective straightened.
    func owlPerspectiveCorrect(corners: [CGPoint]) {
        guard corners.count == 4 else { return }
        owlBakeSelectedImage(actionName: String(localized: "扫描校正")) { image in
            guard let ci = CIImage(image: image) else { return nil }
            let extent = ci.extent
            func point(_ unit: CGPoint) -> CIVector {
                CIVector(x: unit.x * extent.width, y: (1 - unit.y) * extent.height)
            }
            let filter = CIFilter(name: "CIPerspectiveCorrection", parameters: [
                kCIInputImageKey: ci,
                "inputTopLeft": point(corners[0]),
                "inputTopRight": point(corners[1]),
                "inputBottomRight": point(corners[2]),
                "inputBottomLeft": point(corners[3]),
            ])
            guard let output = filter?.outputImage,
                  let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
            return UIImage(cgImage: cg)
        }
    }
}
