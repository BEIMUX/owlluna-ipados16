import SwiftUI
import PencilKit
import UIKit

/// E03–E08 completion logic: charts bound to table cells, multi-object
/// symbol packs and clip history, true multi-page sub-documents, link
/// extras (region/bookmark/date/backlink/repair), and directory / grid /
/// relation-network generation. Everything lands as ordinary page objects
/// or pages in undoable steps, in the current UI style.

// MARK: - E03 charts

enum OwlChartArt {
    static let palettes: [[UIColor]] = [
        [.systemBlue, .systemOrange, .systemGreen, .systemPink, .systemPurple, .systemTeal, .systemRed, .systemYellow],
        [.systemIndigo, .systemMint, .systemBrown, .systemCyan, .magenta, .systemGray, .systemBlue, .systemOrange],
        [UIColor(red: 0.85, green: 0.31, blue: 0.19, alpha: 1), UIColor(red: 0.91, green: 0.53, blue: 0.17, alpha: 1),
         UIColor(red: 0.91, green: 0.69, blue: 0.14, alpha: 1), UIColor(red: 0.36, green: 0.55, blue: 0.35, alpha: 1),
         UIColor(red: 0.18, green: 0.64, blue: 0.60, alpha: 1), UIColor(red: 0.17, green: 0.36, blue: 0.91, alpha: 1),
         UIColor(red: 0.56, green: 0.27, blue: 0.68, alpha: 1), UIColor(red: 0.94, green: 0.50, blue: 0.66, alpha: 1)],
    ]
    static let paletteNames = ["明亮", "沉稳", "手帐"]

    static func image(_ spec: OwlChartSpec, size: CGSize = CGSize(width: 440, height: 320)) -> UIImage {
        let colours = palettes[min(max(spec.palette, 0), palettes.count - 1)]
        let ink = UIColor(red: 0.11, green: 0.13, blue: 0.19, alpha: 1)
        let format = UIGraphicsImageRendererFormat(scale: 2, opaque: false)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.95).cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            var top: CGFloat = 14
            if !spec.title.isEmpty {
                let text = NSAttributedString(string: spec.title, attributes: [
                    .font: UIFont.systemFont(ofSize: 17, weight: .semibold), .foregroundColor: ink])
                text.draw(at: CGPoint(x: (size.width - text.size().width) / 2, y: top))
                top += 28
            }
            let plot = CGRect(x: 48, y: top + 8, width: size.width - 72,
                              height: size.height - top - 64)
            let values = spec.values
            guard !values.isEmpty else { return }
            func label(_ text: String, at point: CGPoint, size fontSize: CGFloat = 12,
                       weight: UIFont.Weight = .regular) {
                let string = NSAttributedString(string: text, attributes: [
                    .font: UIFont.systemFont(ofSize: fontSize, weight: weight),
                    .foregroundColor: ink])
                string.draw(at: CGPoint(x: point.x - string.size().width / 2, y: point.y))
            }
            switch spec.kind {
            case .pie:
                let total = max(values.reduce(0, +), 0.0001)
                var start = -CGFloat.pi / 2
                let centre = CGPoint(x: size.width / 2, y: top + (size.height - top) / 2)
                let radius = min(size.width, size.height - top) / 2 - 34
                for (index, value) in values.enumerated() {
                    let sweep = CGFloat(value / total) * 2 * .pi
                    ctx.setFillColor(colours[index % colours.count].cgColor)
                    ctx.move(to: centre)
                    ctx.addArc(center: centre, radius: radius, startAngle: start,
                               endAngle: start + sweep, clockwise: false)
                    ctx.closePath()
                    ctx.fillPath()
                    let mid = start + sweep / 2
                    let at = CGPoint(x: centre.x + cos(mid) * radius * 0.68,
                                     y: centre.y + sin(mid) * radius * 0.68)
                    var parts: [String] = []
                    if spec.showLabels, index < spec.labels.count { parts.append(spec.labels[index]) }
                    if spec.showPercent {
                        parts.append(String(format: "%.0f%%", value / total * 100))
                    } else if spec.showValues {
                        parts.append(OwlNumberReading.formatted(value))
                    }
                    if !parts.isEmpty {
                        label(parts.joined(separator: " "), at: at, size: 13, weight: .semibold)
                    }
                    start += sweep
                }
            case .bar, .line:
                let peak = max(values.map(abs).max() ?? 1, 0.0001)
                let floor = min(values.min() ?? 0, 0)
                let span = max(peak - floor, 0.0001)
                func y(for value: Double) -> CGFloat {
                    plot.maxY - plot.height * CGFloat((value - floor) / span)
                }
                // Axis, zero line, tick labels.
                ctx.setStrokeColor(ink.withAlphaComponent(0.45).cgColor)
                ctx.setLineWidth(1)
                ctx.stroke(plot)
                ctx.setStrokeColor(ink.withAlphaComponent(0.7).cgColor)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: plot.minX, y: y(for: 0)))
                ctx.addLine(to: CGPoint(x: plot.maxX, y: y(for: 0)))
                ctx.strokePath()
                for tick in [floor, (floor + peak) / 2, peak] {
                    label(OwlNumberReading.formatted(tick),
                          at: CGPoint(x: plot.minX - 20, y: y(for: tick) - 7), size: 11)
                }
                if !spec.axisTitle.isEmpty {
                    label(spec.axisTitle, at: CGPoint(x: size.width / 2, y: size.height - 22), size: 12)
                }
                let slot = plot.width / CGFloat(values.count)
                if spec.kind == .bar {
                    for (index, value) in values.enumerated() {
                        let topY = min(y(for: value), y(for: 0))
                        let height = abs(y(for: value) - y(for: 0))
                        ctx.setFillColor(colours[index % colours.count].cgColor)
                        ctx.fill(CGRect(x: plot.minX + slot * CGFloat(index) + 4, y: topY,
                                        width: max(slot - 8, 2), height: max(height, 1)))
                        if spec.showValues {
                            label(OwlNumberReading.formatted(value),
                                  at: CGPoint(x: plot.minX + slot * (CGFloat(index) + 0.5),
                                              y: value >= 0 ? topY - 18 : topY + height + 4), size: 12)
                        }
                        if spec.showLabels, index < spec.labels.count {
                            label(spec.labels[index],
                                  at: CGPoint(x: plot.minX + slot * (CGFloat(index) + 0.5),
                                              y: plot.maxY + 6), size: 12)
                        }
                    }
                } else {
                    ctx.setStrokeColor(colours[0].cgColor)
                    ctx.setLineWidth(2.5)
                    ctx.beginPath()
                    for (index, value) in values.enumerated() {
                        let x = values.count > 1
                            ? plot.minX + plot.width * CGFloat(index) / CGFloat(values.count - 1)
                            : plot.midX
                        let point = CGPoint(x: x, y: y(for: value))
                        if index == 0 { ctx.move(to: point) } else { ctx.addLine(to: point) }
                    }
                    ctx.strokePath()
                    for (index, value) in values.enumerated() {
                        let x = values.count > 1
                            ? plot.minX + plot.width * CGFloat(index) / CGFloat(values.count - 1)
                            : plot.midX
                        ctx.setFillColor(colours[index % colours.count].cgColor)
                        ctx.fillEllipse(in: CGRect(x: x - 4, y: y(for: value) - 4, width: 8, height: 8))
                        if spec.showValues {
                            label(OwlNumberReading.formatted(value),
                                  at: CGPoint(x: x, y: y(for: value) - 20), size: 12)
                        }
                        if spec.showLabels, index < spec.labels.count {
                            label(spec.labels[index], at: CGPoint(x: x, y: plot.maxY + 6), size: 12)
                        }
                    }
                }
            }
        }
    }
}

extension EditorSession {
    /// Numbers the pick holds, with empties/illegals reported (E03).
    func owlNumberReading() -> OwlNumberReading.Result {
        guard let (_, items) = owlTargets() else { return OwlNumberReading.Result() }
        var result = OwlNumberReading.Result()
        for item in items {
            if let table = item.table {
                let read = OwlNumberReading.read(table: table)
                result.values += read.values
                result.labels += read.labels
                result.emptyCount += read.emptyCount
                result.illegal += read.illegal
                result.cellIDs += read.cellIDs
            } else if let box = item.text {
                let read = OwlNumberReading.read(text: box.string)
                result.values += read.values
                result.labels += read.labels
                result.illegal += read.illegal
            }
        }
        return result
    }

    func owlSumNumbersE() {
        let read = owlNumberReading()
        guard !read.values.isEmpty else {
            owlEditNotice = "选中的内容里没有数字" + (read.report.isEmpty ? "" : "（\(read.report)）")
            return
        }
        let sum = read.values.reduce(0, +)
        let text = OwlNumberReading.formatted(sum)
        UIPasteboard.general.string = text
        owlEditNotice = "\(read.values.count) 个数字之和 \(text)（已拷到剪贴板）"
            + (read.report.isEmpty ? "" : "；\(read.report)")
    }

    /// Create a chart object from the pick; bound to the table's cells
    /// when the pick is one table, so later edits mark it 数据已变化.
    func owlCreateChart(kind: OwlChartSpec.Kind, title: String = "", palette: Int = 0,
                        bind: Bool = true) {
        let read = owlNumberReading()
        var spec = OwlChartSpec(kind: kind)
        spec.values = read.values
        spec.labels = read.labels
        spec.title = title
        spec.palette = palette
        spec.snapshot = read.values
        if bind, let (_, items) = owlTargets(), items.count == 1,
           let tableItem = items.first, tableItem.table != nil, !read.cellIDs.isEmpty {
            spec.sourceTableID = tableItem.id
            spec.sourceCellIDs = read.cellIDs
        }
        if let refusal = spec.refusal {
            owlEditNotice = refusal + (read.report.isEmpty ? "" : "；\(read.report)")
            return
        }
        guard let page = shownPage else { return }
        let image = OwlChartArt.image(spec)
        let chartSpec = spec
        let report = read.report
        document.perform {
            guard let data = image.pngData(),
                  let file = try? await self.document.package.writeAsset(data, ext: "png")
            else { return }
            var item = PageItem(content: .image(file: file),
                                center: self.canvas?.visibleCenter(ofPage: self.currentPage)
                                    ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2),
                                size: CGSize(width: 440, height: 320))
            item.owlChart = chartSpec
            self.tagCurrentLayer(&item)
            let placed = item
            self.document.updateItems(onPage: page.id, actionName: "创建图表") { $0.append(placed) }
            self.canvas?.select(ItemSelection(pageID: page.id, itemID: placed.id))
            self.canvas?.refreshItemViews()
            self.owlEditNotice = "\(chartSpec.kind.title)已创建"
                + (chartSpec.sourceTableID != nil ? "，已绑定表格数据" : "（快照）")
                + (report.isEmpty ? "" : "；\(report)")
        }
    }

    /// Re-render the selected chart with new parameters, keeping its
    /// binding and the style the user already set.
    func owlUpdateSelectedChart(_ change: (inout OwlChartSpec) -> Void,
                                refreshData: Bool = false) {
        guard let selection, let item = selectedItem, var spec = item.owlChart else {
            owlEditNotice = "先选中一个图表"
            return
        }
        if refreshData, let sourceID = spec.sourceTableID,
           let page = document.pages.first(where: { $0.id == selection.pageID }),
           let table = page.items.first(where: { $0.id == sourceID })?.table {
            var values: [Double] = []
            for id in spec.sourceCellIDs {
                guard let pos = table.position(ofCellID: id),
                      let value = OwlNumberReading.parse(table.cell(row: pos.row, col: pos.col))
                else {
                    owlEditNotice = "源单元格已删或改成非数字，保留快照；可解除绑定"
                    return
                }
                values.append(value)
            }
            spec.values = values
            spec.snapshot = values
        }
        change(&spec)
        if let refusal = spec.refusal {
            owlEditNotice = refusal + "，图表保持原样"
            return
        }
        let image = OwlChartArt.image(spec)
        let newSpec = spec
        document.perform {
            guard let data = image.pngData(),
                  let file = try? await self.document.package.writeAsset(data, ext: "png")
            else { return }
            self.document.updateItems(onPage: selection.pageID, actionName: "编辑图表") { items in
                guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
                items[index].content = .image(file: file)
                items[index].owlChart = newSpec
                items[index].owlChartStale = false
            }
            self.canvas?.refreshItemViews()
            self.owlEditNotice = "图表已更新（样式保留）"
        }
    }

    func owlUnbindSelectedChart() {
        guard let selection else { return }
        document.updateItems(onPage: selection.pageID, actionName: "解除图表绑定") { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }),
                  var spec = items[index].owlChart else { return }
            spec.sourceTableID = nil
            spec.sourceCellIDs = []
            items[index].owlChart = spec
            items[index].owlChartStale = false
        }
        canvas?.refreshItemViews()
        owlEditNotice = "已解除绑定，图表保留当前数据快照"
    }

    /// Number/date-fill the selected table with a start value and layout;
    /// the header row is left alone. Calendar layout writes a month grid.
    func owlNumberTableE(start: Int, dates: Bool, startDate: Date,
                         byColumn: Bool, calendar: Bool) {
        guard selectedItem?.table != nil else {
            owlEditNotice = "先选中一张表格"
            return
        }
        owlTurnTableTextOn()
        updateSelectedTable { table in
            let firstRow = table.headerRow && table.rows > 1 ? 1 : 0
            if calendar {
                let calendarObj = Calendar.current
                let monthStart = calendarObj.date(from: calendarObj.dateComponents([.year, .month], from: startDate)) ?? startDate
                let firstWeekday = calendarObj.component(.weekday, from: monthStart) - 1
                let days = calendarObj.range(of: .day, in: .month, for: monthStart)?.count ?? 30
                if table.headerRow {
                    for (col, name) in ["日", "一", "二", "三", "四", "五", "六"].enumerated()
                    where col < table.cols {
                        table.setCell(row: 0, col: col, name)
                    }
                }
                var day = 1
                for row in firstRow..<table.rows {
                    for col in 0..<table.cols {
                        let slot = (row - firstRow) * table.cols + col
                        if slot >= firstWeekday, day <= days {
                            table.setCell(row: row, col: col, String(day))
                            day += 1
                        } else {
                            table.setCell(row: row, col: col, "")
                        }
                    }
                }
                return
            }
            var number = start
            let positions: [(Int, Int)] = byColumn
                ? (0..<table.cols).flatMap { col in (firstRow..<table.rows).map { ($0, col) } }
                : (firstRow..<table.rows).flatMap { row in (0..<table.cols).map { (row, $0) } }
            for (row, col) in positions {
                if dates {
                    let day = Calendar.current.date(byAdding: .day,
                                                    value: number - start, to: startDate) ?? startDate
                    table.setCell(row: row, col: col, day.formatted(.dateTime.month().day()))
                } else {
                    table.setCell(row: row, col: col, String(number))
                }
                number += 1
            }
        }
        owlEditNotice = calendar ? "已按日历布局填入（表头为星期）" : "已编号（表头未动）"
    }

    /// Bind the other selected object into a cell of the selected table.
    func owlBindObjectToCell(row: Int, col: Int) {
        guard let (pageID, items) = owlTargets(),
              let tableItem = items.first(where: { $0.table != nil }),
              let table = tableItem.table,
              let other = items.first(where: { $0.id != tableItem.id }) else {
            owlEditNotice = "先同时选中表格和要绑定的对象（全选或成组后打开编辑菜单）"
            return
        }
        guard row < table.rows, col < table.cols else { return }
        let cell = table.cellRect(row: row, col: col, in: tableItem.size)
        let local = other.center.applying(tableItem.placement.inverted())
        let dx = Double((local.x - cell.midX) / max(cell.width, 1))
        let dy = Double((local.y - cell.midY) / max(cell.height, 1))
        document.updateItems(onPage: pageID, actionName: "绑定到单元格") { items in
            guard let index = items.firstIndex(where: { $0.id == other.id }) else { return }
            items[index].owlCellBinding = (tableItem.id, row, col, dx, dy)
        }
        canvas?.refreshItemViews()
        owlEditNotice = "已绑定到第 \(row + 1) 行第 \(col + 1) 列，移动/缩放表格时随行列走"
    }

    func owlUnbindCellObjects() {
        guard let (pageID, items) = owlTargets() else { return }
        let ids = Set(items.map(\.id))
        document.updateItems(onPage: pageID, actionName: "解除单元格绑定") { items in
            for index in items.indices where ids.contains(items[index].id) {
                items[index].owlCellBinding = nil
            }
        }
        canvas?.refreshItemViews()
        owlEditNotice = "已解除单元格绑定"
    }
}

// MARK: - E04 symbol packs and clip history

extension OwlSymbolPack {
    var externalLinks: [String] {
        itemJSONs.compactMap { json in
            guard let value = try? JSONValue.parse(Data(json.utf8)),
                  let item = PageItem(json: value),
                  let link = item.tapLink, case .web(let url) = link.destination
            else { return nil }
            return url.absoluteString
        }
    }
    var containsMovieBytes: Bool {
        itemJSONs.contains { json in
            guard let value = try? JSONValue.parse(Data(json.utf8)),
                  let name = PageItem(json: value)?.localVideoFile else { return false }
            return assets[name] != nil
        }
    }
    var hasLocalVideo: Bool {
        itemJSONs.contains { json in
            (try? JSONValue.parse(Data(json.utf8)))
                .flatMap(PageItem.init(json:))?.isLocalVideo == true
        }
    }
}

extension EditorSession {
    /// Restore a substituted font on the pick.
    func owlRestoreFonts() {
        guard let (pageID, items) = owlTargets() else { return }
        let ids = Set(items.map(\.id))
        var restored = 0
        document.updateItems(onPage: pageID, actionName: "恢复原字体") { items in
            for index in items.indices where ids.contains(items[index].id) {
                guard let face = items[index].raw["owlOrigFace"]?.stringValue
                    .flatMap(TextBox.Face.init(rawValue:)),
                      var box = items[index].text else { continue }
                box.face = face
                items[index].content = .text(box)
                items[index].raw["owlOrigFace"] = nil
                restored += 1
            }
        }
        canvas?.refreshItemViews()
        owlEditNotice = restored > 0 ? "已恢复 \(restored) 个文字框的原字体" : "选中内容没有被替代的字体"
    }
}

// MARK: - E06 sub-documents

extension NotebookPage {
    /// The sub-document this page belongs to (all its pages share it);
    /// a lone child page's sub-document is itself.
    var owlSubDocID: UUID? {
        get { extra["owlSubDoc"]?.uuidValue ?? (owlParentID != nil ? id : nil) }
        set { extra["owlSubDoc"] = newValue.map { .string($0.uuidString) } }
    }
    /// Preview follows the last-viewed child page instead of a fixed one.
    var owlSubPreviewFollows: Bool {
        get { extra["owlSubFollow"]?.boolValue == true }
        set { extra["owlSubFollow"] = newValue ? .bool(true) : nil }
    }
}

/// One level of the sub-document return stack: where the reader was,
/// at what zoom, with which tool, and through which preview entry.
struct OwlSubReturn {
    var parentPageID: UUID
    var place: EditorPlace?
    var mode: EditorMode
    var entryItemID: UUID?
    var tools: OwlTabToolState
    var childDocID: UUID
}

extension EditorSession {
    /// All pages of the sub-document a child page belongs to, in order.
    func owlSubDocPages(of childID: UUID) -> [NotebookPage] {
        guard let child = document.pages.first(where: { $0.id == childID }),
              let docID = child.owlSubDocID else { return [] }
        return document.pages.filter { $0.owlSubDocID == docID }
    }

    /// "子文档第 2 / 3 页" for the page showing, when it is in one.
    var owlSubDocPosition: String? {
        guard let page = shownPage, page.owlParentID != nil else { return nil }
        let siblings = owlSubDocPages(of: page.id)
        guard let index = siblings.firstIndex(where: { $0.id == page.id }) else { return nil }
        return "子文档第 \(index + 1) / \(siblings.count) 页"
    }

    /// Breadcrumb titles from the outermost ancestor to here.
    var owlBreadcrumb: [(title: String, pageID: UUID)] {
        var crumbs: [(String, UUID)] = []
        for (level, entry) in owlSubReturns.enumerated() {
            crumbs.append((owlCrumbTitle(level), entry.parentPageID))
        }
        if let page = shownPage {
            crumbs.append((page.owlSubTitle ?? "第 \(currentPage + 1) 页", page.id))
        }
        return crumbs
    }

    func owlRefreshSubpagePreviews() {
        canvas?.linksDidChange()
        canvas?.refreshItemViews()
    }

    func owlAddSubDocPage() {
        guard shownPage?.owlSubDocID != nil else { return }
        addPageAtEnd()
    }

    func owlDeleteSubDocPage() {
        guard let page = shownPage, page.owlSubDocID != nil else { return }
        if owlDeletePages([page.id], actionName: "子文档删页") {
            owlEditNotice = "已删子文档一页，可撤销"
        }
    }

    /// Other previews pointing at the same sub-document.
    func owlSubpageReferences(of childID: UUID) -> [(page: Int, itemID: UUID)] {
        let targets = Set(owlSubDocPages(of: childID).map(\.id)).union([childID])
        var result: [(Int, UUID)] = []
        for (index, page) in document.pages.enumerated() {
            for item in page.items where item.subpageID.map(targets.contains) == true {
                result.append((index + 1, item.id))
            }
        }
        return result
    }

    /// Remove only the entry preview; the sub-document stays.
    func owlRemoveSubpageEntry() {
        guard let selection, owlEditableSubpageEntry() else { return }
        document.updateItems(onPage: selection.pageID, actionName: "移除子文档入口") {
            $0.removeAll { $0.id == selection.itemID }
        }
        canvas?.select(nil)
        canvas?.refreshItemViews()
        owlEditNotice = "已移除入口，子文档本身保留（撤销可恢复入口）"
    }

    /// Delete the whole sub-document and every entry pointing at it.
    func owlDeleteSubDocument() {
        guard owlEditableSubpageEntry(), let childID = selectedItem?.subpageID else { return }
        let siblings = owlSubDocPages(of: childID)
        guard let group = siblings.first?.owlSubDocID, shownPage?.owlSubDocID != group else { return }
        let count = owlSubpageReferences(of: childID).count
        if owlDeletePages(siblings.map(\.id), actionName: "删除子文档", whole: group) {
            owlEditNotice = "已删除子文档（\(siblings.count) 页、\(count) 个入口），可撤销。更深层的子文档仍保留在页面管理中。"
        }
    }

}

// MARK: - E07 link extras

extension PageItem {
    /// "region" / "bookmark" / "date" for links beyond a plain page jump.
    var owlLinkKind: String? {
        get { raw["owlLinkKind"]?.stringValue }
        set { raw["owlLinkKind"] = newValue.map(JSONValue.string) }
    }
    /// Region on the target page, normalised "x,y,w,h".
    var owlLinkRegion: CGRect? {
        get {
            guard let parts = raw["owlLinkRegion"]?.stringValue?
                .split(separator: ",").compactMap({ Double($0) }), parts.count == 4
            else { return nil }
            return CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
        }
        set {
            raw["owlLinkRegion"] = newValue.map {
                .string("\($0.minX),\($0.minY),\($0.width),\($0.height)")
            }
        }
    }
    var owlLinkDate: String? {
        get { raw["owlLinkDate"]?.stringValue }
        set { raw["owlLinkDate"] = newValue.map(JSONValue.string) }
    }
    var owlIsBacklink: Bool {
        get { raw["owlBacklink"]?.boolValue == true }
        set { raw["owlBacklink"] = newValue ? .bool(true) : nil }
    }
}

extension EditorSession {
    /// Attach a link with extras to the selected object (supports both single tap
    /// and single-item lasso); optionally create the backlink on the target page
    /// inside the same undo group, honoring target page's independent layers.
    func owlAttachLinkE(_ link: PageLink, kind: String?, region: CGRect?,
                        date: String?, backlink: Bool) {
        guard !document.isReadOnly, !document.isSetAside,
              let targetSel = owlSingleTarget,
              let srcPage = document.pages.first(where: { $0.id == targetSel.pageID }),
              let srcItem = srcPage.items.first(where: { $0.id == targetSel.itemID }) else { return }
        let srcLayers = OwlLayers.layers(forPage: srcPage, notebook: document.id)
        guard !srcItem.owlLocked,
              !OwlLayerLogic.isProtected(tagged: srcItem.raw["layer"]?.stringValue, in: srcLayers) else {
            owlNotice("选中对象或所在图层已锁定/隐藏，未修改链接")
            return
        }
        var backItem: PageItem?
        var backPageID: UUID?
        if backlink, let targetID = link.target,
           let target = document.pages.first(where: { $0.id == targetID }) {
            guard let targetLayer = document.writableLayer(on: targetID), !targetLayer.isMaster else {
                owlNotice("目标页没有可写的普通图层，未创建链接与回链")
                return
            }
            var back = PageItem(
                content: .link(PageLink(target: targetSel.pageID, label: "回链")),
                center: CGPoint(x: target.size.width - 110, y: 60),
                size: CGSize(width: 140, height: 36))
            back.owlIsBacklink = true
            back.raw["layer"] = .string(targetLayer.id.uuidString)
            backItem = back
            backPageID = targetID
        }
        let actionName = backItem != nil ? "添加链接与回链" : "添加链接"
        document.undoManager.beginUndoGrouping()
        document.updateItems(onPage: targetSel.pageID, actionName: actionName) { items in
            guard let index = items.firstIndex(where: { $0.id == targetSel.itemID }) else { return }
            items[index].attachedLink = link
            items[index].owlLinkKind = kind
            items[index].owlLinkRegion = region
            items[index].owlLinkDate = date
        }
        if let placed = backItem, let targetID = backPageID {
            document.updateItems(onPage: targetID, actionName: actionName) { $0.append(placed) }
        }
        document.undoManager.endUndoGrouping()
        document.undoManager.setActionName(actionName)
        canvas?.refreshItemViews()
        owlEditNotice = backItem != nil
            ? "链接已附上，目标页已生成回链（可一次撤销）" : "链接已附上"
    }

    func owlRemoveBacklinks() {
        guard !document.isReadOnly, !document.isSetAside, let page = shownPage else { return }
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        var removed = 0
        var protectedCount = 0
        document.updateItems(onPage: page.id, actionName: "取消回链") { items in
            items.removeAll { item in
                guard item.owlIsBacklink else { return false }
                let isProtected = item.owlLocked
                    || OwlLayerLogic.isProtected(tagged: item.raw["layer"]?.stringValue, in: layers)
                if isProtected {
                    protectedCount += 1
                    return false
                }
                removed += 1
                return true
            }
        }
        canvas?.refreshItemViews()
        if removed > 0 && protectedCount > 0 {
            owlEditNotice = "已取消 \(removed) 条回链，另有 \(protectedCount) 条受锁定或隐藏层保护未删除"
        } else if removed > 0 {
            owlEditNotice = "已取消本页 \(removed) 条回链"
        } else if protectedCount > 0 {
            owlEditNotice = "本页 \(protectedCount) 条回链均受锁定或隐藏层保护，未删除"
        } else {
            owlEditNotice = "本页没有回链"
        }
    }

    /// Open the selected object's link through this session's return stack,
    /// honouring region targets and confirming external hosts the first time.
    /// Returns a host to confirm, or nil when it opened.
    @discardableResult
    func owlOpenSelectedLink(confirmedHost: Bool = false) -> String? {
        guard let targetSel = owlSingleTarget,
              let srcPage = document.pages.first(where: { $0.id == targetSel.pageID }),
              let item = srcPage.items.first(where: { $0.id == targetSel.itemID }),
              let link = item.tapLink else {
            owlEditNotice = "先选中带链接的对象"
            return nil
        }
        switch link.destination {
        case .web(let url):
            let host = url.host() ?? url.absoluteString
            let trusted = UserDefaults.standard.stringArray(forKey: "owlTrustedHosts") ?? []
            if !confirmedHost, !trusted.contains(host) {
                return host
            }
            if confirmedHost, !trusted.contains(host) {
                UserDefaults.standard.set(trusted + [host], forKey: "owlTrustedHosts")
            }
            follow(link, from: targetSel.pageID)
        case .page(let target):
            guard let index = document.index(of: target) else {
                owlEditNotice = "链接目标已删除，可在下方重新指定或移除"
                return nil
            }
            owlLinkReturnStack.push(targetSel.pageID)
            if let region = item.owlLinkRegion {
                let page = document.pages[index]
                let centre = CGPoint(x: region.midX * page.size.width,
                                     y: region.midY * page.size.height)
                canvas?.restore(place: EditorPlace(
                    pageID: target, point: centre,
                    share: CGPoint(x: 0.5, y: 0.5), zoom: 1.6))
                pageDidChange(index)
            } else {
                go(to: index)
            }
            owlEditNotice = "已打开链接（返回栈 \(owlLinkReturnStack.depth) 层）"
        case .notebook:
            owlLinkReturnStack.push(targetSel.pageID)
            follow(link, from: targetSel.pageID)
        }
        return nil
    }

    func owlLinkBack() {
        let existing = Set(document.pages.map(\.id))
        let currentID = shownPage?.id
        guard let pageID = owlLinkReturnStack.popValid(existing: existing, current: currentID),
              let index = document.index(of: pageID) else {
            owlEditNotice = "没有可返回的链接页面"
            return
        }
        go(to: index)
        owlEditNotice = "已返回上一个链接页面"
    }

    func owlLinkForward() {
        let existing = Set(document.pages.map(\.id))
        let currentID = shownPage?.id
        guard let pageID = owlLinkReturnStack.popForwardValid(existing: existing, current: currentID),
              let index = document.index(of: pageID) else {
            owlEditNotice = "没有可前进的链接跳转记录"
            return
        }
        go(to: index)
        owlEditNotice = "已前进至下一链接页"
    }

    /// Links on this page whose target page is gone.
    var owlBrokenLinks: [PageItem] {
        guard let page = shownPage else { return [] }
        return page.items.filter { item in
            guard let target = item.tapLink?.target else { return false }
            return document.index(of: target) == nil
        }
    }

    func owlRepairLink(itemID: UUID, toPage pageID: UUID?) {
        guard !document.isReadOnly, let page = shownPage else { return }
        document.updateItems(onPage: page.id, actionName: "修复链接") { items in
            guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
            if let pageID {
                if items[index].link != nil {
                    items[index].content = .link(PageLink(target: pageID,
                                                          label: items[index].link?.label ?? ""))
                } else {
                    items[index].attachedLink = PageLink(target: pageID)
                }
            } else {
                if items[index].link != nil {
                    items.remove(at: index)
                } else {
                    items[index].attachedLink = nil
                }
            }
        }
        canvas?.refreshItemViews()
        owlEditNotice = pageID == nil ? "已移除失效链接" : "链接已重新指定"
    }

    /// Date candidates: pages whose journal day or title matches.
    func owlDateCandidates(_ date: Date) -> [(index: Int, page: NotebookPage)] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let key = formatter.string(from: date)
        let short = date.formatted(.dateTime.month().day())
        return document.pages.enumerated().compactMap { index, page in
            if page.day == key { return (index, page) }
            if page.typedText.contains(key) || page.typedText.contains(short) {
                return (index, page)
            }
            return nil
        }
    }
}

// MARK: - E08 directory, grids, relation network

extension PageItem {
    var owlDirGroup: String? {
        get { raw["owlDirGroup"]?.stringValue }
        set { raw["owlDirGroup"] = newValue.map(JSONValue.string) }
    }
}

struct OwlDirEntry: Identifiable {
    var headingItem: UUID? = nil
    var id: String { headingItem?.uuidString ?? "\(pageID.uuidString)-\(title)" }
    var title: String
    var pageID: UUID
    var pageNumber: Int
    var level: Int
    var source: String
}

extension EditorSession {
    func owlDirectoryEntries(sources: Set<String>) -> [OwlDirEntry] {
        var entries: [OwlDirEntry] = []
        for (index, page) in document.pages.enumerated() {
            if sources.contains("page"), let title = page.owlSubTitle, !title.isEmpty {
                entries.append(OwlDirEntry(title: title, pageID: page.id,
                                           pageNumber: index + 1, level: 0, source: "页标题"))
            }
            if sources.contains("bookmark"), let bookmark = page.bookmark {
                entries.append(OwlDirEntry(
                    title: bookmark.isEmpty ? page.bookmarkTitle(number: index + 1) : bookmark,
                    pageID: page.id, pageNumber: index + 1, level: 0, source: "书签"))
            }
            if sources.contains("heading") {
                let layers = OwlLayers.layers(forPage: page, notebook: document.id)
                for item in page.items where item.text?.isBold == true {
                    guard !OwlLayerLogic.isHidden(tagged: item.raw["layer"]?.stringValue, in: layers) else { continue }
                    if let text = item.text?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                       !text.isEmpty {
                        entries.append(OwlDirEntry(headingItem: item.id, title: String(text.prefix(40)),
                                                   pageID: page.id, pageNumber: index + 1,
                                                   level: 1, source: "文字标题"))
                    }
                }
            }
        }
        return entries
    }

    /// Create/refresh the auto directory on this page: only the tagged
    /// auto rows are replaced, handwritten notes beside them stay.
    func owlCreateDirectory(sources: Set<String>, showPageNumbers: Bool,
                            fontSize: CGFloat) {
        guard let page = shownPage, !document.isReadOnly, !document.isSetAside else { return }
        guard let active = document.writableLayer(on: page.id), !active.isMaster else {
            owlNotice("当前图层不可写，请切换到可见可写的普通图层后再生成目录")
            return
        }
        let entries = owlDirectoryEntries(sources: sources)
        guard !entries.isEmpty else {
            owlEditNotice = "没有可生成目录的来源（页标题/书签/粗体标题）"
            return
        }
        let centre = canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2)
        var rows: [PageItem] = []
        var titleBox = TextBox(string: "目录")
        titleBox.fontSize = fontSize + 6
        titleBox.isBold = true
        var title = PageItem(content: .text(titleBox),
                             center: CGPoint(x: centre.x, y: centre.y - 30),
                             size: CGSize(width: 320, height: titleBox.height(width: 320)))
        title.owlDirGroup = "auto"
        title.raw["layer"] = .string(active.id.uuidString)
        rows.append(title)
        for (index, entry) in entries.prefix(80).enumerated() {
            let label = showPageNumbers
                ? "\(entry.title) …… \(entry.pageNumber)" : entry.title
            var link = PageItem(
                content: .link(PageLink(target: entry.pageID, label: label)),
                center: CGPoint(x: centre.x + CGFloat(entry.level) * 28,
                                y: centre.y + CGFloat(index) * 42),
                size: CGSize(width: 340, height: 34))
            link.owlDirGroup = "auto"
            if let target = entry.headingItem { link.raw["owlDirectoryHeading"] = .string(target.uuidString) }
            link.raw["layer"] = .string(active.id.uuidString)
            rows.append(link)
        }
        let made = rows
        document.updateItems(onPage: page.id, actionName: "生成目录") { items in
            items.removeAll { $0.owlDirGroup == "auto" }
            items += made
        }
        canvas?.refreshItemViews()
        owlEditNotice = "目录已生成/刷新 \(entries.count) 行（手写补注保留，每行按目标 ID 跳转）"
    }

    /// Page/bookmark/tab grid of link cells; overflow paginates onto new
    /// pages as one grouped undo step.
    func owlGridPageCount(cells: Int, columns: Int, rowsPerPage: Int) -> Int {
        let perPage = max(columns * rowsPerPage, 1)
        return max((cells + perPage - 1) / perPage, 1)
    }

    func owlCreateGrid(kind: String, columns: Int) {
        guard let page = shownPage, !document.isReadOnly, !document.isSetAside else { return }
        guard let active = document.writableLayer(on: page.id), !active.isMaster else {
            owlNotice("当前图层不可写，请切换到可见可写的普通图层后再生成网格")
            return
        }
        var cells: [(label: String, target: UUID)] = []
        switch kind {
        case "bookmark":
            for (index, target) in document.pages.enumerated() where target.bookmark != nil {
                cells.append((target.bookmarkTitle(number: index + 1), target.id))
            }
        case "tab":
            for target in document.pages where target.owlParentID != nil {
                cells.append((target.owlSubTitle ?? "子页面", target.id))
            }
        default:
            cells = document.pages.enumerated().map { ("第 \($0.offset + 1) 页", $0.element.id) }
        }
        guard !cells.isEmpty else {
            owlEditNotice = "没有可生成网格的内容"
            return
        }
        let rowsPerPage = 6
        let pageCount = owlGridPageCount(cells: cells.count, columns: columns,
                                         rowsPerPage: rowsPerPage)
        let centre = canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2)
        func gridItems(_ slice: ArraySlice<(label: String, target: UUID)>,
                       origin: CGPoint) -> [PageItem] {
            slice.enumerated().map { offset, cell in
                let col = offset % columns, row = offset / columns
                var link = PageItem(
                    content: .link(PageLink(target: cell.target, label: cell.label)),
                    center: CGPoint(x: origin.x + CGFloat(col) * 150,
                                    y: origin.y + CGFloat(row) * 64),
                    size: CGSize(width: 140, height: 54))
                link.owlDirGroup = "grid"
                link.raw["layer"] = .string(active.id.uuidString)
                return link
            }
        }
        let perPage = columns * rowsPerPage
        let first = gridItems(cells.prefix(perPage),
                              origin: CGPoint(x: centre.x - CGFloat(columns - 1) * 75,
                                              y: centre.y - 160))
        let actionName = "生成网格"
        document.undoManager.beginUndoGrouping()
        document.updateItems(onPage: page.id, actionName: actionName) { items in
            items.removeAll { $0.owlDirGroup == "grid" }
            items += first
        }
        if pageCount > 1 {
            var extraPages: [NotebookPage] = []
            var rest = Array(cells.dropFirst(perPage))
            while !rest.isEmpty {
                var extra = document.newPage(after: currentPage)
                let slice = rest.prefix(perPage)
                extra.items = gridItems(slice, origin: CGPoint(x: 160, y: 140))
                extraPages.append(extra)
                rest = Array(rest.dropFirst(perPage))
            }
            document.insertPages(extraPages, at: currentPage + 1, actionName: actionName)
        }
        document.undoManager.endUndoGrouping()
        document.undoManager.setActionName(actionName)
        canvas?.refreshItemViews()
        owlEditNotice = "网格已生成 \(cells.count) 格"
            + (pageCount > 1 ? "，放不下自动分页共 \(pageCount) 页（可一次撤销）" : "")
            + "；网格链接随导出检查"
    }

    typealias OwlNetNode = OwlRelationGraph.Node

    /// Relation network from the current page: BFS by depth across visible
    /// page links, subdocument entries, and penetration windows, with visited-set
    /// cycle protection, optional backlinks and cross-notebook nodes.
    func owlRelationNetwork(depth: Int, includeBacklinks: Bool,
                            includeCross: Bool, limit: Int) -> (nodes: [OwlNetNode], truncated: Bool) {
        guard let start = shownPage else { return ([], false) }
        let summaries = document.pages.enumerated().map { index, page -> OwlRelationGraph.PageSummary in
            let title: String
            if let sub = page.owlSubTitle, !sub.isEmpty { title = sub }
            else if let bookmark = page.bookmark, !bookmark.isEmpty { title = bookmark }
            else { title = "第 \(index + 1) 页" }
            let layers = OwlLayers.layers(forPage: page, notebook: document.id)
            var outgoing: [UUID] = []
            var crossNames: [String] = []
            for item in page.items {
                guard !OwlLayerLogic.isHidden(tagged: item.raw["layer"]?.stringValue, in: layers) else { continue }
                if let link = item.tapLink {
                    switch link.destination {
                    case .page(let target):
                        outgoing.append(target)
                    case .notebook(let nbID, let pageID, let name):
                        if nbID == document.id, let pageID { outgoing.append(pageID) }
                        else { crossNames.append(name.isEmpty ? "其他笔记本" : name) }
                    case .web:
                        break
                    }
                }
                if let child = item.subpageID {
                    outgoing.append(child)
                }
                if let windowTarget = item.shape?.windowPageID {
                    outgoing.append(windowTarget)
                }
            }
            return OwlRelationGraph.PageSummary(
                id: page.id,
                title: title,
                preview: Self.pagePreviewLines(page, notebook: document.id).first ?? "",
                outgoingPages: outgoing,
                crossNotebookNames: crossNames)
        }
        return OwlRelationGraph.build(
            startID: start.id,
            pages: summaries,
            depth: depth,
            includeBacklinks: includeBacklinks,
            includeCross: includeCross,
            limit: limit)
    }
}
