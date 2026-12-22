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

/// A self-contained symbol: every object (structure and connectors kept),
/// the image assets they need as data, and optionally ink strokes.
/// Placing it makes fresh copies with new IDs, grouped, connectors
/// rebound inside the copy — never a flattened picture.
struct OwlSymbolPack: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var itemJSONs: [String] = []
    /// file name -> base64 data, copied in at save time.
    var assets: [String: String] = [:]
    /// PKDrawing data, base64, for ink symbols.
    var inkBase64: String?
    var createdAt = Date.now

    var objectCount: Int { itemJSONs.count }
    var hasInk: Bool { inkBase64 != nil }
    var externalLinks: [String] {
        itemJSONs.compactMap { json in
            guard let value = try? JSONValue.parse(Data(json.utf8)),
                  let item = PageItem(json: value),
                  let link = item.tapLink, case .web(let url) = link.destination
            else { return nil }
            return url.absoluteString
        }
    }
    var hasLocalVideo: Bool {
        itemJSONs.contains { json in
            (try? JSONValue.parse(Data(json.utf8)))
                .flatMap(PageItem.init(json:))?.isLocalVideo == true
        }
    }
}

enum OwlSymbolPacks {
    private static let key = "owlSymbolPacks"
    private static let clipKey = "owlClipHistory"
    static var clipCapacity: Int {
        get { max(UserDefaults.standard.integer(forKey: "owlClipCapacity"), 5) }
        set { UserDefaults.standard.set(min(max(newValue, 1), 50), forKey: "owlClipCapacity") }
    }

    static func packs() -> [OwlSymbolPack] { load(key) }
    static func clips() -> [OwlSymbolPack] { load(clipKey) }

    private static func load(_ key: String) -> [OwlSymbolPack] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([OwlSymbolPack].self, from: data)
        else { return [] }
        return list
    }
    private static func store(_ list: [OwlSymbolPack], _ key: String) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
    /// Sync landing (H04): replace the pack list with the merged one.
    static func replacePacks(_ list: [OwlSymbolPack]) { store(list, key) }
    static func addPack(_ pack: OwlSymbolPack) {
        store([pack] + packs(), key)
    }
    static func removePack(_ id: UUID) {
        store(packs().filter { $0.id != id }, key)
    }
    static func renamePack(_ id: UUID, to name: String) {
        var list = packs()
        if let index = list.firstIndex(where: { $0.id == id }) {
            list[index].name = name
            store(list, key)
        }
    }
    static func addClip(_ pack: OwlSymbolPack) {
        store(Array(([pack] + clips()).prefix(clipCapacity)), clipKey)
    }
    static func clearClips() { store([], clipKey) }
}

extension EditorSession {
    /// Build a pack from items, copying their image assets in.
    func owlMakePack(name: String, items: [PageItem], ink: PKDrawing? = nil) -> OwlSymbolPack {
        var pack = OwlSymbolPack(name: name)
        for item in items {
            if let data = try? item.json.serialized(pretty: false) {
                pack.itemJSONs.append(String(decoding: data, as: UTF8.self))
            }
            if let file = item.assetFile,
               let data = try? Data(contentsOf: document.package.assetsDirectory.appending(path: file)) {
                pack.assets[file] = data.base64EncodedString()
            }
            if let video = item.localVideoFile,
               let data = try? Data(contentsOf: document.package.assetsDirectory.appending(path: video)) {
                pack.assets[video] = data.base64EncodedString()
            }
        }
        if let ink, !ink.strokes.isEmpty {
            pack.inkBase64 = ink.dataRepresentation().base64EncodedString()
        }
        return pack
    }

    /// Save the pick (objects and/or lasso ink) as a multi-object symbol.
    func owlSavePackAsSymbol(name: String, setID: UUID?) {
        let items = owlTargets()?.items ?? []
        let ink = (canvas?.selectedInk() ?? []).first
        guard !items.isEmpty || (ink?.strokes.isEmpty == false) else {
            owlEditNotice = "先选中对象或用套索选中笔迹"
            return
        }
        let pack = owlMakePack(name: name, items: items, ink: ink)
        OwlSymbolPacks.addPack(pack)
        if let setID { OwlSymbolSets.assign(symbolID: pack.id, to: setID) }
        owlEditNotice = "已存入符号库（\(pack.objectCount) 个对象\(pack.hasInk ? "＋笔迹" : "")，资源自包含）"
    }

    func owlRecordClip() {
        guard let (_, items) = owlTransferTargets(), !items.isEmpty else { return }
        OwlSymbolPacks.addClip(owlMakePack(name: "剪辑 \(items.count) 个对象", items: items))
    }

    /// Place a pack: fresh IDs, connectors rebound inside the copy, one
    /// group, scaled to fit the visible page when oversized. With
    /// `includeResources` off, local video keeps only its poster.
    func owlPlacePack(_ pack: OwlSymbolPack, includeResources: Bool = true,
                      at point: CGPoint? = nil) {
        guard let page = shownPage, !document.isReadOnly else { return }
        let centre = point ?? canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2)
        let packCopy = pack
        document.perform {
            // Write assets back out (same names; content identical).
            for (file, base64) in packCopy.assets {
                // Same file name the items reference, in this notebook's
                // own package: that is what makes the pack self-contained
                // across notebooks.
                let url = self.document.package.assetsDirectory.appending(path: file)
                if !FileManager.default.fileExists(atPath: url.path),
                   let data = Data(base64Encoded: base64) {
                    try? FileManager.default.createDirectory(
                        at: self.document.package.assetsDirectory,
                        withIntermediateDirectories: true)
                    try? data.write(to: url, options: .atomic)
                }
            }
            var items: [PageItem] = packCopy.itemJSONs.compactMap { json in
                (try? JSONValue.parse(Data(json.utf8))).flatMap(PageItem.init(json:))
            }
            guard !items.isEmpty || packCopy.hasInk else {
                self.owlEditNotice = "这个符号是空的"
                return
            }
            let bounds = items.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
            let visible = self.canvas?.visibleRect(ofPage: self.currentPage)
                ?? CGRect(origin: .zero, size: page.size)
            var scale: CGFloat = 1
            var fitted = false
            if bounds.width > visible.width * 0.9 || bounds.height > visible.height * 0.9 {
                scale = min(visible.width * 0.9 / max(bounds.width, 1),
                            visible.height * 0.9 / max(bounds.height, 1))
                fitted = true
            }
            let groupID = UUID()
            var copyIDs: [UUID: UUID] = [:]
            for item in items { copyIDs[item.id] = UUID() }
            items = items.map { item in
                var copy = item
                copy.id = copyIDs[item.id] ?? UUID()
                copy.center = CGPoint(
                    x: centre.x + (item.center.x - bounds.midX) * scale,
                    y: centre.y + (item.center.y - bounds.midY) * scale)
                copy.size = CGSize(width: item.size.width * scale,
                                   height: item.size.height * scale)
                copy.owlGroupID = items.count > 1 ? groupID : nil
                if !includeResources { copy.localVideoFile = nil }
                // Font substitute: keep the original face to restore.
                if let box = copy.text, box.face == .fraunces,
                   UIFont(name: "Fraunces", size: 12) == nil {
                    copy.raw["owlOrigFace"] = .string(box.face.rawValue)
                    var substituted = box
                    substituted.face = .serif
                    copy.content = .text(substituted)
                }
                self.tagCurrentLayer(&copy)
                // Connector ends map through the same centre/scale
                // transform, then rebind to the copies inside the pack.
                if var spec = copy.connector {
                    func mapped(_ point: CGPoint) -> CGPoint {
                        CGPoint(x: centre.x + (point.x - bounds.midX) * scale,
                                y: centre.y + (point.y - bounds.midY) * scale)
                    }
                    spec.freeStart = mapped(spec.freeStart)
                    spec.freeEnd = mapped(spec.freeEnd)
                    copy.content = .connector(spec)
                }
                return OwlConnectorLayout.retargeted(copy, copyIDs: copyIDs, offset: .zero)
            }
            let placed = items
            self.document.updateItems(onPage: page.id, actionName: "放置符号") { $0 += placed }
            if let inkBase64 = packCopy.inkBase64,
               let data = Data(base64Encoded: inkBase64),
               let drawing = try? PKDrawing(data: data), !drawing.strokes.isEmpty {
                let inkBounds = drawing.bounds
                let dx = centre.x - inkBounds.midX, dy = centre.y - inkBounds.midY
                let moved = drawing.strokes.map { stroke in
                    PKStroke(ink: stroke.ink, path: stroke.path,
                             transform: stroke.transform.concatenating(
                                CGAffineTransform(translationX: dx, y: dy)),
                             mask: stroke.mask, randomSeed: stroke.randomSeed)
                }
                let existing = await self.document.ink(page.id)
                _ = self.document.updateInk(
                    [page.id: PKDrawing(strokes: existing.strokes + moved)],
                    actionName: "放置符号笔迹")
            }
            self.owlReselect(pageID: page.id, ids: Set(placed.map(\.id)))
            self.canvas?.refreshItemViews()
            self.owlEditNotice = "已放置「\(packCopy.name)」"
                + (fitted ? "，过大已等比适应视口" : "")
                + (placed.count > 1 ? "，可解组单独编辑" : "")
        }
    }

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
    var childDocID: UUID
}

enum OwlSubStack {
    static var stacks: [UUID: [OwlSubReturn]] = [:]
    static func stack(notebook: UUID) -> [OwlSubReturn] { stacks[notebook] ?? [] }
    static func push(_ entry: OwlSubReturn, notebook: UUID) {
        stacks[notebook, default: []].append(entry)
    }
    static func pop(notebook: UUID) -> OwlSubReturn? {
        guard var list = stacks[notebook], !list.isEmpty else { return nil }
        let entry = list.removeLast()
        stacks[notebook] = list
        return entry
    }
    static func truncate(notebook: UUID, to count: Int) {
        stacks[notebook] = Array(stack(notebook: notebook).prefix(count))
    }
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
        for entry in OwlSubStack.stack(notebook: document.id) {
            if let page = document.pages.first(where: { $0.id == entry.parentPageID }) {
                let index = document.index(of: page.id) ?? 0
                crumbs.append((page.owlSubTitle ?? "第 \(index + 1) 页", page.id))
            }
        }
        if let page = shownPage {
            crumbs.append((page.owlSubTitle ?? "第 \(currentPage + 1) 页", page.id))
        }
        return crumbs
    }

    func owlRefreshSubpagePreviews() {
        for page in document.pages {
            for item in page.items {
                guard let childID = item.subpageID else { continue }
                let siblings = owlSubDocPages(of: childID)
                let shown = siblings.first(where: { $0.id == childID }) ?? siblings.first
                OwlSubpageArt.register(
                    title: item.subpageTitle,
                    lines: shown.map { Self.pagePreviewLines($0) } ?? [],
                    pages: max(siblings.count, 1))
            }
        }
        canvas?.refreshItemViews()
    }

    /// Add a page inside the current sub-document (independent page
    /// numbering: it only affects this sub-document).
    func owlAddSubDocPage() {
        guard let page = shownPage, page.owlParentID != nil,
              let docID = page.owlSubDocID else {
            owlEditNotice = "先进入一个子文档再加页"
            return
        }
        let siblings = owlSubDocPages(of: page.id)
        guard let last = siblings.last, let lastIndex = document.index(of: last.id) else { return }
        var child = document.newPage(after: lastIndex)
        child.owlParentID = page.owlParentID
        child.owlSubDocID = docID
        child.owlSubTitle = page.owlSubTitle
        document.insertPages([child], at: lastIndex + 1, actionName: "子文档加页")
        go(to: lastIndex + 1)
        owlRefreshSubpagePreviews()
        owlEditNotice = "已在子文档里加一页（共 \(siblings.count + 1) 页）"
    }

    func owlDeleteSubDocPage() {
        guard let page = shownPage, page.owlParentID != nil else {
            owlEditNotice = "先进入一个子文档再删页"
            return
        }
        let siblings = owlSubDocPages(of: page.id)
        guard siblings.count > 1 else {
            owlEditNotice = "子文档只剩一页；删整个子文档在入口处操作"
            return
        }
        document.removePages([page.id], actionName: "子文档删页")
        if let parent = page.owlParentID, let index = document.index(of: parent) {
            go(to: index)
        }
        owlRefreshSubpagePreviews()
        owlEditNotice = "已删子文档一页，可撤销"
    }

    /// Create a sub-document from an existing PDF page (background, items
    /// and ink copied), or from every PDF page (PDF 网格转子文档).
    func owlSubDocFromPDF(allPages: Bool) {
        guard let parent = shownPage, !document.isReadOnly else { return }
        let pdfPages = document.pages.filter {
            if case .pdf = $0.background { true } else { false }
        }
        let sources = allPages ? pdfPages : Array(pdfPages.prefix(1))
        guard !sources.isEmpty else {
            owlEditNotice = "本笔记本没有 PDF 页"
            return
        }
        let docID = UUID()
        var children: [NotebookPage] = []
        for source in sources {
            var child = source
            child.id = UUID()
            child.owlParentID = parent.id
            child.owlSubDocID = docID
            child.owlSubTitle = "PDF 子文档"
            child.items = source.items.map { item in
                var copy = item
                copy.id = UUID()
                return copy
            }
            children.append(child)
        }
        let made = children
        let sourceIDs = sources.map(\.id)
        document.perform {
            var ink: [UUID: PKDrawing] = [:]
            for (child, sourceID) in zip(made, sourceIDs) {
                ink[child.id] = await self.document.ink(sourceID)
            }
            self.document.insertPages(made, at: self.currentPage + 1, ink: ink,
                                      actionName: "PDF 转子文档")
            var preview = PageItem(content: .subpage(made[0].id),
                                   center: self.canvas?.visibleCenter(ofPage: self.currentPage)
                                       ?? CGPoint(x: parent.size.width / 2, y: parent.size.height / 2),
                                   size: OwlSubpageArt.defaultSize)
            preview.subpageTitle = "PDF 子文档"
            self.tagCurrentLayer(&preview)
            let placed = preview
            self.document.updateItems(onPage: parent.id, actionName: "PDF 转子文档") {
                $0.append(placed)
            }
            self.canvas?.select(ItemSelection(pageID: parent.id, itemID: placed.id))
            self.owlRefreshSubpagePreviews()
            self.owlEditNotice = "已生成 \(made.count) 页 PDF 子文档，批注随页迁入"
        }
    }

    /// Move the pick and the lasso ink into a fresh sub-document.
    func owlMoveSelectionToSubpage() {
        guard let (pageID, items) = owlTargets(), let parent = shownPage else {
            owlEditNotice = "先选中要迁入的对象"
            return
        }
        // Cycle guard: a sub-document cannot move into its own descendant.
        if let docID = parent.owlSubDocID,
           items.contains(where: { $0.subpageID.map { owlSubDocPages(of: $0).first?.owlSubDocID == docID } == true }) {
            owlEditNotice = "不能把子文档迁入它自己的下级（防环）"
            return
        }
        let moving = items.filter { !$0.owlLocked }
        let ids = Set(moving.map(\.id))
        let inkDrawings = canvas?.selectedInkByPage() ?? []
        var child = document.newPage(after: currentPage)
        child.owlParentID = parent.id
        child.owlSubDocID = child.id
        child.owlSubTitle = "子页面"
        document.insertPages([child], at: currentPage + 1, actionName: "选区迁入子文档")
        document.updateItems(onPage: pageID, actionName: "选区迁入子文档") {
            $0.removeAll { ids.contains($0.id) }
        }
        document.updateItems(onPage: child.id, actionName: "选区迁入子文档") { $0 += moving }
        var preview = PageItem(content: .subpage(child.id),
                               center: canvas?.visibleCenter(ofPage: currentPage)
                                   ?? CGPoint(x: parent.size.width / 2, y: parent.size.height / 2),
                               size: OwlSubpageArt.defaultSize)
        preview.subpageTitle = "子页面"
        tagCurrentLayer(&preview)
        let placed = preview
        document.updateItems(onPage: pageID, actionName: "选区迁入子文档") { $0.append(placed) }
        canvas?.select(ItemSelection(pageID: pageID, itemID: placed.id))
        owlClearMulti()
        // Ink follows too: caught strokes leave this page for the child.
        let caught = inkDrawings.flatMap(\.ink.strokes)
        if !caught.isEmpty {
            document.perform {
                let parentInk = await self.document.ink(pageID)
                let caughtKeys = Set(caught.map { OwlLayers.strokeKey($0) })
                let kept = parentInk.strokes.filter { !caughtKeys.contains(OwlLayers.strokeKey($0)) }
                _ = self.document.updateInk(
                    [pageID: PKDrawing(strokes: kept),
                     child.id: PKDrawing(strokes: caught)],
                    actionName: "选区迁入子文档")
                self.owlEditNotice = "已迁入 \(moving.count) 个对象和 \(caught.count) 条笔迹"
            }
        } else {
            owlEditNotice = "已迁入 \(moving.count) 个对象到子文档"
        }
        owlRefreshSubpagePreviews()
    }

    /// Other previews pointing at the same sub-document.
    func owlSubpageReferences(of childID: UUID) -> [(page: Int, itemID: UUID)] {
        var result: [(Int, UUID)] = []
        for (index, page) in document.pages.enumerated() {
            for item in page.items where item.subpageID == childID {
                result.append((index + 1, item.id))
            }
        }
        return result
    }

    /// Remove only the entry preview; the sub-document stays.
    func owlRemoveSubpageEntry() {
        guard let selection, selectedItem?.subpageID != nil else { return }
        document.updateItems(onPage: selection.pageID, actionName: "移除子文档入口") {
            $0.removeAll { $0.id == selection.itemID }
        }
        canvas?.select(nil)
        canvas?.refreshItemViews()
        owlEditNotice = "已移除入口，子文档本身保留（撤销可恢复入口）"
    }

    /// Delete the whole sub-document and every entry pointing at it.
    func owlDeleteSubDocument() {
        guard let childID = selectedItem?.subpageID else { return }
        let siblings = owlSubDocPages(of: childID)
        let references = owlSubpageReferences(of: childID)
        for page in document.pages {
            let entries = page.items.filter { $0.subpageID == childID }
            if !entries.isEmpty {
                document.updateItems(onPage: page.id, actionName: "删除子文档") { items in
                    items.removeAll { $0.subpageID == childID }
                }
            }
        }
        document.removePages(siblings.map(\.id), actionName: "删除子文档")
        canvas?.select(nil)
        canvas?.refreshItemViews()
        owlEditNotice = "已删除子文档（\(siblings.count) 页、\(references.count) 个入口），可撤销"
    }

    /// Expanded export, in-document form: copies of the sub-document's
    /// pages appended after this page, with entry and return links.
    func owlExpandSubDocument() {
        guard let parent = shownPage, let childID = selectedItem?.subpageID else {
            owlEditNotice = "先选中一个子页面入口"
            return
        }
        let siblings = owlSubDocPages(of: childID)
        guard !siblings.isEmpty else { return }
        var copies: [NotebookPage] = []
        var idMap: [UUID: UUID] = [:]
        for sibling in siblings {
            var copy = sibling
            copy.id = UUID()
            idMap[sibling.id] = copy.id
            copy.owlParentID = nil
            copy.owlSubDocID = nil
            copy.items = sibling.items.map { item in
                var item = item
                item.id = UUID()
                return item
            }
            // Return link back to the parent page.
            var back = PageItem(content: .link(PageLink(target: parent.id, label: "返回父页")),
                                center: CGPoint(x: 120, y: 60),
                                size: CGSize(width: 160, height: 36))
            tagCurrentLayer(&back)
            copy.items.append(back)
            copies.append(copy)
        }
        let made = copies
        let sourceIDs = siblings.map(\.id)
        document.perform {
            var ink: [UUID: PKDrawing] = [:]
            for (copy, sourceID) in zip(made, sourceIDs) {
                ink[copy.id] = await self.document.ink(sourceID)
            }
            let at = self.currentPage + 1
            self.document.insertPages(made, at: at, ink: ink, actionName: "展开子文档")
            // Entry link on the parent page to the first expanded page.
            var entry = PageItem(content: .link(PageLink(target: made[0].id, label: "展开版入口")),
                                 center: self.canvas?.visibleCenter(ofPage: self.currentPage)
                                     ?? CGPoint(x: parent.size.width / 2, y: 80),
                                 size: CGSize(width: 180, height: 36))
            self.tagCurrentLayer(&entry)
            let placed = entry
            self.document.updateItems(onPage: parent.id, actionName: "展开子文档") {
                $0.append(placed)
            }
            self.canvas?.refreshItemViews()
            self.owlEditNotice = "已展开 \(made.count) 页到父页之后，入口与返回链接可达"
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

enum OwlLinkStack {
    static var stacks: [UUID: [UUID]] = [:]
    static func push(_ pageID: UUID, notebook: UUID) {
        stacks[notebook, default: []].append(pageID)
    }
    static func pop(notebook: UUID) -> UUID? {
        guard var list = stacks[notebook], !list.isEmpty else { return nil }
        let page = list.removeLast()
        stacks[notebook] = list
        return page
    }
    static func depth(notebook: UUID) -> Int { stacks[notebook]?.count ?? 0 }
}

extension EditorSession {
    /// Attach a link with extras to the selected object; optionally create
    /// the backlink on the target page (cancellable by the toggle).
    func owlAttachLinkE(_ link: PageLink, kind: String?, region: CGRect?,
                        date: String?, backlink: Bool) {
        guard let selection else { return }
        document.updateItems(onPage: selection.pageID, actionName: "添加链接") { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
            items[index].attachedLink = link
            items[index].owlLinkKind = kind
            items[index].owlLinkRegion = region
            items[index].owlLinkDate = date
        }
        if backlink, let targetID = link.target,
           let target = document.pages.first(where: { $0.id == targetID }) {
            var back = PageItem(
                content: .link(PageLink(target: selection.pageID, label: "回链")),
                center: CGPoint(x: target.size.width - 110, y: 60),
                size: CGSize(width: 140, height: 36))
            back.owlIsBacklink = true
            tagCurrentLayer(&back)
            let placed = back
            document.updateItems(onPage: targetID, actionName: "创建回链") { $0.append(placed) }
        }
        canvas?.refreshItemViews()
        owlEditNotice = backlink && link.target != nil
            ? "链接已附上，目标页已生成回链" : "链接已附上"
    }

    func owlRemoveBacklinks() {
        guard let page = shownPage else { return }
        var count = 0
        document.updateItems(onPage: page.id, actionName: "取消回链") { items in
            count = items.filter(\.owlIsBacklink).count
            items.removeAll { $0.owlIsBacklink }
        }
        canvas?.refreshItemViews()
        owlEditNotice = count > 0 ? "已取消本页 \(count) 条回链" : "本页没有回链"
    }

    /// Open the selected object's link through the return stack, honouring
    /// region targets and confirming external hosts the first time.
    /// Returns a host to confirm, or nil when it opened.
    @discardableResult
    func owlOpenSelectedLink(confirmedHost: Bool = false) -> String? {
        guard let selection, let item = selectedItem, let link = item.tapLink else {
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
            follow(link, from: selection.pageID)
        case .page(let target):
            guard let index = document.index(of: target) else {
                owlEditNotice = "链接目标已删除，可在下方重新指定或移除"
                return nil
            }
            OwlLinkStack.push(selection.pageID, notebook: document.id)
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
            owlEditNotice = "已打开链接（返回栈 \(OwlLinkStack.depth(notebook: document.id)) 层）"
        case .notebook:
            OwlLinkStack.push(selection.pageID, notebook: document.id)
            follow(link, from: selection.pageID)
        }
        return nil
    }

    func owlLinkBack() {
        guard let pageID = OwlLinkStack.pop(notebook: document.id),
              let index = document.index(of: pageID) else {
            owlEditNotice = "返回栈已空"
            return
        }
        go(to: index)
        owlEditNotice = "已返回（还剩 \(OwlLinkStack.depth(notebook: document.id)) 层）"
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
        guard let page = shownPage else { return }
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
    var id: String { "\(pageID.uuidString)-\(title)" }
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
                for item in page.items where item.text?.isBold == true {
                    if let text = item.text?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                       !text.isEmpty {
                        entries.append(OwlDirEntry(title: String(text.prefix(40)),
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
        guard let page = shownPage, !document.isReadOnly else { return }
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
        tagCurrentLayer(&title)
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
            tagCurrentLayer(&link)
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
    /// pages, with the page count reported before it lands via preview.
    func owlGridPageCount(cells: Int, columns: Int, rowsPerPage: Int) -> Int {
        let perPage = max(columns * rowsPerPage, 1)
        return max((cells + perPage - 1) / perPage, 1)
    }

    func owlCreateGrid(kind: String, columns: Int) {
        guard let page = shownPage, !document.isReadOnly else { return }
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
                tagCurrentLayer(&link)
                return link
            }
        }
        let perPage = columns * rowsPerPage
        let first = gridItems(cells.prefix(perPage),
                              origin: CGPoint(x: centre.x - CGFloat(columns - 1) * 75,
                                              y: centre.y - 160))
        document.updateItems(onPage: page.id, actionName: "生成网格") { items in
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
            document.insertPages(extraPages, at: currentPage + 1, actionName: "网格分页")
        }
        canvas?.refreshItemViews()
        owlEditNotice = "网格已生成 \(cells.count) 格"
            + (pageCount > 1 ? "，放不下自动分页共 \(pageCount) 页" : "")
            + "；网格链接随导出检查"
    }

    struct OwlNetNode: Identifiable {
        var id: UUID
        var title: String
        var depth: Int
        var preview: String
        var isBacklink: Bool
        var isCrossNotebook: Bool
    }

    /// Relation network from the current page: BFS by depth with a visited
    /// set (cycles terminate), optional backlinks and cross-notebook nodes.
    func owlRelationNetwork(depth: Int, includeBacklinks: Bool,
                            includeCross: Bool, limit: Int) -> (nodes: [OwlNetNode], truncated: Bool) {
        guard let start = shownPage else { return ([], false) }
        func title(of page: NotebookPage) -> String {
            if let sub = page.owlSubTitle, !sub.isEmpty { return sub }
            if let bookmark = page.bookmark, !bookmark.isEmpty { return bookmark }
            let index = document.index(of: page.id) ?? 0
            return "第 \(index + 1) 页"
        }
        // Forward and reverse indexes, rebuilt from the links themselves.
        var forward: [UUID: [UUID]] = [:]
        var reverse: [UUID: [UUID]] = [:]
        var cross: [UUID: [String]] = [:]
        for page in document.pages {
            for item in page.items {
                guard let link = item.tapLink else { continue }
                switch link.destination {
                case .page(let target):
                    forward[page.id, default: []].append(target)
                    reverse[target, default: []].append(page.id)
                case .notebook(_, _, let name):
                    cross[page.id, default: []].append(name.isEmpty ? "其他笔记本" : name)
                case .web:
                    break
                }
                if let child = item.subpageID {
                    forward[page.id, default: []].append(child)
                    reverse[child, default: []].append(page.id)
                }
            }
        }
        var visited: Set<UUID> = [start.id]
        var nodes = [OwlNetNode(id: start.id, title: title(of: start), depth: 0,
                                preview: Self.pagePreviewLines(start).first ?? "",
                                isBacklink: false, isCrossNotebook: false)]
        var frontier = [start.id]
        var truncated = false
        for level in 1...max(depth, 1) {
            var next: [UUID] = []
            for pageID in frontier {
                var targets = forward[pageID] ?? []
                var backlinkTargets: [UUID] = []
                if includeBacklinks { backlinkTargets = reverse[pageID] ?? [] }
                for target in targets + backlinkTargets {
                    guard !visited.contains(target),
                          let page = document.pages.first(where: { $0.id == target })
                    else { continue }
                    if nodes.count >= limit { truncated = true; continue }
                    visited.insert(target)
                    next.append(target)
                    nodes.append(OwlNetNode(
                        id: target, title: title(of: page), depth: level,
                        preview: Self.pagePreviewLines(page).first ?? "",
                        isBacklink: backlinkTargets.contains(target) && !targets.contains(target),
                        isCrossNotebook: false))
                }
                if includeCross {
                    for name in cross[pageID] ?? [] {
                        if nodes.count >= limit { truncated = true; continue }
                        nodes.append(OwlNetNode(id: UUID(), title: name, depth: level,
                                                preview: "跨本链接", isBacklink: false,
                                                isCrossNotebook: true))
                    }
                }
            }
            frontier = next
            if frontier.isEmpty { break }
        }
        return (nodes, truncated)
    }
}
