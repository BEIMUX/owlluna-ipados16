import SwiftUI

/// 对照录屏真图 15（`15_apple_pencil_settings.jpg`）与真图 10 顶栏结构：
/// 1. `ZNPencilQuickPanel`：顶栏右侧触控笔图标弹出的快捷设置卡片（手指模式开关 + 平移/橡皮/选择/激光笔四档映射 + 悬停光标开关/颜色/大小 + 按工具启用触控笔）；
/// 2. `ZNTopBarQuickToolsStrip`：顶栏左中区可配置 0–9 个圆形快捷工具位（随窗口宽度自动收敛，绝不挤压文档标题与核心按钮）。
enum ZNPencilQuickKeys {
    static let singleFingerEnabled = "znSingleFingerEnabled"
    static let singleFingerAction = "znSingleFingerAction"
    static let hoverShown = "znHoverMarkerShown"
    static let hoverColorHex = "znHoverMarkerColorHex"
    static let hoverSize = "znHoverMarkerSize"
    static let useInText = "znPencilInTextTool"
    static let useInShape = "znPencilInShapeTool"
    static let useInTable = "znPencilInTableTool"
    static let useInSelect = "znPencilInSelectTool"
    static let useInSymbol = "znPencilInSymbolTool"
    static let topBarQuickCount = "znTopBarQuickToolCount"
}

enum ZNFingerActionMode: String, CaseIterable, Identifiable {
    case pan, eraser, select, pointer
    var id: String { rawValue }

    var title: String {
        switch self {
        case .pan: return "平移"
        case .eraser: return "橡皮"
        case .select: return "选择"
        case .pointer: return "激光笔"
        }
    }
}

struct ZNPencilQuickPanel: View {
    @ObservedObject var session: EditorSession
    let close: () -> Void

    @AppStorage(ZNDisclosureKeys.allMode) private var showAll = true
    @AppStorage(ZNPencilQuickKeys.singleFingerEnabled) private var singleFingerEnabled = true
    @AppStorage(ZNPencilQuickKeys.singleFingerAction) private var singleFingerActionRaw = ZNFingerActionMode.pan.rawValue
    @AppStorage(ZNPencilQuickKeys.hoverShown) private var hoverShown = true
    @AppStorage(ZNPencilQuickKeys.hoverColorHex) private var hoverColorHex = 0x1B2230
    @AppStorage(ZNPencilQuickKeys.hoverSize) private var hoverSize: Double = 6.0
    @AppStorage(ZNPencilQuickKeys.useInText) private var useInText = true
    @AppStorage(ZNPencilQuickKeys.useInShape) private var useInShape = true
    @AppStorage(ZNPencilQuickKeys.useInTable) private var useInTable = true
    @AppStorage(ZNPencilQuickKeys.useInSelect) private var useInSelect = true
    @AppStorage(ZNPencilQuickKeys.useInSymbol) private var useInSymbol = true

    private let hoverSwatches: [(name: String, hex: Int)] = [
        ("墨黑", 0x1B2230),
        ("靛蓝", 0x2B5B9E),
        ("朱红", 0xC93B2B),
        ("琥珀", 0xD4881E),
        ("松绿", 0x2D7A53),
        ("紫檀", 0x6E4585)
    ]

    var body: some View {
        PanelChrome(fill: Color.board, done: close, showsDefaultPinFooter: false) {
            HStack(spacing: 6) {
                Image(systemName: "applepencil.gen2")
                    .font(.subheadline.weight(.semibold))
                Text("触控笔与手势")
            }
        } content: {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.x3) {
                        // 一、手指模式（对标图 15 FINGER MODE）
                        VStack(alignment: .leading, spacing: Space.x2) {
                            Text("手指触控模式")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.textSecondary)

                            ZNHelpRow(help: "开启后，触控笔专注书写，单指在画布上自动执行下方指定的辅助动作（默认单指平滑移动页面）；关闭时允许手指直接跟着当前画笔书写。") {
                                Toggle("启用单指辅助模式", isOn: $singleFingerEnabled)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                                    .accessibilityIdentifier("editor.pencil.singleFingerToggle")
                            }

                            if singleFingerEnabled {
                                ZNHelpRow(help: "选择单指接触页面时的响应动作：平移卷动页面、临时当橡皮擦、拉出套索选区或化身课堂演示激光笔。") {
                                    HStack(spacing: 3) {
                                        ForEach(ZNFingerActionMode.allCases) { mode in
                                            let selected = singleFingerActionRaw == mode.rawValue
                                            Button {
                                                withAnimation(Motion.quick) {
                                                    singleFingerActionRaw = mode.rawValue
                                                }
                                            } label: {
                                                Text(mode.title)
                                                    .font(.caption.weight(selected ? .semibold : .regular))
                                                    .foregroundStyle(selected ? Color.ink : Color.textSecondary)
                                                    .frame(maxWidth: .infinity, minHeight: 30)
                                                    .background(
                                                        selected ? Color.paper : Color.clear,
                                                        in: RoundedRectangle(cornerRadius: 6)
                                                    )
                                                    .overlay {
                                                        if selected {
                                                            RoundedRectangle(cornerRadius: 6)
                                                                .strokeBorder(Color.hairline, lineWidth: 0.8)
                                                        }
                                                    }
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityIdentifier("editor.pencil.finger.\(mode.rawValue)")
                                        }
                                    }
                                    .padding(2)
                                    .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }

                        Divider()

                        // 二、悬停预览（对标图 15 HOVER）
                        VStack(alignment: .leading, spacing: Space.x2) {
                            Text("悬停落点预览")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.textSecondary)

                            ZNHelpRow(help: "支持悬停感应的 iPad 机型在笔尖靠近屏幕时实时显示落笔准星与笔宽预览圆点。") {
                                Toggle("显示悬停落点标记", isOn: $hoverShown)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                                    .accessibilityIdentifier("editor.pencil.hoverToggle")
                            }

                            if hoverShown {
                                ZNHelpRow(help: "定制悬停预览光标的提示颜色，方便在深浅不同底色纸张上看清落笔点。") {
                                    HStack(spacing: 6) {
                                        Text("光标颜色")
                                            .font(.subheadline)
                                            .foregroundStyle(Color.ink)
                                        Spacer(minLength: 4)
                                        ForEach(hoverSwatches, id: \.hex) { swatch in
                                            let chosen = hoverColorHex == swatch.hex
                                            Button {
                                                hoverColorHex = swatch.hex
                                            } label: {
                                                Circle()
                                                    .fill(Color(hex: UInt32(swatch.hex)))
                                                    .frame(width: 20, height: 20)
                                                    .overlay {
                                                        Circle()
                                                            .strokeBorder(chosen ? Color.accentColor : Color.hairline, lineWidth: chosen ? 2 : 1)
                                                    }
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel(Text(swatch.name))
                                        }
                                    }
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("悬停标记尺寸")
                                            .font(.subheadline)
                                            .foregroundStyle(Color.ink)
                                        Spacer()
                                        Text("\(Int(hoverSize.rounded())) pt")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(Color.textSecondary)
                                    }
                                    HStack(spacing: 10) {
                                        Slider(value: $hoverSize, in: 2...18, step: 1)
                                            .tint(Color.accentColor)
                                        Circle()
                                            .fill(Color(hex: UInt32(hoverColorHex)))
                                            .frame(width: CGFloat(hoverSize), height: CGFloat(hoverSize))
                                            .frame(width: 20, height: 20)
                                    }
                                }
                            }
                        }

                        // 三、按工具启用触控笔（对标图 15 工具分区，受渐进披露 基本/一切 控制）
                        if showAll {
                            Divider()
                            VStack(alignment: .leading, spacing: Space.x2) {
                                Text("在非画笔工具中响应触控笔")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.textSecondary)

                                Toggle("在文本工具中使用触控笔定位与随手写", isOn: $useInText)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                                Toggle("在形状工具中使用触控笔拉出图形", isOn: $useInShape)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                                Toggle("在表格工具中使用触控笔调整单元格", isOn: $useInTable)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                                Toggle("在选择工具中使用触控笔圈选与拖移", isOn: $useInSelect)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                                Toggle("在符号工具中使用触控笔点按盖章", isOn: $useInSymbol)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                            }
                        }
                    }
                    .padding(Space.x3)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: 336)
                .frame(maxHeight: 470)
                .clipped()

                ZNPanelFooter()
            }
        }
        .legacyOnChange(of: singleFingerEnabled) { _, enabled in
            session.drawingInput = enabled ? .pencilOnly : .anyInput
        }
        .legacyOnChange(of: singleFingerActionRaw) { _, _ in session.canvas?.toolTrayDidChange() }
        .legacyOnChange(of: useInShape) { _, _ in session.canvas?.toolTrayDidChange() }
        .onDisappear { session.canvas?.toolTrayDidChange() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.pencil.quickPanel")
    }
}

/// 对照录屏真图 10、14 顶栏左中区可配置 0–9 个圆形快捷工具位。
struct ZNTopBarQuickToolsStrip: View {
    @ObservedObject private var workspace = OwlWorkspaces.shared
    @ObservedObject var session: EditorSession
    let availablePaneWidth: CGFloat
    let use: (ToolExtra) -> Void
    let onScan: () -> Void
    let onPhoto: () -> Void
    let onZoomOneToOne: () -> Void
    let onOpenBookmarks: () -> Void

    @AppStorage(ZNPencilQuickKeys.topBarQuickCount) private var configuredCount = 5
    @StateObject private var toolbox = Toolbox.shared

    @AppStorage("znQuickSlots") private var slots = "0,1,2,3,4,5,6,7,8"
    private var ordered: [QuickItem] {
        let saved = slots.split(separator: ",").compactMap { Int($0) }.compactMap { QuickItem(rawValue: $0) }
        return saved.count == 9 && Set(saved).count == 9 ? saved : QuickItem.allCases
    }

    private enum QuickItem: Int, CaseIterable, Identifiable {
        case cameraScan = 0
        case splitSame
        case picture
        case link
        case zoomActual
        case bookmarks
        case subpage
        case table
        case shapes

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .cameraScan: return "扫描文档"
            case .splitSame: return "尺规辅助"
            case .picture: return "插图"
            case .link: return "链接"
            case .zoomActual: return "1:1 比例"
            case .bookmarks: return "视图书签"
            case .subpage: return "新建子页"
            case .table: return "插入表格"
            case .shapes: return "几何形状"
            }
        }

        var symbol: String {
            switch self {
            case .cameraScan: return "camera"
            case .splitSame: return "ruler"
            case .picture: return "photo"
            case .link: return "link.badge.plus"
            case .zoomActual: return "1.magnifyingglass"
            case .bookmarks: return "bookmark"
            case .subpage: return "doc.badge.plus"
            case .table: return "tablecells"
            case .shapes: return "square.on.circle"
            }
        }
    }

    private var visibleCount: Int {
        let clamped = min(max(configuredCount, 0), 9)
        guard clamped > 0 else { return 0 }
        if availablePaneWidth < 940 { return 0 }
        if availablePaneWidth < 1080 { return min(clamped, 3) }
        if availablePaneWidth < 1220 { return min(clamped, 5) }
        return clamped
    }

    var body: some View {
        let visible = ordered.filter { workspace.current.shows("quick." + String($0.rawValue)) }
        let count = min(visibleCount, visible.count)
        if count > 0 {
            HStack(spacing: 4) {
                ForEach(Array(visible.prefix(count))) { item in
                    quickCircleButton(item)
                }
            }
            .padding(.horizontal, 4)
            .contextMenu {
                Button("拍照插入", action: onPhoto)
                ForEach(0..<count, id: \.self) { index in
                    Menu("第 \(index + 1) 位 · \(visible[index].title)") {
                        ForEach(visible) { option in
                            Button(option.title) {
                                var order = ordered
                                if let other = order.firstIndex(of: option), let position = order.firstIndex(of: visible[index]) {
                                    order.swapAt(position, other)
                                    slots = order.map { String($0.rawValue) }.joined(separator: ",")
                                }
                            }
                        }
                    }
                }
                Menu("顶栏快捷工具数量（当前 \(configuredCount) 个）") {
                    ForEach(0...9, id: \.self) { num in
                        Button {
                            configuredCount = num
                        } label: {
                            if num == configuredCount {
                                Label(num == 0 ? "隐藏快捷位（0 个）" : "\(num) 个圆形快捷位", systemImage: "checkmark")
                            } else {
                                Text(num == 0 ? "隐藏快捷位（0 个）" : "\(num) 个圆形快捷位")
                            }
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("editor.topbar.quickTools")
        }
    }

    private func quickCircleButton(_ item: QuickItem) -> some View {
        let isActive: Bool = {
            switch item {
            case .splitSame: return toolbox.isRulerActive
            case .shapes: return toolbox.shape != nil
            default: return false
            }
        }()
        return Button {
            trigger(item)
        } label: {
            Image(systemName: item.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isActive ? Color.onPrimaryCloth : Color.ink)
                .frame(width: 29, height: 29)
                .background(
                    isActive ? Color.primaryCloth : Color.paper.opacity(0.9),
                    in: Circle()
                )
                .overlay {
                    Circle().strokeBorder(isActive ? Color.primaryCloth : Color.hairline, lineWidth: 1)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(item.title))
        .accessibilityIdentifier("editor.topbar.quick.\(item.rawValue)")
    }

    private func trigger(_ item: QuickItem) {
        switch item {
        case .cameraScan:
            onScan()
        case .splitSame:
            use(.ruler)
        case .picture:
            use(.picture)
        case .link:
            use(.link)
        case .zoomActual:
            onZoomOneToOne()
        case .bookmarks:
            onOpenBookmarks()
        case .subpage:
            use(.subpage)
        case .table:
            use(.table)
        case .shapes:
            use(.shapes)
        }
    }
}
