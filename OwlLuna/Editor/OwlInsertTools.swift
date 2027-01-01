import SwiftUI

/// What the ⓘ beside a just-read stroke can still turn it into.
struct OwlShapeDisclosure: Equatable {
    enum Kind: Equatable {
        /// The loop selected the ink inside it; it can still become a shape or raw ink.
        case selection
        /// The rough stroke was tidied into a shape; it can still select or go back to raw.
        case shape
    }

    var kind: Kind
    /// The stroke's outline in page-stack points, for selecting what is inside it.
    var outline: [CGPoint]
}

extension EditorSession {
    /// 要原始笔迹: undo the reading, giving the stroke back as drawn.
    func disclosureRaw() {
        guard shapeDisclosure != nil else { return }
        shapeDisclosure = nil
        let name = document.undoManager.undoActionName
        if name == String(localized: "Straighten Shape") || name == String(localized: "Circle to Select") {
            document.undoManager.undo()
            if mode == .selecting { enter(.writing) }
        }
    }

    /// 要选择: the tidied shape becomes a loop selecting the ink inside it.
    func disclosureSelect() {
        guard let disclosure = shapeDisclosure, disclosure.kind == .shape else { return }
        shapeDisclosure = nil
        if document.undoManager.undoActionName == String(localized: "Straighten Shape") {
            document.undoManager.undo()
        }
        selectInk(inside: disclosure.outline)
    }

    /// 要形状: the selecting loop is kept as the circle it reads as.
    func disclosureShape() {
        guard shapeDisclosure?.kind == .selection else { return }
        shapeDisclosure = nil
        canvas?.keepHeldLoop()
    }
}

/// ZoomNotes' insert tools OwlLuna was missing: tables, sub-pages and the symbol library,
/// plus links attached to any object. The panels keep Build19's Design look; only the
/// operation logic follows the spec (insert, double-tap to drill in / edit, return bar).
extension EditorSession {
    // MARK: Tables

    func addTable(rows: Int, cols: Int) {
        let table = OwlTable(rows: rows, cols: cols)
        addItem(.table(table), size: OwlTableArt.size(rows: table.rows, cols: table.cols),
                actionName: String(localized: "插入表格"))
    }

    /// One undo step for an edit to the selected table.
    func updateSelectedTable(_ change: (inout OwlTable) -> Void) {
        guard let selection, var table = selectedItem?.table else { return }
        change(&table)
        document.updateItems(onPage: selection.pageID, actionName: String(localized: "编辑表格")) { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
            items[index].content = .table(table)
        }
        canvas?.refreshItemViews()
    }

    // MARK: Sub-pages

    /// Inserts a sub-page in the middle of the current page: a new child page (kept right
    /// after its parent, named and marked as a sub-page) and its preview on this page,
    /// selected so it can be moved and sized like any object. Sub-pages nest: a child
    /// page can hold previews of its own.
    func addSubpage(title: String) {
        guard !document.isReadOnly, let parent = shownPage else { return }
        let defaults = UserDefaults.standard
        let fallbackTitle = defaults.string(forKey: "owlSubpageDefaultTitle") ?? ""
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? fallbackTitle : trimmed
        var child = document.newPage(after: currentPage)
        // Sub-page default size from Page Settings, when the reader set one.
        let subWidth = defaults.double(forKey: "owlSubpageDefaultWidth")
        let subHeight = defaults.double(forKey: "owlSubpageDefaultHeight")
        if subWidth >= 100, subHeight >= 100 {
            child.size = CGSize(width: subWidth, height: subHeight)
        }
        child.owlParentID = parent.id
        child.owlSubTitle = name.isEmpty ? nil : name
        child.owlSubDocID = child.id
        var preview = PageItem(content: .subpage(child.id), center: .zero, size: OwlSubpageArt.defaultSize)
        preview.subpageTitle = name
        guard tagCurrentLayer(&preview, onPage: parent.id) else { return }
        document.undoManager.beginUndoGrouping()
        defer {
            document.undoManager.endUndoGrouping()
            document.undoManager.setActionName("插入子页面")
        }
        let centre = canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: parent.size.width / 2, y: parent.size.height / 2)
        preview.center = centre
        document.insertPages([child], at: currentPage + 1, actionName: "插入子页面")
        document.updateItems(onPage: parent.id, actionName: String(localized: "插入子页面")) { $0.append(preview) }
        canvas?.select(ItemSelection(pageID: parent.id, itemID: preview.id))
        LegacyAccessibility.Announcement(String(localized: "子页面已插入，点按预览进入，长按可编辑")).post()
    }

    func renameSelectedSubpage(_ title: String) {
        guard let selection, let childID = selectedItem?.subpageID, owlEditableSubpageEntry() else { return }
        document.undoManager.beginUndoGrouping()
        defer {
            document.undoManager.endUndoGrouping()
            document.undoManager.setActionName("子页面改名")
        }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        document.updateItems(onPage: selection.pageID, actionName: String(localized: "子页面改名")) { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
            items[index].subpageTitle = name
        }
        for var child in owlSubDocPages(of: childID) {
            child.owlSubTitle = name.isEmpty ? nil : name
            document.replacePage(child)
        }
        canvas?.refreshItemViews()
    }

    // MARK: Links on objects

    /// Attaches a link to the selected object (or takes it off with nil): tapping the
    /// object then follows the link, as a ZoomNotes polygon link does.
    func setAttachedLink(_ link: PageLink?) {
        guard let selection else { return }
        document.updateItems(onPage: selection.pageID,
                             actionName: link == nil ? String(localized: "移除链接") : String(localized: "添加链接")) { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
            items[index].attachedLink = link
        }
        canvas?.refreshItemViews()
    }

    // MARK: Symbols

    /// Saves the selected object into the symbol library, to place again anywhere.
    @discardableResult
    func saveSelectedAsSymbol(name: String) -> Bool {
        guard let item = selectedItem, item.content != .unknown else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = OwlSymbolLibrary.add(item, name: trimmed.isEmpty ? String(localized: "我的符号") : trimmed)
        if saved != nil {
            LegacyAccessibility.Announcement(String(localized: "已存入符号库")).post()
        }
        return saved != nil
    }

    /// Places a saved symbol as a fresh copy of the object it was saved from.
    func insertSymbol(_ symbol: OwlSymbolLibrary.Saved) {
        guard var item = OwlSymbolLibrary.item(from: symbol), !document.isReadOnly,
              document.pages.indices.contains(currentPage) else { return }
        let page = document.pages[currentPage]
        // Oversized symbols fit the visible page, keeping their ratio.
        let visible = canvas?.visibleRect(ofPage: currentPage)
            ?? CGRect(origin: .zero, size: page.size)
        if item.size.width > visible.width * 0.9 || item.size.height > visible.height * 0.9 {
            let scale = min(visible.width * 0.9 / max(item.size.width, 1),
                            visible.height * 0.9 / max(item.size.height, 1))
            item.size = CGSize(width: item.size.width * scale,
                               height: item.size.height * scale)
            owlEditNotice = "符号过大，已等比适应视口"
        }
        item.center = canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2)
        guard tagCurrentLayer(&item, onPage: page.id) else { return }
        document.updateItems(onPage: page.id, actionName: String(localized: "插入符号")) { $0.append(item) }
        canvas?.select(ItemSelection(pageID: page.id, itemID: item.id))
    }

    /// Places a built-in glyph as a text box holding it.
    func insertGlyph(_ glyph: String) {
        var box = TextBox(string: glyph)
        box.fontSize = 36
        box.alignment = .center
        addItem(.text(box), size: CGSize(width: 64, height: box.height(width: 64)),
                actionName: String(localized: "插入符号"))
    }
}

// MARK: - Panels

/// A table's look beyond its cells, kept in the item's raw keys so older
/// builds keep it untouched. The panel preview and the page renderer
/// (OwlTableArt) both honour all of it, in the editor and in exports.
struct OwlTableStyle: Equatable {
    var lineHex = "1C2130"
    var lineWidth = 1.0
    var fillHex = "FFFFFF"
    var headerHex = "F2C14E"
    var alternateRows = true
    var shadow = false
    var hasText = true
    var cornerRadius = 6.0
    var cellAlignment = "leading"
    var fontSize = 14.0
    /// "row,col,rowSpan,colSpan" entries joined by ";".
    var merged = ""

    init() {}

    init(item: PageItem?) {
        guard let raw = item?.raw else { return }
        lineHex = raw["owlTableLine"]?.stringValue ?? lineHex
        lineWidth = raw["owlTableLineWidth"]?.doubleValue ?? lineWidth
        fillHex = raw["owlTableFill"]?.stringValue ?? fillHex
        headerHex = raw["owlTableHeaderFill"]?.stringValue ?? headerHex
        alternateRows = raw["owlTableAltRows"]?.boolValue ?? alternateRows
        shadow = raw["owlTableShadow"]?.boolValue ?? shadow
        hasText = raw["owlTableHasText"]?.boolValue ?? hasText
        cornerRadius = raw["owlTableCorner"]?.doubleValue ?? cornerRadius
        cellAlignment = raw["owlTableAlign"]?.stringValue ?? cellAlignment
        fontSize = raw["owlTableFontSize"]?.doubleValue ?? fontSize
        merged = raw["owlTableMerged"]?.stringValue ?? merged
    }

    func apply(to item: inout PageItem) {
        item.raw["owlTableLine"] = .string(lineHex)
        item.raw["owlTableLineWidth"] = .number(lineWidth)
        item.raw["owlTableFill"] = .string(fillHex)
        item.raw["owlTableHeaderFill"] = .string(headerHex)
        item.raw["owlTableAltRows"] = .bool(alternateRows)
        item.raw["owlTableShadow"] = .bool(shadow)
        item.raw["owlTableHasText"] = .bool(hasText)
        item.raw["owlTableCorner"] = .number(cornerRadius)
        item.raw["owlTableAlign"] = .string(cellAlignment)
        item.raw["owlTableFontSize"] = .number(fontSize)
        item.raw["owlTableMerged"] = merged.isEmpty ? nil : .string(merged)
    }

    var merges: [(row: Int, col: Int, rowSpan: Int, colSpan: Int)] {
        merged.split(separator: ";").compactMap { part in
            let values = part.split(separator: ",").compactMap { Int($0) }
            guard values.count == 4 else { return nil }
            return (values[0], values[1], values[2], values[3])
        }
    }

    mutating func setMerges(_ list: [(row: Int, col: Int, rowSpan: Int, colSpan: Int)]) {
        merged = list.map { "\($0.row),\($0.col),\($0.rowSpan),\($0.colSpan)" }.joined(separator: ";")
    }
}

extension EditorSession {
    /// One undo step for a table's look (raw keys), beside its cells.
    func updateSelectedTableStyle(_ style: OwlTableStyle) {
        guard let selection else { return }
        document.updateItems(onPage: selection.pageID, actionName: String(localized: "编辑表格")) { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
            style.apply(to: &items[index])
        }
        canvas?.refreshItemViews()
    }

    func addTable(rows: Int, cols: Int, style: OwlTableStyle) {
        addTable(rows: rows, cols: cols)
        updateSelectedTableStyle(style)
    }
}

/// Saved table styles (the Saved tab), kept in UserDefaults.
enum OwlSavedTables {
    struct Saved: Identifiable, Codable {
        var id = UUID()
        var name: String
        var rows: Int
        var cols: Int
        var headerRow: Bool
        var lineHex: String
        var fillHex: String
        var headerHex: String
        // The rest of the style; absent in styles saved by older builds.
        var lineWidth: Double?
        var alternateRows: Bool?
        var shadow: Bool?
        var hasText: Bool?
        var cornerRadius: Double?
        var cellAlignment: String?
        var fontSize: Double?
    }

    private static let key = "owlSavedTables"

    static func load() -> [Saved] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([Saved].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [Saved]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// The table panel, ZoomNotes' six tabs (Style / Border / Fill / Cells / Shape /
/// Saved) in Build19 style, anchored — not a full-page sheet. Editing a placed
/// table also edits its cells; a new one is sized first.
struct OwlTablePanel: View {
    @ObservedObject var session: EditorSession
    var editing: OwlTable? = nil
    var close: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var tab = "style"
    @State private var rows = 3
    @State private var cols = 3
    @State private var draft: OwlTable?
    @State private var style = OwlTableStyle()
    @State private var savedTables: [OwlSavedTables.Saved] = []
    @State private var loaded = false
    @State private var newHeaderRow = true
    @State private var mergeRow = 0
    @State private var mergeCol = 0
    @State private var mergeRowSpan = 1
    @State private var mergeColSpan = 2

    private let tabs: [(key: String, name: String)] = [
        ("style", "样式"), ("border", "边框"), ("fill", "底纹"),
        ("cells", "单元格"), ("shape", "外形"), ("saved", "已保存"),
    ]

    private func finish() {
        if let close { close() } else { dismiss() }
    }

    /// "RRGGBB" or a pen tint's "RRGGBBAA", as the RRGGBB the preview draws.
    static func rgb(_ hex: String) -> UInt32 {
        let value = UInt32(hex, radix: 16) ?? 0x1C2130
        return hex.count == 8 ? value >> 8 : value
    }

    var body: some View {
        PanelChrome(fill: Color.board, done: finish) {
            Text(draft == nil ? "插入表格" : "编辑表格")
        } content: {
            VStack(spacing: 0) {
                HStack(spacing: Space.x1) {
                        ForEach(tabs, id: \.key) { entry in
                            Button { tab = entry.key } label: {
                                Text(entry.name)
                                    .font(.footnote.weight(tab == entry.key ? .semibold : .regular))
                                    .foregroundStyle(Color.ink)
                                    .padding(.horizontal, Space.x2)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(tab == entry.key ? Color.well : Color.paper, in: Capsule())
                                    .overlay { Capsule().strokeBorder(tab == entry.key ? Color.accentColor : Color.hairline) }
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("editor.table.tab.\(entry.key)")
                        }
                    }
                .padding(.horizontal, Space.x3)
                .padding(.vertical, Space.x2)
                HairlineRule()
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.x4) {
                        preview
                        tabContent
                    }
                    .padding(Space.x4)
                }
                HairlineRule()
                HStack(spacing: Space.x2) {
                    Button("取消") { finish() }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                    Button(draft == nil ? "插入表格" : "完成") { confirm() }
                        .buttonStyle(.owlLuna(.primary, compact: true))
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("editor.table.confirm")
                }
                .padding(Space.x3)
            }
            .frame(width: 440)
            .frame(maxHeight: 680)
        }
        .onAppear(perform: load)
        .accessibilityIdentifier("editor.table.panel")
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        savedTables = OwlSavedTables.load()
        if let editing {
            draft = editing
            rows = editing.rows
            cols = editing.cols
            style = OwlTableStyle(item: session.selectedItem)
        }
    }

    private var currentTable: OwlTable {
        draft ?? OwlTable(rows: rows, cols: cols, headerRow: newHeaderRow)
    }

    private var preview: some View {
        let table = currentTable
        return GeometryReader { geo in
            let width = geo.size.width
            let height = CGFloat(table.rows) * 36
            ZStack(alignment: .topLeading) {
                ForEach(0..<table.rows, id: \.self) { row in
                    ForEach(0..<table.cols, id: \.self) { col in
                        let covered = style.merges.contains {
                            row >= $0.row && row < $0.row + $0.rowSpan
                                && col >= $0.col && col < $0.col + $0.colSpan
                                && !(row == $0.row && col == $0.col)
                        }
                        let rect = table.cellRect(row: row, col: col,
                                                  in: CGSize(width: width, height: height))
                        Text(covered || !style.hasText ? "" : table.cell(row: row, col: col))
                            .font(.system(size: CGFloat(style.fontSize),
                                          weight: table.headerRow && row == 0 ? .semibold : .regular))
                            .foregroundStyle(Color.ink)
                            .lineLimit(1)
                            .frame(width: max(rect.width - 16, 1), height: rect.height,
                                   alignment: style.cellAlignment == "center" ? .center
                                       : style.cellAlignment == "trailing" ? .trailing : .leading)
                            .padding(.horizontal, Space.x2)
                            .background(cellColour(row: row, header: table.headerRow))
                            .overlay {
                                Rectangle().strokeBorder(Color(hex: Self.rgb(style.lineHex)),
                                                         lineWidth: CGFloat(style.lineWidth))
                            }
                            .offset(x: rect.minX, y: rect.minY)
                    }
                }
                // Drag separators: handles on column/row edges (E03).
                if draft != nil {
                    ForEach(1..<table.cols, id: \.self) { col in
                        Circle().fill(Color.accentColor)
                            .frame(width: 16, height: 16)
                            .offset(x: CGFloat(table.colEdges[col]) * width - 8, y: -8)
                            .gesture(DragGesture().onChanged { value in
                                var edited = currentTable
                                edited.dragColSeparator(col, to: Double(value.location.x / width))
                                draft = edited
                            })
                            .accessibilityLabel(Text("拖动第 \(col) 条列分隔线"))
                    }
                    ForEach(1..<table.rows, id: \.self) { row in
                        Circle().fill(Color.accentColor)
                            .frame(width: 16, height: 16)
                            .offset(x: -8, y: CGFloat(table.rowEdges[row]) * height - 8)
                            .gesture(DragGesture().onChanged { value in
                                var edited = currentTable
                                edited.dragRowSeparator(row, to: Double(value.location.y / height))
                                draft = edited
                            })
                            .accessibilityLabel(Text("拖动第 \(row) 条行分隔线"))
                    }
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
        }
        .frame(height: CGFloat(table.rows) * 36)
        .clipShape(RoundedRectangle(cornerRadius: CGFloat(style.cornerRadius)))
        .overlay {
            RoundedRectangle(cornerRadius: CGFloat(style.cornerRadius))
                .strokeBorder(Color(hex: Self.rgb(style.lineHex)),
                              lineWidth: CGFloat(style.lineWidth))
        }
        .shadow(color: style.shadow ? .black.opacity(0.25) : .clear, radius: 6, y: 3)
    }

    private func cellColour(row: Int, header: Bool) -> Color {
        if header, row == 0 {
            return Color(hex: UInt32(style.headerHex, radix: 16) ?? 0xF2C14E).opacity(0.55)
        }
        if style.alternateRows, row % 2 == 1 {
            return Color(hex: UInt32(style.fillHex, radix: 16) ?? 0xFFFFFF).opacity(0.75)
        }
        return Color(hex: UInt32(style.fillHex, radix: 16) ?? 0xFFFFFF)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case "border": borderTab
        case "fill": fillTab
        case "cells": cellsTab
        case "shape": shapeTab
        case "saved": savedTab
        default: styleTab
        }
    }

    private var styleTab: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Stepper("行数：\(rows)", value: $rows, in: OwlTable.rowRange)
                .accessibilityIdentifier("editor.table.rows")
                .legacyOnChange(of: rows) { _, value in
                    if draft != nil { draft = currentTable.resized(rows: value, cols: cols) }
                }
            Stepper("列数：\(cols)", value: $cols, in: OwlTable.columnRange)
                .accessibilityIdentifier("editor.table.cols")
                .legacyOnChange(of: cols) { _, value in
                    if draft != nil { draft = currentTable.resized(rows: rows, cols: value) }
                }
            Toggle("第一行作表头", isOn: Binding(
                get: { draft?.headerRow ?? newHeaderRow },
                set: { value in
                    if draft == nil { newHeaderRow = value }
                    else { draft?.headerRow = value }
                }))
                .foregroundStyle(Color.ink)
                .accessibilityIdentifier("editor.table.header")
            Toggle("文字入表（Has text）", isOn: $style.hasText).foregroundStyle(Color.ink)
            Toggle("投影", isOn: $style.shadow).foregroundStyle(Color.ink)
            if draft != nil {
                rowColumnControls
            }
            Text("表格放在当前页中间，之后可拖动缩放；双击表格编辑单元格。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
        .font(.subheadline)
    }

    @State private var deleteRowIndex = 0
    @State private var deleteColIndex = 0
    @State private var confirmDeleteRow = false
    @State private var confirmDeleteCol = false

    private var rowColumnControls: some View {
        let table = currentTable
        let rowImpact = table.deletionImpact(row: min(deleteRowIndex, table.rows - 1))
        let colImpact = table.deletionImpact(col: min(deleteColIndex, table.cols - 1))
        return VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: Space.x2) {
                Button("加一行") { draft?.insertRow(at: currentTable.rows); rows = currentTable.rows }
                Button("加一列") { draft?.insertColumn(at: currentTable.cols); cols = currentTable.cols }
                Button("行列均分") {
                    draft?.owlRowWeights = []
                    draft?.owlColWeights = []
                }
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
            .font(.caption)
            Text("拖预览边缘的圆点改单行高/列宽，页面与导出同样呈现。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            HStack(spacing: Space.x3) {
                Stepper("删第 \(deleteRowIndex + 1) 行", value: $deleteRowIndex,
                        in: 0...max(table.rows - 1, 0))
                Stepper("删第 \(deleteColIndex + 1) 列", value: $deleteColIndex,
                        in: 0...max(table.cols - 1, 0))
            }
            .font(.caption)
            if !rowImpact.isEmpty {
                Text("删第 \(deleteRowIndex + 1) 行会带走 \(rowImpact.count) 个有内容单元格：\(rowImpact.prefix(4).joined(separator: "、"))")
                    .font(.footnote).foregroundStyle(Color.red)
            }
            if !colImpact.isEmpty {
                Text("删第 \(deleteColIndex + 1) 列会带走 \(colImpact.count) 个有内容单元格：\(colImpact.prefix(4).joined(separator: "、"))")
                    .font(.footnote).foregroundStyle(Color.red)
            }
            HStack(spacing: Space.x2) {
                Button(confirmDeleteRow ? "确认删行" : "删行…", role: .destructive) {
                    if rowImpact.isEmpty || confirmDeleteRow {
                        draft?.deleteRow(at: min(deleteRowIndex, currentTable.rows - 1))
                        rows = currentTable.rows
                        confirmDeleteRow = false
                    } else {
                        confirmDeleteRow = true
                    }
                }
                Button(confirmDeleteCol ? "确认删列" : "删列…", role: .destructive) {
                    if colImpact.isEmpty || confirmDeleteCol {
                        draft?.deleteColumn(at: min(deleteColIndex, currentTable.cols - 1))
                        cols = currentTable.cols
                        confirmDeleteCol = false
                    } else {
                        confirmDeleteCol = true
                    }
                }
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
            .font(.caption)
        }
    }

    private let colourChoices: [(name: String, hex: String)] = [
        ("墨", "1C2130"), ("钴蓝", "264DE1"), ("番茄", "D9402E"), ("苔绿", "4C8C4C"),
        ("芥末", "F2C14E"), ("白", "FFFFFF"), ("米", "F7F0DC"), ("灰", "9AA0AE"),
        ("粉", "F2C9C4"), ("天蓝", "BFD9EA"),
    ]

    private func colourRow(_ title: String, hex: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text(title).foregroundStyle(Color.ink)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 30), spacing: Space.x2)], alignment: .leading, spacing: Space.x2) {
                    ForEach(colourChoices, id: \.hex) { choice in
                        Button { hex.wrappedValue = choice.hex } label: {
                            Circle()
                                .fill(Color(hex: UInt32(choice.hex, radix: 16) ?? 0))
                                .frame(width: 30, height: 30)
                                .overlay {
                                    Circle().strokeBorder(hex.wrappedValue == choice.hex
                                                          ? Color.accentColor : Color.hairline,
                                                          lineWidth: hex.wrappedValue == choice.hex ? 2.5 : 1)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("\(title)\(choice.name)"))
                    }
            }
        }
        .font(.subheadline)
    }

    private var borderTab: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            colourRow("线条颜色", hex: $style.lineHex)
            HStack {
                Text("线粗").foregroundStyle(Color.ink)
                Slider(value: $style.lineWidth, in: 0.5...4, step: 0.5)
                Text(String(format: "%.1f pt", style.lineWidth))
                    .monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            .font(.subheadline)
            Toggle("投影", isOn: $style.shadow).foregroundStyle(Color.ink).font(.subheadline)
        }
    }

    private var fillTab: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            colourRow("底纹颜色", hex: $style.fillHex)
            colourRow("表头底纹", hex: $style.headerHex)
            Toggle("行列交替色", isOn: $style.alternateRows)
                .foregroundStyle(Color.ink).font(.subheadline)
        }
    }

    private var cellsTab: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            if draft != nil {
                cellGrid
            } else {
                Text("插入后双击表格，在这里填单元格。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            }
            HStack(spacing: Space.x2) {
                Text("对齐").foregroundStyle(Color.ink)
                ForEach([("leading", "左"), ("center", "中"), ("trailing", "右")], id: \.0) { entry in
                    Button(entry.1) { style.cellAlignment = entry.0 }
                        .buttonStyle(.owlLuna(style.cellAlignment == entry.0 ? .primary : .secondary,
                                               compact: true))
                }
            }
            .font(.subheadline)
            HStack {
                Text("字号").foregroundStyle(Color.ink)
                Slider(value: $style.fontSize, in: 10...24, step: 1)
                Text("\(Int(style.fontSize))").monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            .font(.subheadline)
            mergeControls
        }
    }

    private var cellGrid: some View {
        let table = currentTable
        return VStack(spacing: 0) {
            ForEach(0..<table.rows, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<table.cols, id: \.self) { col in
                        TextField(table.headerRow && row == 0 ? "表头" : "单元格",
                                  text: Binding(get: { draft?.cell(row: row, col: col) ?? "" },
                                                set: { draft?.setCell(row: row, col: col, $0) }))
                            .font(table.headerRow && row == 0 ? .subheadline.weight(.semibold) : .subheadline)
                            .foregroundStyle(Color.ink)
                            .padding(.horizontal, Space.x2)
                            .frame(minHeight: 40)
                            .background(table.headerRow && row == 0 ? Color.well : Color.paper)
                            .overlay { Rectangle().strokeBorder(Color.hairline) }
                            .accessibilityIdentifier("editor.table.cell.\(row).\(col)")
                    }
                }
            }
        }
        .clipShape(RoundedRectangle.plate)
        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
    }

    private var mergeControls: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("合并 / 拆分单元格").metaStyle(.footnote)
            HStack(spacing: Space.x2) {
                Stepper("行 \(mergeRow + 1)", value: $mergeRow, in: 0...max(currentTable.rows - 1, 0))
                Stepper("列 \(mergeCol + 1)", value: $mergeCol, in: 0...max(currentTable.cols - 1, 0))
            }
            .font(.caption)
            HStack(spacing: Space.x2) {
                Stepper("跨 \(mergeRowSpan) 行", value: $mergeRowSpan, in: 1...max(currentTable.rows, 1))
                Stepper("跨 \(mergeColSpan) 列", value: $mergeColSpan, in: 1...max(currentTable.cols, 1))
            }
            .font(.caption)
            HStack(spacing: Space.x2) {
                Button("合并") { merge() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                Button("拆分全部") { style.merged = "" }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .disabled(style.merged.isEmpty)
            }
            if !style.merges.isEmpty {
                Text("已合并 \(style.merges.count) 处；合并区的文字保留在左上格，页面上按合并区绘制。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
    }

    private func merge() {
        guard mergeRowSpan > 1 || mergeColSpan > 1 else { return }
        var list = style.merges.filter { !($0.row == mergeRow && $0.col == mergeCol) }
        list.append((mergeRow, mergeCol, mergeRowSpan, mergeColSpan))
        style.setMerges(list)
        if draft != nil {
            var table = currentTable
            let kept = table.cell(row: mergeRow, col: mergeCol)
            for row in mergeRow..<min(mergeRow + mergeRowSpan, table.rows) {
                for col in mergeCol..<min(mergeCol + mergeColSpan, table.cols)
                where !(row == mergeRow && col == mergeCol) {
                    let text = table.cell(row: row, col: col)
                    if !text.isEmpty {
                        table.setCell(row: mergeRow, col: mergeCol,
                                      kept.isEmpty ? text : table.cell(row: mergeRow, col: mergeCol) + " " + text)
                    }
                    table.setCell(row: row, col: col, "")
                }
            }
            draft = table
        }
    }

    private var shapeTab: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack {
                Text("圆角").foregroundStyle(Color.ink)
                Slider(value: $style.cornerRadius, in: 0...24, step: 1)
                Text("\(Int(style.cornerRadius)) pt")
                    .monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            .font(.subheadline)
            Toggle("投影", isOn: $style.shadow).foregroundStyle(Color.ink).font(.subheadline)
            Text("外形（圆角/投影）保存在表格里，面板预览与页面上即时可见，导出同样呈现。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
    }

    private var savedTab: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Button("保存当前表格样式") {
                let table = currentTable
                savedTables.insert(OwlSavedTables.Saved(
                    name: "\(table.rows)×\(table.cols) 表格", rows: table.rows, cols: table.cols,
                    headerRow: table.headerRow, lineHex: style.lineHex,
                    fillHex: style.fillHex, headerHex: style.headerHex,
                    lineWidth: style.lineWidth, alternateRows: style.alternateRows,
                    shadow: style.shadow, hasText: style.hasText,
                    cornerRadius: style.cornerRadius, cellAlignment: style.cellAlignment,
                    fontSize: style.fontSize), at: 0)
                OwlSavedTables.save(savedTables)
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
            if savedTables.isEmpty {
                Text("还没有保存的表格样式。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            }
            ForEach(savedTables) { saved in
                HStack(spacing: Space.x3) {
                    Image(systemName: "tablecells").foregroundStyle(Color.ink)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(saved.name).foregroundStyle(Color.ink)
                        Text("\(saved.rows) 行 \(saved.cols) 列\(saved.headerRow ? " · 有表头" : "")")
                            .font(.caption).foregroundStyle(Color.textSecondary)
                    }
                    Spacer()
                    Button("套用") {
                        rows = saved.rows
                        cols = saved.cols
                        style.lineHex = saved.lineHex
                        style.fillHex = saved.fillHex
                        style.headerHex = saved.headerHex
                        if let value = saved.lineWidth { style.lineWidth = value }
                        if let value = saved.alternateRows { style.alternateRows = value }
                        if let value = saved.shadow { style.shadow = value }
                        if let value = saved.hasText { style.hasText = value }
                        if let value = saved.cornerRadius { style.cornerRadius = value }
                        if let value = saved.cellAlignment { style.cellAlignment = value }
                        if let value = saved.fontSize { style.fontSize = value }
                        newHeaderRow = saved.headerRow
                        if draft != nil {
                            draft = currentTable.resized(rows: saved.rows, cols: saved.cols)
                            draft?.headerRow = saved.headerRow
                        }
                        tab = "style"
                    }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    Button(role: .destructive) {
                        savedTables.removeAll { $0.id == saved.id }
                        OwlSavedTables.save(savedTables)
                    } label: {
                        Image(systemName: "trash").frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("删除已保存表格"))
                }
                .font(.subheadline)
                .padding(.horizontal, Space.x3)
                .frame(minHeight: 48)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            }
        }
    }

    private func confirm() {
        if let draft {
            session.updateSelectedTable { $0 = draft }
            session.updateSelectedTableStyle(style)
        } else {
            session.addTable(rows: rows, cols: cols, style: style)
            if !newHeaderRow {
                session.updateSelectedTable { $0.headerRow = false }
            }
        }
        finish()
    }
}

/// The symbol library (ZoomNotes Symbols), anchored in Build19 style: every
/// symbol set is its own strip, one under another, with all of its symbols
/// tiled in the strip — no entering a set to see or place its symbols.
/// Built-in glyph sets are strips too. Tap a symbol to place it; hold it for
/// preview, move-to-set, reorder, rename and delete. The selected object
/// can be saved into a chosen set from the top.
struct OwlSymbolPanel: View {
    @AppStorage(ZNDisclosureKeys.allMode) private var allTools = true
    @ObservedObject var session: EditorSession
    var close: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var saved: [OwlSymbolLibrary.Saved] = []
    @State private var sets: [OwlSymbolSets.Set_] = []
    @State private var search = ""
    @State private var renamingSet: OwlSymbolSets.Set_?
    @State private var setNameDraft = ""
    @State private var creatingSet = false
    @State private var renamingSymbol: OwlSymbolLibrary.Saved?
    @State private var symbolNameDraft = ""
    @State private var loaded = false
    @State private var symbolRefresh = 0
    /// ZoomNotes Symbols (9.5.0 p.82): `Symbols | Saved` segment; Saved is
    /// the staged-clip library, Select is the bottom-bar batch mode.
    @State private var tab = 0
    @State private var selecting = false

    private func finish() {
        if let close { close() } else { dismiss() }
    }

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: 68), spacing: Space.x2)] }

    private func symbols(in setID: UUID?) -> [OwlSymbolLibrary.Saved] {
        saved.filter { OwlSymbolSets.setID(of: $0.id) == setID }
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }

    private func glyphs(in set: (name: String, glyphs: [String])) -> [(name: String, glyph: String)] {
        OwlSymbolLibrary.glyphs.filter { set.glyphs.contains($0.glyph) }
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }

    @State private var newSetParent: UUID?
    @State private var showingSaveDraft = false
    @State private var showingBuiltinGlyphs = false

    var body: some View {
        let hasActivePick = session.selection != nil || !session.owlMultiIDs.isEmpty || session.owlHasLasso
        PanelChrome(fill: Color.board, done: finish, progressiveTools: true) {
            Text("符号库")
        } content: {
            VStack(spacing: 0) {
                segmentRow
                if tab == 0 && allTools { headerRow }
                HairlineRule()
                if tab == 1 {
                    OwlClipLibraryView(session: session)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.x3) {
                            if hasActivePick {
                                VStack(alignment: .leading, spacing: Space.x2) {
                                    Button {
                                        withAnimation(Motion.quick) { showingSaveDraft.toggle() }
                                    } label: {
                                        HStack(spacing: Space.x2) {
                                            Image(systemName: showingSaveDraft ? "chevron.down.circle.fill" : "plus.circle.fill")
                                                .foregroundStyle(Color.accentColor)
                                            Text("将当前选区存为新符号")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(Color.ink)
                                            Spacer()
                                            Text(showingSaveDraft ? "收起" : "展开")
                                                .font(.caption)
                                                .foregroundStyle(Color.textSecondary)
                                        }
                                        .padding(.horizontal, Space.x3)
                                        .frame(minHeight: 42)
                                        .background(Color.paper, in: RoundedRectangle.plate)
                                        .overlay { RoundedRectangle.plate.strokeBorder(Color.accentColor.opacity(0.45)) }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("editor.symbols.toggleSaveSelection")

                                    if showingSaveDraft {
                                        OwlSymbolSaveView(session: session) {
                                            sets = OwlSymbolSets.sets()
                                            symbolRefresh += 1
                                            showingSaveDraft = false
                                        }
                                        .padding(Space.x3)
                                        .background(Color.paper, in: RoundedRectangle.plate)
                                        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                                    }
                                }
                            }

                            OwlSymbolShelf(session: session, search: search, sets: sets, refresh: symbolRefresh,
                                           selecting: $selecting)

                            // 仅在存在历史单项旧符号时显示兼容分组，彻底杜绝空集重复占位
                            if !saved.isEmpty {
                                ForEach(sets) { set in
                                    if !symbols(in: set.id).isEmpty {
                                        savedStrip(name: set.name, setID: set.id, set: set)
                                    }
                                }
                                if !symbols(in: nil).isEmpty {
                                    savedStrip(name: sets.isEmpty ? "历史符号" : "未分组历史符号", setID: nil, set: nil)
                                }
                            }

                            // 内置基础图形符号收进可折叠抽屉（搜索非空时若命中自动展开）
                            let forceShowGlyphs = !search.isEmpty && OwlSymbolSets.glyphSets.contains { !glyphs(in: $0).isEmpty }
                            VStack(alignment: .leading, spacing: Space.x2) {
                                Button {
                                    withAnimation(Motion.quick) { showingBuiltinGlyphs.toggle() }
                                } label: {
                                    HStack {
                                        Label("内置常用标记与几何符号", systemImage: "sparkles.rectangle.stack")
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(Color.ink)
                                        Spacer()
                                        Image(systemName: (showingBuiltinGlyphs || forceShowGlyphs) ? "chevron.up" : "chevron.down")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Color.textSecondary)
                                    }
                                    .padding(.horizontal, Space.x3)
                                    .frame(minHeight: 40)
                                    .background(Color.well.opacity(0.6), in: RoundedRectangle.plate)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("editor.symbols.toggleBuiltinGlyphs")

                                if showingBuiltinGlyphs || forceShowGlyphs {
                                    ForEach(OwlSymbolSets.glyphSets, id: \.name) { set in
                                        glyphStrip(set)
                                    }
                                }
                            }
                        }
                        .padding(Space.x3)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                if tab == 0 {
                    HairlineRule()
                    bottomBar
                }
            }
            .frame(width: 368)
            .frame(idealHeight: 540, maxHeight: 640)
        }
        .onAppear(perform: load)
        .notice("创建符号集", isPresented: $creatingSet) {
            OwlField("符号集名称", text: $setNameDraft)
            OwlAction("取消", role: .cancel) {}
            OwlAction("创建") {
                let name = setNameDraft.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                _ = OwlSymbolSets.create(name: name, parentID: newSetParent)
                newSetParent = nil
                sets = OwlSymbolSets.sets()
                setNameDraft = ""
            }
        }
        .notice("符号集改名", isPresented: Binding(get: { renamingSet != nil },
                                                  set: { if !$0 { renamingSet = nil } })) {
            OwlField("名称", text: $setNameDraft)
            OwlAction("取消", role: .cancel) { renamingSet = nil }
            OwlAction("保存") {
                if let renamingSet {
                    OwlSymbolSets.rename(renamingSet.id,
                                         to: setNameDraft.trimmingCharacters(in: .whitespaces))
                    sets = OwlSymbolSets.sets()
                }
                renamingSet = nil
            }
        }
        .notice("符号改名", isPresented: Binding(get: { renamingSymbol != nil },
                                                set: { if !$0 { renamingSymbol = nil } })) {
            OwlField("名称", text: $symbolNameDraft)
            OwlAction("取消", role: .cancel) { renamingSymbol = nil }
            OwlAction("保存") {
                if let renamingSymbol {
                    renameSymbol(renamingSymbol, to: symbolNameDraft)
                }
                renamingSymbol = nil
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.symbols.panel")
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        saved = OwlSymbolLibrary.saved()
        sets = OwlSymbolSets.sets()
    }

    private var segmentRow: some View {
        Picker("符号库分段", selection: $tab) {
            Label("符号", systemImage: "face.smiling").tag(0)
            Label("暂存", systemImage: "tray.and.arrow.down").tag(1)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, Space.x4)
        .padding(.top, Space.x2)
        .frame(minHeight: 44)
        .accessibilityIdentifier("editor.symbols.segment")
    }

    /// Bottom action bar (ZoomNotes 9.5.0 p.82): `+ | ≡` left, `Select`
    /// right; Pin lives in the PanelChrome footer below.
    private var bottomBar: some View {
        HStack(spacing: Space.x2) {
            Button {
                newSetParent = nil
                setNameDraft = ""
                creatingSet = true
            } label: {
                Image(systemName: "plus").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(Text("新建符号集"))
            .accessibilityIdentifier("editor.symbols.newSet.bottom")
            Menu {
                Button {
                    newSetParent = nil
                    setNameDraft = ""
                    creatingSet = true
                } label: { Label("新建符号集", systemImage: "folder.badge.plus") }
                ForEach(sets) { set in
                    Menu(OwlSymbolSets.title(set.id, in: sets)) {
                        folderActions(set)
                        Button {
                            setNameDraft = set.name
                            renamingSet = set
                        } label: { Label("改名", systemImage: "pencil") }
                        Button {
                            OwlSymbolSets.move(set.id, by: -1)
                            sets = OwlSymbolSets.sets()
                        } label: { Label("上移", systemImage: "arrow.up") }
                        Button {
                            OwlSymbolSets.move(set.id, by: 1)
                            sets = OwlSymbolSets.sets()
                        } label: { Label("下移", systemImage: "arrow.down") }
                        Button(role: .destructive) {
                            OwlSymbolSets.remove(set.id)
                            sets = OwlSymbolSets.sets()
                            saved = OwlSymbolLibrary.saved()
                        } label: { Label("删除符号集（符号保留）", systemImage: "trash") }
                    }
                }
            } label: {
                Image(systemName: "line.3.horizontal").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(Text("符号集管理"))
            .accessibilityIdentifier("editor.symbols.setsMenu")
            Spacer(minLength: 0)
            Button(selecting ? "完成选择" : "选择") { selecting.toggle() }
                .frame(minHeight: 44)
                .accessibilityIdentifier("editor.symbols.select")
                .accessibilityAddTraits(selecting ? .isSelected : [])
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color.ink)
        .padding(.horizontal, Space.x3)
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.footnote)
                .foregroundStyle(Color.textSecondary)
            TextField("搜索符号…", text: $search)
                .font(.subheadline)
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.textSecondary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, Space.x3)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func folderActions(_ set: OwlSymbolSets.Set_) -> some View {
        Button("新建子文件夹") {
            newSetParent = set.id
            setNameDraft = ""
            creatingSet = true
        }
        Menu("移到…") {
            Button("顶层") { moveFolder(set.id, to: nil) }
            ForEach(sets) { target in
                if !OwlSymbolSets.path(target.id, in: sets).contains(where: { $0.id == set.id }) {
                    Button(OwlSymbolSets.title(target.id, in: sets)) { moveFolder(set.id, to: target.id) }
                }
            }
        }
    }

    private func moveFolder(_ id: UUID, to parent: UUID?) {
        OwlSymbolSets.reparent(id, to: parent)
        sets = OwlSymbolSets.sets()
    }

    /// One set strip: its name and count, its … menu, and every symbol in
    /// the set tiled under it.
    @ViewBuilder
    private func savedStrip(name: String, setID: UUID?, set: OwlSymbolSets.Set_?) -> some View {
        let members = symbols(in: setID)
        if search.isEmpty || !members.isEmpty {
            VStack(alignment: .leading, spacing: Space.x2) {
                HStack(spacing: Space.x2) {
                    Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(members.count) 个").font(.caption).foregroundStyle(Color.textSecondary)
                    Spacer(minLength: 0)
                    if let set {
                        Menu {
                            Button {
                                setNameDraft = set.name
                                renamingSet = set
                            } label: { Label("符号集改名", systemImage: "pencil") }
                            Button {
                                OwlSymbolSets.move(set.id, by: -1)
                                sets = OwlSymbolSets.sets()
                            } label: { Label("集合上移", systemImage: "arrow.up") }
                            Button {
                                OwlSymbolSets.move(set.id, by: 1)
                                sets = OwlSymbolSets.sets()
                            } label: { Label("集合下移", systemImage: "arrow.down") }
                            Divider()
                            Button(role: .destructive) {
                                OwlSymbolSets.remove(set.id)
                                sets = OwlSymbolSets.sets()
                                saved = OwlSymbolLibrary.saved()
                            } label: { Label("删除符号集（符号保留）", systemImage: "trash") }
                        } label: {
                            Image(systemName: "ellipsis")
                                .foregroundStyle(Color.textSecondary)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("符号集 \(set.name) 的操作"))
                    }
                }
                if members.isEmpty {
                    Text("这个集里还没有符号。选中页面上的图片、文字或表格，在上面存入；长按已有符号可移动到集。")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                } else {
                    LazyVGrid(columns: columns, spacing: Space.x3) {
                        ForEach(members) { symbol in
                            symbolTile(symbol, among: members)
                        }
                    }
                }
            }
            .padding(Space.x3)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("符号集 \(name)，\(members.count) 个"))
        }
    }

    private func symbolTile(_ symbol: OwlSymbolLibrary.Saved,
                            among members: [OwlSymbolLibrary.Saved]) -> some View {
        tile(label: symbol.name, systemImage: "seal") {
            session.insertSymbol(symbol)
            finish()
        }
        .heldMenu(Text(symbol.name)) {
            Button {} label: {
                Label(symbolPreview(symbol), systemImage: "seal")
            }
            .disabled(true)
            Button {
                session.insertSymbol(symbol)
                finish()
            } label: {
                Label("插入到当前页", systemImage: "plus.square.on.square")
            }
            if let index = members.firstIndex(where: { $0.id == symbol.id }) {
                if index > 0 {
                    Button {
                        OwlSymbolLibrary.swap(symbol.id, members[index - 1].id)
                        saved = OwlSymbolLibrary.saved()
                    } label: { Label("左移", systemImage: "arrow.left") }
                }
                if index < members.count - 1 {
                    Button {
                        OwlSymbolLibrary.swap(symbol.id, members[index + 1].id)
                        saved = OwlSymbolLibrary.saved()
                    } label: { Label("右移", systemImage: "arrow.right") }
                }
            }
            ForEach(sets) { set in
                Button {
                    OwlSymbolSets.assign(symbolID: symbol.id, to: set.id)
                    saved = OwlSymbolLibrary.saved()
                } label: {
                    Label("移动到集「\(set.name)」", systemImage: "folder")
                }
            }
            Button {
                OwlSymbolSets.assign(symbolID: symbol.id, to: nil)
                saved = OwlSymbolLibrary.saved()
            } label: {
                Label("移出集（未分组）", systemImage: "folder.badge.minus")
            }
            Button {
                symbolNameDraft = symbol.name
                renamingSymbol = symbol
            } label: {
                Label("改名", systemImage: "pencil")
            }
            Button(role: .destructive) { remove(symbol) } label: {
                Label("删除符号", systemImage: "trash")
            }
        }
        .accessibilityIdentifier("editor.symbols.saved.\(symbol.id.uuidString)")
    }

    @ViewBuilder
    private func glyphStrip(_ set: (name: String, glyphs: [String])) -> some View {
        let members = glyphs(in: set)
        if search.isEmpty || !members.isEmpty {
            VStack(alignment: .leading, spacing: Space.x2) {
                HStack(spacing: Space.x2) {
                    Text("内置符号 · \(set.name)")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(members.count) 个").font(.caption).foregroundStyle(Color.textSecondary)
                    Spacer(minLength: 0)
                }
                LazyVGrid(columns: columns, spacing: Space.x3) {
                    ForEach(members, id: \.glyph) { entry in
                        Button {
                            session.insertGlyph(entry.glyph)
                            finish()
                        } label: {
                            VStack(spacing: Space.x1) {
                                Text(entry.glyph).font(.title2).foregroundStyle(Color.ink)
                                Text(entry.name).font(.caption).foregroundStyle(Color.textSecondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 72)
                            .background(Color.board, in: RoundedRectangle.plate)
                            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("插入符号 \(entry.name)"))
                        .accessibilityIdentifier("editor.symbols.glyph.\(entry.name)")
                    }
                }
            }
            .padding(Space.x3)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("内置符号集 \(set.name)，\(members.count) 个"))
        }
    }

    private func tile(label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Space.x1) {
                Image(systemName: systemImage).font(.title3).foregroundStyle(Color.ink)
                Text(label).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(Color.board, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func symbolPreview(_ symbol: OwlSymbolLibrary.Saved) -> String {
        guard let value = try? JSONValue.parse(Data(symbol.itemJSON.utf8)),
              let item = PageItem(json: value) else { return symbol.name }
        let setName = OwlSymbolSets.setID(of: symbol.id)
            .flatMap { id in sets.first { $0.id == id }?.name } ?? "未分组"
        return "\(item.owlKindName) · \(Int(item.size.width))×\(Int(item.size.height)) · \(setName)"
    }

    private func remove(_ symbol: OwlSymbolLibrary.Saved) {
        OwlSymbolLibrary.remove(symbol.id)
        OwlSymbolSets.assign(symbolID: symbol.id, to: nil)
        saved.removeAll { $0.id == symbol.id }
    }

    private func renameSymbol(_ symbol: OwlSymbolLibrary.Saved, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty,
              let value = try? JSONValue.parse(Data(symbol.itemJSON.utf8)),
              let item = PageItem(json: value),
              let added = OwlSymbolLibrary.add(item, name: name) else { return }
        OwlSymbolSets.assign(symbolID: added.id, to: OwlSymbolSets.setID(of: symbol.id))
        OwlSymbolLibrary.remove(symbol.id)
        saved = OwlSymbolLibrary.saved()
    }
}
