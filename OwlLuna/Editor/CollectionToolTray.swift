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
    @State private var editing: UUID?
    @State private var gate = TrayHoldGate()
    @State private var trayAnchor: CGPoint?

    var body: some View {
        let bar = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let pens = store.current?.pens.filter { $0.inkType != nil } ?? []
        return bar {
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
                ScrollView(vertical ? .vertical : .horizontal) {
                    bar {
                        ForEach(pens) { pen in savedPen(pen) }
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
        .alert("还没有最近用过的笔", isPresented: $warning) {
            Button("好", role: .cancel) {}
        } message: { Text("先在页面上写一笔，再加入这个集合。") }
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
            guard let pen = toolbox.lastUsedPen else { warning = true; return }
            if store.append(pen, to: collection.id) {
                UISelectionFeedbackGenerator().selectionChanged()
                LegacyAccessibility.Announcement("已加入最近用的笔").post()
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
                .background(ToolSwatch.paper(onDark: session.inkIsLight, night: session.paperIsNight), in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(active ? Color.accentColor : Color.hairline, lineWidth: active ? 2 : 1) }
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
