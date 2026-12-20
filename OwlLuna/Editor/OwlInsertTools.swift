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
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var child = document.newPage(after: currentPage)
        child.owlParentID = parent.id
        child.owlSubTitle = name.isEmpty ? nil : name
        document.insertPages([child], at: currentPage + 1, actionName: String(localized: "插入子页面"))
        var preview = PageItem(content: .subpage(child.id), center: .zero, size: OwlSubpageArt.defaultSize)
        preview.subpageTitle = name
        tagCurrentLayer(&preview)
        // Placed through addItem for the visible centre and selection, keeping the title.
        let centre = canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: parent.size.width / 2, y: parent.size.height / 2)
        preview.center = centre
        document.updateItems(onPage: parent.id, actionName: String(localized: "插入子页面")) { $0.append(preview) }
        canvas?.select(ItemSelection(pageID: parent.id, itemID: preview.id))
        LegacyAccessibility.Announcement(String(localized: "子页面已插入，双击预览进入")).post()
    }

    /// Drills into a sub-page from its preview, remembering the way back.
    func enterSubpage(_ childID: UUID, from parentID: UUID) {
        guard let index = document.index(of: childID) else {
            LegacyAccessibility.Announcement(String(localized: "子页面已删除")).post()
            return
        }
        canvas?.select(nil)
        subpageTrail.append(parentID)
        go(to: index)
        let title = document.pages[index].owlSubTitle ?? ""
        LegacyAccessibility.Announcement(title.isEmpty ? String(localized: "已进入子页面")
                                                       : String(localized: "已进入子页面 \(title)")).post()
    }

    /// Back up one level, to the page the preview sits on.
    func leaveSubpage() {
        guard let parentID = subpageTrail.popLast() else { return }
        if let index = document.index(of: parentID) { go(to: index) }
    }

    /// The page a return would go to, for the return bar's label.
    var subpageParentIndex: Int? {
        subpageTrail.last.flatMap(document.index(of:))
    }

    func renameSelectedSubpage(_ title: String) {
        guard let selection, let childID = selectedItem?.subpageID else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        document.updateItems(onPage: selection.pageID, actionName: String(localized: "子页面改名")) { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
            items[index].subpageTitle = name
        }
        if let index = document.index(of: childID) {
            var child = document.pages[index]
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
        item.center = canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2)
        tagCurrentLayer(&item)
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

/// Choosing a table's size before it lands, or editing the selected one: rows and columns
/// step up and down, cells are typed in place, the header row can be turned off.
struct OwlTablePanel: View {
    @ObservedObject var session: EditorSession
    /// The table being edited; nil while a new one is being sized.
    var editing: OwlTable? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var rows = 3
    @State private var cols = 3
    @State private var draft: OwlTable?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x5) {
                    if let table = draft {
                        cellGrid(table)
                        rowColumnControls(table)
                    } else {
                        sizePicker
                    }
                }
                .padding(Space.x5)
            }
            .background(Color.surface)
            .navigationTitle(draft == nil ? "插入表格" : "编辑表格")
            .navigationBarTitleDisplayMode(.inline)
            .barGround(.surface)
            .toolbar {
                CancelToolbarItem { dismiss() }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft == nil ? "插入" : "完成") { confirm() }
                        .accessibilityIdentifier("editor.table.confirm")
                }
            }
        }
        .onAppear {
            if let editing { draft = editing; rows = editing.rows; cols = editing.cols }
        }
        .accessibilityIdentifier("editor.table.panel")
    }

    private var sizePicker: some View {
        VStack(alignment: .leading, spacing: Space.x4) {
            Stepper("行数：\(rows)", value: $rows, in: OwlTable.rowRange)
                .accessibilityIdentifier("editor.table.rows")
            Stepper("列数：\(cols)", value: $cols, in: OwlTable.columnRange)
                .accessibilityIdentifier("editor.table.cols")
            // A live sketch of the grid that will land.
            OwlTableSketch(rows: rows, cols: cols)
            Text("表格会放在当前页中间，之后可以拖动、缩放；双击表格编辑单元格。")
                .font(.footnote)
                .foregroundStyle(Color.textSecondary)
        }
    }

    private func cellGrid(_ table: OwlTable) -> some View {
        VStack(spacing: 0) {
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

    private func rowColumnControls(_ table: OwlTable) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(spacing: Space.x2) {
                Button("加一行") { draft?.insertRow(at: table.rows) }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .disabled(table.rows >= OwlTable.rowRange.upperBound)
                Button("删末行") { draft?.deleteRow(at: table.rows - 1) }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .disabled(table.rows <= OwlTable.rowRange.lowerBound)
                Button("加一列") { draft?.insertColumn(at: table.cols) }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .disabled(table.cols >= OwlTable.columnRange.upperBound)
                Button("删末列") { draft?.deleteColumn(at: table.cols - 1) }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .disabled(table.cols <= OwlTable.columnRange.lowerBound)
            }
            Toggle("第一行作表头", isOn: Binding(get: { draft?.headerRow ?? true },
                                                set: { draft?.headerRow = $0 }))
                .foregroundStyle(Color.ink)
                .accessibilityIdentifier("editor.table.header")
        }
    }

    private func confirm() {
        if let draft {
            session.updateSelectedTable { $0 = draft }
        } else {
            session.addTable(rows: rows, cols: cols)
        }
        dismiss()
    }
}

/// The grid outline in the size picker, in the table's own colours.
private struct OwlTableSketch: View {
    let rows: Int
    let cols: Int

    var body: some View {
        Canvas { context, size in
            let cell = CGSize(width: size.width / CGFloat(cols), height: size.height / CGFloat(rows))
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.paper))
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: cell.height)),
                         with: .color(Color.well))
            var lines = Path()
            for col in 0...cols {
                lines.move(to: CGPoint(x: CGFloat(col) * cell.width, y: 0))
                lines.addLine(to: CGPoint(x: CGFloat(col) * cell.width, y: size.height))
            }
            for row in 0...rows {
                lines.move(to: CGPoint(x: 0, y: CGFloat(row) * cell.height))
                lines.addLine(to: CGPoint(x: size.width, y: CGFloat(row) * cell.height))
            }
            context.stroke(lines, with: .color(Color.hairline), lineWidth: 1)
        }
        .frame(height: CGFloat(rows) * 28)
        .clipShape(RoundedRectangle.plate)
        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
        .accessibilityHidden(true)
    }
}

/// The symbol library: symbols saved from pages first, then the built-in glyphs.
/// Tapping one places it on the current page; the selected object can be saved as a symbol.
struct OwlSymbolPanel: View {
    @ObservedObject var session: EditorSession
    @Environment(\.dismiss) private var dismiss
    @State private var saved: [OwlSymbolLibrary.Saved] = []
    @State private var naming = false
    @State private var name = ""

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: 84), spacing: Space.x3)] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x6) {
                    VStack(alignment: .leading, spacing: Space.x3) {
                        Text("我的符号").metaStyle(.footnote).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: columns, spacing: Space.x3) {
                            if session.selection != nil {
                                tile(label: "存入选中对象", systemImage: "plus") { naming = true }
                                    .accessibilityIdentifier("editor.symbols.save")
                            }
                            ForEach(saved) { symbol in
                                tile(label: symbol.name, systemImage: "seal") {
                                    session.insertSymbol(symbol)
                                    dismiss()
                                }
                                .heldMenu(Text(symbol.name)) {
                                    Button(role: .destructive) { remove(symbol) } label: {
                                        Label("删除符号", systemImage: "trash")
                                    }
                                }
                                .accessibilityIdentifier("editor.symbols.saved.\(symbol.id.uuidString)")
                            }
                        }
                        if saved.isEmpty {
                            Text("选中页面上的图片、文字或表格，点「存入选中对象」，以后在任何笔记本里都能再放一份。")
                                .font(.footnote)
                                .foregroundStyle(Color.textSecondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: Space.x3) {
                        Text("常用符号").metaStyle(.footnote).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: columns, spacing: Space.x3) {
                            ForEach(OwlSymbolLibrary.glyphs, id: \.glyph) { entry in
                                Button {
                                    session.insertGlyph(entry.glyph)
                                    dismiss()
                                } label: {
                                    VStack(spacing: Space.x1) {
                                        Text(entry.glyph).font(.title2).foregroundStyle(Color.ink)
                                        Text(entry.name).font(.caption).foregroundStyle(Color.textSecondary)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 72)
                                    .background(Color.paper, in: RoundedRectangle.plate)
                                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text("插入符号 \(entry.name)"))
                                .accessibilityIdentifier("editor.symbols.glyph.\(entry.name)")
                            }
                        }
                    }
                }
                .padding(Space.x5)
            }
            .background(Color.surface)
            .navigationTitle("符号库")
            .navigationBarTitleDisplayMode(.inline)
            .barGround(.surface)
            .toolbar { CancelToolbarItem { dismiss() } }
        }
        .onAppear { saved = OwlSymbolLibrary.saved() }
        .notice("存为符号", isPresented: $naming, message: Text("给这个符号起个名字，方便以后找。")) {
            TextField("名称", text: $name)
        } actions: {
            Button("取消", role: .cancel) {}
            Button("保存") {
                if session.saveSelectedAsSymbol(name: name) {
                    saved = OwlSymbolLibrary.saved()
                    name = ""
                }
            }
        }
        .accessibilityIdentifier("editor.symbols.panel")
    }

    private func tile(label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Space.x1) {
                Image(systemName: systemImage).font(.title3).foregroundStyle(Color.ink)
                Text(label).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func remove(_ symbol: OwlSymbolLibrary.Saved) {
        OwlSymbolLibrary.remove(symbol.id)
        saved.removeAll { $0.id == symbol.id }
    }
}
