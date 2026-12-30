import SwiftUI
import PencilKit

// MARK: - Pen collections （笔集合）

/// A saved set of pens. Collections open from a shortcut on the main tray.
struct PenCollection: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var pens: [ToolPreset]
}

@MainActor
final class PenCollections: ObservableObject {
    static let shared = PenCollections()
    @Published private(set) var collections: [PenCollection] = []
    @Published private(set) var openID: UUID?
    private let defaults: UserDefaults
    private let key = "owlPenCollections"
    private let selectionKey = "owlPenCollections.selection"
    private let identitiesKey = "owlPenCollections.independentPenIDs"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([PenCollection].self, from: data) {
            let migrating = !defaults.bool(forKey: identitiesKey)
            var groups = Set<UUID>(), pens = Set<UUID>()
            collections = saved.map { collection in
                var updated = collection
                while !groups.insert(updated.id).inserted { updated.id = UUID() }
                updated.pens = collection.pens.map { pen in
                    var copy = pen
                    // Build 14 shared IDs with the shelf. Later backups can
                    // also have duplicate IDs after a collection was restored.
                    if migrating { copy.id = UUID() }
                    while !pens.insert(copy.id).inserted { copy.id = UUID() }
                    return copy
                }
                return updated
            }
            if collections != saved { persist() }
            defaults.set(true, forKey: identitiesKey)
        } else if defaults.data(forKey: key) == nil {
            defaults.set(true, forKey: identitiesKey)
        }
        if let raw = defaults.string(forKey: selectionKey), let id = UUID(uuidString: raw),
           collections.contains(where: { $0.id == id }) {
            openID = id
        } else {
            openID = collections.first?.id
        }
    }

    var current: PenCollection? { collections.first { $0.id == openID } }

    func select(_ id: UUID?) {
        guard id == nil || collections.contains(where: { $0.id == id }) else { return }
        openID = id
        defaults.set(id?.uuidString, forKey: selectionKey)
    }

    func create() {
        var counter = collections.count + 1
        while collections.contains(where: { $0.name == "集合 \(counter)" }) { counter += 1 }
        let collection = PenCollection(name: "集合 \(counter)", pens: [])
        collections.append(collection)
        persist()
        select(collection.id)
    }

    @discardableResult
    func append(_ pen: ToolPreset, to id: UUID) -> Bool {
        guard pen.inkType != nil, let index = collections.firstIndex(where: { $0.id == id }) else { return false }
        var copy = pen
        copy.id = UUID()
        collections[index].pens.append(copy)
        persist()
        return true
    }

    /// Whether another collection already carries this name (C05 重名提示）.
    func nameTaken(_ name: String, excluding id: UUID? = nil) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return collections.contains { $0.id != id && $0.name == trimmed }
    }

    /// Renames, refusing an empty or duplicate name. False when refused,
    /// so the caller can say why instead of silently keeping the old name.
    @discardableResult
    func rename(_ id: UUID, to name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !nameTaken(name, excluding: id),
              let index = collections.firstIndex(where: { $0.id == id }) else { return false }
        collections[index].name = name
        persist()
        return true
    }

    /// The pen in this collection that is the same tool as `pen`, if any:
    /// adding a duplicate scrolls to it and flashes it instead of
    /// silently storing a second copy (C04).
    func duplicate(of pen: ToolPreset, in id: UUID) -> ToolPreset? {
        collections.first { $0.id == id }?.pens.first {
            $0.ink == pen.ink && $0.color == pen.color && $0.opacity == pen.opacity && $0.width == pen.width
        }
    }

    /// Moves a pen inside its collection to a new index （组内拖序， C04).
    func movePen(_ penID: UUID, in collectionID: UUID, to target: Int) {
        guard let owner = collections.firstIndex(where: { $0.id == collectionID }),
              let from = collections[owner].pens.firstIndex(where: { $0.id == penID }),
              collections[owner].pens.indices.contains(target), from != target else { return }
        let pen = collections[owner].pens.remove(at: from)
        collections[owner].pens.insert(pen, at: target)
        persist()
    }

    func move(_ id: UUID, by step: Int) {
        guard step == -1 || step == 1, let from = collections.firstIndex(where: { $0.id == id }),
              collections.indices.contains(from + step) else { return }
        collections.swapAt(from, from + step)
        persist()
    }

    func reorder(_ from: IndexSet, to target: Int) {
        let updated = OwlToolOrder.moving(collections, from: from, to: target)
        guard updated != collections else { return }
        collections = updated
        persist()
    }

    func adjacent(_ step: Int) -> UUID? {
        guard step == -1 || step == 1,
              let current = collections.firstIndex(where: { $0.id == openID }),
              collections.indices.contains(current + step) else { return nil }
        return collections[current + step].id
    }

    /// One pen a step left or right inside its collection strip.
    func movePen(_ id: UUID, in collectionID: UUID, by step: Int) {
        guard step == -1 || step == 1,
              let owner = collections.firstIndex(where: { $0.id == collectionID }),
              let from = collections[owner].pens.firstIndex(where: { $0.id == id }),
              collections[owner].pens.indices.contains(from + step) else { return }
        collections[owner].pens.swapAt(from, from + step)
        persist()
    }

    func removePen(_ id: UUID, from collectionID: UUID) {
        guard let index = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        collections[index].pens.removeAll { $0.id == id }
        persist()
    }

    func updateSavedPen(_ pen: ToolPreset) {
        guard let owner = collections.firstIndex(where: { $0.pens.contains { $0.id == pen.id } }),
              let index = collections[owner].pens.firstIndex(where: { $0.id == pen.id }),
              collections[owner].pens[index] != pen else { return }
        collections[owner].pens[index] = pen
        persist()
    }

    struct Deletion {
        let collection: PenCollection
        let index: Int
        let wasCurrent: Bool
        let fallback: UUID?
        let placeholder: UUID?
    }

    @discardableResult
    func delete(_ id: UUID) -> Deletion? {
        guard let index = collections.firstIndex(where: { $0.id == id }) else { return nil }
        let wasCurrent = openID == id
        let removed = collections.remove(at: index)
        var placeholder: UUID?
        if collections.isEmpty {
            let empty = PenCollection(name: "默认", pens: [])
            collections = [empty]
            placeholder = empty.id
        }
        persist()
        if wasCurrent || placeholder != nil {
            select(collections[min(index, collections.count - 1)].id)
        }
        return Deletion(collection: removed, index: index, wasCurrent: wasCurrent,
                        fallback: openID, placeholder: placeholder)
    }

    /// Restore by ID. An unrelated group called 默认 must never be
    /// removed, and undoing another group's deletion must not switch pens.
    @discardableResult
    func restore(_ deletion: Deletion) -> String? {
        var collection = deletion.collection
        guard !collections.contains(where: { $0.id == collection.id }) else { return nil }
        if let placeholder = deletion.placeholder {
            collections.removeAll { $0.id == placeholder && $0.name == "默认" && $0.pens.isEmpty }
        }
        let original = collection.name
        var suffix = 2
        while nameTaken(collection.name) {
            collection.name = "\(original) (\(suffix))"
            suffix += 1
        }
        collections.insert(collection, at: min(max(deletion.index, 0), collections.count))
        persist()
        if (deletion.wasCurrent && openID == deletion.fallback) || current == nil { select(collection.id) }
        return collection.name
    }

    func preset(_ id: UUID) -> ToolPreset? {
        for group in collections {
            if let pen = group.pens.first(where: { $0.id == id }) { return pen }
        }
        return nil
    }

    private(set) var revision: UInt64 = 0

    private func persist() {
        revision &+= 1
        if let data = try? JSONEncoder().encode(collections) { defaults.set(data, forKey: key) }
    }
}

struct PenCollectionsPanel: View {
    @ObservedObject var session: EditorSession
    @ObservedObject private var store = PenCollections.shared
    @ObservedObject private var toolbox = Toolbox.shared
    @State private var managing = true
    @State private var penID: UUID?
    @State private var editing: UUID?
    @State private var draft = ""
    @State private var deleting: UUID?
    @State private var status: String?
    @State private var moving: UUID?
    /// The pen just found already in the group: scrolled to and flashed.
    @State private var flashPenID: UUID?
    /// A duplicate add waiting on 另存一支 confirmation.
    @State private var duplicateAsk: (collection: PenCollection, pen: ToolPreset)?
    /// The last deleted collection, for 撤销.
    @State private var deletedUndo: PenCollections.Deletion?
    @State private var dragRevision: UInt64?
    @State private var movingPen: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var gate = TrayHoldGate()

    var body: some View {
        VStack(spacing: 0) {
            header
            rule
            if let penID, let owner = store.collections.first(where: { $0.pens.contains { $0.id == penID } }) {
                ScrollView {
                    PenOptions(id: penID, toolbox: toolbox, onDark: session.inkIsLight, turned: session.paperIsNight,
                               session: session, closePanel: { dismiss() }) {
                        self.penID = nil
                        store.removePen(penID, from: owner.id)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            } else if store.collections.isEmpty {
                Text("还没有笔集合。先点下面的「新建集合」。")
                    .font(.subheadline).foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(Space.x3)
            } else {
                collectionList
            }
            rule
            footer
        }
        .frame(idealWidth: 420, maxWidth: 460, idealHeight: 620, maxHeight: 700)
        .background(Color.board)
        .foregroundStyle(Color.ink)
        .legacyOnChange(of: store.openID) { _, _ in penID = nil; status = nil }
        .notice("重命名集合", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            OwlField("集合名称", text: $draft)
            OwlAction("取消", role: .cancel) { editing = nil }
            OwlAction("保存") {
                if let editing, !store.rename(editing, to: draft) {
                    status = "已有叫「\(draft.trimmingCharacters(in: .whitespacesAndNewlines))」的集合，换个名字。"
                }
                editing = nil
            }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                       || store.nameTaken(draft, excluding: editing))
            if store.nameTaken(draft, excluding: editing) {
                OwlMessage("已有同名集合，保存会重名。")
            }
        }
        .notice("这支笔已在集合里", isPresented: Binding(get: { duplicateAsk != nil },
                                                     set: { if !$0 { duplicateAsk = nil } })) {
            OwlAction("不用了", role: .cancel) { duplicateAsk = nil }
            OwlAction("另存一支") {
                if let ask = duplicateAsk, store.append(ask.pen, to: ask.collection.id) {
                    store.select(ask.collection.id)
                    status = "已另存一支到「\(ask.collection.name)」。"
                }
                duplicateAsk = nil
            }
            OwlMessage("已定位到集合里那支相同的笔。还要再存一支吗？")
        }
        .notice("删除集合？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            OwlAction("取消", role: .cancel) { deleting = nil }
            OwlAction("删除", role: .destructive) {
                if let deleting, let removed = store.delete(deleting) {
                    deletedUndo = removed
                    status = "已删除「\(removed.collection.name)」（\(removed.collection.pens.count) 支笔）。"
                }
                deleting = nil
            }
            if let deleting, let collection = store.collections.first(where: { $0.id == deleting }) {
                OwlMessage("删除「\(collection.name)」的 \(collection.pens.count) 支笔，不会影响页面上已有的笔迹。删后可撤销。")
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(penID != nil ? "编辑集合中的笔" : managing ? "管理笔集合" : (store.current?.name ?? "笔集合"))
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Text(managing ? "长按拖动排序，左滑重命名或删除" : "共 \(store.collections.count) 个集合，每条全部展开，点笔直接用")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
            Spacer(minLength: 0)
            Button("完成") {
                if penID != nil { penID = nil }
                else { dismiss() }
            }
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityIdentifier("editor.pens.done")
        }
        .padding(.horizontal, Space.x3)
        .frame(minHeight: 54)
    }

    /// Every collection as its own strip, one under another, all of its
    /// pens tiled in the strip: no switching into a collection to see or
    /// pick its pens. Managing keeps the drag-reorder list of collections.
    private var collectionList: some View {
        Group {
            if managing {
                VStack(spacing: 0) {
                    if let current = store.current {
                        // The floating tray's group stays pinned as the
                        // first row while managing, so its pens can still
                        // be picked and written with (C05 并存）; the tray
                        // and this panel read the same store, so switching
                        // groups here moves the tray's title/arrows too.
                        collectionStrip(current)
                            .padding(Space.x2)
                        rule
                    }
                    List {
                    Section {
                        ForEach(Array(store.collections.enumerated()), id: \.element.id) { index, collection in
                            collectionRow(collection, index: index)
                                .listRowBackground(Color.board)
                                .listRowInsets(EdgeInsets(top: 1, leading: Space.x3, bottom: 1, trailing: Space.x3))
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button { deleting = collection.id } label: { Label("删除", systemImage: "trash") }.tint(.red)
                                    Button { beginRename(collection) } label: { Label("重命名", systemImage: "pencil") }
                                        .tint(Color.accentColor)
                                }
                                .onDrag {
                                    dragRevision = store.revision
                                    movingPen = nil
                                    moving = collection.id
                                    return OwlToolbarDrag.provider(type: .collections)
                                }
                                .onDrop(of: [OwlToolbarDrag.Kind.collections.rawValue], isTargeted: nil) { _ in
                                    guard let source = moving else { return false }
                                    moving = nil
                                    guard dragRevision == store.revision else { status = "集合已更新，请重新拖动。"; return false }
                                    guard let from = store.collections.firstIndex(where: { $0.id == source }),
                                          let to = store.collections.firstIndex(where: { $0.id == collection.id }) else { return false }
                                    store.reorder(IndexSet(integer: from), to: to > from ? to + 1 : to)
                                    return true
                                }
                        }
                        .onMove { store.reorder($0, to: $1) }
                    } header: {
                        Text("所有集合").font(.subheadline.weight(.semibold)).textCase(nil)
                    }
                }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.x3) {
                            ForEach(store.collections) { collection in
                                collectionStrip(collection)
                            }
                        }
                        .padding(Space.x3)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .legacyOnChange(of: flashPenID) { _, id in
                        if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                    }
                }
            }
        }
        .accessibilityIdentifier("editor.pens.details")
    }

    /// One collection strip: name, count and its own + / … on the first
    /// line, every pen tiled under it. Tapping a pen takes it up at once
    /// and makes this the current collection; holding a pen edits it.
    private func collectionStrip(_ collection: PenCollection) -> some View {
        let pens = collection.pens.filter { $0.inkType != nil }
        let isCurrent = store.openID == collection.id
        return VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: Space.x2) {
                Button { store.select(collection.id) } label: {
                    HStack(spacing: Space.x2) {
                        Text(collection.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("\(pens.count) 支笔").font(.caption).foregroundStyle(Color.textSecondary)
                        if isCurrent {
                            Image(systemName: "checkmark.circle.fill").font(.caption)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("笔集合 \(collection.name)，\(pens.count) 支笔\(isCurrent ? "，当前集合" : "")"))
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                Spacer(minLength: 0)
                Button { addLastPen(to: collection) } label: {
                    Image(systemName: "plus").frame(width: 36, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.textSecondary)
                .accessibilityLabel(Text("把最近用的笔加入\(collection.name)"))
                Menu {
                    Button { store.select(collection.id) } label: {
                        Label("设为当前集合", systemImage: "checkmark.circle")
                    }
                    Button { beginRename(collection) } label: { Label("改名", systemImage: "pencil") }
                    Button { store.move(collection.id, by: -1) } label: {
                        Label("集合上移", systemImage: "arrow.up")
                    }
                    Button { store.move(collection.id, by: 1) } label: {
                        Label("集合下移", systemImage: "arrow.down")
                    }
                    Divider()
                    Button(role: .destructive) { deleting = collection.id } label: {
                        Label("删除集合", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Color.textSecondary)
                        .frame(width: 36, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("集合 \(collection.name) 的操作"))
            }
            if pens.isEmpty {
                Text("空集合：点 + 把最近用过的笔加进来。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            } else if managing {
                // One pinned row leaves room for the collection list even
                // when the selected group contains hundreds of presets.
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: Space.x2) {
                            ForEach(pens) { pen in
                                penTile(pen, in: collection).frame(width: 68).id(pen.id)
                            }
                        }
                    }
                    .frame(height: 64)
                    .legacyOnChange(of: flashPenID) { _, id in
                        if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                    }
                }
                .id(collection.id)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: Space.x2)],
                          alignment: .leading, spacing: Space.x2) {
                    ForEach(pens) { pen in
                        penTile(pen, in: collection)
                    }
                }
            }
        }
        .padding(Space.x2)
        .background(Color.paper, in: RoundedRectangle.plate)
        .overlay {
            RoundedRectangle.plate.strokeBorder(isCurrent ? Color.accentColor : Color.hairline,
                                                lineWidth: isCurrent ? 1.5 : 1)
        }
        .accessibilityElement(children: .contain)
    }

    private func penTile(_ pen: ToolPreset, in collection: PenCollection) -> some View {
        let chosen = toolbox.choice == .pen(pen.id)
        return Button {
            store.select(collection.id)
            toolbox.takeExternal(pen)
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            VStack(spacing: 2) {
                WavePreview(pen: pen, onDark: session.inkIsLight, turned: session.paperIsNight)
                    .frame(width: 48, height: 22)
                Text("\(pen.widthName) pt").font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.textSecondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.vertical, Space.x1)
            .background(flashPenID == pen.id ? Color.accentColor.opacity(0.22) : Color.board,
                        in: RoundedRectangle.plate)
            .overlay {
                RoundedRectangle.plate.strokeBorder(chosen || flashPenID == pen.id ? Color.accentColor : Color.hairline,
                                                    lineWidth: chosen || flashPenID == pen.id ? 2 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(pen.id)
        .onDrag {
            moving = nil
            dragRevision = store.revision
            movingPen = pen.id
            return OwlToolbarDrag.provider(type: .collections)
        }
        .onDrop(of: [OwlToolbarDrag.Kind.collections.rawValue], isTargeted: nil) { _ in
            guard let source = movingPen, source != pen.id,
                  let target = collection.pens.firstIndex(where: { $0.id == pen.id }) else { return false }
            movingPen = nil
            guard dragRevision == store.revision else { status = "集合已更新，请重新拖动。"; return false }
            store.movePen(source, in: collection.id, to: target)
            return true
        }
        .accessibilityLabel(Text(pen.name(light: InkStyle.inkIsLight(session))))
        .accessibilityValue(Text("线宽 \(pen.widthName)，不透明度 \(pen.opacityName)"))
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("editor.pens.tile.\(pen.id.uuidString)")
        .contextMenu {
            Button {
                store.select(collection.id)
                toolbox.takeExternal(pen)
                penID = pen.id
            } label: { Label("编辑这支笔", systemImage: "info.circle") }
            Button { store.movePen(pen.id, in: collection.id, by: -1) } label: {
                Label("左移", systemImage: "arrow.left")
            }
            Button { store.movePen(pen.id, in: collection.id, by: 1) } label: {
                Label("右移", systemImage: "arrow.right")
            }
            Button(role: .destructive) { store.removePen(pen.id, from: collection.id) } label: {
                Label("从集合移除", systemImage: "trash")
            }
        }
    }

    /// The + rule (C04): the last pen actually written with; before any
    /// stroke, the pen in hand (the preview), and say so. A duplicate
    /// already in the group is located and flashed, and only stored
    /// again on an explicit 另存一支.
    private func addPenToCollection(_ collection: PenCollection) {
        guard let (pen, fromPreview) = toolbox.penToSave else {
            status = "还没有可加入的笔。"
            return
        }
        if let existing = store.duplicate(of: pen, in: collection.id) {
            store.select(collection.id)
            flashPenID = existing.id
            status = "这支笔已在「\(collection.name)」里，已定位到它。"
            duplicateAsk = (collection, pen)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                if flashPenID == existing.id { flashPenID = nil }
            }
            return
        }
        if store.append(pen, to: collection.id) {
            store.select(collection.id)
            status = fromPreview
                ? "还没落过笔，已把当前预览的笔加入「\(collection.name)」。"
                : "已将最近用过的笔加入「\(collection.name)」。"
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func addLastPen(to collection: PenCollection) {
        addPenToCollection(collection)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if status != nil || deletedUndo != nil {
                HStack(spacing: Space.x2) {
                    Text(status ?? deletedUndo.map { "已删除「\($0.collection.name)」。" } ?? "").font(.footnote).foregroundStyle(Color.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("editor.pens.status")
                    if let deletedUndo {
                        Button("撤销删除") {
                            let restored = store.restore(deletedUndo)
                            self.deletedUndo = nil
                            self.status = restored.map { "已恢复「\($0)」。" } ?? "该集合已经恢复。"
                        }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 36)
                        .accessibilityIdentifier("editor.pens.undoDelete")
                    }
                }
                .padding(.top, Space.x2)
            }
            HStack(spacing: 0) {
                Button { store.create(); status = nil } label: {
                    Label("新建集合", systemImage: "folder.badge.plus").frame(maxWidth: .infinity, minHeight: 48)
                }
                .accessibilityIdentifier("editor.pens.create")
                Button(action: saveLastPen) {
                    Label("加入最近用的笔", systemImage: "plus")
                        .labelStyle(.iconOnly).frame(maxWidth: .infinity, minHeight: 48)
                }
                .disabled(store.current == nil)
                .accessibilityIdentifier("editor.pens.save-last")
                Button {
                    penID = nil
                    managing.toggle()
                } label: {
                    Label(managing ? "返回笔列表" : "管理", systemImage: managing ? "list.bullet" : "gearshape")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .accessibilityIdentifier("editor.pens.manage")
            }
            .font(.subheadline)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Space.x3)
    }

    private var rule: some View { Rectangle().fill(Color.hairline).frame(height: 1).allowsHitTesting(false) }

    private func collectionRow(_ collection: PenCollection, index: Int) -> some View {
        Button {
            store.select(collection.id)
            status = nil
        } label: {
            HStack(spacing: Space.x2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(collection.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("\(collection.pens.count) 支笔").font(.caption).foregroundStyle(Color.textSecondary)
                }
                Spacer(minLength: 0)
                ForEach(collection.pens.filter { $0.inkType != nil }.prefix(3)) { pen in
                    WavePreview(pen: pen, onDark: session.inkIsLight, turned: session.paperIsNight)
                        .frame(width: 18, height: 17).accessibilityHidden(true)
                }
                if store.openID == collection.id {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                }
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(store.openID == collection.id ? .isSelected : [])
        .accessibilityActions {
            if index > 0 { Button("上移集合") { store.move(collection.id, by: -1) } }
            if index < store.collections.count - 1 { Button("下移集合") { store.move(collection.id, by: 1) } }
            Button("重命名") { beginRename(collection) }
            Button("删除") { deleting = collection.id }
        }
    }

    private func beginRename(_ collection: PenCollection) {
        draft = collection.name
        editing = collection.id
    }

    private func saveLastPen() {
        guard let current = store.current else { return }
        addPenToCollection(current)
        if let status { LegacyAccessibility.Announcement(status).post() }
    }
}

/// The wavy line preview of a saved pen.
struct WavePreview: View {
    let pen: ToolPreset
    var onDark = false
    var turned = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let ink = ToolSwatch.ink(pen, onDark: onDark, night: scheme == .dark, turned: turned)
        Canvas { context, size in
            guard size.width >= 4 else { return }
            var path = Path()
            let mid = size.height / 2
            path.move(to: CGPoint(x: 2, y: mid))
            for x in stride(from: 2.0, through: Double(size.width - 2), by: 2.0) {
                let y = mid + sin(x / 9) * Double(size.height) * 0.28
                path.addLine(to: CGPoint(x: x, y: y))
            }
            context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: max(0.5, min(pen.width, 8)), lineCap: .round))
        }
    }
}

// MARK: - Layers （图层）

extension Notification.Name {
    /// A notebook's layers changed (object: its ID); canvases re-apply lock / opacity / visibility.
    static let owlLayersDidChange = Notification.Name("OwlLayersDidChange")
}

/// Layer definitions live in the notebook manifest (`owlLayers`) so they travel with the
/// document; UserDefaults is the working cache every surface reads without opening the
/// document, kept in step by `NotebookDocument` on open and on every change. Content tags:
/// objects in `raw["layer"]`, ink strokes in the page's `owlInkLayers` map keyed by
/// `OwlLayerLogic.strokeKey`. Untagged or orphan-tagged content belongs to the base layer.
enum OwlLayers {
    // Decoded definitions, cached: isHidden/opacity are asked per object per refresh, and
    // decoding UserDefaults each time would tax scrolling. Guarded for background exports.
    private static let cacheLock = NSLock()
    private static var cache: [UUID: (data: Data, layers: [OwlLayer])] = [:]
    private static var opacityCache: [String: Double]?

    private static func key(_ notebook: UUID) -> String { "owlLayers.\(notebook.uuidString)" }
    private static func backgroundKey(_ notebook: UUID) -> String { "owlBackgroundOpacity.\(notebook.uuidString)" }

    /// The notebook's layers, first on top. A notebook that never had any gets its base layer
    /// written down at once, so content tagged with it keeps pointing at the same layer.
    static func layers(notebook: UUID) -> [OwlLayer] {
        if let saved = cachedLayers(notebook: notebook) { return saved }
        let base = [OwlLayer(name: "图层 1")]
        save(base, notebook: notebook)
        return base
    }

    /// The cached definitions without creating any: nil when this notebook's layers were
    /// never written here (they may still be carried in its manifest).
    static func cachedLayers(notebook: UUID) -> [OwlLayer]? {
        guard let data = UserDefaults.standard.data(forKey: key(notebook)) else { return nil }
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let hit = cache[notebook], hit.data == data { return hit.layers }
        guard let saved = try? JSONDecoder().decode([OwlLayer].self, from: data), !saved.isEmpty else { return nil }
        cache[notebook] = (data, saved)
        return saved
    }

    /// Layer definitions as carried in a notebook manifest's extra fields.
    static func manifestLayers(in extra: [String: JSONValue]) -> [OwlLayer]? {
        guard let value = extra["owlLayers"], let data = try? value.serialized(pretty: false),
              let layers = try? JSONDecoder().decode([OwlLayer].self, from: data), !layers.isEmpty else { return nil }
        return layers
    }

    /// Page-independent layer definitions (E05 页面独立层）: when the
    /// reader detached this page's layers, the page carries its own copy
    /// in `owlPageLayers` and rendering/export must walk that, not the
    /// notebook's. Nil when the page follows the notebook.
    static func pageLayers(of page: NotebookPage) -> [OwlLayer]? {
        guard let value = page.extra["owlPageLayers"],
              let data = try? value.serialized(pretty: false),
              let layers = try? JSONDecoder().decode([OwlLayer].self, from: data),
              !layers.isEmpty else { return nil }
        return layers
    }

    /// Only the panel and definition edits use this unmasked list.
    static func definitions(for page: NotebookPage, notebook: UUID) -> [OwlLayer] {
        OwlLayerLogic.definitions(shared: layers(notebook: notebook), local: pageLayers(of: page))
    }

    static func layers(forPage page: NotebookPage, notebook: UUID) -> [OwlLayer] {
        let raw = definitions(for: page, notebook: notebook)
        guard raw.contains(where: \.isMaster) else { return raw }
        let current = currentID(notebook: notebook, layers: raw, page: page)
        let editing = armedMaster(notebook) == current ? current : nil
        return OwlLayerLogic.effective(raw, on: page.id, editing: editing)
    }

    static func current(on page: NotebookPage, notebook: UUID) -> OwlLayer? {
        let list = layers(forPage: page, notebook: notebook)
        let id = currentID(notebook: notebook, layers: list, page: page)
        return list.first { $0.id == id }
    }

    /// Resolved layer identity for object operations (D04 跨层检查）.
    static func layerIDForOps(_ item: PageItem, notebook: UUID) -> UUID? {
        OwlLayerLogic.resolve(tagged: item.raw["layer"]?.stringValue,
                              in: layers(notebook: notebook))?.id
    }

    static func manifestValue(_ layers: [OwlLayer]) -> JSONValue? {
        guard let data = try? JSONEncoder().encode(layers) else { return nil }
        return try? JSONValue.parse(data)
    }

    /// Adopts definitions read from a document manifest (the document is the source of truth
    /// when a notebook arrives from elsewhere), refreshing the registries without notifying:
    /// the caller is opening the notebook, its canvases apply state when they appear.
    static func adopt(_ layers: [OwlLayer], notebook: UUID) {
        guard !layers.isEmpty else { return }
        store(layers, notebook: notebook)
    }

    static func save(_ layers: [OwlLayer], notebook: UUID) {
        let layers = layers.isEmpty ? [OwlLayer(name: "图层 1")] : layers
        store(layers, notebook: notebook)
        NotificationCenter.default.post(name: .owlLayersDidChange, object: notebook)
    }

    private static func store(_ layers: [OwlLayer], notebook: UUID) {
        if let data = try? JSONEncoder().encode(layers) {
            UserDefaults.standard.set(data, forKey: key(notebook))
            cacheLock.lock(); cache[notebook] = (data, layers); opacityCache = nil; cacheLock.unlock()
        }
        // Registries for surfaces that read an object without knowing its notebook. Tagged
        // content resolves exactly; untagged content needs the notebook (base layer), and
        // every such surface now passes it.
        updateRegistry("owlHiddenLayers", layers: layers) { !$0.visible }
        updateRegistry("owlLockedLayers", layers: layers) { $0.locked }
        updateRegistry("owlMasterLayers", layers: layers) { $0.isMaster }
        var opacities = UserDefaults.standard.dictionary(forKey: "owlLayerOpacity") as? [String: Double] ?? [:]
        for layer in layers { opacities[layer.id.uuidString] = layer.opacity }
        UserDefaults.standard.set(opacities, forKey: "owlLayerOpacity")
    }

    private static func updateRegistry(_ key: String, layers: [OwlLayer], _ include: (OwlLayer) -> Bool) {
        var all = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        all.subtract(layers.map { $0.id.uuidString })
        all.formUnion(layers.filter(include).map { $0.id.uuidString })
        UserDefaults.standard.set(Array(all), forKey: key)
    }

    // Store the ordinary selection per page when detached. A saved
    // preference alone must never arm master editing on a later launch.
    private static var editingMasters: [UUID: UUID] = [:]

    private static func armedMaster(_ notebook: UUID) -> UUID? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return editingMasters[notebook]
    }

    private static func selectionKey(_ notebook: UUID, _ page: NotebookPage?) -> String {
        let key = "owlCurrentLayer.\(notebook.uuidString)"
        guard let page, page.extra["owlPageLayers"] != nil else { return key }
        return key + "." + page.id.uuidString
    }

    static func currentID(notebook: UUID, layers: [OwlLayer], page: NotebookPage? = nil) -> UUID {
        let preferred = UserDefaults.standard.string(forKey: selectionKey(notebook, page))
            .flatMap(UUID.init(uuidString:))
        return OwlLayerLogic.current(in: layers, preference: preferred, editing: armedMaster(notebook)) ?? UUID()
    }

    /// The layer new ink and objects land on.
    static func currentLayerID(notebook: UUID) -> UUID {
        currentID(notebook: notebook, layers: layers(notebook: notebook))
    }

    static func currentLayer(notebook: UUID) -> OwlLayer? {
        let layers = layers(notebook: notebook)
        return layers.first { $0.id == currentID(notebook: notebook, layers: layers) }
    }

    /// Whether writing may land on the current layer right now.
    static func currentIsWritable(notebook: UUID) -> Bool {
        OwlLayerLogic.isWritable(currentLayer(notebook: notebook))
    }

    static func endMasterEdit(notebook: UUID) {
        cacheLock.lock()
        editingMasters[notebook] = nil
        cacheLock.unlock()
    }

    static func setCurrent(_ id: UUID, notebook: UUID, page: NotebookPage? = nil, editMaster: Bool = false) {
        let list = page.map { definitions(for: $0, notebook: notebook) } ?? layers(notebook: notebook)
        guard let layer = list.first(where: { $0.id == id }), !layer.locked,
              !layer.isMaster || (editMaster && page.map { layer.showsOn(pageID: $0.id) } == true) else { return }
        cacheLock.lock()
        editingMasters[notebook] = editMaster ? id : nil
        cacheLock.unlock()
        UserDefaults.standard.set(id.uuidString, forKey: selectionKey(notebook, page))
        NotificationCenter.default.post(name: .owlLayersDidChange, object: notebook)
    }

    static func moveOffLockedLayer(on page: NotebookPage, notebook: UUID) {
        endMasterEdit(notebook: notebook)
        let list = definitions(for: page, notebook: notebook)
        if let next = OwlLayerLogic.current(in: list, preference: nil, editing: nil) {
            setCurrent(next, notebook: notebook, page: page)
        } else {
            UserDefaults.standard.removeObject(forKey: selectionKey(notebook, page))
            NotificationCenter.default.post(name: .owlLayersDidChange, object: notebook)
        }
    }

    static func stateFingerprint(notebook: UUID, page: NotebookPage? = nil) -> String {
        let list = page.map { definitions(for: $0, notebook: notebook) } ?? cachedLayers(notebook: notebook) ?? []
        let tags = page?.extra["owlInkLayers"].flatMap { try? $0.serialized(pretty: false) }
        let membership = tags.map { String(decoding: $0, as: UTF8.self) } ?? ""
        return String(fnv1a(OwlLayerLogic.appearance(list) + membership), radix: 16)
    }

    static func backgroundOpacity(notebook: UUID) -> Double {
        let stored = UserDefaults.standard.object(forKey: backgroundKey(notebook)) as? Double
        return min(max(stored ?? 1, 0), 1)
    }

    static func setBackgroundOpacity(_ opacity: Double, notebook: UUID) {
        UserDefaults.standard.set(min(max(opacity, 0), 1), forKey: backgroundKey(notebook))
        NotificationCenter.default.post(name: .owlLayersDidChange, object: notebook)
    }

    // MARK: Objects

    /// What an object is subject to. With the notebook, untagged/orphan objects resolve to the
    /// base layer; without it only an explicit tag can hide/lock/fade the object.
    static func isHidden(_ item: PageItem, notebook: UUID? = nil, page: NotebookPage? = nil) -> Bool {
        guard let notebook else { return registry("owlHiddenLayers").contains(layerID(of: item)) }
        let list = page.map { layers(forPage: $0, notebook: notebook) } ?? layers(notebook: notebook)
        return OwlLayerLogic.isHidden(tagged: item.raw["layer"]?.stringValue, in: list)
    }

    static func isLocked(_ item: PageItem, notebook: UUID? = nil, page: NotebookPage? = nil) -> Bool {
        guard let notebook else { return registry("owlLockedLayers").contains(layerID(of: item)) }
        let list = page.map { layers(forPage: $0, notebook: notebook) } ?? layers(notebook: notebook)
        return OwlLayerLogic.isLocked(tagged: item.raw["layer"]?.stringValue, in: list)
    }

    static func isProtected(_ item: PageItem, notebook: UUID) -> Bool {
        OwlLayerLogic.isProtected(tagged: item.raw["layer"]?.stringValue, in: layers(notebook: notebook))
    }

    static func isMaster(_ item: PageItem, notebook: UUID? = nil) -> Bool {
        guard let notebook else { return registry("owlMasterLayers").contains(layerID(of: item)) }
        return OwlLayerLogic.resolve(tagged: item.raw["layer"]?.stringValue, in: layers(notebook: notebook))?.isMaster == true
            && item.raw["layer"] != nil
    }

    /// A page-local copy made by "copy layer to selected pages": shown only on its own page,
    /// never a cross-page source.
    static func isMasterCopy(_ item: PageItem) -> Bool { item.raw["masterCopy"]?.boolValue == true }

    /// Every master object in the notebook, once, in page order. These are the sources drawn
    /// virtually on pages that don't store them.
    static func masterItems(in pages: [NotebookPage], notebook: UUID? = nil) -> [PageItem] {
        let masterIDs: Set<String>
        if let notebook {
            masterIDs = Set(layers(notebook: notebook).filter { $0.isMaster }.map { $0.id.uuidString })
        } else {
            masterIDs = registry("owlMasterLayers")
        }
        guard !masterIDs.isEmpty else { return [] }
        var seen = Set<UUID>(), result: [PageItem] = []
        for page in pages {
            for item in page.items where masterIDs.contains(layerID(of: item)) && !isMasterCopy(item) && seen.insert(item.id).inserted {
                result.append(item)
            }
        }
        return result
    }

    /// What a page shows: its own objects, then master objects stored on other pages, unless
    /// this page is excluded from that master layer. Omit hidden objects at
    /// their source as well as on every receiving page.
    static func displayedItems(of page: NotebookPage, masterItems: [PageItem], notebook: UUID? = nil) -> [PageItem] {
        let layerList: [OwlLayer] = notebook.map { layers(forPage: page, notebook: $0) } ?? []
        let own = page.items.filter { !OwlLayerLogic.isHidden(tagged: $0.raw["layer"]?.stringValue, in: layerList) }
        let ownIDs = Set(page.items.map(\.id))
        let master = masterItems.filter { item in
            guard !page.isBoard, !ownIDs.contains(item.id),
                  !OwlLayerLogic.isHidden(tagged: item.raw["layer"]?.stringValue, in: layerList)
            else { return false }
            guard let layer = OwlLayerLogic.resolve(tagged: item.raw["layer"]?.stringValue, in: layerList) else { return true }
            return layer.showsOn(pageID: page.id)
        }
        guard !layerList.isEmpty else { return own + master }
        // The list's top layer is the foreground: draw bottom layers first, keeping each
        // layer's own arrange order. Ink stays on its canvas above objects (architecture),
        // so this orders objects among themselves and against master objects.
        func depth(_ item: PageItem) -> Int {
            guard let layer = OwlLayerLogic.resolve(tagged: item.raw["layer"]?.stringValue, in: layerList),
                  let index = layerList.firstIndex(where: { $0.id == layer.id }) else { return 0 }
            return index
        }
        return (own + master).enumerated()
            .sorted { depth($0.element) != depth($1.element)
                ? depth($0.element) > depth($1.element) : $0.offset < $1.offset }
            .map(\.element)
    }

    static func opacity(of item: PageItem, notebook: UUID? = nil) -> Double {
        if let notebook {
            return OwlLayerLogic.opacity(tagged: item.raw["layer"]?.stringValue, in: layers(notebook: notebook))
        }
        if let resolved = item.raw["owlExportLayerOpacity"]?.doubleValue { return min(max(resolved, 0), 1) }
        guard let layer = item.raw["layer"]?.stringValue else { return 1 }
        cacheLock.lock()
        if opacityCache == nil {
            opacityCache = UserDefaults.standard.dictionary(forKey: "owlLayerOpacity") as? [String: Double] ?? [:]
        }
        let opacity = opacityCache?[layer]
        cacheLock.unlock()
        guard let opacity else { return 1 }
        return min(max(opacity, 0), 1)
    }

    private static func layerID(of item: PageItem) -> String { item.raw["layer"]?.stringValue ?? "" }

    private static func registry(_ key: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    // MARK: Ink

    /// Stroke key -> layer ID, as stored on the page. Strokes with no entry are base-layer ink
    /// (everything written before per-stroke layers, and imports).
    static func inkLayerMap(of page: NotebookPage) -> [String: String] {
        page.extra["owlInkLayers"]?.objectValue?.compactMapValues(\.stringValue) ?? [:]
    }

    static func strokeKey(_ stroke: PKStroke) -> String {
        OwlLayerLogic.strokeKey(creationDate: stroke.path.creationDate.timeIntervalSinceReferenceDate,
                                randomSeed: stroke.randomSeed)
    }

    static func layer(of stroke: PKStroke, map: [String: String], in layers: [OwlLayer]) -> OwlLayer? {
        OwlLayerLogic.resolve(tagged: map[strokeKey(stroke)], in: layers)
    }

    /// Whether a stroke may be selected/erased/moved: its layer is visible and unlocked.
    static func strokeIsProtected(_ stroke: PKStroke, page: NotebookPage, notebook: UUID) -> Bool {
        OwlLayerLogic.isProtected(tagged: inkLayerMap(of: page)[strokeKey(stroke)],
                                  in: layers(forPage: page, notebook: notebook))
    }

    /// The ink as the canvas shows it: same strokes, same order, same count (so lasso indices
    /// and PencilKit undo keep meaning what they meant), with each stroke's alpha scaled by
    /// its layer — zero when hidden. The document keeps the original ink; only this display
    /// copy is faded, and `reconciled` restores originals on commit.
    static func displayInk(_ ink: PKDrawing, page: NotebookPage, notebook: UUID) -> PKDrawing {
        let layers = layers(forPage: page, notebook: notebook)
        guard layers.contains(where: { !$0.visible || $0.opacity < 1 }) else { return ink }
        let map = inkLayerMap(of: page)
        return PKDrawing(strokes: ink.strokes.map { stroke in
            let alpha = OwlLayerLogic.displayAlpha(original: Double(stroke.ink.color.cgColor.alpha),
                                                   tagged: map[strokeKey(stroke)], in: layers)
            return faded(stroke, to: CGFloat(alpha))
        })
    }

    /// The ink as an export carries it: hidden-layer strokes left out entirely, visible ones
    /// at their layer's opacity.
    static func exportInk(_ ink: PKDrawing, page: NotebookPage, notebook: UUID) -> PKDrawing {
        let layers = layers(forPage: page, notebook: notebook)
        let map = inkLayerMap(of: page)
        let kept = ink.strokes.compactMap { stroke -> PKStroke? in
            let tagged = map[strokeKey(stroke)]
            guard !OwlLayerLogic.isHidden(tagged: tagged, in: layers) else { return nil }
            let alpha = OwlLayerLogic.displayAlpha(original: Double(stroke.ink.color.cgColor.alpha),
                                                   tagged: tagged, in: layers)
            return faded(stroke, to: CGFloat(alpha))
        }
        return kept.count == ink.strokes.count && layers.allSatisfy({ $0.opacity >= 1 }) ? ink : PKDrawing(strokes: kept)
    }

    /// A page as an export/thumbnail draws it: displayed objects (master included, exclusions
    /// honoured) minus hidden-layer ones. Opacity is applied by the renderer via
    /// `PageItemRenderer` reading the same registries; hidden is filtered here so no export
    /// path can leak it.
    static func exportPage(_ page: NotebookPage, allPages: [NotebookPage], notebook: UUID) -> NotebookPage {
        var page = page
        // E05: detached pages export by their own definitions; the
        // notebook definitions only supply master sources.
        let layers = layers(forPage: page, notebook: notebook)
        page.items = displayedItems(of: page, masterItems: masterItems(in: allPages, notebook: notebook), notebook: notebook)
            .filter { !OwlLayerLogic.isHidden(tagged: $0.raw["layer"]?.stringValue, in: layers) }
            .map { item in
                // Write the resolved layer in, so renderers that only see the object
                // (opacity registries) treat untagged base content correctly.
                var item = item
                if let layer = OwlLayerLogic.resolve(tagged: item.raw["layer"]?.stringValue, in: layers) {
                    item.raw["layer"] = .string(layer.id.uuidString)
                    // Carry the actual page opacity only in the export copy.
                    // Ratios lose information at zero or when this page is brighter.
                    item.raw["owlExportLayerOpacity"] = .number(layer.opacity)
                }
                return item
            }
        return page
    }

    /// A canvas commit, made safe: protected (hidden/locked) strokes the canvas erased,
    /// moved or restyled are restored exactly as they were; every other stroke gets its
    /// original alpha back (the canvas held a layer-faded display copy); strokes that are
    /// new to the page are tagged with the current layer. Returns the ink to store and the
    /// page's updated stroke->layer map.
    static func reconciled(before: PKDrawing, incoming: PKDrawing, page: NotebookPage, notebook: UUID,
                           onlyCurrentLayer: Bool = false, assignedLayerID: UUID? = nil)
        -> (ink: PKDrawing, map: [String: String]) {
        let layers = layers(forPage: page, notebook: notebook)
        let active = currentID(notebook: notebook, layers: layers, page: page)
        var map = inkLayerMap(of: page)
        guard let target = OwlLayerLogic.inkTarget(assignedLayerID: assignedLayerID, currentID: active, in: layers) else {
            return (before, map)
        }
        let beforeStrokes = before.strokes
        var beforeByKey: [String: [PKStroke]] = [:]
        for stroke in beforeStrokes { beforeByKey[strokeKey(stroke), default: []].append(stroke) }
        // 仅当前层橡皮 (C06): with it on, every stroke not on the current
        // layer is protected exactly like a hidden/locked one, so the
        // eraser can only ever take current-layer ink.
        let restriction = onlyCurrentLayer ? active : nil
        let protectedKeys = Set(beforeStrokes.compactMap { stroke -> String? in
            let tagged = map[strokeKey(stroke)]
            return OwlLayerLogic.mayErase(tagged: tagged, in: layers, restrictedTo: restriction)
                ? nil : strokeKey(stroke)
        })
        // Incoming strokes in order; protected ones are swapped back for their originals.
        var queues = beforeByKey
        var result: [PKStroke] = []
        var incomingKeys: [String] = []
        for stroke in incoming.strokes {
            let key = strokeKey(stroke)
            incomingKeys.append(key)
            var original: PKStroke?
            if var queue = queues[key], !queue.isEmpty {
                original = queue.removeFirst()
                queues[key] = queue
            }
            if protectedKeys.contains(key), let original {
                result.append(original)
            } else if let original {
                result.append(faded(stroke, to: original.ink.color.cgColor.alpha))
            } else {
                result.append(stroke)
                if map[key] == nil { map[key] = target.id.uuidString }
            }
        }
        // Protected strokes the canvas dropped go back where they were.
        let order = OwlLayerLogic.reconciledKeys(before: beforeStrokes.map(strokeKey),
                                                 incoming: incomingKeys, protected: protectedKeys)
        if order.count != result.count {
            var restored: [PKStroke] = []
            var pool = result
            var owed = queues
            for key in order {
                if let index = pool.firstIndex(where: { strokeKey($0) == key }) {
                    restored.append(pool.remove(at: index))
                } else if var queue = owed[key], !queue.isEmpty {
                    restored.append(queue.removeFirst())
                    owed[key] = queue
                }
            }
            result = restored + pool
        }
        return (PKDrawing(strokes: result), map)
    }

    /// Tags strokes arriving on a page (lasso move/copy, paste, shape, highlight) that have
    /// no layer yet: a stroke known on another page keeps its layer, a genuinely new one
    /// lands on the current layer. Returns the updated map, or nil when nothing changed.
    static func taggingArrivals(_ ink: PKDrawing, previous: PKDrawing, page: NotebookPage, allPages: [NotebookPage], notebook: UUID,
                                copiedFrom: [String: String] = [:]) -> [String: String]? {
        let map = inkLayerMap(of: page)
        // A legacy untagged stroke already on the page belongs to the base
        // layer. Clearing or transforming other content must not retag it.
        var keys = Set(ink.strokes.lazy.map(strokeKey).filter { map[$0] == nil })
        if !keys.isEmpty { keys.subtract(previous.strokes.lazy.map(strokeKey)) }
        guard !keys.isEmpty else { return nil }
        let active = currentID(notebook: notebook, layers: layers(forPage: page, notebook: notebook), page: page)
        return OwlLayerLogic.arrivalLayers(keys: keys, sources: copiedFrom, existing: map,
                                           otherMaps: allPages.lazy.map { inkLayerMap(of: $0) },
                                           current: active.uuidString)
    }

    /// The stroke at another alpha, as a stroke PencilKit has not met (it keeps the picture of
    /// a known stroke whose ink alone changed). Unchanged alpha returns the stroke itself.
    static func faded(_ stroke: PKStroke, to alpha: CGFloat) -> PKStroke {
        guard abs(stroke.ink.color.cgColor.alpha - alpha) > 0.0001,
              let color = stroke.ink.color.cgColor.copy(alpha: min(max(alpha, 0), 1)) else { return stroke }
        var copy = PKStroke(ink: PKInk(stroke.ink.inkType, color: UIColor(cgColor: color)),
                            path: stroke.path, transform: stroke.transform, mask: stroke.mask,
                            randomSeed: stroke.randomSeed)
        #if OWL_SDK27
        if #available(iOS 27.0, *) {
            copy.renderGroupID = stroke.renderGroupID
            copy.renderState = stroke.renderState
        }
        #endif
        return copy
    }
}

/// 图层面板与迷你窗共用选择规则。隐藏层只要未锁就可选可写，锁住当前层立即切换。
struct OwlLayersPanel: View {
    @ObservedObject var session: EditorSession
    @Binding var isPresented: Bool
    @State private var layers: [OwlLayer] = []
    @State private var search = ""
    @State private var managing = false
    @State private var backgroundOpacity = 1.0
    @State private var currentID: UUID?
    @State private var renaming: OwlLayer?
    @State private var draft = ""
    @State private var masterMode = false
    @State private var copyingLayer: OwlLayer?
    @State private var copyTargets: Set<UUID> = []
    @State private var copyStatus: String?
    @State private var deletingLayer: OwlLayer?
    @State private var applicableLayer: OwlLayer?
    @State private var applicableTargets: Set<UUID> = []
    @State private var pageIndependent = false
    @State private var confirmingJoin = false
    @State private var confirmingMaster: OwlLayer?
    @State private var convertingMaster: OwlLayer?
    @State private var removing = false
    @State private var loadedPageID: UUID?
    @State private var gate = TrayHoldGate()
    @Environment(\.panelClose) private var panelClose

    private var visibleLayers: [OwlLayer] { layers.filter { (!masterMode || $0.isMaster) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) } }
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 64
    private var listHeight: CGFloat {
        min(CGFloat(max(1, visibleLayers.count)) * (max(64, rowHeight) + 6), 340)
    }

    private func closeLayersPanel() {
        isPresented = false
    }

    private func pinMiniWindow() {
        let show = { [session] in
            withAnimation(Motion.quick) { session.znLayersMiniPinned = true }
        }
        if let panelClose { panelClose(then: show) }
        else { closeLayersPanel(); show() }
    }

    var body: some View {
        PanelChrome(fill: Color.board, done: closeLayersPanel, showsDefaultPinFooter: false) {
            HStack(spacing: Space.x2) {
                Text(masterMode ? "母版图层" : "图层")
                Spacer(minLength: 4)
                Button {
                    managing = false
                    masterMode.toggle()
                } label: {
                    Text(masterMode ? "返回页面层" : "母版层")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.onPrimaryCloth.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("editor.layers.master")
                .accessibilityHint(Text("主图层上的对象在每一页显示"))
            }
        } content: {
            VStack(spacing: 0) {
                // ZoomNotes p.93 标准工具行：左 (+ | ≡) · 右 (管理)
                HStack(spacing: Space.x2) {
                    Button(action: addLayer) {
                        Image(systemName: "plus")
                            .font(.body.weight(.semibold))
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(masterMode ? "添加主图层" : "添加图层"))
                    .accessibilityIdentifier("editor.layers.add")

                    Menu {
                        Button {
                            if pageIndependent {
                                confirmingJoin = true
                            } else {
                                setIndependent(true)
                            }
                        } label: {
                            Label(
                                pageIndependent ? "本页独立层（点击恢复全本共用）" : "切换为本页独立图层",
                                systemImage: pageIndependent ? "checkmark.square.fill" : "square"
                            )
                        }
                        .disabled(session.document.isReadOnly || removing)

                        Divider()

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
                            .font(.body.weight(.medium))
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text("图层选项"))
                    .accessibilityIdentifier("editor.layers.optionsMenu")

                    if pageIndependent {
                        Text("本页独立")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.well, in: Capsule())
                    }

                    Spacer(minLength: 4)

                    Button(managing ? "完成排序" : "管理") { managing.toggle() }
                        .font(.subheadline.weight(managing ? .semibold : .regular))
                        .foregroundStyle(managing ? Color.accentColor : Color.ink)
                        .padding(.horizontal, 8)
                        .frame(minWidth: 44, minHeight: 38)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                        .disabled(masterMode || !search.isEmpty)
                        .accessibilityIdentifier("editor.layers.manage")
                        .accessibilityHint(Text("拖动排序图层"))
                }
                .frame(height: 40)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.top, 4)

                // 常驻紧凑搜索框
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.footnote)
                        .foregroundStyle(Color.textSecondary)
                    TextField("搜索图层", text: $search)
                        .font(.subheadline)
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color.textSecondary)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .fixedSize(horizontal: false, vertical: true)

                if let current = layers.first(where: { $0.id == currentID }) {
                    if current.isMaster {
                        let affected = session.document.pages.filter { !$0.isBoard && current.showsOn(pageID: $0.id) }.count
                        Text("母版「\(current.name)」生效于 \(affected) 页")
                            .font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.bottom, 4)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !OwlLayerLogic.isWritable(current) {
                        Text("当前层「\(current.name)」已锁定禁写")
                            .font(.caption2.weight(.semibold)).foregroundStyle(Color.tomato)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.bottom, 4)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !current.visible {
                        Text("当前层「\(current.name)」已隐藏（允许继续正常写入）")
                            .font(.caption2).foregroundStyle(Color.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.bottom, 4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Divider()

                Text(masterMode ? "母版层" : "页面图层")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .fixedSize(horizontal: false, vertical: true)
                List {
                        ForEach(visibleLayers) { layer in
                            layerRow(layer)
                                .frame(height: max(64, rowHeight))
                                .listRowBackground(Color.board)
                                .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 10))
                        }
                        .onMove { from, to in
                            guard search.isEmpty, !masterMode else { return }
                            guard !from.contains(0), to > 0 else {
                                copyStatus = "基础层固定在首位，确保旧内容归属稳定。"
                                return
                            }
                            layers.move(fromOffsets: from, toOffset: to)
                            persist()
                        }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(managing && search.isEmpty && !masterMode ? .active : .inactive))
                .frame(minHeight: min(listHeight, 70), idealHeight: listHeight, maxHeight: listHeight)

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("页面背景不透明度")
                            .accessibilityIdentifier("editor.layers.background.title")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.textSecondary)
                        Spacer()
                        Text(backgroundOpacity.formatted(.percent.precision(.fractionLength(0))))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.textSecondary)
                    }
                    OwlOpacitySlider(value: $backgroundOpacity, height: 22) { opacity in
                        OwlLayers.setBackgroundOpacity(opacity, notebook: session.document.id)
                    }
                    .accessibilityLabel(Text("背景不透明度"))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .fixedSize(horizontal: false, vertical: true)

                if let copyStatus {
                    Text(copyStatus).font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.bottom, 6)
                }

                Divider()
                HStack(spacing: 0) {
                    Button(action: pinMiniWindow) {
                        Label("钉住迷你窗", systemImage: "pin.fill")
                            .labelStyle(.titleAndIcon)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 12)
                            .frame(minHeight: OwlChromeMetrics.hit)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("panel.pin")

                    Spacer(minLength: 0)

                    HStack(spacing: 4) {
                        Text("拖动")
                            .font(.caption2)
                            .foregroundStyle(Color.textSecondary)
                        Image(systemName: "line.3.horizontal")
                            .font(.caption2)
                            .foregroundStyle(Color.textSecondary)
                    }
                    .padding(.horizontal, 12)
                    .frame(minWidth: 64, minHeight: OwlChromeMetrics.hit)
                    .contentShape(Rectangle())
                    .modifier(PanelDragSurface())
                }
                .background(Color.well.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 328)
        }
        .disabled(removing)
        .legacyOnChange(of: session.shownPage?.id) { _, _ in reloadLayers() }
        .onReceive(NotificationCenter.default.publisher(for: .owlLayersDidChange)) { note in
            if note.object as? UUID == session.document.id { reloadLayers() }
        }
        .notice("恢复共用图层？", isPresented: $confirmingJoin) {
            OwlAction("恢复共用图层") { setIndependent(false) }
            OwlAction("取消", role: .cancel) {}
            OwlMessage("编号相同的图层将采用全本设置。本页独有的图层会加入共用列表，内容仍留在本页。")
        }
        .notice("更改母版范围？", isPresented: Binding(
            get: { convertingMaster != nil }, set: { if !$0 { convertingMaster = nil } })) {
            if let layer = convertingMaster {
                OwlAction(layer.isMaster ? "改为普通图层" : "设为母版") { toggleMaster(layer) }
                OwlAction("取消", role: .cancel) {}
                let count = session.document.pages.filter { !$0.isBoard && layer.showsOn(pageID: $0.id) }.count
                OwlMessage(layer.isMaster
                     ? "将从 \(count) 页撤下「\(layer.name)」的共享显示，原件留在来源页。"
                     : "「\(layer.name)」在共用层里的对象会显示在 \(count) 页。独立页的原有对象和笔迹仍留在各自页面。")
            }
        }
        .notice("编辑母版？", isPresented: Binding(
            get: { confirmingMaster != nil }, set: { if !$0 { confirmingMaster = nil } })) {
            if let layer = confirmingMaster {
                OwlAction("进入母版编辑") { activate(layer) }
                OwlAction("取消", role: .cancel) {}
                let count = session.document.pages.filter { !$0.isBoard && layer.showsOn(pageID: $0.id) }.count
                OwlMessage("「\(layer.name)」影响 \(count) 页。请在对象来源页编辑，切换普通层退出。母版仅支持对象。")
            }
        }
        .onAppear {
            // The panel is reached from a popover and from a sheet; whichever
            // door, it opens clean. Leftover manage mode, a rename alert or a
            // copy sheet from last time must not greet (or block) this visit.
            managing = false
            renaming = nil
            copyingLayer = nil
            reloadLayers()
            backgroundOpacity = OwlLayers.backgroundOpacity(notebook: session.document.id)
        }
        .onDisappear {
            managing = false
            renaming = nil
            copyingLayer = nil
        }
        .notice("图层名称", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            OwlField("名称", text: $draft)
            OwlAction("取消", role: .cancel) { renaming = nil }
            OwlAction("保存") {
                if let renaming, let index = layers.firstIndex(where: { $0.id == renaming.id }) {
                    let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty {
                        layers[index].name = name
                        persist()
                    }
                }
                renaming = nil
            }
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .sheet(item: $copyingLayer) { layer in
            copySheet(layer)
                .presentationBackground(Color.board)
                .presentationCompactAdaptation(.popover)
        }
        .sheet(item: $applicableLayer) { layer in
            applicableSheet(layer)
                .presentationBackground(Color.board)
                .presentationCompactAdaptation(.popover)
        }
        .notice("删除图层「\(deletingLayer?.name ?? "")」？",
                            isPresented: Binding(get: { deletingLayer != nil },
                                                 set: { if !$0 { deletingLayer = nil } })) {
            if let deletingLayer {
                OwlAction("保留内容，移到其他图层") { remove(deletingLayer, keepingContent: true) }
                OwlAction("连同内容一起删除", role: .destructive) { remove(deletingLayer, keepingContent: false) }
                OwlAction("取消", role: .cancel) { self.deletingLayer = nil }
            }
            OwlMessage(deletingLayer?.isMaster == true ? "将影响整本笔记的母版及其来源对象。保留内容会移到普通层，可撤销。"
                 : pageIndependent ? "只影响本页。保留内容会移到本页的普通层，可撤销。"
                 : "影响共用图层的所有页面，独立页面不变。保留内容会移到普通层，可撤销。")
        }
    }

    /// Pick the pages a layer's objects are copied to. Copies are page-local snapshots:
    /// later edits to the source layer don't change them.
    private func copySheet(_ layer: OwlLayer) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消") { copyingLayer = nil }
                    .frame(minWidth: 44, minHeight: 44)
                Spacer()
                Text("复制「\(layer.name)」到选定页").font(.headline).foregroundStyle(Color.ink)
                    .lineLimit(1)
                Spacer()
                Button("复制") { copy(layer) }
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(copyTargets.isEmpty)
                    .accessibilityIdentifier("editor.layers.copy.confirm")
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            Divider()
            HStack(spacing: Space.x3) {
                Button("全选") { copyTargets = Set(session.document.pages.map(\.id)) }
                Button("全不选") { copyTargets = [] }
                Spacer()
                Text("已选 \(copyTargets.count) 页").font(.caption).foregroundStyle(Color.textSecondary)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
            .padding(.horizontal, 16)
            Divider()
            List(Array(session.document.pages.enumerated()), id: \.element.id) { index, page in
                Button {
                    if copyTargets.remove(page.id) == nil { copyTargets.insert(page.id) }
                } label: {
                    HStack(spacing: Space.x3) {
                        Image(systemName: copyTargets.contains(page.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(Color.accentColor)
                        Text("第 \(index + 1) 页").foregroundStyle(Color.ink)
                        if index == session.currentPage {
                            Text("当前页").font(.caption2.weight(.semibold)).foregroundStyle(Color.textSecondary)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.well, in: Capsule())
                        }
                        Spacer()
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.board)
                .accessibilityAddTraits(copyTargets.contains(page.id) ? .isSelected : [])
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            Text(layer.isMaster ? "母版副本放到所选页的基础层，可单独编辑。基础层必须可见并解锁。"
                                : "仅复制本页此层的对象，不含墨迹。目标页需有相同编号的可写图层。")
                .font(.caption).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(idealWidth: 370, maxWidth: 400, idealHeight: 560, maxHeight: 640)
        .background(Color.board)
    }

    /// Pick the pages a master layer applies to (empty selection = all).
    private func applicableSheet(_ layer: OwlLayer) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消") { applicableLayer = nil }
                    .frame(minWidth: 44, minHeight: 44)
                Spacer()
                Text("「\(layer.name)」适用页").font(.headline).foregroundStyle(Color.ink)
                Spacer()
                Button("保存") {
                    if let index = layers.firstIndex(where: { $0.id == layer.id }) {
                        layers[index].applicablePageIDs = Array(applicableTargets)
                        persist()
                        let affected = session.document.pages
                            .filter { !$0.isBoard && layers[index].showsOn(pageID: $0.id) }.count
                        copyStatus = "母版「\(layer.name)」现在影响 \(affected) 页。"
                    }
                    applicableLayer = nil
                }
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            Divider()
            HStack(spacing: Space.x3) {
                Button("全部页") { applicableTargets = [] }
                Button("只选当前页") {
                    if session.document.pages.indices.contains(session.currentPage) {
                        applicableTargets = [session.document.pages[session.currentPage].id]
                    }
                }
                Spacer()
                Text(applicableTargets.isEmpty ? "适用全部页" : "已选 \(applicableTargets.count) 页")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
            .padding(.horizontal, 16)
            Divider()
            List(Array(session.document.pages.enumerated()), id: \.element.id) { index, page in
                Button {
                    if applicableTargets.remove(page.id) == nil {
                        applicableTargets.insert(page.id)
                    }
                } label: {
                    HStack(spacing: Space.x3) {
                        Image(systemName: applicableTargets.contains(page.id)
                              ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(Color.accentColor)
                        Text("第 \(index + 1) 页").foregroundStyle(Color.ink)
                        if layer.excludedPageIDs.contains(page.id) {
                            Text("已排除").font(.caption2).foregroundStyle(Color.red)
                        }
                        Spacer()
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.board)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            Text("不选任何页 = 适用全部页；排除页优先于适用页。")
                .font(.caption).foregroundStyle(Color.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(idealWidth: 370, maxWidth: 400, idealHeight: 520, maxHeight: 620)
        .background(Color.board)
    }

    private func copy(_ layer: OwlLayer) {
        guard let pageID = loadedPageID else { return }
        let copied = session.document.copyLayerItems(layer, from: pageID, to: Array(copyTargets))
        copyStatus = copied == 0 ? "未复制。请检查本页是否有对象，以及所有目标页是否有可写的对应图层。"
            : "已把「\(layer.name)」的 \(copied) 个对象复制到 \(copyTargets.count) 页，可撤销。"
        copyingLayer = nil
        session.canvas?.refreshItemViews()
    }

    /// Two compact lines a layer, so three or four fit a screen: name,
    /// current, eye and lock on the first; the opacity slider on the second.
    /// Master, copy, rename and delete live in the row's … menu. Every
    /// button is `.plain`: a default-styled button in a List row lets the
    /// row (and edit mode) swallow its tap.
    private func layerRow(_ layer: OwlLayer) -> some View {
        let isCurrent = layer.id == currentID
        let index = layers.firstIndex(where: { $0.id == layer.id }) ?? 0
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Button {
                    // Spec E05: tapping the layer name makes it current.
                    choose(layer)
                } label: {
                    Text(layer.name)
                        .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .overlay(RoundedRectangle(cornerRadius: 4)
                            .stroke(isCurrent ? Color.accentColor : Color.hairline, lineWidth: isCurrent ? 1.2 : 0.7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("图层 \(layer.name)，点按设为当前层"))
                .contextMenu {
                    Button("重命名…") { draft = layer.name; renaming = layer }
                    if isCurrent && !layer.isMaster {
                        Button("在本页复制当前层") { session.owlDuplicateCurrentLayer() }
                        Button("合并本页未锁定的普通层内容") { session.owlFlattenUnlockedLayers() }
                    }
                }
                if index == 0 { badge("基础", accent: false) }
                if layer.isMaster { badge("主图层", accent: true) }
                Spacer(minLength: 0)
                if isCurrent {
                    Label("当前", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                        .labelStyle(.titleAndIcon)
                } else {
                    Button("设为当前") {
                        choose(layer)
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                    .frame(minHeight: 30).contentShape(Rectangle())
                    .disabled(layer.locked)
                    .opacity(layer.locked ? 0.35 : 1)
                    .accessibilityHint(Text(layer.locked ? "先解锁才能设为当前层" : "新对象落到这一层"))
                }
                Button { toggleVisible(layer) } label: {
                    Image(systemName: layer.visible ? "eye" : "eye.slash")
                        .foregroundStyle(layer.visible ? Color.ink : Color.textSecondary)
                        .frame(width: 32, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(layer.visible ? "隐藏图层 \(layer.name)" : "显示图层 \(layer.name)"))
                Button { toggleLocked(layer) } label: {
                    Image(systemName: layer.locked ? "lock.fill" : "lock.open")
                        .foregroundStyle(layer.locked ? Color.accentColor : Color.textSecondary)
                        .frame(width: 32, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(layer.locked ? "解锁图层 \(layer.name)" : "锁定图层 \(layer.name)"))
                .accessibilityHint(Text(isCurrent && !layer.locked
                    ? "锁定后自动切到首个未锁定的普通图层"
                    : "锁定后这一层的墨迹和对象不能选、不能改"))
                Menu {
                    if session.selection != nil || session.inkSelectionCount > 0 || session.lassoObjectCount > 0 {
                        Button { session.setSelectedLayer(layer.id) } label: {
                            Label("把选中内容放此层", systemImage: "square.3.layers.3d")
                        }
                        .disabled(layer.locked)
                    }
                    if layer.isMaster {
                        Button {
                            applicableTargets = Set(layer.applicablePageIDs)
                            applicableLayer = layer
                        } label: {
                            Label("母版适用页…（\(layer.applicablePageIDs.isEmpty ? "全部页" : "\(layer.applicablePageIDs.count) 页")）",
                                  systemImage: "rectangle.stack")
                        }
                        Button { toggleMasterExclusion(layer) } label: {
                            let pageID = session.document.pages.indices.contains(session.currentPage)
                                ? session.document.pages[session.currentPage].id : nil
                            Label(pageID.map { layer.excludedPageIDs.contains($0) } == true
                                  ? "在本页显示主图层" : "在本页隐藏主图层",
                                  systemImage: "eye.slash")
                        }
                    }
                    Button { convertingMaster = layer } label: {
                        Label(layer.isMaster ? "取消主图层" : "设为主图层",
                              systemImage: layer.isMaster ? "checkmark.circle.fill" : "square.3.layers.3d")
                    }
                    .disabled(index == 0 || pageIndependent)
                    Button {
                        copyTargets = []
                        copyStatus = nil
                        copyingLayer = layer
                    } label: {
                        Label("复制到选定页…", systemImage: "doc.on.doc")
                    }
                    Button {
                        draft = layer.name
                        renaming = layer
                    } label: {
                        Label("重命名…", systemImage: "pencil")
                    }
                    Divider()
                    Button(role: .destructive) { deletingLayer = layer } label: {
                        Label("删除图层", systemImage: "trash")
                    }
                    .disabled(!layers.contains(where: { $0.id != layer.id && !$0.isMaster }))
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Color.textSecondary)
                        .frame(width: 32, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("图层 \(layer.name) 的更多操作"))
                .accessibilityIdentifier("editor.layers.row.menu")
            }
            HStack(spacing: Space.x2) {
                Text("不透明度").font(.caption2).foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("editor.layers.opacity.title")
                    .frame(width: 44, alignment: .leading)
                OwlOpacitySlider(value: opacityBinding(layer), height: 24) { _ in persist() }
                    .accessibilityLabel(Text("图层 \(layer.name) 不透明度"))
                Text(layer.opacity.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption.monospacedDigit()).foregroundStyle(Color.textSecondary)
                    .frame(width: 38, alignment: .trailing)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

    private func badge(_ text: String, accent: Bool) -> some View {
        Text(text).font(.caption2.weight(.semibold))
            .foregroundStyle(accent ? Color.accentColor : Color.textSecondary)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Color.well, in: Capsule())
    }

    private func opacityBinding(_ layer: OwlLayer) -> Binding<Double> {
        Binding(get: { layers.first(where: { $0.id == layer.id })?.opacity ?? 1 },
                set: { opacity in
                    guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
                    layers[index].opacity = opacity
                })
    }

    private func addLayer() {
        if masterMode {
            var counter = layers.filter(\.isMaster).count + 1
            while layers.contains(where: { $0.name == "主图层 \(counter)" }) { counter += 1 }
            let layer = OwlLayer(name: "主图层 \(counter)", isMaster: true)
            var shared = OwlLayers.layers(notebook: session.document.id)
            shared.insert(layer, at: min(1, shared.count))
            session.document.editLayerDefinitions(shared, localPage: nil)
            reloadLayers()
            choose(layer)
            return
        }
        var counter = layers.count + 1
        while layers.contains(where: { $0.name == "\(counter)" }) { counter += 1 }
        let layer = OwlLayer(name: "\(counter)")
        layers.insert(layer, at: min(1, layers.count))
        persist()
        // New layer becomes current at once, so the next stroke/object lands on it.
        choose(layer)
    }

    private func toggleMasterExclusion(_ layer: OwlLayer) {
        guard session.document.pages.indices.contains(session.currentPage),
              let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        let pageID = session.document.pages[session.currentPage].id
        if let at = layers[index].excludedPageIDs.firstIndex(of: pageID) {
            layers[index].excludedPageIDs.remove(at: at)
        } else {
            layers[index].excludedPageIDs.append(pageID)
        }
        persist()
    }

    private func toggleMaster(_ layer: OwlLayer) {
        guard !pageIndependent, let index = layers.firstIndex(of: layer), index > 0 else { return }
        layers[index].isMaster.toggle()
        persist()
    }

    private func toggleVisible(_ layer: OwlLayer) {
        guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        layers[index].visible.toggle()
        persist()
    }

    private func toggleLocked(_ layer: OwlLayer) {
        guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        let wasCurrent = currentID == layer.id
        layers[index].locked.toggle()
        persist()
        if wasCurrent, !layer.locked, let page = session.shownPage {
            OwlLayers.moveOffLockedLayer(on: page, notebook: session.document.id)
            reloadLayers()
        }
    }

    private func reloadLayers() {
        guard let page = session.shownPage else { return }
        loadedPageID = page.id
        pageIndependent = OwlLayers.pageLayers(of: page) != nil
        layers = OwlLayers.definitions(for: page, notebook: session.document.id)
        currentID = OwlLayers.currentID(notebook: session.document.id, layers: layers, page: page)
    }

    private func setIndependent(_ on: Bool) {
        guard let page = session.shownPage, page.id == loadedPageID else { reloadLayers(); return }
        session.document.setIndependentLayers(on, pageID: page.id)
        reloadLayers()
        copyStatus = pageIndependent ? "本页使用独立图层。" : "本页使用共用图层。"
    }

    private func choose(_ layer: OwlLayer) {
        guard !layer.locked else { copyStatus = "请先解锁图层才能设为当前书写层"; return }
        if layer.isMaster { confirmingMaster = layer } else { activate(layer) }
    }

    private func activate(_ layer: OwlLayer) {
        guard let page = session.shownPage, page.id == loadedPageID, layers.contains(layer),
              !layer.isMaster || (!page.isBoard && layer.showsOn(pageID: page.id)) else {
            copyStatus = "当前页不适用这个母版，请先调整适用范围"
            return
        }
        currentID = layer.id
        OwlLayers.setCurrent(layer.id, notebook: session.document.id, page: page, editMaster: layer.isMaster)
        copyStatus = nil
    }

    private func remove(_ layer: OwlLayer, keepingContent: Bool) {
        deletingLayer = nil
        guard !removing, session.shownPage?.id == loadedPageID, let loadedPageID else { return }
        let local = pageIndependent && !layer.isMaster ? loadedPageID : nil
        removing = true
        session.document.perform {
            let done = await session.document.removeLayer(layer, localPage: local, keepContent: keepingContent)
            removing = false
            reloadLayers()
            copyStatus = done ? "已删除「\(layer.name)」，可撤销。" : "未删除。请检查页面、图层及笔迹是否可用。"
        }
    }

    private func persist() {
        guard let page = session.shownPage, page.id == loadedPageID, !session.document.isReadOnly
        else { reloadLayers(); return }
        if pageIndependent {
            var shared = OwlLayers.layers(notebook: session.document.id)
            // A master edit updates the shared definition, never a local
            // shadow of its applicability or protection.
            for (i, original) in shared.enumerated() where original.isMaster {
                if let edited = layers.first(where: { $0.id == original.id }), edited != original {
                    shared[i] = edited
                    session.document.editLayerDefinitions(shared, localPage: nil)
                    return
                }
            }
        }
        session.document.editLayerDefinitions(layers, localPage: pageIndependent ? page.id : nil)
        session.canvas?.refreshItemViews()
    }
}

/// An opacity slider over a checkerboard, as ZoomNotes draws it: the colour washes out to the board.
struct OwlOpacitySlider: View {
    @Binding var value: Double
    var height: CGFloat = 36
    var settled: (Double) -> Void = { _ in }

    var body: some View {
        ZStack {
            Checkerboard()
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .frame(height: max(12, height - 10))
                .accessibilityHidden(true)
            Slider(value: $value, in: 0...1) { editing in
                if !editing { settled(value) }
            }
            .tint(Color.accentColor)
        }
        .frame(height: height)
        .accessibilityValue(Text(value.formatted(.percent.precision(.fractionLength(0)))))
    }

    private struct Checkerboard: View {
        var body: some View {
            Canvas { context, size in
                let cell: CGFloat = 9
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.board))
                var dark = Path()
                var row = 0
                while CGFloat(row) * cell < size.height {
                    var column = row % 2
                    while CGFloat(column) * cell < size.width {
                        dark.addRect(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
                        column += 2
                    }
                    row += 1
                }
                context.fill(dark, with: .color(Color.ink.opacity(0.18)))
                // The wash: solid at the right (opaque), clear at the left.
                let wash = Gradient(colors: [Color.accentColor.opacity(0), Color.accentColor.opacity(0.55)])
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .linearGradient(wash, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
            }
        }
    }
}

// MARK: - Recording marker （录音标志）

extension PageLink {
    var owlRecordingLink: Bool {
        if case .web(let url) = destination { return url.host == "owl-recording.invalid" }
        return false
    }

    var owlRecordingID: UUID? {
        guard owlRecordingLink, case .web(let url) = destination else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    static func owlRecording(id: UUID, label: String) -> PageLink {
        PageLink(.web(URL(string: "https://owl-recording.invalid/\(id.uuidString)")!), label: label)
    }
}

/// Floating playback bar for a recording marker: play/pause, progress
/// slider to drag, close.
struct RecordingPlaybackBar: View {
    @ObservedObject var recorder: NotebookRecorder
    /// Standing on a side edge: the same controls in a column.
    var vertical = false
    @State private var scrubbing: Double?
    @State private var gate = TrayHoldGate()

    var body: some View {
        if let id = recorder.playingID,
           let recording = recorder.recordings.first(where: { $0.id == id }) {
            (vertical ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))) {
                Button {
                    guard !gate.tapSuppressed else { return }
                    if recorder.isPaused { recorder.resume() } else { recorder.pause() }
                } label: {
                    Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .trayHold(gate: gate) {}
                VStack(alignment: .leading, spacing: 2) {
                    Text(recording.name).font(.caption.weight(.semibold)).lineLimit(1)
                    Slider(value: Binding(
                        get: { scrubbing ?? recorder.currentTime },
                        set: { scrubbing = $0 }),
                        in: 0...max(recording.duration, 1)) { editing in
                        if !editing, let scrubbing {
                            recorder.seek(to: scrubbing)
                            self.scrubbing = nil
                        }
                    }
                }
                Text("\(clock(scrubbing ?? recorder.currentTime)) / \(clock(recording.duration))")
                    .font(.caption.monospacedDigit())
                Button { if !gate.tapSuppressed { recorder.stopPlayback() } } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .trayHold(gate: gate) {}
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(width: vertical ? 190 : nil)
            .frame(maxWidth: vertical ? nil : 520)
            .board(in: RoundedRectangle.bar)
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - ZoomNotes-style tool strip & page rail

/// The slim page rail down the left edge: view back/forward, bookmarks, previous/next page,
/// page count, add page — like ZoomNotes' side strip.
struct ZoomPageRail: View {
    @ObservedObject var session: EditorSession
    /// Standing on a side edge (the default, flush left); on the top
    /// or bottom edge the same buttons stand in a row.
    var vertical = true
    var onPageSettings: (() -> Void)?
    @State private var showingBookmarks = false
    @State private var gate = TrayHoldGate()

    private var rule: some View {
        Rectangle().fill(Color.hairline)
            .frame(width: vertical ? 22 : 1, height: vertical ? 1 : 22)
            .padding(vertical ? .vertical : .horizontal, 2)
            .accessibilityHidden(true)
    }

    var body: some View {
        (vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))) {
            railButton("视角回退", symbol: "arrow.uturn.backward") { session.viewBack() }
                .disabled(!session.viewHistory.canBack)
                .opacity(session.viewHistory.canBack ? 1 : 0.35)
                .accessibilityIdentifier("editor.view.back")
            railButton("视角前进", symbol: "arrow.uturn.forward") { session.viewForward() }
                .disabled(!session.viewHistory.canForward)
                .opacity(session.viewHistory.canForward ? 1 : 0.35)
                .accessibilityIdentifier("editor.view.forward")
            railButton("视图书签", symbol: "bookmark") { showingBookmarks = true }
                .dockedPopover(isPresented: $showingBookmarks, arrowEdge: vertical ? .leading : .top) {
                    OwlViewBookmarksPanel(session: session)
                        .presentationBackground(Color.board)
                        .presentationCompactAdaptation(.popover)
                }
                .accessibilityIdentifier("editor.bookmarks.open")
            rule
            railButton("上一页", symbol: "doc.badge.arrow.up") {
                session.go(to: max(session.currentPage - 1, 0))
            }
            Text("\(session.currentPage + 1)/\(session.document.pages.count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Color.textSecondary)
            railButton("新增页面", symbol: "doc.badge.plus") { session.addPage(after: session.currentPage) }
            railButton("下一页", symbol: "doc.badge.arrow.down") {
                session.go(to: min(session.currentPage + 1, session.document.pages.count - 1))
            }
            if let onPageSettings {
                Rectangle().fill(Color.hairline).frame(width: 22, height: 1).padding(.vertical, 2)
                    .accessibilityHidden(true)
                railButton("页面设置", symbol: "slider.horizontal.3") { onPageSettings() }
                    .accessibilityIdentifier("editor.page.settings")
            }
        }
        .padding(.vertical, vertical ? 6 : 3).padding(.horizontal, vertical ? 3 : 6)
        .board(in: RoundedRectangle.plate)
        .accessibilityHint(Text("长按拖动可吸附到任意一边"))
    }

    private func railButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button { if !gate.tapSuppressed { action() } } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(Color.ink)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .trayHold(gate: gate) {}
        .accessibilityLabel(Text(title))
    }
}
