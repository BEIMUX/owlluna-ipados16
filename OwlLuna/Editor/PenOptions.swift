import SwiftUI
import PencilKit

/// 对照录屏真图 10 与 20 的五合一渐进披露画笔弹窗（左上「选项」子页 + 真纸纹试划 + 切换/基本·一切/锁定底栏）。
struct OwlPenOptionsCard: View {
    let id: UUID
    @ObservedObject var toolbox: Toolbox
    let onDark: Bool
    let turned: Bool
    var session: EditorSession? = nil
    let finish: () -> Void
    let remove: () -> Void

    @State private var showingAdvanced = false
    @State private var tabCycleTick = 0

    var body: some View {
        PanelChrome(fill: Color.board, done: finish, showsDefaultPinFooter: false) {
            HStack(spacing: Space.x2) {
                Button {
                    withAnimation(Motion.quick) { showingAdvanced.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showingAdvanced ? "chevron.left" : "slider.horizontal.2.square")
                            .font(.caption.weight(.semibold))
                        Text(showingAdvanced ? "画笔" : "选项")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.onPrimaryCloth.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("editor.pen.advanced.toggle")

                Text(showingAdvanced ? "画笔选项" : "画笔")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        } content: {
            VStack(spacing: 0) {
                if showingAdvanced {
                    ZNPenAdvancedOptionsView()
                        .frame(width: 356)
                } else {
                    PenOptions(
                        id: id,
                        toolbox: toolbox,
                        onDark: onDark,
                        turned: turned,
                        session: session,
                        closePanel: finish,
                        tabCycleTick: tabCycleTick,
                        remove: remove
                    )
                }
                ZNPanelFooter(
                    switchTitle: showingAdvanced ? "样式" : "切换",
                    onSwitch: {
                        withAnimation(Motion.quick) {
                            if showingAdvanced {
                                showingAdvanced = false
                            } else {
                                tabCycleTick &+= 1
                            }
                        }
                    }
                )
            }
        }
        .presentationBackground(Color.board)
        .presentationCompactAdaptation(.popover)
        .onDisappear { session?.canvas?.toolTrayDidChange() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.tools.pen.options")
    }
}

/// 画笔五合一紧凑面板：样式（真纸纹试划 + 原版 PenRoll + 色板 + 已存笔组快选 + 线宽/按变焦/不透明度）、自定义、图层、尺规、收藏。
struct PenOptions: View {
    enum Tab: String, CaseIterable, Identifiable {
        case style, custom, layer, rulers, saved
        var id: String { rawValue }
        var title: String {
            switch self {
            case .style: return "样式"
            case .custom: return "自定义"
            case .layer: return "图层"
            case .rulers: return "尺规"
            case .saved: return "收藏"
            }
        }
        var symbol: String {
            switch self {
            case .style: return "paintbrush.pointed"
            case .custom: return "slider.horizontal.3"
            case .layer: return "square.3.layers.3d"
            case .rulers: return "ruler"
            case .saved: return "star"
            }
        }
    }

    let id: UUID
    @ObservedObject var toolbox: Toolbox
    let onDark: Bool
    let turned: Bool
    /// For the eyedropper, which samples the page this pen writes on. Nil in previews.
    var session: EditorSession? = nil
    /// Closes the panel around these options, so the page can be tapped for the eyedropper.
    var closePanel: (() -> Void)? = nil
    var tabCycleTick: Int = 0
    let remove: () -> Void
    @AppStorage(SettingsKey.evenHighlights) private var evenHighlights = false
    @AppStorage(ZNDisclosureKeys.allMode) private var showAllDisclosure = true
    @AppStorage(ZNDisclosureKeys.penScaleWithZoom) private var scaleWithZoom = false
    @State private var tab: Tab = .style
    @State private var customColour = false
    @State private var savedNotice: String?
    @ObservedObject private var collections = PenCollections.shared
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var scheme

    private var shownTabs: [Tab] {
        showAllDisclosure ? Tab.allCases : [.style, .layer, .saved]
    }

    var body: some View {
        if let pen = toolbox.preset(id), let ink = pen.inkType {
            VStack(spacing: 0) {
                tabStrip
                Divider()
                ScrollView {
                    content(pen, ink)
                        .padding(Space.x3)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(idealHeight: 430, maxHeight: 500)
                place(pen)
                    .padding(.horizontal, Space.x3)
                    .padding(.bottom, Space.x2)
            }
            .frame(width: 356)
            .legacyOnChange(of: tabCycleTick) { _, _ in
                let list = shownTabs
                if let idx = list.firstIndex(of: tab) {
                    tab = list[(idx + 1) % list.count]
                } else {
                    tab = .style
                }
            }
            .legacyOnChange(of: showAllDisclosure) { _, isAll in
                if !isAll && !shownTabs.contains(tab) {
                    tab = .style
                }
            }
        }
    }

    private var tabStrip: some View {
        HStack(spacing: 4) {
            ForEach(shownTabs) { item in
                let selected = tab == item
                Button {
                    withAnimation(Motion.quick) { tab = item }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        Text(item.title)
                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                    }
                    .foregroundStyle(selected ? Color.accentColor : Color.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(
                        selected ? Color.paper : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 7).strokeBorder(Color.hairline, lineWidth: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("editor.pen.tab.\(item.rawValue)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, Space.x2)
        .padding(.vertical, 6)
        .background(Color.well.opacity(0.55))
    }

    @ViewBuilder
    private func content(_ pen: ToolPreset, _ ink: PKInkingTool.InkType) -> some View {
        let width = pen.widthName
        let night = scheme == .dark && !onDark
        let colour = ToolSwatch.ink(pen, onDark: onDark, night: night, turned: turned)
        let solid = ToolSwatch.ink(pen, onDark: onDark, solid: true, turned: turned)
        let paper = ToolSwatch.paper(onDark: onDark, night: night), faintest = ToolPreset.leastOpacity
        let colourName = pen.colorName(light: light)
        let stacked = textSize.isAccessibilitySize
        let header = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x2)) : AnyLayout(HStackLayout(spacing: Space.x3))

        switch tab {
        case .style:
            VStack(alignment: .leading, spacing: Space.x2) {
                // 对照录屏图 10：顶部真纸纹实时试划条（支持手指/Apple Pencil 滑动试写）
                ZNLiveStrokePreviewStrip(
                    kind: ink,
                    width: pen.width,
                    inkColor: solid,
                    paperColor: paper,
                    opacity: pen.opacity
                )

                header {
                    InkLabel(kind: ink, breadth: pen.widthTravel, ink: colour, paper: paper, night: night)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(pen.kindName).font(.headline).foregroundStyle(Color.ink)
                        Text(pen.opacity < 1 ? "\(colourName) · \(pen.opacityName)" : colourName)
                            .font(.footnote).foregroundStyle(Color.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)

                // 原分叉原生 PencilKit PenRoll 选择器（#11 零自创笔刷，保留原版手感）
                PenRoll(kind: Binding(get: { ink }, set: { next in
                    toolbox.changePen(id) { $0.switchNativeInk(to: next) }
                }), ink: solid, paper: paper, night: night)
                    .accessibilityIdentifier("editor.tools.pen.kind")

                colourGrid(pen, ink)

                // 对照录屏图 10：样式页内嵌已存笔组快选条（支持 →N 一键轮换笔组）
                if showAllDisclosure, !collections.collections.isEmpty {
                    inlineSavedGroupStrip(pen)
                }

                WidthBar(travel: Binding(get: { pen.widthTravel }, set: { travel in
                    toolbox.changePen(id) { $0.width = ToolPreset.width(at: travel, of: ink) }
                }), ink: solid, paper: paper, night: night, value: width, identifier: "editor.tools.pen.width",
                         input: (pen.width, ToolPreset.widths(of: ink), false, { width in
                             toolbox.changePen(id) { $0.width = width }
                         }))
                if pen.isHairline {
                    Text("发丝线（0 pt）：屏幕至少 1 物理像素，导出按 0.15 pt。")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                } else if pen.width < Double(ink.validWidthRange.lowerBound) {
                    Text("极细线模式：落笔与抬笔保持同源粗细，零跳变。")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                }

                if showAllDisclosure {
                    ZNHelpRow(help: "开启后屏幕上的笔宽保持不变。放大页面书写，回到原比例时笔迹更细。") {
                        Toggle("按照变焦自动缩放线宽", isOn: $scaleWithZoom)
                            .font(.subheadline)
                            .foregroundStyle(Color.ink)
                            .toggleStyle(.owlLuna)
                            .accessibilityIdentifier("editor.tools.pen.scaleWithZoom")
                    }
                }

                WidthBar(measure: .opacity, travel: Binding(get: { (pen.opacity - faintest) / (1 - faintest) }, set: { travel in
                    toolbox.changePen(id) { $0.opacity = ((faintest + (1 - faintest) * travel) * 100).rounded() / 100 }
                }), ink: solid, paper: paper, night: night, turned: turned, value: pen.opacityName,
                         identifier: "editor.tools.pen.opacity", input: (pen.opacity * 100, faintest * 100...100, true, { percent in
                             toolbox.changePen(id) { $0.opacity = percent / 100 }
                         }))

                if showAllDisclosure, let session { assignedLayerRow(pen, session: session) }
                if let session, session.inkLook != nil { selectedInkStyle(pen, session: session) }
            }

        case .custom:
            VStack(alignment: .leading, spacing: Space.x3) {
                Text("自由混色").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                InkMixer(color: ToolPreset.uiColor(pen.tint), inset: false) { mixed in
                    toolbox.changePen(id) { $0.setTint(ToolPreset.bytes(of: mixed) | 0xFF) }
                }
                if ink == .marker {
                    Divider()
                    evenColour
                }
                Divider()
                OwlTripleTapSettings()
            }

        case .layer:
            assignedLayerTab(pen)

        case .rulers:
            VStack(alignment: .leading, spacing: Space.x2) {
                OwlRulerSettings(toolbox: toolbox)
            }

        case .saved:
            savedPresetsTab(pen)
        }
    }

    @ViewBuilder
    private func assignedLayerTab(_ pen: ToolPreset) -> some View {
        if let session {
            let layers: [OwlLayer] = {
                if let page = session.shownPage {
                    return OwlLayers.definitions(for: page, notebook: session.document.id).filter { !$0.isMaster }
                }
                return OwlLayers.layers(notebook: session.document.id).filter { !$0.isMaster }
            }()
            VStack(alignment: .leading, spacing: Space.x2) {
                ZNLayerDefaults(layers: layers)
                Text("按名称匹配画笔图层，隐藏的未锁定图层也可以写入。")
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    toolbox.changePen(id) { $0.assignedLayerID = nil; $0.assignedLayerName = nil }
                } label: {
                    HStack {
                        Image(systemName: pen.assignedLayerID == nil ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(pen.assignedLayerID == nil ? Color.accentColor : Color.textSecondary)
                        Text("跟随当前活动图层")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.ink)
                        Spacer()
                    }
                    .padding(.horizontal, Space.x3)
                    .frame(minHeight: 44)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                ForEach(layers) { layer in
                    let isChosen = OwlLayerLogic.assigned(name: pen.assignedLayerName, legacy: pen.assignedLayerID, in: layers)?.id == layer.id
                    Button {
                        toolbox.changePen(id) { $0.assignedLayerID = layer.id; $0.assignedLayerName = layer.name }
                    } label: {
                        HStack(spacing: Space.x2) {
                            Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isChosen ? Color.accentColor : Color.textSecondary)
                            Text(layer.name)
                                .font(.subheadline)
                                .foregroundStyle(Color.ink)
                                .lineLimit(1)
                            Spacer()
                            if layer.locked {
                                Text("已锁定")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.tomato)
                            } else if !layer.visible {
                                Text("已隐藏·可写")
                                    .font(.caption2)
                                    .foregroundStyle(Color.textSecondary)
                            }
                        }
                        .padding(.horizontal, Space.x3)
                        .frame(minHeight: 44)
                        .background(Color.paper, in: RoundedRectangle.plate)
                        .overlay { RoundedRectangle.plate.strokeBorder(isChosen ? Color.accentColor : Color.hairline) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        } else {
            Text("打开笔记页面后可绑定专属写入图层。")
                .font(.footnote)
                .foregroundStyle(Color.textSecondary)
        }
    }

    @ViewBuilder
    private func savedPresetsTab(_ pen: ToolPreset) -> some View {
        let activeGroup = collections.current ?? collections.collections.first
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack {
                Text(activeGroup.map { "当前笔组：\($0.name)" } ?? "收藏笔组")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink)
                Spacer()
                Button {
                    if collections.collections.isEmpty { collections.create() }
                    if let targetID = (collections.current ?? collections.collections.first)?.id {
                        if collections.duplicate(of: pen, in: targetID) != nil {
                            savedNotice = "该笔组中已有相同参数的画笔预设。"
                        } else if collections.append(pen, to: targetID) {
                            savedNotice = "已将当前画笔存入「\(collections.current?.name ?? "笔组")」。"
                        }
                    }
                } label: {
                    Label("存入收藏", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 36)
                        .background(Color.well, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("editor.pen.saved.addCurrent")
            }

            if let savedNotice {
                Text(savedNotice)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
            }

            if collections.collections.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(collections.collections) { group in
                            let selected = group.id == activeGroup?.id
                            Button(group.name) {
                                collections.select(group.id)
                            }
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.onPrimaryCloth : Color.ink)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .background(selected ? Color.primaryCloth : Color.well, in: Capsule())
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if let group = activeGroup, !group.pens.isEmpty {
                ForEach(group.pens) { preset in
                    Button {
                        toolbox.changePen(id) {
                            $0.ink = preset.ink
                            $0.color = preset.color
                            $0.width = preset.width
                            $0.opacity = preset.opacity
                            $0.setTint(preset.tint)
                        }
                    } label: {
                        HStack(spacing: Space.x2) {
                            Circle()
                                .fill(InkStyle.shown(preset.tint, light: light))
                                .frame(width: 18, height: 18)
                                .overlay { Circle().strokeBorder(Color.hairline, lineWidth: 1) }
                            Text("\(preset.kindName) · \(preset.widthName)")
                                .font(.subheadline)
                                .foregroundStyle(Color.ink)
                            if preset.opacity < 1 {
                                Text(preset.opacityName)
                                    .font(.caption)
                                    .foregroundStyle(Color.textSecondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, Space.x3)
                        .frame(minHeight: 42)
                        .background(Color.paper, in: RoundedRectangle.plate)
                        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("当前笔组暂无收藏画笔，点右上角「存入收藏」即可一键保存。")
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                    .padding(.vertical, Space.x2)
            }
        }
    }

    private func assignedLayerRow(_ pen: ToolPreset, session: EditorSession) -> some View {
        let layers: [OwlLayer] = {
            if let page = session.shownPage {
                return OwlLayers.definitions(for: page, notebook: session.document.id).filter { !$0.isMaster }
            }
            return OwlLayers.layers(notebook: session.document.id).filter { !$0.isMaster }
        }()
        let chosen = OwlLayerLogic.assigned(name: pen.assignedLayerName, legacy: pen.assignedLayerID, in: layers)
        let labelText: String = {
            guard let chosen else { return pen.assignedLayerName ?? "跟随当前图层" }
            if chosen.locked { return "\(chosen.name)（已锁定）" }
            if !chosen.visible { return "\(chosen.name)（已隐藏）" }
            return chosen.name
        }()
        return HStack(spacing: Space.x2) {
            Text("指定图层")
                .font(.subheadline)
                .foregroundStyle(Color.ink)
            Spacer(minLength: Space.x2)
            Menu {
                Button {
                    toolbox.changePen(id) { $0.assignedLayerID = nil; $0.assignedLayerName = nil }
                } label: {
                    if pen.assignedLayerID == nil || chosen == nil {
                        Label("跟随当前图层", systemImage: "checkmark")
                    } else {
                        Text("跟随当前图层")
                    }
                }
                if !layers.isEmpty {
                    Divider()
                    ForEach(layers) { layer in
                        Button {
                            toolbox.changePen(id) { $0.assignedLayerID = layer.id; $0.assignedLayerName = layer.name }
                        } label: {
                            let suffix = layer.locked ? "（已锁定）" : (!layer.visible ? "（已隐藏）" : "")
                            if OwlLayerLogic.assigned(name: pen.assignedLayerName, legacy: pen.assignedLayerID, in: layers)?.id == layer.id {
                                Label("\(layer.name)\(suffix)", systemImage: "checkmark")
                            } else {
                                Text("\(layer.name)\(suffix)")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(labelText)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                }
                .font(.subheadline)
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, Space.x2)
                .frame(minHeight: 34)
                .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityIdentifier("editor.tools.pen.assignedLayer")
        }
        .padding(.top, 2)
    }

    /// Build 19's colour choice: the ink's palette as one grid of tiles
    /// (shown as the ink writes where ink is light), then 取色 and a custom
    /// colour mixer folded away until asked for.
    private func colourGrid(_ pen: ToolPreset, _ ink: PKInkingTool.InkType) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 8), spacing: 5) {
                ForEach(ToolPreset.palette(for: ink), id: \.self) { tint in
                    Button { toolbox.changePen(id) { $0.setTint(tint) } } label: {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(InkStyle.shown(tint, light: light))
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.ink.opacity(scheme == .dark ? 0.45 : 0.25), lineWidth: 1) }
                            .overlay {
                                if tint == pen.tint {
                                    Image(systemName: "checkmark").font(.caption.weight(.bold))
                                        .foregroundStyle(.white).shadow(color: .black, radius: 2)
                                }
                            }
                            .frame(height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(ToolPreset.colorName(tint, light: light)))
                    .accessibilityAddTraits(tint == pen.tint ? .isSelected : [])
                }
            }
            .accessibilityIdentifier("editor.tools.pen.colours")
            HStack(spacing: Space.x2) {
                if let session {
                    Button {
                        closePanel?()
                        let apply = { (tint: UInt32) in
                            toolbox.changePen(id) { $0.setTint(tint) }
                        }
                        // Drag crosshair + loupe + numbers, release to
                        // apply (C03); tap sampling stays as the fallback.
                        if !OwlEyedropper.arm(apply: apply) {
                            session.armEyedropper(apply: apply)
                        }
                    } label: {
                        Label("取色", systemImage: "eyedropper")
                            .frame(minHeight: 36).padding(.horizontal, Space.x2)
                            .background(Color.well, in: RoundedRectangle.plate)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("editor.tools.pen.eyedropper")
                }
                Button { customColour.toggle() } label: {
                    HStack(spacing: Space.x1) {
                        Text("自定义颜色")
                        Image(systemName: customColour ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                    }
                    .frame(minHeight: 36).padding(.horizontal, Space.x2)
                    .background(Color.well, in: RoundedRectangle.plate)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.tools.pen.customColour")
                .accessibilityAddTraits(customColour ? .isSelected : [])
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .buttonStyle(.plain)
            .foregroundStyle(Color.ink)
            if customColour {
                InkMixer(color: ToolPreset.uiColor(pen.tint), inset: false) { colour in
                    toolbox.changePen(id) { $0.setTint(ToolPreset.bytes(of: colour) | 0xFF) }
                }
            }
        }
    }

    /// 应用给所选 / 取所选样式 (C01/D04): only open while ink is caught.
    /// A mixed attribute shows a short dash （短横线） instead of a value.
    private func selectedInkStyle(_ pen: ToolPreset, session: EditorSession) -> some View {
        let look = session.inkLook
        let mixedColour = (look?.tints.count ?? 0) > 1
        let mixedWidth = look.map { $0.widths.upperBound - $0.widths.lowerBound > 0.05 } ?? false
        return VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: Space.x2) {
                Text("所选笔迹").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                Text("颜色 \(mixedColour ? "—" : look?.tints.first.map { OwlPenPaletteSelection.hex($0) } ?? "—")")
                    .font(.caption.monospaced()).foregroundStyle(Color.textSecondary)
                Text("线宽 \(mixedWidth ? "—" : look.map { String(format: "%.2f", $0.widths.lowerBound) } ?? "—")")
                    .font(.caption.monospacedDigit()).foregroundStyle(Color.textSecondary)
                Spacer(minLength: 0)
            }
            HStack(spacing: Space.x2) {
                Button {
                    session.canvas?.tintInkSelection(pen.tint)
                    session.canvas?.tryInkLine(.width(pen.exportWidth))
                    session.canvas?.settleInkLine()
                } label: {
                    Label("应用给所选", systemImage: "paintbrush")
                        .frame(minHeight: 36).padding(.horizontal, Space.x2)
                        .background(Color.well, in: RoundedRectangle.plate)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.tools.pen.applyToSelected")
                Button {
                    guard let look, let tint = look.tints.first else { return }
                    let width = (look.widths.lowerBound + look.widths.upperBound) / 2
                    toolbox.changePen(id) {
                        $0.setTint(tint)
                        $0.width = min(max(width, 0), ToolPreset.greatestWidth)
                    }
                } label: {
                    Label("取所选样式", systemImage: "eyedropper")
                        .frame(minHeight: 36).padding(.horizontal, Space.x2)
                        .background(Color.well, in: RoundedRectangle.plate)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.tools.pen.takeSelectedStyle")
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .buttonStyle(.plain)
            .foregroundStyle(Color.ink)
        }
    }

    /// One setting for every highlighter: where highlights cross they keep their strength.
    private var evenColour: some View {
        Toggle(isOn: $evenHighlights) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Even Colour").foregroundStyle(Color.ink)
                Text("Highlights don't get darker where they cross.")
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.owlLuna)
        .accessibilityIdentifier("editor.tools.pen.even")
    }

    /// Where the pen stands among the others, and the way off the tray.
    private func place(_ pen: ToolPreset) -> some View {
        let pens = toolbox.shelf.usable, index = pens.firstIndex { $0.id == id }
        return HStack(spacing: 0) {
            if let index {
                Button { toolbox.shelf.move(id, by: -1) } label: { Label("Move Left", systemImage: "arrow.left") }
                    .disabled(index == 0)
                    .accessibilityIdentifier("editor.tools.pen.left")
                Button { toolbox.shelf.move(id, by: 1) } label: { Label("Move Right", systemImage: "arrow.right") }
                    .disabled(index >= pens.count - 1)
                    .accessibilityIdentifier("editor.tools.pen.right")
            }
            Spacer(minLength: 0)
            Button(role: .destructive, action: remove) {
                Label(index == nil ? "从此集合移除" : String(localized: "Remove"), systemImage: "trash")
            }
                .disabled(index != nil && pens.count < 2)
                .accessibilityIdentifier("editor.tools.pen.remove")
        }
        .buttonStyle(.barIcon)
        .padding(.top, Space.x1)
        .overlay(alignment: .top) { Rectangle().fill(Color.hairline).frame(height: 1) }
    }

    /// 对照录屏真图 10：样式页内嵌已存笔组快选条，末端带 `→ N` 免弹窗轮换下一笔组。
    @ViewBuilder
    private func inlineSavedGroupStrip(_ pen: ToolPreset) -> some View {
        let groups = collections.collections
        let activeIdx = groups.firstIndex(where: { $0.id == collections.openID }) ?? 0
        if groups.indices.contains(activeIdx) {
            let group = groups[activeIdx]
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("已存笔组 · \(group.name)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if groups.count > 1 {
                        let nextIdx = (activeIdx + 1) % groups.count
                        Button {
                            withAnimation(Motion.quick) {
                                collections.select(groups[nextIdx].id)
                            }
                        } label: {
                            HStack(spacing: 2) {
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 11, weight: .bold))
                                Text("\(nextIdx + 1)")
                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                            }
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.well, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("轮换下一笔组"))
                        .accessibilityIdentifier("editor.pen.inlineGroup.next")
                    }
                }

                if group.pens.isEmpty {
                    Text("此笔组暂无预设，可在「收藏」页一键存入。")
                        .font(.caption2)
                        .foregroundStyle(Color.textSecondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(group.pens) { preset in
                                Button {
                                    toolbox.changePen(id) {
                                        $0.ink = preset.ink
                                        $0.color = preset.color
                                        $0.width = preset.width
                                        $0.opacity = preset.opacity
                                        $0.setTint(preset.tint)
                                    }
                                } label: {
                                    VStack(spacing: 2) {
                                        Circle()
                                            .fill(InkStyle.shown(preset.tint, light: light))
                                            .frame(width: 18, height: 18)
                                            .overlay { Circle().strokeBorder(Color.hairline, lineWidth: 1) }
                                        Text(preset.widthName)
                                            .font(.system(size: 9, weight: .medium).monospacedDigit())
                                            .foregroundStyle(Color.textSecondary)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .background(Color.paper, in: RoundedRectangle(cornerRadius: 7))
                                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.hairline, lineWidth: 0.8) }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(8)
            .background(Color.well.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var light: Bool { onDark || turned }

}

/// 对照录屏真图 20（`20_pen_autoconvert_options.jpg`）的钢笔高阶选项子页（100% 自然中文 + 搜索过滤 + 折叠分组 + `?` 即时说明）。
struct ZNPenAdvancedOptionsView: View {
    @AppStorage(ZNDisclosureKeys.allMode) private var showAll = true
    @AppStorage(SettingsKey.snapsShapes) private var detectShapes = true
    @AppStorage(ZNDisclosureKeys.penAutoConnectShapes) private var autoConnectShapes = false
    @AppStorage(ZNDisclosureKeys.penAutoStraightLine) private var autoStraightLine = false
    @AppStorage(ZNDisclosureKeys.penAutoArrowLine) private var autoArrowLine = false
    @AppStorage(ZNDisclosureKeys.penCapturePressure) private var capturePressure = true
    @AppStorage(ZNDisclosureKeys.highlighterToBack) private var highlighterToBack = true
    @AppStorage(SettingsKey.circleSelects) private var circleSelects = false
    @AppStorage(SettingsKey.scribbleErases) private var scribbleErases = false
    @AppStorage(OwlStrokeLink.key) private var recogniseLinks = false

    @State private var query = ""
    @State private var expandAutoConvert = true
    @State private var expandSelection = false
    @State private var expandLinks = false
    @State private var expandGestures = false

    private func matches(_ keywords: String...) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        return keywords.contains { $0.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                TextField("搜索画笔选项…", text: $query)
                    .font(.subheadline)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.textSecondary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, Space.x3)
            .padding(.vertical, Space.x2)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.x2) {
                    sectionHeader("自动转换", expanded: $expandAutoConvert)
                    if expandAutoConvert || !query.isEmpty {
                        if matches("形状检测", "图形", "折线") {
                            ZNHelpRow(help: "落笔停顿后自动将手绘圆、矩形、多边形与折线规整为标准几何图形。") {
                                Toggle("形状检测", isOn: $detectShapes)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                            }
                        }
                        if showAll && matches("自动连接形状", "连线", "流程图") {
                            ZNHelpRow(help: "在两个规整图形之间画线时，端点自动磁吸贴合到图形边缘连接点。") {
                                Toggle("自动连接形状", isOn: $autoConnectShapes)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                            }
                        }
                        if matches("自动拉直直线", "直线") {
                            ZNHelpRow(help: "快速划出近似直线并短暂停顿时自动拉直为精准线段。") {
                                Toggle("自动拉直直线", isOn: $autoStraightLine)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                            }
                        }
                        if showAll && matches("自动识别箭头线", "箭头") {
                            ZNHelpRow(help: "在线段末端顺手画出箭头折角时，自动转换为带标准箭头的指示线。") {
                                Toggle("自动识别箭头线", isOn: $autoArrowLine)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                            }
                        }
                        if #available(iOS 17.0, *), matches("捕获笔压变化", "压感", "粗细") {
                            ZNHelpRow(help: "关闭后，普通笔使用系统等宽笔尖。荧光笔保持原样。") {
                                Toggle("捕获笔压变化", isOn: $capturePressure)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                            }
                        }
                        if matches("荧光笔沉底", "高亮", "遮挡") {
                            ZNHelpRow(help: "荧光笔涂抹自动渲染在黑色字迹与文档底字下层，彻底告别荧光笔发灰遮盖文字。") {
                                Toggle("荧光笔沉底（不遮挡字迹）", isOn: $highlighterToBack)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                                    .accessibilityIdentifier("editor.pen.option.highlightToBack")
                            }
                        }
                    }

                    Divider()

                    sectionHeader("选区联动", expanded: $expandSelection)
                    if expandSelection || !query.isEmpty {
                        if matches("画圈自动选择", "套索", "选择") {
                            ZNHelpRow(help: "书写过程中直接圈住已有笔迹并停顿，即可临时转为选区移动或改色。") {
                                Toggle("画圈停顿转为选区", isOn: $circleSelects)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                            }
                        }
                        if matches("涂抹自动擦除", "刮擦", "橡皮") {
                            ZNHelpRow(help: "在写错的字词上来回快速涂抹即可直接擦除该笔迹，无需切到橡皮工具。") {
                                Toggle("涂抹笔迹自动擦除", isOn: $scribbleErases)
                                    .font(.subheadline)
                                    .toggleStyle(.owlLuna)
                            }
                        }
                    }

                    if showAll {
                        Divider()
                        sectionHeader("链接识别", expanded: $expandLinks)
                        if expandLinks || !query.isEmpty {
                            if matches("链接", "网址", "页码") {
                                ZNHelpRow(help: "笔画终点落在已设置的链接上时，打开对应目标。") {
                                    Toggle("落笔到链接上时打开", isOn: $recogniseLinks)
                                        .font(.subheadline)
                                        .toggleStyle(.owlLuna)
                                }
                            }
                        }

                        Divider()
                        sectionHeader("快捷手势", expanded: $expandGestures)
                        if expandGestures || !query.isEmpty {
                            if matches("三击", "手势", "快捷菜单") {
                                OwlTripleTapSettings()
                            }
                        }
                    }
                }
                .padding(Space.x3)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(idealHeight: 410, maxHeight: 480)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.pen.advanced.panel")
    }

    private func sectionHeader(_ title: String, expanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(Motion.quick) { expanded.wrappedValue.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded.wrappedValue ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.textSecondary)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink)
                Spacer()
            }
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A colour mixed on two strips: its hue on one, and on the other how far it is let down to white or deepened to black.
struct InkMixer: View {
    let mix: (UIColor) -> Void
    let inset: Bool
    @State private var hue: Double
    @State private var shade: Double

    static let hues: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map { Color(hue: $0, saturation: 0.85, brightness: 0.95) }

    init(color: UIColor, inset: Bool = true, mix: @escaping (UIColor) -> Void) {
        self.mix = mix
        self.inset = inset
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        _hue = State(initialValue: h)
        _shade = State(initialValue: b < 0.99 ? 0.5 + (1 - b) / 2 : s / 2)
    }

    /// Half way along the shade strip the hue is at its fullest; before it there is white in it, after it black.
    private static func color(hue: Double, shade: Double) -> UIColor {
        UIColor(hue: hue, saturation: min(1, shade * 2), brightness: min(1, (1 - shade) * 2), alpha: 1)
    }

    var body: some View {
        let color = Self.color(hue: hue, shade: shade)
        HStack(spacing: Space.x4) {
            RoundedRectangle.plate
                .fill(Color(uiColor: color))
                .frame(width: 44, height: 44)
                .plate(in: RoundedRectangle.plate)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                MixStrip(title: "Hue", value: $hue, colors: Self.hues)
                MixStrip(title: "Shade", value: $shade, colors: [.white, Color(uiColor: Self.color(hue: hue, shade: 0.5)), .black])
            }
        }
        .padding(inset ? Space.x4 : 0)
        .frame(width: inset ? 304 + Space.x4 * 2 : nil)
        .legacyOnChange(of: hue) { _, _ in mix(Self.color(hue: hue, shade: shade)) }
        .legacyOnChange(of: shade) { _, _ in mix(Self.color(hue: hue, shade: shade)) }
    }
}

/// A strip of colour with a square knob on it. It is read the same way in every language, so it never turns round.
private struct MixStrip: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let colors: [Color]
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { proxy in
            let travel = max(proxy.size.width - StripKnob.width, 1)
            ZStack(alignment: .leading) {
                RoundedRectangle.thumb
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .overlay { RoundedRectangle.thumb.strokeBorder(plateEdge(contrast), lineWidth: 1) }
                    .frame(height: 16)
                StripKnob().offset(x: travel * value)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value = min(max(($0.location.x - StripKnob.width / 2) / travel, 0), 1) })
        }
        .frame(height: 44)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityRepresentation { Slider(value: $value) { Text(title) } }
    }
}

/// The square knob on a strip of colour.
struct StripKnob: View {
    static let width: CGFloat = 14

    var body: some View {
        RoundedRectangle.thumb
            .fill(Color.board)
            .overlay { RoundedRectangle.thumb.strokeBorder(Color.ink, lineWidth: 1.5) }
            .frame(width: Self.width, height: 28)
            .shadow(color: .black.opacity(0.22), radius: 1.5, y: 1)
    }
}

/// What the eraser takes, how wide it is when it takes part of a stroke, and whether it keeps to the highlighter.
struct EraserOptions: View {
    @AppStorage(ZNDisclosureKeys.allMode) private var allTools = true
    @ObservedObject var toolbox: Toolbox
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let eraser = toolbox.eraser, night = scheme == .dark
        let width = eraser.pressureWidth.formatted(.number.precision(.fractionLength(0...2)))
        VStack(spacing: 0) {
        ScrollView {
        VStack(alignment: .leading, spacing: Space.x2) {
            OwlLunaSegmentedPicker("Eraser", selection: Binding(get: { eraser.kind }, set: { kind in
                var changed = eraser
                changed.kind = kind
                toolbox.setEraser(changed)
            }), options: Eraser.Kind.allCases) { Text($0.displayName) }
            if eraser.kind == .part {
                let widths = eraser.widths, span = widths.upperBound - widths.lowerBound
                // Ease in to the broad range so small erasers are still easy to set.
                WidthBar(travel: Binding(get: { ((eraser.pressureWidth - widths.lowerBound) / span).squareRoot() }, set: { travel in
                    var changed = eraser
                    let requested = widths.lowerBound + span * travel * travel
                    let stepped = (requested * (requested < 10 ? 10 : 4)).rounded() / (requested < 10 ? 10 : 4)
                    changed.width = travel <= 0 ? widths.lowerBound : travel >= 1 ? widths.upperBound
                        : min(widths.upperBound, max(widths.lowerBound, stepped))
                    toolbox.setEraser(changed)
                }), ink: night ? Color.textSecondary : Color.labelInkSecondary, paper: ToolSwatch.paper(onDark: false, night: night), night: night,
                         value: width, identifier: "editor.tools.eraser.width",
                         input: (eraser.pressureWidth, widths, false, { width in
                             var changed = eraser
                             changed.width = width
                             toolbox.setEraser(changed)
                         }))
            }
            if eraser.kind == .part {
                Toggle(isOn: Binding(get: { eraser.usesPressure }, set: { use in
                    var changed = eraser
                    changed.usesPressure = use
                    toolbox.setEraser(changed)
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("压感调节宽度").foregroundStyle(Color.ink)
                        Text("直径 = 最小 +（最大 − 最小）× 压力^γ。手指和不支持压感的笔可开下面的速度模式。")
                            .font(.footnote).foregroundStyle(Color.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.owlLuna)
                .accessibilityIdentifier("editor.tools.eraser.pressure")
            }
            if eraser.kind == .part, eraser.usesPressure {
                // Min/max as a pair, and the curve exponent (C06).
                HStack(spacing: Space.x2) {
                    OwlEraserNumber(title: "最小直径", value: eraser.minimumWidth, range: 0.1...160) { value in
                        var changed = eraser
                        changed.minimumWidth = min(value, changed.width)
                        toolbox.setEraser(changed)
                    }
                    OwlEraserNumber(title: "最大直径", value: eraser.width, range: 0.1...240) { value in
                        var changed = eraser
                        changed.width = max(value, changed.minimumWidth)
                        toolbox.setEraser(changed)
                    }
                    OwlEraserNumber(title: "曲线 γ", value: eraser.gamma, range: 0.2...4) { value in
                        var changed = eraser
                        changed.gamma = value
                        toolbox.setEraser(changed)
                    }
                }
                Text("压力 0 / 50% / 100% 时直径 \(diameterText(eraser, 0)) / \(diameterText(eraser, 0.5)) / \(diameterText(eraser, 1)) pt。")
                    .font(.footnote.monospacedDigit()).foregroundStyle(Color.textSecondary)
                Toggle(isOn: Binding(get: { eraser.speedMode }, set: { on in
                    var changed = eraser
                    changed.speedMode = on
                    if on { changed.usesPressure = true }
                    toolbox.setEraser(changed)
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("速度模式（无压感时）").foregroundStyle(Color.ink)
                        Text("无压感的笔扫得越快擦得越宽。开启手指书写后，手指也可按速度擦除。")
                            .font(.footnote).foregroundStyle(Color.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.owlLuna)
                .accessibilityIdentifier("editor.tools.eraser.speed")
            }
            Toggle(isOn: Binding(get: { eraser.onlyCurrentLayer }, set: { on in
                var changed = eraser
                changed.onlyCurrentLayer = on
                toolbox.setEraser(changed)
            })) {
                Text("仅擦当前层").foregroundStyle(Color.ink)
            }
            .toggleStyle(.owlLuna)
            .accessibilityIdentifier("editor.tools.eraser.currentLayer")
            Toggle(isOn: Binding(get: { eraser.returnToPen }, set: { on in
                var changed = eraser
                changed.returnToPen = on
                toolbox.setEraser(changed)
            })) {
                Text("抬笔回到上支笔").foregroundStyle(Color.ink)
            }
            .toggleStyle(.owlLuna)
            .accessibilityIdentifier("editor.tools.eraser.returnToPen")
            ZNHelpRow(help: "只擦除选中类型的笔迹。锁定层始终受保护，图片和文字默认保留。") {
                Picker("擦除范围", selection: Binding(get: { eraser.effectiveFilter }, set: { value in
                    var changed = eraser
                    changed.highlighterOnly = value == .marker
                    changed.filter = value == .marker ? .all : value
                    toolbox.setEraser(changed)
                })) {
                    ForEach(Eraser.Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu)
            }
            .accessibilityIdentifier("editor.tools.eraser.highlighter")
            if allTools || eraser.eraseObjects {
                Toggle("同时擦除文字、图片等对象", isOn: Binding(get: { eraser.eraseObjects }, set: { value in
                    var changed = eraser
                    changed.eraseObjects = value
                    toolbox.setEraser(changed)
                })).toggleStyle(.owlLuna)
            }
        }
        .padding(Space.x4)
        }
        .frame(maxHeight: 490)
        ZNPanelFooter(onSwitch: { toolbox.switchEraser() })
        }
        .frame(width: 384)
    }
}

/// A number remains in the same panel as the slider. Enter/✓ apply; an out-of-range value leaves the previous setting intact.
private struct OwlPenValueInput: View {
    let title: Text
    let value: Double
    let range: ClosedRange<Double>
    let percent: Bool
    let identifier: String
    let apply: (Double) -> Void
    @State private var draft = ""
    @State private var invalid = false
    @FocusState private var focused: Bool
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x1))
            : AnyLayout(HStackLayout(spacing: Space.x1))
        VStack(alignment: .leading, spacing: 2) {
            layout {
                title.font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 1) {
                    TextField(formatted(value), text: $draft)
                        .keyboardType(.numbersAndPunctuation)
                        .submitLabel(.done)
                        .focused($focused)
                        .onSubmit { commit() }
                        .multilineTextAlignment(.trailing)
                        .font(.subheadline.monospacedDigit())
                        .frame(minWidth: 76, idealWidth: 92, maxWidth: 110, minHeight: 44)
                        .accessibilityLabel(title)
                        .accessibilityIdentifier(identifier)
                    if percent { Text("%").font(.caption).foregroundStyle(Color.textSecondary).accessibilityHidden(true) }
                }
                .padding(.horizontal, Space.x2)
                .background(Color.well, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(invalid ? Color.red : Color.hairline, lineWidth: 1) }
                if focused {
                    Button(action: commit) {
                        Image(systemName: "checkmark").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("应用数值")
                }
            }
            if invalid {
                Text("请输入 \(formatted(range.lowerBound))–\(formatted(range.upperBound))\(percent ? "%" : "")")
                    .font(.caption).foregroundStyle(.red)
            }
        }
        .onAppear { draft = formatted(value) }
        .legacyOnChange(of: value) { _, value in if !focused { draft = formatted(value) } }
        .legacyOnChange(of: focused) { _, isFocused in
            // The current value stays as a hint; the first keystroke replaces rather than appends.
            draft = isFocused ? "" : formatted(value)
            invalid = false
        }
        .legacyOnChange(of: draft) { _, _ in invalid = false }
    }

    private func formatted(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...6)).locale(locale))
    }

    private func commit() {
        guard let newValue = OwlPenNumber.value(draft, range: range, locale: locale) else { invalid = true; return }
        apply(newValue)
        focused = false
    }
}

/// A width, as a stroke that swells along a strip of paper with a knob to slide on it; the knob holds a blot as
/// large as the stroke is where it stands. An opacity is a wash over ruled lines that covers more of them as it
/// goes, and the knob's blot is as faint as the ink is set.
private struct WidthBar: View {
    enum Measure { case width, opacity }

    var measure = Measure.width
    /// How far along the knob is, from 0 to 1.
    @Binding var travel: Double
    let ink: Color
    let paper: Color
    /// At night the strip is a well, and the stroke and the blot wear a light rim.
    var night = false
    /// The page is dark as well, so a faint ink is faint over the dark.
    var turned = false
    let value: String
    let identifier: String
    var input: (value: Double, range: ClosedRange<Double>, isPercent: Bool, apply: (Double) -> Void)? = nil
    @State private var isDragging = false
    @Environment(\.colorSchemeContrast) private var contrast

    private static let height: CGFloat = 44
    private static let knob: CGFloat = 32
    private static let shape = RoundedRectangle.track

    var body: some View {
        let name = title.font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
        let figure = Text(value).font(.subheadline.monospacedDigit()).foregroundStyle(Color.textSecondary)
        return VStack(spacing: Space.x2) {
            if let input {
                OwlPenValueInput(title: title, value: input.value, range: input.range, percent: input.isPercent,
                                 identifier: identifier + ".number", apply: input.apply)
            } else {
                HStack {
                    name
                    Spacer(minLength: Space.x2)
                    figure
                }
                .accessibilityHidden(true)
            }
            strip
        }
    }

    private var title: Text { measure == .width ? Text("Width") : Text("Opacity") }

    private var strip: some View {
        GeometryReader { proxy in
            let run = max(proxy.size.width - Self.knob - Space.x2 * 2, 1)
            ZStack(alignment: .leading) {
                Self.shape.fill(paper)
                Group {
                    switch measure {
                    case .width:
                        Swell()
                            .fill(ink)
                            .overlay { if night { Swell().stroke(ToolSwatch.rim(contrast), lineWidth: 1) } }
                            .frame(height: 20)
                    case .opacity:
                        wash
                    }
                }
                .padding(.horizontal, Space.x2 + Self.knob / 2)
                knob.offset(x: Space.x2 + run * travel)
            }
            .overlay { Self.shape.strokeBorder(Color.hairline, lineWidth: 1) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    isDragging = true
                    travel = min(max((drag.location.x - Space.x2 - Self.knob / 2) / run, 0), 1)
                }
                .onEnded { _ in isDragging = false })
        }
        .frame(height: Self.height)
        .accessibilityRepresentation {
            Slider(value: $travel)
                .accessibilityLabel(title)
                .accessibilityValue(Text(value))
                .accessibilityIdentifier(identifier)
        }
    }

    /// The ink at `strength`. At night it isn't paper it lies on, so it is as pale as it would be on a page.
    private func faint(_ strength: Double) -> Color {
        night && !turned ? ToolSwatch.onPaper(UIColor(ink), at: strength) : ink.opacity(strength)
    }

    /// The lines of a page with the ink washed over them, from as faint as a pen can be to full strength: the
    /// stronger the ink, the less of the lines shows through.
    private var wash: some View {
        let band = RoundedRectangle.thumb
        let lines = VStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { _ in Rectangle().fill(night ? Color.black.opacity(0.4) : Color.ink.opacity(0.35)).frame(height: 1) }
        }
        return ZStack {
            if !night { lines }
            band.fill(LinearGradient(colors: [faint(ToolPreset.leastOpacity), ink], startPoint: .leading, endPoint: .trailing))
            if night { lines.mask(LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)) }
        }
        .frame(height: 16)
        .clipShape(band)
        .overlay { band.strokeBorder(night ? ToolSwatch.rim(contrast) : Color.ink.opacity(0.18), lineWidth: 1) }
        .frame(height: 20)
    }

    private var knob: some View {
        let blot = measure == .width ? 4 + 16 * travel : 16
        let strength = measure == .width ? 1 : ToolPreset.leastOpacity + (1 - ToolPreset.leastOpacity) * travel
        return Circle()
            .fill(night ? Color.surface : paper)
            .overlay { if measure == .opacity { Rectangle().fill(Color.ink.opacity(night ? 0.5 : 0.35)).frame(width: 22, height: 1) } }
            .overlay {
                Circle()
                    .fill(faint(strength))
                    .overlay { if night || measure == .opacity { Circle().strokeBorder(ToolSwatch.rim(contrast).opacity(night ? 1 : 0.5), lineWidth: 1) } }
                    .frame(width: blot, height: blot)
            }
            .overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 2) }
            .frame(width: Self.knob, height: Self.knob)
            .shadow(color: .black.opacity(0.22), radius: isDragging ? 4 : 1.5, y: 1)
            .scaleEffect(isDragging ? 1.08 : 1)
            .animation(Motion.quick, value: isDragging)
    }

    /// A stroke that begins as a hairline and ends as broad as the strip allows, round at both ends.
    private struct Swell: Shape {
        func path(in rect: CGRect) -> Path {
            let thin: CGFloat = 1, broad = rect.height / 2
            var path = Path()
            path.move(to: CGPoint(x: rect.minX + thin, y: rect.midY - thin))
            path.addLine(to: CGPoint(x: rect.maxX - broad, y: rect.midY - broad))
            path.addArc(center: CGPoint(x: rect.maxX - broad, y: rect.midY), radius: broad, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            path.addLine(to: CGPoint(x: rect.minX + thin, y: rect.midY + thin))
            path.addArc(center: CGPoint(x: rect.minX + thin, y: rect.midY), radius: thin, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
            path.closeSubpath()
            return path
        }
    }
}


private func diameterText(_ eraser: Eraser, _ pressure: Double) -> String {
    eraser.diameter(pressure: pressure).formatted(.number.precision(.fractionLength(0...1)))
}

/// One eraser number: tap, type, confirm; out of range is refused with
/// the range shown and the old value kept.
private struct OwlEraserNumber: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let apply: (Double) -> Void
    @State private var draft = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.ink)
            TextField(formatted(value), text: $draft)
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.done)
                .focused($focused)
                .onSubmit { commit() }
                .multilineTextAlignment(.trailing)
                .font(.subheadline.monospacedDigit())
                .frame(minHeight: 40)
                .padding(.horizontal, Space.x2)
                .background(Color.well, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(invalid ? Color.red : Color.hairline, lineWidth: 1) }
                .accessibilityLabel(Text(title))
            if invalid {
                Text("\(formatted(range.lowerBound))–\(formatted(range.upperBound))")
                    .font(.caption2).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { draft = formatted(value) }
        .legacyOnChange(of: value) { _, value in if !focused { draft = formatted(value) } }
        .legacyOnChange(of: focused) { _, isFocused in
            draft = isFocused ? "" : formatted(value)
            invalid = false
        }
    }

    private func formatted(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }

    private func commit() {
        guard let entered = OwlPenNumber.value(draft, range: range) else {
            invalid = true
            return
        }
        apply(entered)
        focused = false
    }
}
