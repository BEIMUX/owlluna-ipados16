import SwiftUI
import UniformTypeIdentifiers
import CoreTransferable

extension Notification.Name {
    /// Asks the window that has a notebook in a tab (object: its ID) to show that tab.
    static let owlLunaSelectTab = Notification.Name("OwlLunaSelectTab")
}

extension UTType {
    static let tabReference = UTType(exportedAs: "com.owais.owlluna.tab-reference")
}

/// A tab being dragged along its bar.
struct TabReference: Codable, Transferable, Hashable {
    let id: UUID
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .tabReference)
    }
}

/// The notebooks open in this window, on the same continuous background as the controls below.
/// Close, select and reorder use separate touch areas.
struct TabStrip: View {
    let select: (UUID) -> Void
    let close: (UUID) -> Void
    let closeOthers: (UUID) -> Void
    /// Closes every tab named, saving each; closing them all goes back to the library.
    let closeMany: ([UUID]) -> Void
    /// Moves a tab's notebook into a pane beside the first. Nil when the window has no room for one, or has one already.
    let openBeside: ((UUID) -> Void)?
    @EnvironmentObject private var window: EditorWindow
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @IndexQuery(filter: { $0.deletedAt == nil }) private var records: [NotebookRecord]
    @State private var dragging: UUID?
    @State private var dropTarget: UUID?
    /// The tabs ticked while selecting, nil while not selecting. Holding a tab starts it.
    @State private var ticked: Set<UUID>?
    /// The tab ticked last, where a held tab's run of ticks begins.
    @State private var anchor: UUID?
    @State private var confirmingCloseAll = false

    private var selecting: Bool { ticked != nil }

    /// With two notebooks side by side, the shortcuts belong to the tabs only while the first pane is the one being worked in.
    private var takesShortcuts: Bool { window.active == nil || window.active == window.selected }

    /// How the board slides to the tab on show, and how tabs change places.
    private var slide: Animation? { reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86) }

    var body: some View {
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tabs = window.tabs
        HStack(spacing: Space.x2) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                            self.tab(tab.id, record: byID[tab.id], number: index + 1, of: tabs.count)
                        }
                    }
                    .animation(slide, value: window.selected)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .legacyOnChange(of: window.selected, initial: true) { _, selected in
                    guard let selected else { return }
                    withAnimation(reduceMotion ? nil : Motion.standard) { proxy.scrollTo(selected) }
                }
            }
            .accessibilityElement(children: .contain)
            .legacyTabBarTraits()
            .accessibilityLabel(Text("Open Notebooks"))
            if selecting {
                selectionControls(tabs: tabs)
            } else {
                Button { window.pickingTab = true } label: { Label("Open Another Notebook in a Tab", systemImage: "plus") }
                    .buttonStyle(.plateIcon)
                    .disabled(tabs.count >= EditorWindow.tabLimit)
                    .accessibilityIdentifier("tabs.add")
            }
        }
        .padding(.horizontal, Space.x4)
        .clearsTrafficLights()
        // One of the three top rows, all 40 tall: no vertical padding of its own.
        .frame(height: 40)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background { shortcuts }
        .background(Color.board)
        .legacyOnChange(of: window.tabs.map(\.id)) { _, ids in
            // Tabs closed some other way leave the selection; with fewer than two left there is
            // nothing to batch, so selecting ends.
            ticked?.formIntersection(ids)
            if ids.count < 2 { ticked = nil; anchor = nil }
        }
        .notice(String(localized: "Close All Tabs?"), isPresented: $confirmingCloseAll,
                message: (String(localized: "Every open notebook is saved and closed, and you go back to the library."))) {
            OwlAction("取消", role: .cancel) {}
            OwlAction("全部关闭", role: .destructive) { closeTicked() }
        }
        .task(id: records.count) {
            let present = Set(records.map(\.id))
            if !present.isEmpty { window.keepTabs { present.contains($0) } }
        }
    }

    private func tab(_ id: UUID, record: NotebookRecord?, number: Int, of count: Int) -> some View {
        let selected = id == window.selected
        let title = record.map { $0.title.orUntitled } ?? String(localized: "Notebook")
        let index = number - 1
        // ZoomNotes-style tabs: wide flat segments in one row, each with
        // its own × at the left and the notebook's name centred.
        let isTicked = ticked?.contains(id) == true
        return HStack(spacing: 0) {
            if selecting {
                Button { toggle(id) } label: {
                    Image(systemName: isTicked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(isTicked ? Color.mustard : Color.textSecondary)
                        .frame(width: 30, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isTicked ? Text("Deselect \(title)") : Text("Select \(title)"))
                .accessibilityIdentifier("tabs.tick.\(title)")
            } else {
                Button { close(id) } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(selected ? Color.ink : Color.textSecondary)
                        .frame(width: 30, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Close \(title)"))
                .accessibilityShowsLargeContentViewer { Label("Close \(title)", systemImage: "xmark") }
                .accessibilityIdentifier("tabs.close.\(title)")
            }
            Button { selecting ? toggle(id) : select(id) } label: {
                Text(title)
                    .font(.footnote.weight(selected ? .semibold : .medium))
                    .foregroundStyle(Color.ink.opacity(selected ? 1 : 0.85))
                    .lineLimit(1)
                    .frame(minWidth: 110, maxWidth: 220, minHeight: 36, alignment: .center)
                    .padding(.trailing, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .heldAction(when: count > 1) { hold(id) }
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(selecting ? "Tab \(number) of \(count), \(isTicked ? "selected" : "not selected")"
                                                : "Tab \(number) of \(count)"))
            .accessibilityAddTraits(selected || isTicked ? .isSelected : [])
            .accessibilityHint(selecting ? Text("Selects or deselects this tab")
                                         : Text("Opens this notebook. Hold to select tabs to close together."))
            .accessibilityActions {
                if index > 0 { Button("Move Left") { move(id, to: index - 1) } }
                if index < count - 1 { Button("Move Right") { move(id, to: index + 1) } }
                if !selecting, count > 1 { Button("Select Tabs") { hold(id) } }
            }
            .accessibilityIdentifier("tabs.tab.\(title)")
            if count > 1, !selecting {
                // Avoid attaching a window-level hold and an item drag to
                // the selection button. A tap anywhere in the title stays
                // native, and scrolling the row remains a normal pan.
                Image(systemName: "ellipsis")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.textSecondary)
                    .frame(width: 24, height: 36)
                    .contentShape(Rectangle())
                    .contextMenu { menu(for: id, record: record, at: index, of: count) }
                    .onDrag {
                        dragging = id
                        let provider = NSItemProvider()
                        provider.register(TabReference(id: id))
                        return provider
                    } preview: {
                        lifted(title, cloth: record?.cloth ?? .slate)
                    }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(isTicked ? Color.mustard.opacity(0.22) : Color.ink.opacity(selected ? 0.095 : 0.025))
                .padding(.horizontal, 2)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            if selected {
                Capsule().fill(Color.accentColor).frame(height: 2)
                    .padding(.horizontal, Space.x2)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(.hoverEffect, RoundedRectangle.thumb.inset(by: 4))
        .hoverEffect(.highlight)
        .overlay { if dropTarget == id, dragging != id { insertionRule(at: index, of: count).allowsHitTesting(false) } }
        .onDrop(of: [.tabReference], delegate: TabDrop(tab: id, target: $dropTarget) { dragged in
            guard let destination = window.tabs.firstIndex(where: { $0.id == id }) else { return }
            move(dragged, to: destination)
        })
        .id(id)
    }

    /// A tab off the bar, while it is held or dragged: its label on a board of its own, as the tab on show has.
    private func lifted(_ title: String, cloth: ClothColor) -> some View {
        let shape = RoundedRectangle.plate
        return HStack(spacing: Space.x2) {
            SpineChip(cloth: cloth)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, Space.x4)
        .frame(minWidth: 72, maxWidth: 220, minHeight: 36)
        .fixedSize()
        .background(Color.board)
        .contentShape(.dragPreview, shape)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder
    private func menu(for id: UUID, record: NotebookRecord?, at index: Int, of count: Int) -> some View {
        if let openBeside {
            Button { openBeside(id) } label: { Label("Open Beside", systemImage: "rectangle.split.2x1") }
        }
        if index > 0 {
            Button { move(id, to: index - 1) } label: { Label("Move Left", systemImage: "arrow.left") }
        }
        if index < count - 1 {
            Button { move(id, to: index + 1) } label: { Label("Move Right", systemImage: "arrow.right") }
        }
        if let record, !record.isReadOnly {
            Divider()
            MoveToShelfMenu(current: record.folder?.id, nativeMenu: true) { folder in
                store.move([record], to: folder)
                LegacyAccessibility.Announcement(folder.map { String(localized: "Moved to \($0.name)") } ?? String(localized: "Taken off its shelf")).post()
            }
        }
        Divider()
        Button { hold(id) } label: { Label("Select Tabs…", systemImage: "checkmark.rectangle") }
        Button { closeOthers(id) } label: { Label("Close Other Tabs", systemImage: "xmark.rectangle") }
        Button { close(id) } label: { Label("Close Tab", systemImage: "xmark") }
    }

    // MARK: Selecting tabs

    /// Count, Select All / Invert, Close Selected and Cancel, in place of the add button.
    @ViewBuilder
    private func selectionControls(tabs: [OpenNotebook]) -> some View {
        let count = ticked?.count ?? 0
        Text("\(count) selected")
            .font(.footnote.weight(.semibold).monospacedDigit())
            .foregroundStyle(Color.ink)
            .lineLimit(1)
            .accessibilityIdentifier("tabs.selection.count")
        Button {
            ticked = count == tabs.count ? [] : Set(tabs.map(\.id))
        } label: {
            Label(count == tabs.count ? "Deselect All" : "Select All",
                  systemImage: count == tabs.count ? "rectangle.stack" : "checkmark.rectangle.stack")
        }
        .buttonStyle(.plateIcon)
        .accessibilityIdentifier("tabs.selection.all")
        Button {
            ticked = Set(tabs.map(\.id)).subtracting(ticked ?? [])
        } label: {
            Label("Invert Selection", systemImage: "arrow.triangle.2.circlepath")
        }
        .buttonStyle(.plateIcon)
        .accessibilityIdentifier("tabs.selection.invert")
        Button(role: .destructive) {
            if count == tabs.count { confirmingCloseAll = true } else { closeTicked() }
        } label: {
            Label("Close Selected", systemImage: "xmark.rectangle")
        }
        .buttonStyle(.plateIcon)
        .disabled(count == 0)
        .accessibilityHint(Text("Saves and closes the selected tabs"))
        .accessibilityIdentifier("tabs.selection.close")
        Button { endSelecting() } label: { Label("Cancel", systemImage: "escape") }
            .buttonStyle(.plateIcon)
            .accessibilityHint(Text("Stops selecting tabs"))
            .accessibilityIdentifier("tabs.selection.cancel")
    }

    private func toggle(_ id: UUID) {
        guard ticked != nil else { return }
        if ticked?.remove(id) == nil {
            ticked?.insert(id)
            anchor = id
        } else if anchor == id {
            anchor = nil
        }
    }

    /// Holding a tab starts selecting with it ticked; holding another ticks the run between.
    private func hold(_ id: UUID) {
        if ticked == nil {
            ticked = [id]
            anchor = id
            return
        }
        let ids = window.tabs.map(\.id)
        guard let end = ids.firstIndex(of: id) else { return }
        let start = anchor.flatMap(ids.firstIndex(of:)) ?? end
        ticked?.formUnion(ids[min(start, end)...max(start, end)])
        anchor = id
    }

    private func endSelecting() {
        ticked = nil
        anchor = nil
    }

    private func closeTicked() {
        let ids = window.tabs.map(\.id).filter { ticked?.contains($0) == true }
        endSelecting()
        guard !ids.isEmpty else { return }
        closeMany(ids)
        LegacyAccessibility.Announcement(String(localized: "Closed \(ids.count) tabs")).post()
    }

    @discardableResult
    private func move(_ id: UUID, to index: Int) -> Bool {
        var moved = false
        withAnimation(slide) { moved = window.moveTab(id, to: index) }
        if moved { LegacyAccessibility.Announcement(String(localized: "Tab \(index + 1) of \(window.tabs.count)")).post() }
        return moved
    }

    /// A tab dropped on a later one takes its place and lands after it; on an earlier one, before it.
    private func dropsAfter(_ index: Int) -> Bool {
        guard let dragging, let from = window.tabs.firstIndex(where: { $0.id == dragging }) else { return false }
        return from < index
    }

    /// Stands on the edge the tab will land at; at either end of the bar it steps in, clear of the well's round corners.
    private func insertionRule(at index: Int, of count: Int) -> some View {
        let after = dropsAfter(index)
        let atEnd = after ? index == count - 1 : index == 0
        return InsertionRule(vertical: true)
            .stroke(Color.mustard, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 5]))
            .frame(width: 3)
            .padding(.vertical, Space.x3)
            .offset(x: (atEnd ? -5.5 : 1.5) * (after ? 1 : -1))
            .frame(maxWidth: .infinity, alignment: after ? .trailing : .leading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var shortcuts: some View {
        if takesShortcuts, !window.pickingTab {
            Group {
                Button("Next Tab") { window.step(1) }.keyboardShortcut("]", modifiers: [.command, .shift])
                Button("Previous Tab") { window.step(-1) }.keyboardShortcut("[", modifiers: [.command, .shift])
                Button("Next Tab") { window.step(1) }.keyboardShortcut(.tab, modifiers: .control)
                Button("Previous Tab") { window.step(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
                Button("Close Tab") { if let selected = window.selected { close(selected) } }.keyboardShortcut("w", modifiers: .command)
            }
            .hidden()
            .accessibilityHidden(true)
        }
    }
}

/// Takes a dragged tab at the tab it is dropped on. The drop is a move, so the tab carries no badge on its way.
private struct TabDrop: DropDelegate {
    let tab: UUID
    @Binding var target: UUID?
    let move: @MainActor (UUID) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.tabReference]) }

    func dropEntered(info: DropInfo) { target = tab }

    func dropExited(info: DropInfo) { if target == tab { target = nil } }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        target = nil
        guard let provider = info.itemProviders(for: [.tabReference]).first else { return false }
        _ = provider.loadTransferable(type: TabReference.self) { result in
            guard let dragged = try? result.get() else { return }
            Task { @MainActor in move(dragged.id) }
        }
        return true
    }
}
