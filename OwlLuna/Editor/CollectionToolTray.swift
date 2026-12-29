import SwiftUI

/// The collection's live tools are not copied to, or reordered in, the main shelf.
struct CollectionToolTray: View {
    @ObservedObject var session: EditorSession
    let vertical: Bool
    /// The edge this tray is docked to, so its cards open into the
    /// middle area and never back into the docked rows.
    var dockEdge: String? = nil
    let room: CGFloat
    let dockGesture: ToolTray.DockGesture
    @ObservedObject private var store = PenCollections.shared
    @ObservedObject private var toolbox = Toolbox.shared
    @State private var warning = false
    @State private var notice: String?
    @State private var flashPenID: UUID?
    @State private var duplicateAsk: (pen: ToolPreset, collectionID: UUID)?
    @State private var editing: UUID?
    @State private var gate = TrayHoldGate()
    @State private var trayAnchor: CGPoint?

    var body: some View {
        let bar = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let pens = store.current?.pens.filter { $0.inkType != nil } ?? []
        return bar {
            if !vertical, let name = store.current?.name {
                Text(name)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 64)
                    .accessibilityIdentifier("editor.pens.floatingTray.title")
            }
            direction(-1)
            barSurface
            if pens.isEmpty {
                Text(store.current == nil ? "笔集合" : "空集合")
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(Color.textSecondary)
                    .padding(.horizontal, Space.x1)
                    .frame(width: vertical ? ToolTray.height : nil, height: ToolTray.button)
                    .contentShape(Rectangle())
                    .accessibilityHint(Text("长按并拖动笔栏"))
            } else {
                ScrollViewReader { proxy in
                    ScrollView(vertical ? .vertical : .horizontal) {
                        bar {
                            ForEach(pens) { pen in savedPen(pen).id(pen.id) }
                        }
                    }
                    .legacyOnChange(of: flashPenID) { _, id in
                        if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: vertical ? .vertical : .horizontal)
                .frame(width: vertical ? ToolTray.button : penRoom(pens.count),
                       height: vertical ? penRoom(pens.count) : ToolTray.button)
            }
            addPen
            barSurface
            direction(1)
        }
        .padding(vertical ? .vertical : .horizontal, Space.x1)
        .frame(width: vertical ? ToolTray.height : nil, height: vertical ? nil : ToolTray.height)
        // Holding anywhere on the bar, buttons included, and moving drags
        // the whole bar; a still hold opens the tool's own panel instead.
        .modifier(TrayDockGesture(gesture: dockGesture))
        .trayDragFreeze()
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin in
            if let trayAnchor, hypot(origin.x - trayAnchor.x, origin.y - trayAnchor.y) > 12 {
                gate.trayMoved()
                self.trayAnchor = origin
            } else if trayAnchor == nil {
                trayAnchor = origin
            }
        }
        .board(in: RoundedRectangle.bar)
        .environment(\.panelsOpenBeside, vertical)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(store.current?.name ?? "笔集合"))
        .accessibilityIdentifier("editor.pens.floatingTray")
        .notice("还没有可加入的笔", isPresented: $warning) {
            OwlAction("好", role: .cancel) {}
            OwlMessage("先拿起一支笔，再加入这个集合。")
        }
        .notice("这支笔已在集合里", isPresented: Binding(get: { duplicateAsk != nil },
                                                     set: { if !$0 { duplicateAsk = nil } })) {
            OwlAction("不用了", role: .cancel) { duplicateAsk = nil }
            OwlAction("另存一支") {
                if let request = duplicateAsk,
                   let collection = store.collections.first(where: { $0.id == request.collectionID }),
                   store.append(request.pen, to: collection.id) {
                    LegacyAccessibility.Announcement("已另存一支到「\(collection.name)」").post()
                }
                duplicateAsk = nil
            }
            OwlMessage("已定位到集合里那支相同的笔。还要再存一支吗？")
        }
    }

    private func penRoom(_ count: Int) -> CGFloat {
        let fixed = 3 * ToolTray.button + 2 * (Space.x1 + 12)
        return min(CGFloat(count) * ToolTray.slot, max(0, room - fixed))
    }

    private var barSurface: some View {
        Rectangle().fill(Color.hairline)
            .frame(width: vertical ? 24 : 1, height: vertical ? 1 : 24)
            .frame(width: vertical ? ToolTray.button : 12, height: vertical ? 12 : ToolTray.button)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }

    private func direction(_ step: Int) -> some View {
        let id = store.adjacent(step)
        let stepTo = {
            if let id {
                store.select(id)
                UISelectionFeedbackGenerator().selectionChanged()
                if let name = store.current?.name { LegacyAccessibility.Announcement(name).post() }
            }
        }
        return Button { if !gate.tapSuppressed { stepTo() } } label: {
            Label(step < 0 ? "上一组" : "下一组",
                  systemImage: vertical ? (step < 0 ? "chevron.up" : "chevron.down") : (step < 0 ? "chevron.left" : "chevron.right"))
        }
        .buttonStyle(TrayIconStyle(glyphSize: 10))
        .trayHold(gate: gate, stepTo)
        .disabled(id == nil)
        .accessibilityIdentifier(step < 0 ? "editor.pens.previous" : "editor.pens.next")
    }

    private var addPen: some View {
        let add = {
            guard let collection = store.current else { store.create(); return }
            // Last written pen, or the preview before any stroke (C04).
            guard let (pen, fromPreview) = toolbox.penToSave else { warning = true; return }
            if let existing = store.duplicate(of: pen, in: collection.id) {
                flashPenID = existing.id
                duplicateAsk = (pen, collection.id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    if flashPenID == existing.id { flashPenID = nil }
                }
                return
            }
            if store.append(pen, to: collection.id) {
                UISelectionFeedbackGenerator().selectionChanged()
                LegacyAccessibility.Announcement(fromPreview
                    ? "还没落过笔，已加入当前预览的笔" : "已加入最近用的笔").post()
            }
        }
        return Button { if !gate.tapSuppressed { add() } } label: {
            Label(store.current == nil ? "新建集合" : "加入最近用的笔", systemImage: "plus")
        }
        .buttonStyle(TrayIconStyle())
        .trayHold(gate: gate, add)
        .accessibilityIdentifier("editor.pens.floatingTray.add")
    }

    private func savedPen(_ pen: ToolPreset) -> some View {
        let active = toolbox.choice == .pen(pen.id)
        let open = {
            toolbox.takeExternal(pen)
            editing = pen.id
        }
        return Button {
            guard !gate.tapSuppressed else { return }
            if active { open() }
            else {
                toolbox.takeExternal(pen)
                UISelectionFeedbackGenerator().selectionChanged()
            }
        } label: {
            WavePreview(pen: pen, onDark: session.inkIsLight, turned: session.paperIsNight)
                .frame(width: 24, height: 15)
                .frame(width: ToolSwatch.side, height: ToolSwatch.side)
                .background(flashPenID == pen.id ? Color.accentColor.opacity(0.25)
                            : ToolSwatch.paper(onDark: session.inkIsLight, night: session.paperIsNight),
                            in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(active || flashPenID == pen.id ? Color.accentColor : Color.hairline,
                                                                lineWidth: active || flashPenID == pen.id ? 2 : 1) }
                .frame(width: vertical ? ToolTray.button : ToolTray.slot,
                       height: vertical ? ToolTray.slot : ToolTray.button)
                .contentShape(Rectangle())
        }
        .buttonStyle(ToolSwatchButtonStyle(turned: vertical))
        .trayHold(gate: gate, open)
        .accessibilityLabel(Text(pen.name(light: InkStyle.inkIsLight(session))))
        .accessibilityValue(Text("线宽 \(pen.widthName)，不透明度 \(pen.opacityName)"))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityActions { Button("Change Pen", action: open) }
        .dockedPopover(isPresented: Binding(get: { editing == pen.id }, set: {
            if !$0, editing == pen.id { editing = nil }
        }), arrowEdge: dockEdge == "top" ? .top : dockEdge == "bottom" ? .bottom
            : dockEdge == "leading" ? .leading : dockEdge == "trailing" ? .trailing : nil) {
            OwlPenOptionsCard(id: pen.id, toolbox: toolbox, onDark: session.inkIsLight, turned: session.paperIsNight, session: session,
                              finish: { editing = nil }) {
                editing = nil
                if let id = store.current?.id { store.removePen(pen.id, from: id) }
            }
        }
    }
}
