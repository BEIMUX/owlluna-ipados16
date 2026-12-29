import SwiftUI

/// 对照录屏真图 14（`14_pinned_layers_and_symbol_dock.jpg`）：
/// 1. 顶栏右侧图层按钮实时直显「当前活动图层名 + 图层图标」（`ZNTopBarLayerLabel`）；
/// 2. 点击图层面板「钉住迷你窗」后，大弹窗坍缩为画布左上角宽 ~184pt 的紧凑迷你常驻图层悬浮窗（`ZNPinnedLayersOverlay`），
///    仅保留层名框、显隐勾选圆、锁、当前层菱形以及一键新建与「展开 / 取消钉住」，且隐藏未锁定层允许直接点选书写。
struct ZNTopBarLayerLabel: View {
    @ObservedObject var session: EditorSession
    @State private var refreshTick = 0

    var body: some View {
        let _ = refreshTick
        let current = session.owlCurrentLayer
        let layerName = current?.name ?? "图层"
        let isHidden = (current?.visible == false)
        let isLocked = (current?.locked == true)

        HStack(spacing: 4) {
            Text(layerName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isLocked ? Color.tomato : (isHidden ? Color.textSecondary : Color.ink))
                .lineLimit(1)
                .frame(maxWidth: 68, alignment: .trailing)
            Image(systemName: isLocked ? "lock.square.stack" : ToolExtra.layers.symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(session.znLayersMiniPinned ? Color.accentColor : Color.ink)
        }
        .padding(.horizontal, 6)
        .frame(minHeight: OwlChromeMetrics.hit)
        .contentShape(Rectangle())
        .onReceive(NotificationCenter.default.publisher(for: .owlLayersDidChange)) { note in
            if note.object == nil || (note.object as? UUID) == session.document.id {
                refreshTick &+= 1
            }
        }
        .legacyOnChange(of: session.currentPage) { _, _ in
            refreshTick &+= 1
        }
    }
}

/// 画布左上角坍缩常驻迷你图层窗（宽 184pt，支持自由拖拽移位、新建图层、显隐/锁定切换、隐藏层直选写入、一键展开完整面板或取消钉住）。
struct ZNPinnedLayersOverlay: View {
    @ObservedObject var session: EditorSession
    var onExpandFullPanel: () -> Void

    @State private var layers: [OwlLayer] = []
    @State private var currentID: UUID?
    @State private var pageIndependent = false
    @State private var renaming: OwlLayer?
    @State private var draft = ""
    @State private var offset: CGSize = .zero
    @GestureState private var dragDelta: CGSize = .zero

    var body: some View {
        VStack(spacing: 0) {
            // 顶部可拖拽标题条
            HStack {
                Spacer(minLength: 0)
                Text("图层")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.onPrimaryCloth)
                Spacer(minLength: 0)
            }
            .frame(height: 32)
            .background { Rectangle().fill(Color.primaryCloth).clothWeave(in: Rectangle()) }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3)
                    .updating($dragDelta) { value, state, _ in
                        state = value.translation
                    }
                    .onEnded { value in
                        offset.width += value.translation.width
                        offset.height += value.translation.height
                    }
            )

            // 工具栏行：`+` | `≡` | `管理`
            HStack(spacing: 4) {
                Button(action: addLayer) {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(session.document.isReadOnly)
                .accessibilityLabel(Text("新建图层"))
                .accessibilityIdentifier("editor.layers.mini.add")

                Menu {
                    Button {
                        for idx in layers.indices where !layers[idx].isMaster {
                            layers[idx].visible = true
                        }
                        persist()
                    } label: {
                        Label("显示全部普通图层", systemImage: "eye")
                    }
                    Button {
                        for idx in layers.indices where !layers[idx].isMaster {
                            layers[idx].locked = false
                        }
                        persist()
                    } label: {
                        Label("解锁全部普通图层", systemImage: "lock.open")
                    }
                    .disabled(session.document.isReadOnly)
                } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("图层快捷菜单"))

                Spacer(minLength: 2)

                Button {
                    session.znLayersMiniPinned = false
                    onExpandFullPanel()
                } label: {
                    Text("管理")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("editor.layers.mini.expand")
            }
            .padding(.horizontal, 6)
            .padding(.top, 2)

            Text(pageIndependent ? "本页独立图层" : "页面图层")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.bottom, 3)

            Divider().overlay(Color.hairline)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 3) {
                    ForEach(layers.filter { !$0.isMaster }) { layer in
                        miniRow(layer)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 196)

            Divider().overlay(Color.hairline)

            // 底栏：左状态提示 · 右「取消钉住」（对标录屏图 14 的 Un-Pin，采用自然中文）
            HStack(spacing: 4) {
                if let active = layers.first(where: { $0.id == currentID }), !active.visible, !active.locked {
                    Text("隐藏可写")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.textSecondary)
                }
                Spacer(minLength: 2)
                Button {
                    withAnimation(Motion.quick) {
                        session.znLayersMiniPinned = false
                    }
                } label: {
                    Text("取消钉住")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("editor.layers.mini.unpin")
            }
            .padding(.horizontal, 6)
            .background(Color.well.opacity(0.45))
        }
        .frame(width: 184)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.board)
                .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.ink.opacity(0.28), lineWidth: 1)
        }
        .offset(x: max(-6, offset.width + dragDelta.width), y: max(-6, offset.height + dragDelta.height))
        .onAppear { reload() }
        .legacyOnChange(of: session.shownPage?.id) { _, _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .owlLayersDidChange)) { note in
            if note.object == nil || (note.object as? UUID) == session.document.id {
                reload()
            }
        }
        .notice("重命名图层", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            OwlField("图层名称", text: $draft)
            OwlAction("取消", role: .cancel) { renaming = nil }
            OwlAction("保存") {
                if let target = renaming,
                   let idx = layers.firstIndex(where: { $0.id == target.id }) {
                    let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        layers[idx].name = trimmed
                        persist()
                    }
                }
                renaming = nil
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.layers.miniOverlay")
    }

    private func miniRow(_ layer: OwlLayer) -> some View {
        let isCurrent = !layer.locked && layer.id == currentID
        return HStack(spacing: 4) {
            Button {
                selectLayer(layer)
            } label: {
                Text(layer.name)
                    .font(.caption.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(layer.locked ? Color.textSecondary : Color.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    .background(
                        isCurrent ? Color.accentColor.opacity(0.11) : Color.paper,
                        in: RoundedRectangle(cornerRadius: 4)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(isCurrent ? Color.accentColor : Color.hairline, lineWidth: isCurrent ? 1.2 : 0.8)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(layer.locked)
            .contextMenu {
                Button("重命名…") {
                    let currentName = layer.name
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        draft = currentName
                        renaming = layer
                    }
                }
            }

            // 显隐勾选圆（对标图 14）
            Button {
                guard let idx = layers.firstIndex(where: { $0.id == layer.id }) else { return }
                layers[idx].visible.toggle()
                persist()
            } label: {
                Image(systemName: layer.visible ? "checkmark.circle" : "circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(layer.visible ? Color.accentColor : Color.textSecondary)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(layer.visible ? "隐藏图层 \(layer.name)" : "显示图层 \(layer.name)"))

            // 锁定开关（对标图 14；锁定当前层时立即自动取消选中并切至未锁定层）
            Button {
                guard let idx = layers.firstIndex(where: { $0.id == layer.id }) else { return }
                let leave = !layer.locked && currentID == layer.id
                layers[idx].locked.toggle()
                persist()
                if leave, let page = session.shownPage {
                    OwlLayers.moveOffLockedLayer(on: page, notebook: session.document.id)
                    reload()
                }
            } label: {
                Image(systemName: layer.locked ? "lock.fill" : "lock.open")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(layer.locked ? Color.tomato : Color.textSecondary)
                    .frame(width: 22, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(layer.locked ? "解锁图层 \(layer.name)" : "锁定图层 \(layer.name)"))

            // 当前活动图层菱形指示（对标图 14）
            Button {
                selectLayer(layer)
            } label: {
                Image(systemName: isCurrent ? "diamond.fill" : "diamond")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.textSecondary.opacity(0.65))
                    .frame(width: 22, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(layer.locked)
            .accessibilityLabel(Text("设为当前书写层"))
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(isCurrent ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
        )
    }

    private func selectLayer(_ layer: OwlLayer) {
        guard !layer.locked, let page = session.shownPage else {
            session.owlNotice("该图层已锁定，解锁后方可设为当前书写层")
            return
        }
        guard !layer.isMaster else { onExpandFullPanel(); return }
        currentID = layer.id
        OwlLayers.setCurrent(layer.id, notebook: session.document.id, page: page, editMaster: false)
    }

    private func addLayer() {
        guard !session.document.isReadOnly, let page = session.shownPage else { return }
        var counter = layers.count + 1
        while layers.contains(where: { $0.name == "\(counter)" }) { counter += 1 }
        let created = OwlLayer(name: "\(counter)")
        layers.insert(created, at: min(1, layers.count))
        persist()
        currentID = created.id
        OwlLayers.setCurrent(created.id, notebook: session.document.id, page: page, editMaster: false)
    }

    private func reload() {
        guard let page = session.shownPage else { return }
        pageIndependent = OwlLayers.pageLayers(of: page) != nil
        layers = OwlLayers.definitions(for: page, notebook: session.document.id)
        currentID = OwlLayers.currentID(notebook: session.document.id, layers: layers, page: page)
    }

    private func persist() {
        guard let page = session.shownPage, !session.document.isReadOnly else { reload(); return }
        if pageIndependent {
            var shared = OwlLayers.layers(notebook: session.document.id)
            var changed = false
            for i in shared.indices where shared[i].isMaster {
                if let updated = layers.first(where: { $0.id == shared[i].id }), shared[i] != updated {
                    shared[i] = updated
                    changed = true
                }
            }
            if changed { session.document.editLayerDefinitions(shared, localPage: nil) }
        }
        session.document.editLayerDefinitions(layers, localPage: pageIndependent ? page.id : nil)
        session.canvas?.refreshItemViews()
    }
}
