import SwiftUI
import PencilKit
import PhotosUI
import UniformTypeIdentifiers

/// Picks paper from miniatures drawn by the page renderer: for a new page, or live on the current one.
struct PaperDrawer: View {
    enum Mode: Identifiable {
        case add(after: Int), change(pageID: UUID)

        var id: String {
            switch self {
            case .add(let index): "add-\(index)"
            case .change(let pageID): "change-\(pageID)"
            }
        }

        var isAdding: Bool {
            if case .add = self { true } else { false }
        }
    }

    @ObservedObject var session: EditorSession
    let mode: Mode
    @Environment(\.dismiss) private var dismiss
    @Environment(\.panelClose) private var panelClose
    @State private var template: PaperTemplate
    @State private var paperID: String?
    @State private var color: PaperColor
    @PaperNight private var night
    @State private var pageSize: PageSize?
    @State private var landscape: Bool
    // Page style (ZoomNotes Page Settings): turn, custom size, texture, lines,
    // editing space, defaults. Stored on the page / in the manifest defaults.
    @State private var customWidth = ""
    @State private var customHeight = ""
    @State private var styleLoaded = false
    @State private var confirmAllStyles = false
    @State private var draftSize: CGSize?
    @State private var pageTitle = ""
    @State private var pageTags = ""
    @State private var marginHex = ""
    @State private var corner = 0.0
    @AppStorage(SettingsKey.fingerDoubleTap) private var doubleTapAction = FingerTap.doubleTap.initial
    @State private var texture = "none"
    @State private var lineSpacing = 28.0
    @State private var lineWidth = 1.0
    @State private var lineHex = "9AA0AE"
    @State private var margin = 36.0
    @State private var surroundHex = ""
    @State private var subWidth = ""
    @State private var subHeight = ""
    @State private var subTitle = ""
    @State private var styleNotice: String?
    @State private var sizeUnit: OwlPaperUnit = .points
    @State private var paperTab = 0
    @AppStorage("owlFlowHorizontal") private var flowHorizontal = false
    @AppStorage("owlFlowSpread") private var flowSpread = false
    @AppStorage("owlFlowCoverSingle") private var flowCoverSingle = true
    @AppStorage("owlFlowPagingSnap") private var flowPagingSnap = true
    private let newPageSize: CGSize

    init(session: EditorSession, mode: Mode) {
        self.session = session
        self.mode = mode
        let page: NotebookPage = switch mode {
        case .add(let index): session.document.newPage(after: index)
        case .change(let pageID): session.document.pages.first { $0.id == pageID } ?? session.document.newPage(after: nil)
        }
        newPageSize = page.size
        _template = State(initialValue: page.template ?? .blank)
        _paperID = State(initialValue: page.paperID)
        _color = State(initialValue: page.paperColor)
        let match = PageSize.matching(page.size)
        _pageSize = State(initialValue: match?.size)
        _landscape = State(initialValue: match?.landscape ?? (page.size.width > page.size.height))
    }

    private var document: NotebookDocument { session.document }

    private var changing: NotebookPage? {
        guard case .change(let pageID) = mode else { return nil }
        return document.pages.first { $0.id == pageID }
    }

    private var selectedTemplate: PaperTemplate { changing?.template ?? template }
    private var selectedPaper: String? {
        if let changing { return changing.paperID }
        return paperID
    }

    /// A page on the user's own paper has no colour to change.
    private var keepsOwnColours: Bool { changing?.paperID != nil }
    private var selectedColor: PaperColor { changing?.paperColor ?? color }
    private var previewSize: CGSize {
        if let changing { return changing.shownSize }
        if let pageSize { return pageSize.points(landscape: landscape) }
        let size = draftSize ?? newPageSize
        return landscape == (size.width > size.height) ? size : CGSize(width: size.height, height: size.width)
    }
    private var isBoard: Bool { changing?.isBoard ?? false }

    private var hint: String {
        switch mode {
        case .add(let index): String(localized: "Adds a page after page \(index + 1)")
        case .change(let pageID): String(localized: "Changes page \((document.index(of: pageID) ?? 0) + 1)")
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.x5) {
                        paperSegmentBar(proxy)
                        if let page = changing {
                            OwlExtentControls(session: session, page: page)
                                .id(page.id).disabled(document.isReadOnly)
                        }
                        controls.id("paper.sizeSection")
                            .disabled(lockedPaper)
                        Divider().overlay(Color.hairline)
                        PaperGallery(template: Binding(get: { selectedTemplate }, set: { template = $0 }), color: selectedColor,
                                     pageSize: previewSize, hint: { _ in hint }, onPick: pick, only: isBoard ? Whiteboard.templates : nil,
                                     own: isBoard ? nil : PaperGallery.Own(root: document.package.root, chosen: selectedPaper, hint: hint, onPick: pickPaper))
                            .id("paper.templates")
                            .disabled(lockedPaper)
                    }
                    .padding(Space.x5)
                }
                .accessibilityIdentifier("paper.drawer")
                .onAppear {
                    guard mode.isAdding else { return }
                    if let selectedPaper { proxy.scrollTo(selectedPaper) } else { proxy.scrollTo(selectedTemplate) }
                }
            }
            .background(Color.surface)
            .navigationTitle(mode.isAdding ? "选择纸张" : "页面设置")
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) { if panelClose == nil { header } }
            .legacyOnChange(of: changing == nil) { _, gone in if gone, !mode.isAdding { dismiss() } }
        }
        .frame(minWidth: 340, idealWidth: 560, minHeight: 440, idealHeight: 720)
    }

    /// A popover's bar tints whatever sits in it, so the title and Done are a row of their own.
    private var header: some View {
        ZStack(alignment: .trailing) {
            Text(mode.isAdding ? "选择纸张" : "页面设置")
                .font(.headline)
                .foregroundStyle(Color.onPrimaryCloth)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityAddTraits(.isHeader)
            Button("完成") { dismiss() }
                .foregroundStyle(Color.onPrimaryCloth)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, Space.x4)
        .background { Rectangle().fill(Color.primaryCloth).clothWeave(in: Rectangle()) }
    }

    /// Four-segment jump bar (Build 51 4B): templates / size & margins /
    /// lines & reading / defaults & sub-pages, one scroll, nothing hidden.
    private func paperSegmentBar(_ proxy: ScrollViewProxy) -> some View {
        let tabs = [("纸张模板", "paper.templates"), ("尺寸与边距", "paper.sizeSection"),
                    ("线条与阅读", "paper.lines"), ("默认与子页", "paper.defaults")]
        return HStack(spacing: 4) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { index, tab in
                Button(tab.0) {
                    paperTab = index
                    withAnimation { proxy.scrollTo(tab.1, anchor: .top) }
                }
                .font(.subheadline.weight(paperTab == index ? .bold : .regular))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(paperTab == index ? Color.onMustard : Color.ink)
                .background(paperTab == index ? Color.mustard : Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .accessibilityAddTraits(paperTab == index ? .isSelected : [])
                .accessibilityIdentifier("paper.segment.\(index)")
            }
        }
    }

    private var lockedPaper: Bool {
        guard let page = changing else { return false }
        return page.extra["owlExtent"] != nil || (page.template == nil && page.notebookPaper == nil)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: Space.x4) {
            PaperColorChips(selection: Binding(get: { selectedColor }, set: pickColor))
                .disabled(keepsOwnColours)
                .opacity(keepsOwnColours ? 0.45 : 1)
            if keepsOwnColours {
                Text("自备纸张保留其自身颜色。")
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if night, !selectedColor.isDark {
                Text("深色模式下此纸张显示为深色，导出时保留原色。")
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isBoard {
                Text("白板没有固定纸张大小，方向随内容延伸。")
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LabeledContent {
                    OwlLunaMenu(Text("纸张大小")) {
                        OwlLunaPicker(selection: sizeBinding) {
                            if PageSize.matching(newPageSize) == nil {
                                Text("当前尺寸").owlLunaTag(PageSize?.none)
                            }
                            ForEach(PageSize.allCases) { Text($0.displayName).owlLunaTag(PageSize?.some($0)) }
                        }
                    } label: {
                        HStack(spacing: Space.x2) {
                            Text(sizeName)
                            Image(systemName: "chevron.up.chevron.down").imageScale(.small).foregroundStyle(Color.textSecondary)
                        }
                    }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .accessibilityLabel(Text("纸张大小"))
                    .accessibilityValue(Text(sizeName))
                    .accessibilityIdentifier("paper.size")
                } label: {
                    Text("纸张大小").foregroundStyle(Color.ink)
                }
                LabeledContent {
                    OwlLunaSegmentedPicker("方向", selection: orientationBinding, options: [false, true],
                                           identifier: { $0 ? "paper.orientation.landscape" : "paper.orientation.portrait" }) { landscape in
                        Label {
                            Text(landscape ? "横向" : "纵向")
                        } icon: {
                            Image(systemName: landscape ? "rectangle" : "rectangle.portrait")
                        }
                    }
                    .frame(maxWidth: 260)
                } label: {
                    Text("方向").foregroundStyle(Color.ink)
                }
                .disabled(keepsOwnColours)
                Text(mode.isAdding ? "选模板或自备纸张后按上面的大小和方向新增一页。"
                     : keepsOwnColours ? "自备纸张保持原方向和比例，仅按所选宽度缩放。"
                     : "修改大小会等比缩放内容。切换方向只交换当前页宽高，笔迹和对象保持原位。纸外内容可用「适合全部内容」查看。")
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            pageStyleSection
        }
        .onAppear(perform: loadPageStyle)
    }


    // MARK: Page style (ZoomNotes Page Settings)

    private var pageStyleSection: some View {
        VStack(alignment: .leading, spacing: Space.x4) {
            Divider().overlay(Color.hairline)
            Text("页面样式").metaStyle(.footnote).accessibilityAddTraits(.isHeader)
            if let styleNotice {
                Text(styleNotice)
                    .font(.footnote.weight(.semibold)).foregroundStyle(Color.ink)
                    .padding(Space.x3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.well, in: RoundedRectangle.plate)
            }
            if mode.isAdding {
                customSizeRow
                Text("应用尺寸后点下方模板创建。自备纸张沿用所选宽度，保持原比例。")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            } else {
                viewControls
                pageIdentity
                turnRow
                if !isBoard {
                    customSizeRow
                    textureRow
                    lineRows.id("paper.lines")
                    editingSpaceRows
                    defaultRows.id("paper.defaults")
                }
                subpageRows
            }
        }
    }

    @ViewBuilder
    private var pageIdentity: some View {
        if let page = changing {
            VStack(alignment: .leading, spacing: Space.x2) {
                Text("页面属性").foregroundStyle(Color.ink)
                TextField("页面标题（书签名）", text: $pageTitle)
                    .textFieldStyle(.roundedBorder)
                TextField("页面标签，用逗号分隔", text: $pageTags)
                    .textFieldStyle(.roundedBorder)
                Button("保存标题和标签") {
                    let title = pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    let tags = Tags.merged(pageTags.components(separatedBy: CharacterSet(charactersIn: ",，")))
                    document.undoManager.beginUndoGrouping()
                    defer { document.undoManager.endUndoGrouping() }
                    if title != (page.bookmark ?? "") { document.setBookmark(title, forPage: page.id) }
                    if pageTags != page.tags.joined(separator: "，") {
                        document.setTags([page.id: tags])
                        pageTags = tags.joined(separator: "，")
                    }
                    styleNotice = "已保存到当前页，可从书签或标签查找。"
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                .accessibilityIdentifier("paper.saveMetadata")
                .disabled(document.isReadOnly)
            }
        }
    }

    private var viewControls: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack {
                Button("整页回正") { session.canvas?.fit(.page); dismiss() }
                    .accessibilityIdentifier("paper.fitPage")
                Button("适合宽度") { session.canvas?.fit(.width); dismiss() }
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
            Text("单指双击空白处 · " + doubleTapAction.fingerName).font(.footnote)
            if doubleTapAction != .fitPage {
                Button("将单指双击设为整页回正") { doubleTapAction = .fitPage }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .accessibilityIdentifier("paper.doubleTapFit")
            }
            Text("仅改变视野，保留页面尺寸、笔迹和对象。手指书写时请用上方按钮。")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }

    private var turnRow: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("翻动方式").foregroundStyle(Color.ink)
            HStack(spacing: Space.x2) {
                turnButton("连续", "scroll") {
                    session.pageFlow = .continuous
                    UserDefaults.standard.set("continuous", forKey: "owlPageTurn")
                }
                turnButton("分页", "doc") {
                    session.pageFlow = .single
                    UserDefaults.standard.set("single", forKey: "owlPageTurn")
                }
            }
            Text("当前：\(turnName)")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            // B06 阅读方式： horizontal continuous, spreads with the
            // cover alone, and paging snap. Stored per reader; the
            // canvas layout reads the same keys.
            Toggle("横向连续", isOn: Binding(get: { flowHorizontal && !flowSpread }, set: { enabled in
                flowHorizontal = enabled
                if enabled { flowSpread = false }
            }))
            Toggle("对页（双页并排）", isOn: Binding(get: { flowSpread }, set: { enabled in
                flowSpread = enabled
                if enabled { flowHorizontal = false }
            }))
            Toggle("封面单列", isOn: $flowCoverSingle)
                .disabled(!flowSpread)
            Toggle("分页吸附", isOn: $flowPagingSnap)
            Text("对页时封面单独一列，其后两页一对；分页吸附让翻页停在整页上。回到纸面只重置视口，不动内容。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
        .font(.subheadline)
    }

    private var turnName: String {
        session.pageFlow == .single ? "分页" : "连续"
    }

    private func turnButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, minHeight: 42)
                .foregroundStyle(Color.ink)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var customSizeRow: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("外型尺寸（自定义）").foregroundStyle(Color.ink)
            HStack(spacing: Space.x2) {
                ForEach(OwlPaperUnit.allCases) { unit in
                    Button(unit.rawValue) {
                        // Convert what's typed so the size itself doesn't jump.
                        if let width = Double(customWidth) {
                            customWidth = unit.text(points: sizeUnit.toPoints(width))
                        }
                        if let height = Double(customHeight) {
                            customHeight = unit.text(points: sizeUnit.toPoints(height))
                        }
                        sizeUnit = unit
                    }
                    .buttonStyle(.owlLuna(sizeUnit == unit ? .primary : .secondary, compact: true))
                    .accessibilityIdentifier("paper.unit.\(unit.rawValue)")
                }
                Spacer()
                if let changing {
                    Text("当前 \(OwlPaperUnit.millimetres.text(points: changing.size.width))×\(OwlPaperUnit.millimetres.text(points: changing.size.height)) mm")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                }
            }
            HStack(spacing: Space.x2) {
                TextField("宽", text: $customWidth)
                    .keyboardType(.decimalPad)
                    .padding(.horizontal, Space.x3).frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                Text("×").foregroundStyle(Color.textSecondary)
                TextField("高", text: $customHeight)
                    .keyboardType(.decimalPad)
                    .padding(.horizontal, Space.x3).frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                Button("应用") { applyCustomSize() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .disabled(isBoard || document.isReadOnly)
            }
            Text("预设尺寸在上面的「纸张大小」里（US Letter / A4 / A5 / Widescreen / 屏幕）；mm、英寸、pt 按 72 pt/英寸换算（A4 = 210×297 mm ≈ 595.28×841.89 pt）。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            if let preview = resizePreview {
                Text("改尺寸预览：\(preview.summary)方向切换只换宽高，不旋转内容。")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("paper.resizePreview")
            }
        }
        .font(.subheadline)
    }

    private var resizePreview: OwlResizePreview? {
        guard let changing, let width = Double(customWidth), let height = Double(customHeight),
              width > 0, height > 0 else { return nil }
        let size = CGSize(width: sizeUnit.toPoints(width), height: sizeUnit.toPoints(height))
        guard size.width.isFinite, size.height.isFinite, size.width <= 100_000, size.height <= 100_000, size != changing.size else { return nil }
        return OwlResizePreview.preview(page: changing, newSize: size)
    }

    private func applyCustomSize() {
        guard let rawWidth = Double(customWidth), let rawHeight = Double(customHeight) else {
            styleNotice = "宽高至少 100 pt。"
            return
        }
        let width = sizeUnit.toPoints(rawWidth), height = sizeUnit.toPoints(rawHeight)
        guard (100...100_000).contains(width), (100...100_000).contains(height) else {
            styleNotice = "宽高需在 100 到 100000 pt 之间。"
            return
        }
        if mode.isAdding {
            draftSize = CGSize(width: width, height: height)
            pageSize = nil
            landscape = width > height
            styleNotice = "新页将使用 \(Int(width)) × \(Int(height)) pt，请选择模板。"
            return
        }
        guard let changing else { return }
        let preview = OwlResizePreview.preview(page: changing,
                                               newSize: CGSize(width: width, height: height))
        document.setPageSize(CGSize(width: width, height: height), forPage: changing.id)
        pageSize = nil
        landscape = width > height
        styleNotice = "当前页尺寸已改为 \(Int(width)) × \(Int(height)) pt。\(preview.summary)"
    }

    private var textureRow: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("纸张纹理").foregroundStyle(Color.ink)
            HStack(spacing: Space.x2) {
                ForEach([("none", "无"), ("paper", "纸纹"), ("linen", "布纹"), ("grid", "细格纹")], id: \.0) { entry in
                    Button(entry.1) {
                        texture = entry.0
                        storeStyle(.string(entry.0), key: "owlTexture")
                    }
                    .buttonStyle(.owlLuna(texture == entry.0 ? .primary : .secondary, compact: true))
                }
            }
            Text("纹理立即画在本页纸面上，导出同样呈现。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
        .font(.subheadline)
    }

    private var lineRows: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("线条样式").foregroundStyle(Color.ink)
            HStack {
                Text("间距").frame(width: 44, alignment: .leading)
                Slider(value: $lineSpacing, in: 14...56, step: 1) { editing in
                    if !editing { storeStyle(.number(lineSpacing), key: "owlLineSpacing") }
                }
                Text("\(Int(lineSpacing)) pt").monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            HStack {
                Text("粗细").frame(width: 44, alignment: .leading)
                Slider(value: $lineWidth, in: 0.5...3, step: 0.5) { editing in
                    if !editing { storeStyle(.number(lineWidth), key: "owlLineWidth") }
                }
                Text(String(format: "%.1f pt", lineWidth))
                    .monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            HStack(spacing: Space.x2) {
                Text("线色").frame(width: 44, alignment: .leading)
                ForEach(["9AA0AE", "264DE1", "D9402E", "4C8C4C", "1C2130"], id: \.self) { hex in
                    Button {
                        lineHex = hex
                        storeStyle(.string(hex), key: "owlLineColour")
                    } label: {
                        Circle()
                            .fill(Color(hex: UInt32(hex, radix: 16) ?? 0))
                            .frame(width: 30, height: 30)
                            .overlay {
                                Circle().strokeBorder(lineHex == hex ? Color.accentColor : Color.hairline,
                                                      lineWidth: lineHex == hex ? 2.5 : 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("线条颜色"))
                }
            }
            Text("间距、粗细、线色立即作用于本页模板线条，导出同样呈现；没调过的保持模板原样。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
        .font(.subheadline)
    }

    private var editingSpaceRows: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("编辑空间").foregroundStyle(Color.ink)
            HStack {
                Text("页边距").frame(width: 56, alignment: .leading)
                Slider(value: $margin, in: 0...120, step: 4) { editing in
                    if !editing { storeStyle(margin > 0 ? .number(margin) : nil, key: "owlMargin") }
                }
                Text("\(Int(margin)) pt").monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            marginControls
            Button("在本页后添加无限白板页") {
                session.addBoard(after: session.currentPage)
                dismiss()
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
            .disabled(document.isReadOnly)
            HStack(spacing: Space.x2) {
                Text("环绕色").frame(width: 56, alignment: .leading)
                ForEach(["E8E2D4", "D8DEE6", "2B2F36", "F7F0DC"], id: \.self) { hex in
                    Button {
                        surroundHex = hex
                        storeStyle(.string(hex), key: "owlSurroundColour")
                    } label: {
                        Circle()
                            .fill(Color(hex: UInt32(hex, radix: 16) ?? 0))
                            .frame(width: 30, height: 30)
                            .overlay {
                                Circle().strokeBorder(surroundHex == hex ? Color.accentColor : Color.hairline,
                                                      lineWidth: surroundHex == hex ? 2.5 : 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("页面环绕色"))
                }
            }
            Text("页边距虚线与环绕色边框立即画在本页上，导出同样呈现；边距滑到 0 时不画虚线。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
        .font(.subheadline)
    }

    private var marginControls: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack {
                Text("边距线色")
                ForEach(["729BA5", "D66969", "84879B", "62A277", "202020"], id: \.self) { hex in
                    Button {
                        marginHex = hex
                        storeStyle(.string(hex), key: "owlMarginColour")
                    } label: {
                        Circle().fill(Color(uiColor: UIColor(hexString: hex) ?? .gray))
                            .frame(width: 26, height: 26)
                            .overlay { if marginHex == hex { Image(systemName: "checkmark").foregroundStyle(.white) } }
                            .frame(width: 40, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("边距线色 " + hex))
                }
            }
            HStack {
                Text("边距圆角")
                Slider(value: $corner, in: 0...80, step: 1) { editing in
                    if !editing { storeStyle(.number(corner), key: "owlMarginRadius") }
                }
                Text("\(Int(corner)) pt").monospacedDigit()
            }
            if margin <= 0 { Text("调大页边距后可见边距线。").font(.caption) }
            Button("恢复默认边距和环绕色") {
                guard let page = changing else { return }
                document.updatePage(page.id, actionName: "重置边距") { target in
                    for key in ["owlMargin", "owlMarginColour", "owlMarginRadius", "owlSurroundColour"] {
                        target.extra[key] = nil
                    }
                }
                margin = 0
                corner = 0
                marginHex = ""
                surroundHex = ""
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
        }
    }

    private var defaultRows: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("默认纸张").foregroundStyle(Color.ink)
            Button("把当前页设为新页默认") {
                guard let changing else { return }
                document.setPageDefault(from: changing)
                styleNotice = "新页将使用当前页的模板、颜色与尺寸。"
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
            .disabled(changing == nil || changing?.template == nil)
            .accessibilityIdentifier("paper.setDefault")
            Text("新页同时沿用本页的线条、纹理、页边距和环绕色。")
                .font(.caption).foregroundStyle(Color.textSecondary)
            if let page = changing, !page.isBoard, page.template != nil {
                Button("复制本页样式到其他模板页…") { confirmAllStyles = true }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .notice("将覆盖其他模板页的纸张、尺寸和线条等样式，保留笔迹和对象。PDF 和白板不受影响。",
                                        isPresented: $confirmAllStyles) {
                        OwlAction("应用到其他模板页") {
                            session.owlCopyPagePropertiesToAll()
                            styleNotice = session.owlEditNotice
                        }
                        OwlAction("取消", role: .cancel) {}
                    }
            }
        }
        .font(.subheadline)
    }

    private var subpageRows: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("子页面设置").foregroundStyle(Color.ink)
            HStack(spacing: Space.x2) {
                TextField("默认宽 pt", text: $subWidth)
                    .keyboardType(.decimalPad)
                    .padding(.horizontal, Space.x3).frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                Text("×").foregroundStyle(Color.textSecondary)
                TextField("默认高 pt", text: $subHeight)
                    .keyboardType(.decimalPad)
                    .padding(.horizontal, Space.x3).frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            }
            TextField("子页面默认标题", text: $subTitle)
                .padding(.horizontal, Space.x3).frame(minHeight: 42)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            HStack(spacing: Space.x2) {
                Button("保存子页面默认") {
                    let defaults = UserDefaults.standard
                    defaults.set(Double(subWidth) ?? 0, forKey: "owlSubpageDefaultWidth")
                    defaults.set(Double(subHeight) ?? 0, forKey: "owlSubpageDefaultHeight")
                    defaults.set(subTitle.trimmingCharacters(in: .whitespaces),
                                 forKey: "owlSubpageDefaultTitle")
                    styleNotice = "子页面默认已保存，新建子页面时生效。"
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                Button("当前页设为子页面默认") {
                    guard let changing else { return }
                    subWidth = String(Int(changing.size.width))
                    subHeight = String(Int(changing.size.height))
                    let defaults = UserDefaults.standard
                    defaults.set(Double(changing.size.width), forKey: "owlSubpageDefaultWidth")
                    defaults.set(Double(changing.size.height), forKey: "owlSubpageDefaultHeight")
                    styleNotice = "子页面默认尺寸已设为当前页大小。"
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                .disabled(changing == nil)
            }
        }
        .font(.subheadline)
    }

    private func storeStyle(_ value: JSONValue?, key: String) {
        guard let changing else { return }
        document.setPageStyleValue(value, key: key, forPage: changing.id)
    }

    private func loadPageStyle() {
        guard !styleLoaded else { return }
        styleLoaded = true
        let defaults = UserDefaults.standard
        let width = defaults.double(forKey: "owlSubpageDefaultWidth")
        let height = defaults.double(forKey: "owlSubpageDefaultHeight")
        subWidth = width > 0 ? String(Int(width)) : ""
        subHeight = height > 0 ? String(Int(height)) : ""
        subTitle = defaults.string(forKey: "owlSubpageDefaultTitle") ?? ""
        guard let changing else {
            customWidth = sizeUnit.text(points: previewSize.width)
            customHeight = sizeUnit.text(points: previewSize.height)
            return
        }
        pageTitle = changing.bookmark ?? ""
        pageTags = changing.tags.joined(separator: "，")
        marginHex = changing.owlPageStyle.marginColourHex ?? ""
        corner = changing.owlPageStyle.marginRadius
        customWidth = String(Int(changing.size.width.rounded()))
        customHeight = String(Int(changing.size.height.rounded()))
        texture = changing.extra["owlTexture"]?.stringValue ?? "none"
        lineSpacing = changing.extra["owlLineSpacing"]?.doubleValue ?? 28
        lineWidth = changing.extra["owlLineWidth"]?.doubleValue ?? 1
        lineHex = changing.extra["owlLineColour"]?.stringValue ?? "9AA0AE"
        margin = min(changing.owlPageStyle.margin ?? 0, 120)
        surroundHex = changing.extra["owlSurroundColour"]?.stringValue ?? ""
    }

    private var sizeName: String { pageSize?.displayName ?? String(localized: "当前尺寸") }

    private var sizeBinding: Binding<PageSize?> {
        Binding(get: { pageSize }, set: { pageSize = $0; draftSize = nil; applySize() })
    }

    private var orientationBinding: Binding<Bool> {
        Binding(get: { landscape }, set: { desired in
            guard !keepsOwnColours, !isBoard else { return }
            if case .change(let id) = mode {
                guard let page = changing, page.template != nil, !document.isReadOnly,
                      page.size.width != page.size.height else { return }
                document.orientTemplate(landscape: desired, forPage: id)
            }
            landscape = desired
            customWidth = sizeUnit.text(points: previewSize.width)
            customHeight = sizeUnit.text(points: previewSize.height)
        })
    }

    /// Only an explicit preset size change scales content.
    private func applySize() {
        defer {
            customWidth = sizeUnit.text(points: previewSize.width)
            customHeight = sizeUnit.text(points: previewSize.height)
        }
        guard case .change(let pageID) = mode, !isBoard, changing != nil else { return }
        if let pageSize {
            document.setPageSize(pageSize.points(landscape: landscape), forPage: pageID)
        }
    }

    private func pick(_ option: PaperTemplate) {
        paperID = nil
        switch mode {
        case .add(let index):
            session.addPage(after: index, template: option, color: color, size: pageSize, landscape: landscape, draft: draftSize == nil ? nil : previewSize)
            dismiss()
        case .change(let pageID):
            document.setPaper(template: option, color: selectedColor, forPage: pageID)
        }
    }

    private func pickPaper(_ paper: CustomPaper) async throws {
        switch mode {
        case .add(let index):
            try await session.addPage(after: index, paper: paper, size: pageSize, landscape: landscape, draft: draftSize == nil ? nil : previewSize)
            dismiss()
        case .change(let pageID):
            try await session.setPaper(paper, forPage: pageID)
        }
    }

    private func pickColor(_ option: PaperColor) {
        color = option
        paperID = nil
        if case .change(let pageID) = mode, !keepsOwnColours { document.setPaper(template: selectedTemplate, color: option, forPage: pageID) }
    }
}

extension EditorSession {
    /// Inserts a page with this paper after `index` and makes it current.
    func addPage(after index: Int, template: PaperTemplate, color: PaperColor, size: PageSize?, landscape: Bool = false, draft: CGSize? = nil) {
        guard !document.isReadOnly else { return }
        var page = document.newPage(after: index, template: template)
        page.paperColor = color
        if let draft { page.size = draft }
        else if let size {
            page.size = size.points(landscape: landscape)
        } else if landscape != (page.size.width > page.size.height) {
            page.size = CGSize(width: page.size.height, height: page.size.width)
        }
        insert([page], at: index + 1)
    }

    /// Inserts a page on the user's own paper after `index` and makes it current. A picture takes the width of `size`.
    func addPage(after index: Int, paper: CustomPaper, size: PageSize?, landscape: Bool = false, draft: CGSize? = nil) async throws {
        guard !document.isReadOnly else { return }
        let kept = try await document.keepCopy(of: paper)
        let page = kept.page(size: paper.newPageSize(width: draft?.width ?? size?.points(landscape: landscape).width ?? document.newPage(after: index).size.width))
        insert([page], at: index + 1)
    }

    func setPaper(_ paper: CustomPaper, forPage pageID: UUID) async throws {
        guard !document.isReadOnly else { return }
        document.setPaper(try await document.keepCopy(of: paper), forPage: pageID)
    }
}

/// Every template as a miniature page, grouped by family after the user's own paper; a list of rows at accessibility sizes.
struct PaperGallery: View {
    struct Own {
        let root: StorageRoot
        var chosen: String?
        var hint: String
        var onPick: (CustomPaper) async throws -> Void
    }

    @Binding var template: PaperTemplate
    let color: PaperColor
    let pageSize: CGSize
    var hint: (PaperTemplate) -> String
    var onPick: (PaperTemplate) -> Void
    var compact = false
    /// The paper a whiteboard can have: rules with no margins to end at.
    var only: [PaperTemplate]?
    /// The user's own paper, listed first with a way to add more. Left out where only templates will do.
    var own: Own?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tileWidth: CGFloat { compact ? 64 : 80 }

    /// The grid the miniatures are laid in, the user's own paper's as well.
    fileprivate static func columns(tileWidth: CGFloat) -> [GridItem] {
        [GridItem(.adaptive(minimum: tileWidth + Space.x3), spacing: Space.x3, alignment: .top)]
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                rows
            } else if compact {
                strip
            } else {
                grid
            }
        }
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: template)
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: own?.chosen)
    }

    private var chosenTemplate: PaperTemplate? { own?.chosen == nil ? template : nil }

    private var families: [PaperFamily] { PaperFamily.allCases.filter { !templates(in: $0).isEmpty } }

    private func templates(in family: PaperFamily) -> [PaperTemplate] {
        family.templates.filter { only?.contains($0) ?? true }
    }

    private var grid: some View {
        VStack(alignment: .leading, spacing: Space.x6) {
            if let own { OwnPaperSection(own: own, layout: .grid, tileWidth: tileWidth, pageSize: pageSize) }
            ForEach(families) { family in
                VStack(alignment: .leading, spacing: Space.x3) {
                    header(family)
                    LazyVGrid(columns: Self.columns(tileWidth: tileWidth), alignment: .leading, spacing: Space.x5) {
                        ForEach(templates(in: family)) { tile($0).id($0) }
                    }
                }
            }
        }
    }

    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Space.x8) {
                    if let own { OwnPaperSection(own: own, layout: .strip, tileWidth: tileWidth, pageSize: pageSize) }
                    ForEach(families) { family in
                        VStack(alignment: .leading, spacing: Space.x2) {
                            header(family)
                            HStack(alignment: .top, spacing: Space.x4) {
                                ForEach(templates(in: family)) { tile($0).id($0) }
                            }
                        }
                    }
                }
                .padding(.horizontal, Space.x2)
                .padding(.vertical, Space.x2)
            }
            .padding(.horizontal, -Space.x2)
            .onAppear { if let chosen = own?.chosen { proxy.scrollTo(chosen, anchor: .center) } else { proxy.scrollTo(template, anchor: .center) } }
            .legacyOnChange(of: template) { _, selected in
                withAnimation(reduceMotion ? nil : Motion.standard) { proxy.scrollTo(selected, anchor: .center) }
            }
            .legacyOnChange(of: own?.chosen) { _, chosen in
                guard let chosen else { return }
                withAnimation(reduceMotion ? nil : Motion.standard) { proxy.scrollTo(chosen, anchor: .center) }
            }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: Space.x4) {
            if let own { OwnPaperSection(own: own, layout: .rows, tileWidth: tileWidth, pageSize: pageSize) }
            ForEach(families) { family in
                header(family).padding(.bottom, Space.x6)
                ForEach(templates(in: family)) { option in
                    HStack(spacing: Space.x6) {
                        button(option) { preview(option).frame(width: 60) }
                        name(option)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func header(_ family: PaperFamily) -> some View {
        Text(family.displayName).metaStyle(compact ? .caption : .footnote).accessibilityAddTraits(.isHeader)
    }

    private func tile(_ option: PaperTemplate) -> some View {
        VStack(spacing: Space.x4) {
            button(option) { preview(option).frame(width: tileWidth) }
            name(option)
                .multilineTextAlignment(.center)
                .frame(width: tileWidth + Space.x3)
        }
    }

    private func preview(_ option: PaperTemplate) -> some View {
        PaperPreview(template: option, color: color, pageSize: pageSize, isBoard: only != nil)
            .overlay {
                if option == chosenTemplate {
                    StitchedSelection().transition(reduceMotion ? .opacity : .scale(scale: 1.06).combined(with: .opacity))
                }
            }
    }

    /// Outside the button, like a cover's meta line: the audit reads text beside a light miniature as low contrast.
    private func name(_ option: PaperTemplate) -> some View {
        Text(option.displayName)
            .font(option == chosenTemplate ? .caption.weight(.semibold) : .caption)
            .foregroundStyle(option == chosenTemplate ? Color.ink : Color.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
            .onTapGesture { pick(option) }
    }

    private func pick(_ option: PaperTemplate) {
        template = option
        onPick(option)
    }

    private func button<Content: View>(_ option: PaperTemplate, @ViewBuilder label: () -> Content) -> some View {
        Button {
            pick(option)
        } label: {
            label().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(option.displayName)
        .accessibilityValue(color.displayName)
        .accessibilityHint(hint(option))
        .accessibilityAddTraits(option == chosenTemplate ? [.isButton, .isSelected] : .isButton)
    }
}

/// The user's own paper in the gallery: Add Paper… takes a PDF's first page or a picture, and a paper can be renamed or deleted.
private struct OwnPaperSection: View {
    enum Layout { case grid, strip, rows }

    let own: PaperGallery.Own
    let layout: Layout
    let tileWidth: CGFloat
    let pageSize: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var papers: [CustomPaper] = []
    @State private var importing = false
    @State private var pickingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var isAdding = false
    @State private var renaming: CustomPaper?
    @State private var newName = ""
    @State private var failure: String?
    @StateObject private var unlocking = PDFPasswordRequest()

    var body: some View {
        content
            .task { await reload() }
            .owlFilePicker(isPresented: $importing, allowedContentTypes: [.pdf, .image]) { result in
                guard case .success(let url) = result else { return }
                let root = own.root, unlocking = unlocking, name = url.deletingPathExtension().lastPathComponent
                Task { await add { try await PaperShelf.add(file: url, to: root) { wrong in await unlocking.ask(name, wrong: wrong) } } }
            }
            .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
            .legacyOnChange(of: photo) { _, item in
                guard let item else { return }
                Task { await add(item) }
            }
            .notice("纸张改名", isPresented: Binding(isPresent: $renaming)) {
                OwlField("名称", text: $newName)
                OwlAction("取消", role: .cancel) {}
                OwlAction("保存") { if let renaming { rename(renaming, to: newName) } }
            }
            .notice("出错了", message: $failure)
            .pdfPasswordNotice(unlocking, message: "请输入密码以将此文件用作纸张。")
    }

    @ViewBuilder
    private var content: some View {
        switch layout {
        case .grid:
            VStack(alignment: .leading, spacing: Space.x3) {
                header
                LazyVGrid(columns: PaperGallery.columns(tileWidth: tileWidth), alignment: .leading, spacing: Space.x5) {
                    tile { addButton } name: { addName }
                    ForEach(papers) { paper in tile { button(paper) } name: { name(paper) }.id(paper.id) }
                }
                if papers.isEmpty {
                    Text("Add a planner, a lab sheet or a letterhead to write on it in any notebook. A PDF gives its first page.")
                        .font(.footnote)
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .strip:
            VStack(alignment: .leading, spacing: Space.x2) {
                header
                HStack(alignment: .top, spacing: Space.x4) {
                    tile { addButton } name: { addName }
                    ForEach(papers) { paper in tile { button(paper) } name: { name(paper) }.id(paper.id) }
                }
            }
        case .rows:
            VStack(alignment: .leading, spacing: Space.x4) {
                header.padding(.bottom, Space.x6)
                HStack(spacing: Space.x6) {
                    addButton.frame(width: 60)
                    addName
                    Spacer(minLength: 0)
                }
                ForEach(papers) { paper in
                    HStack(spacing: Space.x6) {
                        button(paper).frame(width: 60)
                        name(paper)
                        Spacer(minLength: 0)
                    }
                    .id(paper.id)
                }
            }
        }
    }

    private var header: some View {
        Text("我的纸张").metaStyle(layout == .strip ? .caption : .footnote).accessibilityAddTraits(.isHeader)
    }

    private func tile<Miniature: View, Name: View>(@ViewBuilder _ miniature: () -> Miniature, @ViewBuilder name: () -> Name) -> some View {
        VStack(spacing: Space.x4) {
            miniature().frame(width: tileWidth)
            name()
                .multilineTextAlignment(.center)
                .frame(width: tileWidth + Space.x3)
        }
    }

    private var addButton: some View {
        OwlLunaMenu(Text("添加纸张")) {
            Button { importing = true } label: { Label("从文件…", systemImage: "folder") }
            Button { pickingPhoto = true } label: { Label("从照片…", systemImage: "photo") }
        } label: {
            Rectangle()
                .fill(Color.paper)
                .aspectRatio(pageSize.width / max(pageSize.height, 1), contentMode: .fit)
                .overlay {
                    if isAdding {
                        ProgressView()
                    } else {
                        Image(systemName: "plus").font(.title3.weight(.semibold)).foregroundStyle(Color.ink)
                    }
                }
                .overlay { Rectangle().strokeBorder(Color.ink.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .disabled(isAdding)
        .accessibilityLabel(Text(isAdding ? "Adding the paper" : "Add Paper"))
        .accessibilityHint(Text("Adds a PDF or a picture as paper of your own"))
        .accessibilityIdentifier("paper.add")
    }

    private var addName: some View {
        Text(isAdding ? "Adding…" : "Add Paper…")
            .font(.caption)
            .foregroundStyle(Color.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
    }

    private func button(_ paper: CustomPaper) -> some View {
        let chosen = paper.id == own.chosen
        return Button { pick(paper) } label: {
            PaperPreview(paper: paper)
                .overlay {
                    if chosen { StitchedSelection().transition(reduceMotion ? .opacity : .scale(scale: 1.06).combined(with: .opacity)) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .disabled(isAdding)
        .heldMenu(Text(paper.name)) {
            Button { startRenaming(paper) } label: { Label("Rename…", systemImage: "pencil") }
            Button(role: .destructive) { remove(paper) } label: { Label("Delete Paper", systemImage: "trash") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(paper.name)
        .accessibilityHint(own.hint)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: Text("Rename")) { startRenaming(paper) }
        .accessibilityAction(named: Text("Delete Paper")) { remove(paper) }
        .accessibilityIdentifier("paper.mine.\(paper.name)")
    }

    private func name(_ paper: CustomPaper) -> some View {
        let chosen = paper.id == own.chosen
        return Text(paper.name)
            .font(chosen ? .caption.weight(.semibold) : .caption)
            .foregroundStyle(chosen ? Color.ink : Color.textSecondary)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
            .onTapGesture { pick(paper) }
    }

    private func reload() async {
        let root = own.root
        papers = await Task.detached(priority: .userInitiated) { PaperShelf.list(root) }.value
    }

    private func pick(_ paper: CustomPaper) {
        Task {
            do { try await own.onPick(paper) } catch { failure = error.localizedDescription }
        }
    }

    private func add(_ item: PhotosPickerItem) async {
        defer { photo = nil }
        isAdding = true
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            isAdding = false
            failure = ImportError.unreadable.localizedDescription
            return
        }
        let root = own.root, name = String(localized: "Photo \(Date.now.formatted(date: .abbreviated, time: .omitted))")
        await add { try await Task.detached(priority: .userInitiated) { try PaperShelf.add(image: data, name: name, to: root) }.value }
    }

    /// A new paper is put to use at once, as picking it would. A locked PDF whose password was skipped is let go quietly.
    private func add(_ make: () async throws -> CustomPaper) async {
        isAdding = true
        defer { isAdding = false }
        do {
            let paper = try await make()
            await reload()
            LegacyAccessibility.Announcement(String(localized: "Paper added")).post()
            try await own.onPick(paper)
        } catch ImportError.locked {
        } catch {
            failure = error.localizedDescription
        }
    }

    private func startRenaming(_ paper: CustomPaper) {
        newName = paper.name
        renaming = paper
    }

    private func rename(_ paper: CustomPaper, to name: String) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            _ = try PaperShelf.rename(paper, to: name)
        } catch {
            failure = error.localizedDescription
        }
        Task { await reload() }
    }

    private func remove(_ paper: CustomPaper) {
        PaperShelf.remove(paper)
        papers.removeAll { $0 == paper }
    }
}

/// Paper colours as named chips in their own colour; the selected one shows a check and an accent ring.
struct PaperColorChips: View {
    @Binding var selection: PaperColor

    var body: some View {
        FlowLayout(spacing: Space.x1) {
            ForEach(PaperColor.allCases) { option in
                let isSelected = option == selection
                Button { selection = option } label: {
                    HStack(spacing: Space.x1) {
                        if isSelected { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                        Text(option.displayName).font(isSelected ? .subheadline.weight(.semibold) : .subheadline)
                    }
                    .foregroundStyle(option.isDark ? Color.white : Color.labelInk)
                    .padding(.horizontal, Space.x3)
                    .frame(minHeight: 34)
                    .background(Color(uiColor: PageRenderer.paperColor(option)), in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    .padding(3)
                    .overlay { if isSelected { RoundedRectangle.plate.strokeBorder(Color.accentColor, lineWidth: 2.5) } }
                    .contentShape(RoundedRectangle.plate)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(option.displayName)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

/// A page's paper at its true aspect and colour, rendered off the main thread by the page renderer.
private struct OwlExtentControls: View {
    @ObservedObject var session: EditorSession
    let page: NotebookPage
    @State private var draft: OwlPageExtent
    @State private var sheet = PageSize.letter
    @State private var busy = false
    @State private var message = ""
    @Environment(\.dismiss) private var dismiss

    init(session: EditorSession, page: NotebookPage) {
        self.session = session
        self.page = page
        _draft = State(initialValue: page.extent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("本页画布").font(.headline)
            preview
            if !draft.board {
                Toggle("双倍宽度", isOn: $draft.wide)
                percent("左右各留白", $draft.horizontal)
                percent("上下各留白", $draft.vertical)
            }
            Toggle("显示原纸张虚线边界", isOn: $draft.guide)
            Toggle("无限白板模式", isOn: $draft.board)
            if page.extra["owlExtent"] != nil {
                Text("更换纸张前请还原页面范围。纸外内容可用「适合全部内容」查看。").font(.caption)
                Button("还原原始纸张范围") { draft = OwlPageExtent(base: page.extent.base) }
            }
            Button("应用到本页") { run(split: false) }
                .disabled(draft == page.extent)
                .accessibilityIdentifier("paper.extent.apply")
            if page.isBoard && draft.board {
                Divider()
                Picker("拆分页大小", selection: $sheet) {
                    ForEach(PageSize.allCases) { size in Text(size.displayName).tag(size) }
                }
                Text("从左到右、从上到下拆分。保留原白板，后面插入可批注的图片页，每次最多 100 页。")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                Button("按网格拆分白板") { run(split: true) }
                    .disabled(draft != page.extent)
                    .accessibilityIdentifier("paper.extent.split")
            }
            if busy { ProgressView() }
            if !message.isEmpty { Text(message).foregroundStyle(Color.tomato) }
        }
        .disabled(busy)
        .padding(12).background(Color.board, in: RoundedRectangle.plate)
        .legacyOnChange(of: page.extent) { _, updated in draft = updated }
    }

    private var preview: some View {
        GeometryReader { proxy in
            let size = draft.bounded
            let scale = min(proxy.size.width / max(1, size.width), 112 / max(1, size.height))
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.well)
                Rectangle().fill(Color.paper)
                    .overlay {
                        if draft.guide { Rectangle().stroke(Color.accentColor, style: StrokeStyle(dash: [4, 3])) }
                    }
                    .frame(width: draft.base.width * scale, height: draft.base.height * scale)
                    .offset(x: draft.padding.x * scale, y: draft.padding.y * scale)
            }
            .frame(width: size.width * scale, height: size.height * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(height: 116)
    }

    private func percent(_ title: String, _ value: Binding<Double>) -> some View {
        let limited = Binding<Double>(get: { value.wrappedValue }, set: { value.wrappedValue = min(100, max(0, $0)) })
        return VStack {
            HStack {
                Text(title)
                Spacer()
                TextField("0", value: limited, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    .textFieldStyle(.roundedBorder).frame(width: 76)
                Text("%")
            }
            Slider(value: value, in: 0...100, step: 1).accessibilityLabel(Text(title))
        }
    }

    private func run(split: Bool) {
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            let document = session.document
            guard !document.isReadOnly, !document.isSetAside, document.index(of: page.id) != nil else { return }
            if split {
                do {
                    if let failure = try await splitBoard(document) { message = failure; return }
                } catch { message = "无法写入拆分页，请检查可用空间。"; return }
            } else {
                let original = page
                let target = draft
                if document.loadedInk(original.id) == nil { _ = await document.ink(original.id) }
                guard !Task.isCancelled, document.applyExtent(target, on: original) else {
                    message = "页面已变化、笔迹无法读取或超出画布范围。请重新打开设置或缩小留白。"
                    return
                }
            }
            dismiss()
            await Task.yield()
            if let index = document.index(of: page.id) {
                session.go(to: index + (split ? 1 : 0), animated: false)
            }
        }
    }

    @MainActor private func splitBoard(_ document: NotebookDocument) async throws -> String? {
        let drawing = await document.ink(page.id)
        guard !document.damagedPages.contains(page.id) else { return "白板笔迹暂时无法读取，请先恢复笔迹。" }
        let visible = OwlLayers.exportPage(page, allPages: document.pages, notebook: document.id)
        let ink = OwlLayers.exportInk(drawing, page: page, notebook: document.id)
        var bounds = Whiteboard.contentBounds(of: visible, ink: ink) ?? CGRect.null
        if page.extra["owlExtent"] != nil {
            bounds = bounds.union(CGRect(origin: page.extent.origin, size: page.extent.base))
        }
        guard !bounds.isNull else { return "白板还没有可拆分的内容。" }
        let cells = OwlPageExtent.grid(bounds, sheet: sheet.points)
        guard !cells.isEmpty else { return "需要拆分的页数过多，请选择更大的纸张。" }
        var pages: [NotebookPage] = []
        for rect in cells {
            try Task.checkCancellation()
            let tile = Whiteboard.piece(of: visible, in: rect)
            let data = autoreleasepool {
                PageRenderer.image(of: tile, ink: ink, assets: document.package.assetsDirectory,
                                   width: min(2048, rect.width * 2)).pngData()
            }
            guard let data else { return "生成页面失败，原白板已保留。" }
            let file = try await document.package.writeAsset(data, ext: "png")
            var copy = NotebookPage(background: .image(file: file), paperColor: .white, size: rect.size)
            copy.owlParentID = page.owlParentID
            pages.append(copy)
        }
        guard let index = document.index(of: page.id), document.pages[index] == page,
              !document.isReadOnly, !document.isSetAside, document.loadedInk(page.id)?.dataRepresentation() == drawing.dataRepresentation() else {
            return "白板已变化，请重新拆分。"
        }
        document.insertPages(pages, at: index + 1, actionName: "拆分白板")
        return nil
    }
}

struct PaperPreview: View {
    let template: PaperTemplate
    let color: PaperColor
    let pageSize: CGSize
    var renderWidth: CGFloat = 120
    var isBoard = false
    /// The user's own paper, drawn in place of the template.
    var paper: CustomPaper?
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var shownKey = ""

    init(template: PaperTemplate, color: PaperColor, pageSize: CGSize, renderWidth: CGFloat = 120, isBoard: Bool = false) {
        self.template = template
        self.color = color
        self.pageSize = pageSize
        self.renderWidth = renderWidth
        self.isBoard = isBoard
    }

    init(paper: CustomPaper, renderWidth: CGFloat = 120) {
        self.init(template: .blank, color: .white, pageSize: paper.size, renderWidth: renderWidth)
        self.paper = paper
    }

    var body: some View {
        let key = paper.map { PaperPreviewCache.key(paper: $0, width: renderWidth, scale: displayScale) }
            ?? PaperPreviewCache.key(template: template, color: color, size: pageSize, width: renderWidth, scale: displayScale, board: isBoard)
        Rectangle()
            .fill(Color(uiColor: PageRenderer.paperColor(color)))
            .aspectRatio(pageSize.width / max(pageSize.height, 1), contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().id(shownKey).transition(.opacity)
                }
            }
            .overlay { Rectangle().strokeBorder(Color.hairline, lineWidth: 1) }
            .accessibilityHidden(true)
            .task(id: key) {
                if let hit = PaperPreviewCache.cached(key) {
                    image = hit
                    shownKey = key
                    return
                }
                let rendered = if let paper {
                    await PaperPreviewCache.image(of: paper, width: renderWidth, scale: displayScale)
                } else {
                    await PaperPreviewCache.image(template: template, color: color, size: pageSize, width: renderWidth, scale: displayScale, board: isBoard)
                }
                guard !Task.isCancelled else { return }
                withAnimation(Motion.standard) {
                    image = rendered
                    shownKey = key
                }
            }
    }
}

enum PaperPreviewCache {
    static let images = LRUCache<PageThumbnailer.SharedUIImage>(capacity: 64)

    static func key(template: PaperTemplate, color: PaperColor, size: CGSize, width: CGFloat, scale: CGFloat, board: Bool = false) -> String {
        "\(template.rawValue)|\(color.rawValue)|\(Int(size.width))x\(Int(size.height))|\(Int(width))@\(scale)\(board ? "|board" : "")"
    }

    static func key(paper: CustomPaper, width: CGFloat, scale: CGFloat) -> String {
        "own|\(paper.url.lastPathComponent)|\(Int(width))@\(scale)"
    }

    static func cached(_ key: String) -> UIImage? { images.value(key) { nil }?.image }

    static func image(of paper: CustomPaper, width: CGFloat = 120, scale: CGFloat) async -> UIImage {
        await rendered(key(paper: paper, width: width, scale: scale)) {
            PageRenderer.image(of: paper.preview, ink: PKDrawing(), assets: paper.url.deletingLastPathComponent(), width: width, scale: scale)
        }
    }

    static func image(template: PaperTemplate, color: PaperColor, size: CGSize, width: CGFloat = 120, scale: CGFloat, board: Bool = false) async -> UIImage {
        await rendered(key(template: template, color: color, size: size, width: width, scale: scale, board: board)) {
            // A whiteboard's miniature is a small piece of it, so its rules show at a size that can be told apart.
            let page = board ? Whiteboard.piece(of: .board(template: template, color: color),
                                                in: CGRect(origin: Whiteboard.center, size: CGSize(width: 320, height: 320 * size.height / max(size.width, 1))))
                             : NotebookPage(background: .template(template), paperColor: color, size: size)
            return PageRenderer.image(of: page, ink: PKDrawing(), assets: FileManager.default.temporaryDirectory, width: width, scale: scale)
        }
    }

    /// The image kept under `key`, drawn off the main thread by `render` the first time.
    private static func rendered(_ key: String, render: @escaping @Sendable () -> UIImage) async -> UIImage {
        if let hit = cached(key) { return hit }
        let image = await Task.detached(priority: .userInitiated) { render() }.value
        return images.value(key) { PageThumbnailer.SharedUIImage(image: image) }?.image ?? image
    }
}
