import SwiftUI

/// Start a private local drag. Keeping the payload types separate avoids crossing collection and shortcut drags.
enum OwlToolbarDrag {
    enum Kind: String {
        case collections = "app.owlluna.local-collection-order"
        case favorites = "app.owlluna.local-favorites-order"
        case fixed = "app.owlluna.local-fixed-order"
        case shortcuts = "app.owlluna.local-shortcut-order"
    }

    static func provider(type: Kind) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.rawValue, visibility: .ownProcess) { finish in
            finish(Data(), nil)
            return nil
        }
        return provider
    }
}

/// The tool catalogue and the tray's edit session (A04). Commands are
/// grouped by the spec's seven categories through the one CommandID
/// registry; the fixed pieces （笔/橡皮/套索） are slots like any other —
/// reorderable and removable, still callable here after removal.
/// Editing is a session: changes preview live on the tray, 完成 keeps
/// them, 取消 restores the snapshot taken when the panel opened, and
/// 恢复默认 first lists what it would replace.
struct ShortcutOptions: View {
    @ObservedObject var toolbox: Toolbox
    var close: (() -> Void)? = nil
    var replacements: AnyView? = nil
    @State private var draggingFixed: OwlCatalogueCommandID?
    @State private var dragging: ToolExtra?
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage(OwlTrayStyle.storageKey) private var trayStyleRaw = OwlTrayStyle.single.rawValue
    @State private var snapshot: Snapshot?
    @State private var confirmingReset = false
    @State private var fixedTick = 0
    @State private var query = ""

    private struct Snapshot {
        var extras: [ToolExtra]
        var order: [ToolExtra]
        var fixedOrder: [OwlCatalogueCommandID]
        var fixedHidden: Set<OwlCatalogueCommandID>
        var style: String
    }

    var body: some View {
        let width = OwlChromeMetrics.Card.grid.width(textSize > .accessibility2 ? 440 : 408, available: 440)
        let _ = fixedTick
        return ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: Space.x3) {
                sessionRow
                searchRow(proxy)
                if query.isEmpty { styleRow; fixedSection }
                ForEach(OwlCatalogueCommandID.catalogue, id: \.0.id) { category, commands in
                    let shown = query.isEmpty ? commands
                        : commands.filter { $0.title.localizedCaseInsensitiveContains(query)
                            || category.rawValue.localizedCaseInsensitiveContains(query) }
                    if !shown.isEmpty {
                        categorySection(category, shown).id(category.id)
                    }
                }
                if !query.isEmpty,
                   OwlCatalogueCommandID.catalogue.allSatisfy({ pair in
                       !pair.1.contains { $0.title.localizedCaseInsensitiveContains(query) }
                   }) {
                    Text("没有匹配「\(query)」的工具。").font(.footnote).foregroundStyle(Color.textSecondary)
                }
                skippedSection
                replacements
                Divider()
                Text("图层固定在顶栏右侧，不能隐藏。移除的工具仍在上面的目录里，点一下就回到笔栏。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                resetSection
            }
            .padding(.horizontal, Space.x3)
            .padding(.vertical, Space.x2)
        }
        .scrollBounceBehavior(.basedOnSize)
        }
        .frame(minWidth: 0, idealWidth: width, maxWidth: width, minHeight: 0, idealHeight: 460, maxHeight: 620, alignment: .topLeading)
        .onAppear {
            if snapshot == nil {
                snapshot = Snapshot(extras: Array(toolbox.extras), order: toolbox.shortcutOrder,
                                    fixedOrder: OwlFixedSlots.order, fixedHidden: OwlFixedSlots.hidden,
                                    style: trayStyleRaw)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .owlFixedSlotsDidChange)) { _ in fixedTick += 1 }
    }

    /// A04 跳过 ID 汇报： saved IDs the registry no longer knows are
    /// named here instead of vanishing silently.
    @ViewBuilder private var skippedSection: some View {
        let saved = (UserDefaults.standard.stringArray(forKey: OwlFixedSlots.orderKey) ?? [])
            + (UserDefaults.standard.stringArray(forKey: OwlFixedSlots.hiddenKey) ?? [])
        let skipped = OwlCatalogueCommandID.resolve(saved).skipped
        if !skipped.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("已跳过的失效命令", systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.orange)
                Text(skipped.joined(separator: "、"))
                    .font(.footnote).foregroundStyle(Color.textSecondary)
                Text("这些 ID 在当前注册表里不存在，已自动跳过，不影响其他工具。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
    }

    // MARK: Edit session

    /// Search + category jump (Build 51 4A). The panel title lives in the
    /// PanelChrome band, so the session row carries only 取消/完成.
    private func searchRow(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.textSecondary)
                TextField("搜索工具", text: $query)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text("清除搜索"))
                }
            }
            .padding(.horizontal, 8).frame(minHeight: 44)
            .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.x2) {
                    ForEach(OwlCatalogueCommandID.catalogue, id: \.0.id) { category, _ in
                        Button(category.rawValue) {
                            query = ""
                            withAnimation { proxy.scrollTo(category.id, anchor: .top) }
                        }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("editor.tools.jump.\(category.id)")
                    }
                }
            }
        }
    }

    private var sessionRow: some View {
        HStack(spacing: Space.x2) {
            Spacer()
            Button("取消") { cancel() }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                .accessibilityIdentifier("editor.tools.customise.cancel")
            Button("完成") { finish() }
                .buttonStyle(.owlLuna(.primary, compact: true))
                .accessibilityIdentifier("editor.tools.customise.done")
        }
    }

    private func finish() {
        snapshot = nil
        close?()
    }

    /// 取消不改动上次成功保存的布局： the snapshot goes back whole.
    private func cancel() {
        if let snapshot {
            toolbox.applyWorkspace(extras: snapshot.extras, order: snapshot.order)
            OwlFixedSlots.order = snapshot.fixedOrder
            OwlFixedSlots.hidden = snapshot.fixedHidden
            trayStyleRaw = snapshot.style
        }
        snapshot = nil
        close?()
    }

    private var resetSection: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            if confirmingReset {
                Text("恢复默认会替换：\(replacedByReset)")
                    .font(.footnote).foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Space.x2) {
                    Button("确认恢复默认") {
                        toolbox.applyWorkspace(extras: ToolExtra.starters, order: ToolExtra.allCases)
                        OwlFixedSlots.reset()
                        trayStyleRaw = OwlTrayStyle.single.rawValue
                        confirmingReset = false
                    }
                    .buttonStyle(.owlLuna(.primary, compact: true))
                    Button("不恢复") { confirmingReset = false }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                }
            } else {
                Button("恢复默认布局…") { confirmingReset = true }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .accessibilityIdentifier("editor.tools.customise.reset")
            }
        }
    }

    private var replacedByReset: String {
        var parts: [String] = []
        let shown = toolbox.shortcutOrder.filter { toolbox.extras.contains($0) }.map(\.title)
        parts.append("笔栏快捷工具（现为\(shown.isEmpty ? "无" : shown.joined(separator: "、"))）")
        if OwlFixedSlots.order != OwlFixedSlots.defaults || !OwlFixedSlots.hidden.isEmpty {
            parts.append("固定件顺序与显隐")
        }
        if trayStyleRaw != OwlTrayStyle.single.rawValue { parts.append("笔栏样式") }
        return parts.joined(separator: "、")
    }

    // MARK: Tray style (A03)

    private var styleRow: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Text("笔栏样式").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            HStack(spacing: Space.x2) {
                ForEach(OwlTrayStyle.allCases) { style in
                    Button(style.title) { trayStyleRaw = style.rawValue }
                        .buttonStyle(.owlLuna(trayStyleRaw == style.rawValue ? .primary : .secondary, compact: true))
                        .accessibilityIdentifier("editor.tools.style.\(style.rawValue)")
                        .accessibilityAddTraits(trayStyleRaw == style.rawValue ? .isSelected : [])
                }
            }
            Text("双排的第二排跟随当前工具；扇形的快捷工具沿弧线展开。长按拖动笔栏吸附到四边。")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }

    // MARK: Fixed pieces

    private var fixedSection: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("固定工具 · 长按拖动排序").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            OwlFlowLayout(spacing: Space.x2, rowSpacing: Space.x1) {
                ForEach(Array(OwlFixedSlots.order.enumerated()), id: \.element.id) { index, command in
                    fixedTile(command)
                    .onDrag {
                        draggingFixed = command
                        return OwlToolbarDrag.provider(type: .fixed)
                    }
                    .onDrop(of: [OwlToolbarDrag.Kind.fixed.rawValue], isTargeted: nil) { _ in
                        defer { draggingFixed = nil }
                        var order = OwlFixedSlots.order
                        guard let source = draggingFixed, let from = order.firstIndex(of: source),
                              let to = order.firstIndex(of: command), from != to else { return false }
                        order.remove(at: from)
                        order.insert(source, at: to)
                        OwlFixedSlots.order = order
                        return true
                    }
                    .accessibilityActions {
                        if index > 0 { Button("上移") { OwlFixedSlots.move(command, by: -1) } }
                        if index + 1 < OwlFixedSlots.order.count { Button("下移") { OwlFixedSlots.move(command, by: 1) } }
                    }
                    .accessibilityIdentifier("editor.tools.fixed.\(command.rawValue)")
                }
            }
            Text("下方点 ＋ 添加到笔栏，点 ✓ 移除。长按格子拖动排序，点「完成」保存。")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }

    // MARK: Seven-category catalogue

    @ViewBuilder
    private func categorySection(_ category: OwlCatalogueCommandID.Category, _ commands: [OwlCatalogueCommandID]) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Text(category.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            OwlFlowLayout(spacing: Space.x2, rowSpacing: Space.x1) {
                ForEach(commands) { command in
                    if let extra = command.toolExtra {
                        tile(extra)
                    } else {
                        fixedTile(command)
                    }
                }
            }
        }
    }

    private func fixedTile(_ command: OwlCatalogueCommandID) -> some View {
        let hidden = OwlFixedSlots.hidden.contains(command)
        return Button {
            if command != .pen { OwlFixedSlots.setHidden(command, !hidden) }
        } label: {
            HStack(spacing: Space.x2) {
                Image(systemName: command.symbol).font(.footnote.weight(.semibold))
                Text(command.title).font(.footnote.weight(.semibold))
                Image(systemName: hidden ? "plus" : "checkmark").font(.caption.weight(.bold))
                    .opacity(hidden ? 0.6 : 1)
            }
            .foregroundStyle(hidden ? Color.ink : Color.onMustard)
            .padding(.horizontal, Space.x3).padding(.vertical, Space.x1)
            .frame(minWidth: OwlChromeMetrics.hit, minHeight: OwlChromeMetrics.hit)
            .background(hidden ? Color.well : Color.mustard, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(hidden ? "\(command.title)，已移除，点按放回笔栏" : "\(command.title)，在笔栏上"))
        .accessibilityIdentifier("editor.tools.catalogue.\(command.rawValue)")
    }

    private func tile(_ extra: ToolExtra) -> some View {
        let shown = toolbox.extras.contains(extra)
        let index = toolbox.shortcutOrder.firstIndex(of: extra) ?? 0
        return ShortcutDropTile(extra: extra, isShown: shown, toggle: { toolbox.setExtra(extra, shown: !shown) }) {
            dragging = extra
            return OwlToolbarDrag.provider(type: .shortcuts)
        } drop: {
            guard let source = dragging else { return false }
            dragging = nil
            guard let from = toolbox.shortcutOrder.firstIndex(of: source),
                  let to = toolbox.shortcutOrder.firstIndex(of: extra) else { return false }
            toolbox.reorderShortcuts(IndexSet(integer: from), to: to > from ? to + 1 : to)
            return true
        }
        .accessibilityIdentifier("editor.tools.shortcut.\(extra.rawValue)")
        .accessibilityActions {
            if index > 0 {
                Button("上移工具") { toolbox.reorderShortcuts(IndexSet(integer: index), to: index - 1) }
            }
            if index + 1 < toolbox.shortcutOrder.count {
                Button("下移工具") { toolbox.reorderShortcuts(IndexSet(integer: index), to: index + 2) }
            }
        }
    }
}

private struct ShortcutDropTile: View {
    let extra: ToolExtra
    let isShown: Bool
    let toggle: () -> Void
    let drag: () -> NSItemProvider
    let drop: () -> Bool
    @State private var targeted = false

    var body: some View {
        ShortcutTag(extra: extra, isShown: isShown, fills: false, action: toggle)
            .overlay {
                if targeted {
                    RoundedRectangle.plate.strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onDrag(drag)
            .onDrop(of: [OwlToolbarDrag.Kind.shortcuts.rawValue], isTargeted: $targeted) { _ in drop() }
    }
}

/// A shortcut as a tag: mustard with a check mark while it stands in the tray, plain with a plus while it doesn't.
/// A plain tag is paper by day and a well at night.
private struct ShortcutTag: View {
    let extra: ToolExtra
    let isShown: Bool
    /// The whole width, with the name on as many lines as it needs.
    let fills: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let night = scheme == .dark
        let shape = RoundedRectangle.plate
        Button(action: action) {
            HStack(spacing: Space.x2) {
                Image(systemName: extra.symbol).font(.footnote.weight(.semibold))
                Text(extra.title)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: fills ? .infinity : nil, alignment: .leading)
                Image(systemName: isShown ? "checkmark" : "plus").font(.caption.weight(.bold)).opacity(isShown ? 1 : 0.6)
            }
            .foregroundStyle(isShown ? Color.onMustard : night ? Color.ink : Color.labelInk)
            .padding(.horizontal, Space.x3)
            .padding(.vertical, Space.x1)
            .frame(minHeight: 32)
            .background(isShown ? Color.mustard : ToolSwatch.paper(onDark: false, night: night), in: shape)
            .overlay { shape.strokeBorder(Color.hairline, lineWidth: 1) }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(extra.title)
        .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
    }
}


/// Left-aligned flow: subviews keep their natural size and wrap by row.
struct OwlFlowLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + rowSpacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + rowSpacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
