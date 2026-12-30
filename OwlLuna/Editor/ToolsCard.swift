import SwiftUI
import PencilKit

/// ZoomNotes 9.5.0 p.39 风格紧凑 5 列方块图标网格「工具总表」弹窗（A04）。
/// 点击任意工具立即启用（面板被 Pin 固定时保持常驻以便连续调用），右上提供一键原地切换「调整笔栏」自定义视图。
struct ToolsCard: View {
    @ObservedObject var session: EditorSession
    let use: (ToolExtra) -> Void
    @StateObject private var toolbox = Toolbox.shared
    @State private var showingPanel = false

    static let symbol = "pencil.and.ruler"

    var body: some View {
        let changing = toolbox.penHelpersOn
        Button {
            showingPanel.toggle()
        } label: {
            Label("工具", systemImage: Self.symbol)
        }
        .buttonStyle(TrayIconStyle(mustard: !changing.isEmpty))
        .accessibilityIdentifier("editor.tools.card")
        .modifier(PanelPresenter(isPresented: $showingPanel) {
            ZNToolsGridPanel(session: session, toolbox: toolbox, use: use) {
                showingPanel = false
            }
        })
        .accessibilityValue(Text(changing.map(\.title).formatted(.list(type: .and))))
        .accessibilityHint(Text("打开十一类紧凑方块工具总表与笔栏自定义"))
        .accessibilityAddTraits(changing.isEmpty ? [] : .isSelected)
        .recordsPanelTrigger()
        .anchorPreference(key: ToolsPlateKey.self, value: .bounds) { $0 }
    }
}

/// 对照录屏真图 06–09：11 大类高密度方块工具面板 + 三栈独立撤销/重做 + 左上「工作台」切换 + 右下「全部命令」可搜索动作树。
private struct ZNToolsGridPanel: View {
    enum Subpage {
        case grid
        case customiseTray
        case pickFunction
    }

    struct GridTile: Identifiable {
        let id: String
        let title: String
        let symbol: String
        var active: Bool = false
        var disabled: Bool = false
        var basic: Bool = true
        var keepsPanelOpen: Bool = false
        var extraIdentifier: String? = nil
        let action: () -> Void
    }

    struct GridCategory: Identifiable {
        let id: String
        let title: String
        let tiles: [GridTile]
    }

    @ObservedObject var session: EditorSession
    @ObservedObject var toolbox: Toolbox
    let use: (ToolExtra) -> Void
    let close: () -> Void

    @AppStorage(ZNDisclosureKeys.allMode) private var showAll = true
    @AppStorage(ZNPencilQuickKeys.topBarQuickCount) private var topBarQuickCount = 5
    @AppStorage("znWorkspaceProfileName") private var workspaceProfile = "全功能标准"
    @State private var query = ""
    @State private var subpage: Subpage = .grid
    @Environment(\.panelClose) private var panelClose
    @Environment(\.panelPin) private var panelPin

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)

    private func closeIfUnlocked() {
        if panelPin?.wrappedValue == true { return }
        if let panelClose {
            panelClose()
        } else {
            close()
        }
    }

    private func triggerExtra(_ extra: ToolExtra) {
        let nextPanel = (extra == .symbols || extra == .table) && panelPin?.wrappedValue != true
        if let panelClose, nextPanel || [.importPDF, .importImage, .importWord, .picture].contains(extra) {
            panelClose(then: { use(extra) })
            return
        }
        use(extra)
        closeIfUnlocked()
    }

    private func switchActivePenInk(_ ink: PKInkingTool.InkType) {
        if let active = toolbox.pen {
            toolbox.changePen(active.id) { $0.switchNativeInk(to: ink) }
            toolbox.take(.pen(active.id))
        } else if let first = toolbox.shelf.usable.first {
            toolbox.changePen(first.id) { $0.switchNativeInk(to: ink) }
            toolbox.take(.pen(first.id))
        }
        closeIfUnlocked()
    }

    private func applyWorkspacePreset(_ name: String, quickSlots: Int, disclosureAll: Bool) {
        workspaceProfile = name
        topBarQuickCount = quickSlots
        showAll = disclosureAll
        session.owlNotice("已切换至「\(name)」工作台布局")
    }

    private var categories: [GridCategory] {
        let activeInk = toolbox.pen?.inkType
        return [
            // 1. 三栈独立撤销与重做（编辑栈 / 视口栈 / 链接栈）
            GridCategory(id: "undoStacks", title: "撤销、视图与链接历史", tiles: [
                GridTile(
                    id: "editUndo",
                    title: "撤销",
                    symbol: "arrow.uturn.backward",
                    disabled: !session.canUndoFromBar,
                    basic: true,
                    keepsPanelOpen: true,
                    extraIdentifier: "editor.tools.card.undo"
                ) { session.document.undoManager.undo() },
                GridTile(
                    id: "editRedo",
                    title: "重做",
                    symbol: "arrow.uturn.forward",
                    disabled: !session.canRedoFromBar,
                    basic: true,
                    keepsPanelOpen: true,
                    extraIdentifier: "editor.tools.card.redo"
                ) { session.document.undoManager.redo() },
                GridTile(
                    id: "viewUndo",
                    title: "视口退回",
                    symbol: "arrow.counterclockwise.circle",
                    disabled: !session.viewHistory.canBack,
                    basic: true,
                    keepsPanelOpen: true,
                    extraIdentifier: "editor.tools.card.viewUndo"
                ) { session.viewBack() },
                GridTile(
                    id: "viewRedo",
                    title: "视口前进",
                    symbol: "arrow.clockwise.circle",
                    disabled: !session.viewHistory.canForward,
                    basic: true,
                    keepsPanelOpen: true,
                    extraIdentifier: "editor.tools.card.viewRedo"
                ) { session.viewForward() },
                GridTile(
                    id: "linkUndo",
                    title: "链接退回",
                    symbol: "arrow.uturn.left.circle.badge.ellipsis",
                    disabled: session.owlLinkReturnStack.isEmpty,
                    basic: false,
                    keepsPanelOpen: true,
                    extraIdentifier: "editor.tools.card.linkUndo"
                ) { session.owlLinkBack() },
                GridTile(
                    id: "linkRedo",
                    title: "链接前进",
                    symbol: "arrow.uturn.right.circle",
                    disabled: !session.owlLinkReturnStack.canForward,
                    basic: false,
                    keepsPanelOpen: true,
                    extraIdentifier: "editor.tools.card.linkRedo"
                ) { session.owlLinkForward() }
            ]),
            // 2. 查看工具
            GridCategory(id: "viewTools", title: "查看与视野工具", tiles: [
                GridTile(
                    id: "fitPage",
                    title: "适配整页",
                    symbol: "arrow.up.left.and.down.right.magnifyingglass",
                    basic: true
                ) {
                    session.canvas?.fit(.page)
                    closeIfUnlocked()
                },
                GridTile(
                    id: "zoomWindow",
                    title: ToolExtra.zoomWindow.title,
                    symbol: ToolExtra.zoomWindow.symbol,
                    active: session.isZoomWindowOpen,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.zoomWindow.rawValue)"
                ) { triggerExtra(.zoomWindow) },
                GridTile(
                    id: "focusMode",
                    title: ToolExtra.focusMode.title,
                    symbol: ToolExtra.focusMode.symbol,
                    active: session.mode == .focus,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.focusMode.rawValue)"
                ) { triggerExtra(.focusMode) },
                GridTile(
                    id: "tape",
                    title: ToolExtra.tape.title,
                    symbol: ToolExtra.tape.symbol,
                    basic: false,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.tape.rawValue)"
                ) { triggerExtra(.tape) }
            ]),
            // 3. 钢笔与原生笔刷工具
            GridCategory(id: "penTools", title: "钢笔与笔刷工具", tiles:
                ToolPreset.kinds.map { ink in
                    GridTile(
                        id: "ink.\(ink.rawValue)",
                        title: ToolPreset.name(of: ink),
                        symbol: ToolPreset.symbol(of: ink),
                        active: activeInk == ink,
                        basic: true
                    ) { switchActivePenInk(ink) }
                } + [
                    GridTile(
                        id: "penCollections",
                        title: ToolExtra.penCollections.title,
                        symbol: ToolExtra.penCollections.symbol,
                        basic: true,
                        extraIdentifier: "editor.tools.card.\(ToolExtra.penCollections.rawValue)"
                    ) { triggerExtra(.penCollections) },
                    GridTile(
                        id: "penColor",
                        title: ToolExtra.penColor.title,
                        symbol: ToolExtra.penColor.symbol,
                        basic: false,
                        extraIdentifier: "editor.tools.card.\(ToolExtra.penColor.rawValue)"
                    ) { triggerExtra(.penColor) }
                ]
            ),
            // 4. 文本与公式工具
            GridCategory(id: "textTools", title: "文本与公式工具", tiles: [
                GridTile(
                    id: "textBox",
                    title: ToolExtra.text.title,
                    symbol: ToolExtra.text.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.text.rawValue)"
                ) { triggerExtra(.text) },
                GridTile(
                    id: "handwritingToText",
                    title: ToolExtra.typing.title,
                    symbol: ToolExtra.typing.symbol,
                    active: toolbox.typesHandwriting,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.typing.rawValue)"
                ) { triggerExtra(.typing) },
                GridTile(
                    id: "mergeText",
                    title: "合并文本框",
                    symbol: "text.append",
                    basic: false
                ) {
                    session.owlMergeSelectedText()
                    closeIfUnlocked()
                }
            ]),
            // 5. 绘图与符号工具
            GridCategory(id: "drawTools", title: "绘图与符号工具", tiles: [
                GridTile(
                    id: "eraser",
                    title: "橡皮擦",
                    symbol: "eraser",
                    active: toolbox.choice == .eraser,
                    basic: true
                ) {
                    toolbox.take(.eraser)
                    closeIfUnlocked()
                },
                GridTile(
                    id: "symbols",
                    title: ToolExtra.symbols.title,
                    symbol: ToolExtra.symbols.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.symbols.rawValue)"
                ) { triggerExtra(.symbols) },
                GridTile(
                    id: "shapes",
                    title: ToolExtra.shapes.title,
                    symbol: ToolExtra.shapes.symbol,
                    active: toolbox.shape != nil,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.shapes.rawValue)"
                ) { triggerExtra(.shapes) },
                GridTile(
                    id: "table",
                    title: ToolExtra.table.title,
                    symbol: ToolExtra.table.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.table.rawValue)"
                ) { triggerExtra(.table) },
                GridTile(
                    id: "sticker",
                    title: ToolExtra.sticker.title,
                    symbol: ToolExtra.sticker.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.sticker.rawValue)"
                ) { triggerExtra(.sticker) }
            ]),
            // 6. 尺规辅助
            GridCategory(id: "rulerTools", title: "尺规与几何辅助", tiles: [
                GridTile(
                    id: "ruler",
                    title: ToolExtra.ruler.title,
                    symbol: ToolExtra.ruler.symbol,
                    active: toolbox.isRulerActive,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.ruler.rawValue)"
                ) { triggerExtra(.ruler) }
            ]),
            // 7. 选择与链接工具
            GridCategory(id: "selectTools", title: "选择与链接工具", tiles: [
                GridTile(
                    id: "lasso",
                    title: "套索选择",
                    symbol: "lasso",
                    active: toolbox.choice == .lasso,
                    basic: true
                ) {
                    toolbox.take(.lasso)
                    closeIfUnlocked()
                },
                GridTile(
                    id: "selectAll",
                    title: "全选本页",
                    symbol: "checkmark.rectangle.stack",
                    basic: true
                ) {
                    session.owlSelectAll()
                    closeIfUnlocked()
                },
                GridTile(
                    id: "typeFilter",
                    title: "按类型筛选",
                    symbol: "line.3.horizontal.decrease.circle",
                    basic: false
                ) {
                    session.owlPanelRequest = .typeFilter
                    closeIfUnlocked()
                },
                GridTile(
                    id: "link",
                    title: ToolExtra.link.title,
                    symbol: ToolExtra.link.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.link.rawValue)"
                ) { triggerExtra(.link) },
                GridTile(
                    id: "deleteSel",
                    title: ToolExtra.deleteSelection.title,
                    symbol: ToolExtra.deleteSelection.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.deleteSelection.rawValue)"
                ) { triggerExtra(.deleteSelection) }
            ]),
            // 8. 常用选区快捷功能
            GridCategory(id: "recentSelectFuncs", title: "常用选区动作", tiles: [
                GridTile(id: "copySel", title: "复制", symbol: "doc.on.doc", basic: true) {
                    session.owlCopyTargets(asImage: false)
                    closeIfUnlocked()
                },
                GridTile(id: "pasteSel", title: "粘贴", symbol: "doc.on.clipboard", basic: true) {
                    session.owlPaste()
                    closeIfUnlocked()
                },
                GridTile(id: "pasteInPlace", title: "原位粘贴", symbol: "target", basic: false) {
                    session.owlPaste(inPlace: true)
                    closeIfUnlocked()
                },
                GridTile(id: "pasteImg", title: "贴为图片", symbol: "photo.on.rectangle", basic: false) {
                    session.owlPasteAsImage()
                    closeIfUnlocked()
                },
                GridTile(id: "groupSel", title: "编组", symbol: "square.grid.2x2", basic: false) {
                    session.owlGroupTargets()
                    closeIfUnlocked()
                }
            ]),
            // 9. 书签与图层工具
            GridCategory(id: "bookmarkAndLayer", title: "图层与书签工具", tiles: [
                GridTile(
                    id: "layerPanel",
                    title: "图层管理",
                    symbol: ToolExtra.layers.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.layerShortcut.rawValue)"
                ) { triggerExtra(.layerShortcut) },
                GridTile(
                    id: "pinMiniLayer",
                    title: session.znLayersMiniPinned ? "收起迷你层" : "钉住迷你层",
                    symbol: "pin.square",
                    active: session.znLayersMiniPinned,
                    basic: true
                ) {
                    session.znLayersMiniPinned.toggle()
                    closeIfUnlocked()
                },
                GridTile(
                    id: "goToday",
                    title: "跳至今日页",
                    symbol: "calendar",
                    basic: false
                ) {
                    session.owlGoToToday()
                    closeIfUnlocked()
                }
            ]),
            // 10. 页面与子页管理
            GridCategory(id: "pageFuncs", title: "页面与子页功能", tiles: [
                GridTile(
                    id: "pagesNav",
                    title: ToolExtra.pages.title,
                    symbol: ToolExtra.pages.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.pages.rawValue)"
                ) { triggerExtra(.pages) },
                GridTile(
                    id: "addBefore",
                    title: "前插一页",
                    symbol: "arrow.left.doc",
                    disabled: session.document.isReadOnly,
                    basic: false
                ) {
                    session.addPage(before: session.currentPage)
                    closeIfUnlocked()
                },
                GridTile(
                    id: "addAfter",
                    title: "后插一页",
                    symbol: "doc.badge.plus",
                    disabled: session.document.isReadOnly,
                    basic: true
                ) {
                    session.addPage(after: session.currentPage)
                    closeIfUnlocked()
                },
                GridTile(
                    id: "subpage",
                    title: ToolExtra.subpage.title,
                    symbol: ToolExtra.subpage.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.subpage.rawValue)"
                ) { triggerExtra(.subpage) },
                GridTile(
                    id: "pageStyle",
                    title: "单页背景样式",
                    symbol: "doc.richtext",
                    basic: false
                ) {
                    session.owlPanelRequest = .pageStyle
                    closeIfUnlocked()
                }
            ]),
            // 11. 图像、音视频与文档杂项
            GridCategory(id: "imageAndMisc", title: "图像、课程视频与文档", tiles: [
                GridTile(id: "importPDF", title: ToolExtra.importPDF.title, symbol: ToolExtra.importPDF.symbol,
                         extraIdentifier: "editor.tools.card.importPDF") { triggerExtra(.importPDF) },
                GridTile(id: "importImage", title: ToolExtra.importImage.title, symbol: ToolExtra.importImage.symbol,
                         extraIdentifier: "editor.tools.card.importImage") { triggerExtra(.importImage) },
                GridTile(id: "importWord", title: ToolExtra.importWord.title, symbol: ToolExtra.importWord.symbol,
                         extraIdentifier: "editor.tools.card.importWord") { triggerExtra(.importWord) },
                GridTile(
                    id: "picture",
                    title: ToolExtra.picture.title,
                    symbol: ToolExtra.picture.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.picture.rawValue)"
                ) { triggerExtra(.picture) },
                GridTile(
                    id: "video",
                    title: ToolExtra.video.title,
                    symbol: ToolExtra.video.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.video.rawValue)"
                ) { triggerExtra(.video) },
                GridTile(
                    id: "imageEdit",
                    title: "图片裁剪抠图",
                    symbol: "crop",
                    basic: true
                ) {
                    session.owlPanelRequest = .imageEdit
                    closeIfUnlocked()
                },
                GridTile(
                    id: "grabTargets",
                    title: "抓图入剪贴板",
                    symbol: "viewfinder",
                    basic: false
                ) {
                    session.owlGrabTargets()
                    closeIfUnlocked()
                },
                GridTile(
                    id: "find",
                    title: ToolExtra.find.title,
                    symbol: ToolExtra.find.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.find.rawValue)"
                ) { triggerExtra(.find) },
                GridTile(
                    id: "events",
                    title: "日历与事件",
                    symbol: "calendar.badge.plus",
                    basic: false
                ) {
                    session.owlPanelRequest = .events
                    closeIfUnlocked()
                },
                GridTile(
                    id: "export",
                    title: ToolExtra.exportNotebook.title,
                    symbol: ToolExtra.exportNotebook.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.exportNotebook.rawValue)"
                ) { triggerExtra(.exportNotebook) },
                GridTile(
                    id: "docProps",
                    title: ToolExtra.documentProperties.title,
                    symbol: ToolExtra.documentProperties.symbol,
                    basic: true,
                    extraIdentifier: "editor.tools.card.\(ToolExtra.documentProperties.rawValue)"
                ) { triggerExtra(.documentProperties) }
            ])
        ]
    }

    var body: some View {
        PanelChrome(fill: Color.board, done: close, showsDefaultPinFooter: false) {
            headerView
        } content: {
            switch subpage {
            case .customiseTray:
                ShortcutOptions(toolbox: toolbox, close: close)
            case .pickFunction:
                ZNPickFunctionTreeView(
                    session: session,
                    use: use,
                    onBack: { withAnimation(Motion.quick) { subpage = .grid } },
                    onClosePanel: closeIfUnlocked
                )
                .frame(minWidth: 0, idealWidth: 404, maxWidth: 404)
                .frame(idealHeight: 520, maxHeight: 600)
            case .grid:
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.footnote)
                            .foregroundStyle(Color.textSecondary)
                        TextField("搜索十一大类工具…", text: $query)
                            .font(.subheadline)
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Color.textSecondary)
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 35)
                    .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, Space.x3)
                    .padding(.vertical, Space.x2)

                    Divider()

                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.x3) {
                            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                            ForEach(categories) { category in
                                let visibleTiles = category.tiles.filter { item in
                                    (showAll || item.basic) && (
                                        trimmed.isEmpty
                                        || item.title.localizedCaseInsensitiveContains(trimmed)
                                        || category.title.localizedCaseInsensitiveContains(trimmed)
                                    )
                                }
                                if !visibleTiles.isEmpty {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(category.title)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Color.textSecondary)
                                            .padding(.horizontal, 2)
                                        LazyVGrid(columns: columns, spacing: 6) {
                                            ForEach(visibleTiles) { item in
                                                tileView(item)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(Space.x3)
                    }
                    .accessibilityIdentifier("editor.tools.card.list")
                    .scrollBounceBehavior(.basedOnSize)

                    // 对照录屏图 06–07 底栏：左 自定义笔栏 · 中 基本 | 一切 · 右 全部命令（对标 Pick function）
                    ZNPanelFooter(
                        switchTitle: "自定义笔栏",
                        onSwitch: {
                            withAnimation(Motion.quick) { subpage = .customiseTray }
                        },
                        trailingTitle: "全部命令",
                        trailingSymbol: "list.bullet.indent",
                        onTrailing: {
                            withAnimation(Motion.quick) { subpage = .pickFunction }
                        }
                    )
                }
                .frame(minWidth: 0, idealWidth: 404, maxWidth: 404)
                .frame(idealHeight: 520, maxHeight: 600)
            }
        }
    }

    @ViewBuilder
    private var headerView: some View {
        HStack(spacing: 6) {
            switch subpage {
            case .grid:
                Menu {
                    Section("快速切换工作台预设") {
                        Button {
                            applyWorkspacePreset("全功能标准", quickSlots: 5, disclosureAll: true)
                        } label: {
                            Label("全功能标准（当前默认）", systemImage: workspaceProfile == "全功能标准" ? "checkmark" : "square.grid.3x3")
                        }
                        Button {
                            applyWorkspacePreset("视频课程精读", quickSlots: 6, disclosureAll: true)
                        } label: {
                            Label("视频课程精读（强化书签与截图）", systemImage: workspaceProfile == "视频课程精读" ? "checkmark" : "play.rectangle")
                        }
                        Button {
                            applyWorkspacePreset("手账与自由排版", quickSlots: 7, disclosureAll: true)
                        } label: {
                            Label("手账与自由排版（强化图层与贴纸）", systemImage: workspaceProfile == "手账与自由排版" ? "checkmark" : "sparkles.rectangle.stack")
                        }
                        Button {
                            applyWorkspacePreset("极简专注批注", quickSlots: 0, disclosureAll: false)
                        } label: {
                            Label("极简专注批注（隐藏顶栏快捷位）", systemImage: workspaceProfile == "极简专注批注" ? "checkmark" : "book")
                        }
                    }
                    Divider()
                    Button {
                        withAnimation(Motion.quick) { subpage = .customiseTray }
                    } label: {
                        Label("自定义笔栏槽位与样式…", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text("工作台")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.onPrimaryCloth.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("editor.tools.card.workspaceMenu")

            case .customiseTray, .pickFunction:
                Button {
                    withAnimation(Motion.quick) { subpage = .grid }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .bold))
                        Text("返回")
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.onPrimaryCloth.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("editor.tools.card.toggleCustomise")
            }

            Text(subpage == .pickFunction ? "全部命令" : (subpage == .customiseTray ? "自定义笔栏" : "工具"))
                .frame(maxWidth: .infinity, alignment: .center)

            if let pin = panelPin {
                Button {
                    pin.wrappedValue.toggle()
                } label: {
                    Image(systemName: pin.wrappedValue ? "lock.fill" : "lock.open")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 32, height: 32)
                        .background(pin.wrappedValue ? Color.onPrimaryCloth.opacity(0.24) : Color.clear, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(pin.wrappedValue ? "已锁定工具窗常驻" : "锁定工具窗常驻"))
                .accessibilityIdentifier("editor.tools.card.lockPin")
            }
        }
    }

    private func tileView(_ item: GridTile) -> some View {
        Button {
            item.action()
            if item.keepsPanelOpen {
                // 三栈撤销/重做允许连续点击，不主动关闭弹窗
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: item.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .frame(height: 21)
                Text(item.title)
                    .font(.system(size: 11, weight: item.active ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .foregroundStyle(item.active ? Color(hex: 0x1B2230) : (item.disabled ? Color.textSecondary.opacity(0.45) : Color.ink))
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.horizontal, 3)
            .background(
                item.active ? Color.mustard : Color.paper,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(item.active ? Color.ink.opacity(0.35) : Color.hairline, lineWidth: item.active ? 1.5 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(item.disabled)
        .accessibilityLabel(Text(item.title))
        .accessibilityAddTraits(item.active ? .isSelected : [])
        .accessibilityIdentifier(item.extraIdentifier ?? "editor.tools.tile.\(item.id)")
    }
}

/// Where the Tools plate stands, for the strip of shapes to stand level with it.
struct ToolsPlateKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

extension ShapeStrip {
    /// What is left between the strip and the rail or the band.
    static let gap = Space.x2

    /// How long the strip is along its buttons: the shapes, a rule and Undo.
    static func length(button: CGFloat = ToolTray.button) -> CGFloat {
        CGFloat(ShapeKind.allCases.count + 1) * button + 1 + Space.x2 * 4
    }

    /// Where a strip of `length` starts so that it is centred on `mid`, kept within `extent` where it fits.
    static func start(at mid: CGFloat, length: CGFloat, within extent: CGFloat) -> CGFloat {
        min(max(mid - length / 2, 0), max(extent - length, 0))
    }
}

extension View {
    /// While Shapes is out, stands its strip as a column on the page beside the rail, level with the Tools plate, or as a
    /// row hanging under the band, past the `clearing` points that the Pages column or the running head takes.
    func shapeStripBeside(session: EditorSession, rail: VerticalBar?, band: TopBand?, clearing: CGFloat = 0) -> some View {
        modifier(ShapeStripBeside(session: session, rail: rail, band: band, clearing: clearing))
    }
}

private struct ShapeStripBeside: ViewModifier {
    let session: EditorSession
    let rail: VerticalBar?
    let band: TopBand?
    let clearing: CGFloat
    @StateObject private var toolbox = Toolbox.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let out = toolbox.shape != nil
        content.overlayPreferenceValue(ToolsPlateKey.self) { anchor in
            GeometryReader { proxy in
                if out, let anchor { strip(plate: proxy[anchor], in: proxy.size).transition(.opacity) }
            }
            .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: out)
        }
    }

    @ViewBuilder
    private func strip(plate: CGRect, in size: CGSize) -> some View {
        let length = ShapeStrip.length()
        if let rail {
            let top = ShapeStrip.start(at: plate.midY, length: length, within: size.height)
            let away = ToolTray.height + ShapeStrip.gap + clearing
            ShapeStrip(session: session, toolbox: toolbox, axis: .vertical)
                .offset(x: rail.edge == .trailing ? -away : away, y: top)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: rail.edge == .trailing ? .topLeading : .topTrailing)
        } else if let band {
            let drop = max(band.height - band.top - ToolTray.button, 0) / 2
            ShapeStrip(session: session, toolbox: toolbox)
                .offset(x: ShapeStrip.start(at: plate.midX, length: length, within: size.width), y: plate.maxY + drop + clearing + ShapeStrip.gap)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
