import SwiftUI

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
            if defaults.bool(forKey: identitiesKey) {
                collections = saved
            } else {
                // Older builds copied shelf IDs into each collection. Choosing a saved pen could then
                // use the shelf's *current* appearance instead of the appearance saved in the collection.
                collections = saved.map { collection in
                    var updated = collection
                    updated.pens = collection.pens.map {
                        var copy = $0
                        copy.id = UUID()
                        return copy
                    }
                    return updated
                }
                persist()
            }
        }
        defaults.set(true, forKey: identitiesKey)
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

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = collections.firstIndex(where: { $0.id == id }) else { return }
        collections[index].name = name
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

    func delete(_ id: UUID) {
        guard let index = collections.firstIndex(where: { $0.id == id }) else { return }
        collections.remove(at: index)
        persist()
        if openID == id {
            select(collections.isEmpty ? nil : collections[min(index, collections.count - 1)].id)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(collections) { defaults.set(data, forKey: key) }
    }
}

struct PenCollectionsPanel: View {
    @ObservedObject var session: EditorSession
    @ObservedObject private var store = PenCollections.shared
    @ObservedObject private var toolbox = Toolbox.shared
    @State private var managing = false
    @State private var penID: UUID?
    @State private var editing: UUID?
    @State private var draft = ""
    @State private var deleting: UUID?
    @State private var status: String?
    @State private var moving: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            rule
            if let penID, let current = store.current, current.pens.contains(where: { $0.id == penID }) {
                ScrollView {
                    PenOptions(id: penID, toolbox: toolbox, onDark: session.inkIsLight, turned: session.paperIsNight,
                               session: session, closePanel: { dismiss() }) {
                        self.penID = nil
                        store.removePen(penID, from: current.id)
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
        .frame(idealWidth: 366, maxWidth: 395, idealHeight: 435, maxHeight: 540)
        .background(Color.board)
        .foregroundStyle(Color.ink)
        .legacyOnChange(of: store.openID) { _, _ in penID = nil; status = nil }
        .alert("重命名集合", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("集合名称", text: $draft)
            Button("取消", role: .cancel) { editing = nil }
            Button("保存") {
                if let editing { store.rename(editing, to: draft) }
                editing = nil
            }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("删除集合？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("取消", role: .cancel) { deleting = nil }
            Button("删除", role: .destructive) {
                if let deleting { store.delete(deleting) }
                deleting = nil
            }
        } message: {
            if let deleting, let collection = store.collections.first(where: { $0.id == deleting }) {
                Text("仅删除「\(collection.name)」，不会影响页面上已有的笔迹。")
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(penID != nil ? "编辑集合中的笔" : managing ? "管理笔集合" : (store.current?.name ?? "笔集合"))
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Text(managing ? "长按拖动排序，左滑重命名或删除" : "共 \(store.collections.count) 个集合")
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

    private var collectionList: some View {
        List {
            if managing {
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
                                moving = collection.id
                                return OwlToolbarDrag.provider(type: .collections)
                            }
                            .onDrop(of: [OwlToolbarDrag.Kind.collections.rawValue], isTargeted: nil) { _ in
                                guard let source = moving else { return false }
                                moving = nil
                                guard let from = store.collections.firstIndex(where: { $0.id == source }),
                                      let to = store.collections.firstIndex(where: { $0.id == collection.id }) else { return false }
                                store.reorder(IndexSet(integer: from), to: to > from ? to + 1 : to)
                                return true
                            }
                    }
                } header: {
                    Text("所有集合").font(.subheadline.weight(.semibold)).textCase(nil)
                }
            } else {
                Section {
                    if let current = store.current, store.collections.count > 1 {
                        Menu {
                            ForEach(store.collections) { collection in
                                Button { store.select(collection.id) } label: {
                                    if collection.id == current.id { Label(collection.name, systemImage: "checkmark") }
                                    else { Text(collection.name) }
                                }
                            }
                        } label: {
                            HStack {
                                Text("切换集合").foregroundStyle(Color.ink)
                                Spacer()
                                Text(current.name)
                                Image(systemName: "chevron.down").font(.caption2)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .listRowBackground(Color.board)
                        .accessibilityIdentifier("editor.pens.switch")
                    }
                }
            }

            if let current = store.current {
                let pens = current.pens.filter { $0.inkType != nil }
                Section {
                    if pens.isEmpty {
                        Text("这里还是空的，可把最近用过的笔加进来。")
                            .font(.footnote).foregroundStyle(Color.textSecondary)
                            .listRowBackground(Color.board)
                    }
                    ForEach(pens) { pen in
                        penRow(pen)
                            .listRowInsets(EdgeInsets(top: 1, leading: Space.x3, bottom: 1, trailing: Space.x3))
                            .listRowBackground(Color.board)
                    }
                } header: {
                    Text("\(current.name) · \(pens.count) 支笔")
                        .font(.subheadline.weight(.semibold)).textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("editor.pens.details")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let status {
                Text(status).font(.footnote).foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, Space.x2)
                    .accessibilityIdentifier("editor.pens.status")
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

    private func penRow(_ pen: ToolPreset) -> some View {
        let chosen = toolbox.choice == .pen(pen.id)
        return HStack(spacing: Space.x2) {
            Button { toolbox.takeExternal(pen); UISelectionFeedbackGenerator().selectionChanged() } label: {
                HStack(spacing: Space.x2) {
                    Image(systemName: pen.symbol).frame(width: 20)
                    WavePreview(pen: pen, onDark: session.inkIsLight, turned: session.paperIsNight)
                        .frame(width: 44, height: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pen.kindName).font(.subheadline).lineLimit(1)
                        Text("\(pen.colorName(light: session.inkIsLight || session.paperIsNight)) · \(pen.widthName) pt · \(pen.opacityName)")
                            .font(.caption.monospacedDigit()).foregroundStyle(Color.textSecondary)
                    }
                    Spacer(minLength: 0)
                    if chosen { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Color.accentColor) }
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen ? .isSelected : [])
            Button {
                toolbox.takeExternal(pen)
                penID = pen.id
            } label: {
                Image(systemName: "info.circle").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑这支笔")
        }
    }

    private func beginRename(_ collection: PenCollection) {
        draft = collection.name
        editing = collection.id
    }

    private func saveLastPen() {
        guard let current = store.current else { return }
        guard let pen = toolbox.lastUsedPen else {
            status = "还没有最近使用的笔。先在页面上写一笔再来添加。"
            return
        }
        if store.append(pen, to: current.id) {
            status = "已将最近用过的笔加入「\(current.name)」。"
            UISelectionFeedbackGenerator().selectionChanged()
            if let status { LegacyAccessibility.Announcement(status).post() }
        }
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

/// One layer of a notebook. Objects carry their layer in `raw["layer"]`; ink lives on the first
/// layer (one PencilKit canvas a page), so that layer's lock / opacity / visibility govern the ink.
struct OwlLayer: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var visible = true
    var locked = false
    /// 0...1, shown on the checkerboard slider.
    var opacity = 1.0

    enum CodingKeys: String, CodingKey { case id, name, visible, locked, opacity }

    init(id: UUID = UUID(), name: String, visible: Bool = true, locked: Bool = false, opacity: Double = 1) {
        self.id = id
        self.name = name
        self.visible = visible
        self.locked = locked
        self.opacity = opacity
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try values.decode(String.self, forKey: .name)
        visible = try values.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        locked = try values.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        opacity = min(max(try values.decodeIfPresent(Double.self, forKey: .opacity) ?? 1, 0), 1)
    }
}

extension Notification.Name {
    /// A notebook's layers changed (object: its ID); canvases re-apply lock / opacity / visibility.
    static let owlLayersDidChange = Notification.Name("OwlLayersDidChange")
}

enum OwlLayers {
    private static func key(_ notebook: UUID) -> String { "owlLayers.\(notebook.uuidString)" }
    private static func backgroundKey(_ notebook: UUID) -> String { "owlBackgroundOpacity.\(notebook.uuidString)" }

    /// The notebook's layers, first on top. A notebook that never had any gets its base layer
    /// written down at once, so objects tagged with it keep pointing at the same layer.
    static func layers(notebook: UUID) -> [OwlLayer] {
        if let data = UserDefaults.standard.data(forKey: key(notebook)),
           let saved = try? JSONDecoder().decode([OwlLayer].self, from: data), !saved.isEmpty {
            return saved
        }
        let base = [OwlLayer(name: "图层 1")]
        save(base, notebook: notebook)
        return base
    }

    static func save(_ layers: [OwlLayer], notebook: UUID) {
        let layers = layers.isEmpty ? [OwlLayer(name: "图层 1")] : layers
        if let data = try? JSONEncoder().encode(layers) {
            UserDefaults.standard.set(data, forKey: key(notebook))
        }
        // Registries the canvas reads without knowing which notebook an object belongs to.
        updateRegistry("owlHiddenLayers", layers: layers) { !$0.visible }
        updateRegistry("owlLockedLayers", layers: layers) { $0.locked }
        var opacities = UserDefaults.standard.dictionary(forKey: "owlLayerOpacity") as? [String: Double] ?? [:]
        for layer in layers { opacities[layer.id.uuidString] = layer.opacity }
        UserDefaults.standard.set(opacities, forKey: "owlLayerOpacity")
        NotificationCenter.default.post(name: .owlLayersDidChange, object: notebook)
    }

    private static func updateRegistry(_ key: String, layers: [OwlLayer], _ include: (OwlLayer) -> Bool) {
        var all = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        all.subtract(layers.map { $0.id.uuidString })
        all.formUnion(layers.filter(include).map { $0.id.uuidString })
        UserDefaults.standard.set(Array(all), forKey: key)
    }

    static func currentID(notebook: UUID, layers: [OwlLayer]) -> UUID {
        if let raw = UserDefaults.standard.string(forKey: "owlCurrentLayer.\(notebook.uuidString)"),
           let id = UUID(uuidString: raw), layers.contains(where: { $0.id == id }) { return id }
        return layers.first?.id ?? UUID()
    }

    /// The layer new objects land on.
    static func currentLayerID(notebook: UUID) -> UUID {
        currentID(notebook: notebook, layers: layers(notebook: notebook))
    }

    static func setCurrent(_ id: UUID, notebook: UUID) {
        UserDefaults.standard.set(id.uuidString, forKey: "owlCurrentLayer.\(notebook.uuidString)")
        NotificationCenter.default.post(name: .owlLayersDidChange, object: notebook)
    }

    /// The layer the ink belongs to: the first. Its lock freezes drawing and erasing,
    /// its opacity fades the ink, hiding it hides the ink.
    static func inkLayer(notebook: UUID) -> OwlLayer? { layers(notebook: notebook).first }

    static func backgroundOpacity(notebook: UUID) -> Double {
        let stored = UserDefaults.standard.object(forKey: backgroundKey(notebook)) as? Double
        return min(max(stored ?? 1, 0), 1)
    }

    static func setBackgroundOpacity(_ opacity: Double, notebook: UUID) {
        UserDefaults.standard.set(min(max(opacity, 0), 1), forKey: backgroundKey(notebook))
        NotificationCenter.default.post(name: .owlLayersDidChange, object: notebook)
    }

    // What an object is subject to, by the layer it carries. Untagged objects are on the base
    // layer and always show at full strength until they are moved to a layer.
    static func isHidden(_ item: PageItem) -> Bool { registry("owlHiddenLayers").contains(layerID(of: item)) }
    static func isLocked(_ item: PageItem) -> Bool { registry("owlLockedLayers").contains(layerID(of: item)) }

    static func opacity(of item: PageItem) -> Double {
        guard let layer = item.raw["layer"]?.stringValue,
              let opacities = UserDefaults.standard.dictionary(forKey: "owlLayerOpacity") as? [String: Double],
              let opacity = opacities[layer] else { return 1 }
        return min(max(opacity, 0), 1)
    }

    private static func layerID(of item: PageItem) -> String { item.raw["layer"]?.stringValue ?? "" }

    private static func registry(_ key: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }
}

/// The layers panel, as ZoomNotes lays it out: name, current, show, lock and an opacity slider a
/// layer; background opacity under them. The current layer can't be locked, and a locked layer
/// can't become current — unlock it first, as ZoomNotes has it.
struct OwlLayersPanel: View {
    @ObservedObject var session: EditorSession
    @State private var layers: [OwlLayer] = []
    @State private var search = ""
    @State private var managing = false
    @State private var backgroundOpacity = 1.0
    @State private var currentID: UUID?
    @State private var renaming: OwlLayer?
    @State private var draft = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("完成") { dismiss() }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("editor.layers.done")
                Spacer()
                Text("图层").font(.headline).foregroundStyle(Color.ink)
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            Divider()
            HStack(spacing: 18) {
                Button(action: addLayer) { Image(systemName: "plus").font(.title3) }
                    .frame(width: 44, height: 44)
                    .accessibilityLabel(Text("添加图层"))
                    .accessibilityIdentifier("editor.layers.add")
                Image(systemName: "line.3.horizontal").foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Spacer()
                Button(managing ? "完成管理" : "管理") { managing.toggle() }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("editor.layers.manage")
            }
            .padding(.horizontal, 16)
            Divider()
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.textSecondary)
                TextField("搜索", text: $search)
            }
            .padding(8)
            .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12).padding(.vertical, 8)
            Text("页面图层（第一层是墨迹层）").font(.caption).foregroundStyle(Color.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 6)
            List {
                ForEach(layers.filter { search.isEmpty || $0.name.contains(search) }) { layer in
                    layerRow(layer)
                        .listRowBackground(Color.board)
                }
                .onMove { from, to in
                    guard search.isEmpty else { return }
                    layers.move(fromOffsets: from, toOffset: to)
                    persist()
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(managing && search.isEmpty ? .active : .inactive))
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("背景").font(.caption).foregroundStyle(Color.textSecondary)
                HStack {
                    Text("背景不透明度").foregroundStyle(Color.ink)
                    Spacer()
                    Text(backgroundOpacity.formatted(.percent.precision(.fractionLength(0))))
                        .font(.caption.monospacedDigit()).foregroundStyle(Color.textSecondary)
                }
                OwlOpacitySlider(value: $backgroundOpacity) { opacity in
                    OwlLayers.setBackgroundOpacity(opacity, notebook: session.document.id)
                }
                .accessibilityLabel(Text("背景不透明度"))
                Text("墨迹在第一层：锁住它就不能书写和擦除，调它的不透明度会淡化全部墨迹；对象按所属图层锁定和淡化。")
                    .font(.caption).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(idealWidth: 370, maxWidth: 400, idealHeight: 620, maxHeight: 660)
        .background(Color.board)
        .onAppear {
            layers = OwlLayers.layers(notebook: session.document.id)
            currentID = OwlLayers.currentID(notebook: session.document.id, layers: layers)
            backgroundOpacity = OwlLayers.backgroundOpacity(notebook: session.document.id)
        }
        .alert("图层名称", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("名称", text: $draft)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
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
    }

    private func layerRow(_ layer: OwlLayer) -> some View {
        let isCurrent = layer.id == currentID
        let index = layers.firstIndex(where: { $0.id == layer.id }) ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: Space.x2) {
                Button {
                    draft = layer.name
                    renaming = layer
                } label: {
                    Text(layer.name)
                        .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .overlay(RoundedRectangle(cornerRadius: 4)
                            .stroke(isCurrent ? Color.accentColor : Color.hairline, lineWidth: isCurrent ? 1.2 : 0.7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("图层 \(layer.name)，点按改名"))
                if index == 0 {
                    Text("墨迹").font(.caption2.weight(.semibold)).foregroundStyle(Color.textSecondary)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.well, in: Capsule())
                }
                Spacer(minLength: 0)
                if session.selection != nil, !layer.locked {
                    Button("放此层") { session.setSelectedLayer(layer.id) }
                        .font(.caption)
                        .frame(minHeight: 36)
                }
                if isCurrent {
                    Text("当前").foregroundStyle(Color.accentColor).font(.subheadline)
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                } else {
                    Button("设为当前") {
                        currentID = layer.id
                        OwlLayers.setCurrent(layer.id, notebook: session.document.id)
                    }
                    .font(.caption)
                    .frame(minHeight: 36)
                    .disabled(layer.locked)
                    .accessibilityHint(Text(layer.locked ? "先解锁才能设为当前层" : "新对象落到这一层"))
                }
            }
            HStack(spacing: Space.x3) {
                Text("显示").foregroundStyle(Color.ink)
                Button { toggleVisible(layer) } label: {
                    Image(systemName: layer.visible ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(layer.visible ? "隐藏图层 \(layer.name)" : "显示图层 \(layer.name)"))
                Image(systemName: layer.visible ? "eye" : "eye.slash").foregroundStyle(Color.textSecondary)
                    .accessibilityHidden(true)
                Spacer()
                Button { toggleLocked(layer) } label: {
                    Image(systemName: layer.locked ? "lock.fill" : "lock.open")
                        .foregroundStyle(layer.locked ? Color.accentColor : Color.textSecondary)
                        .frame(width: 44, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isCurrent || layers.count < 2)
                .opacity(isCurrent || layers.count < 2 ? 0.35 : 1)
                .accessibilityLabel(Text(layer.locked ? "解锁图层 \(layer.name)" : "锁定图层 \(layer.name)"))
                .accessibilityHint(Text(isCurrent ? "当前层不能锁定，先把别的层设为当前" : "锁定后这一层的对象不能选、不能改"))
                Text(layer.opacity.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption.monospacedDigit()).foregroundStyle(Color.textSecondary)
                    .frame(width: 40, alignment: .trailing)
            }
            OwlOpacitySlider(value: opacityBinding(layer)) { _ in persist() }
                .accessibilityLabel(Text("图层 \(layer.name) 不透明度"))
            if managing, layers.count > 1 {
                Button(role: .destructive) { remove(layer) } label: {
                    Label("删除图层", systemImage: "trash")
                }
                .font(.caption)
                .frame(minHeight: 36)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func opacityBinding(_ layer: OwlLayer) -> Binding<Double> {
        Binding(get: { layers.first(where: { $0.id == layer.id })?.opacity ?? 1 },
                set: { opacity in
                    guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
                    layers[index].opacity = opacity
                })
    }

    private func addLayer() {
        var counter = layers.count + 1
        while layers.contains(where: { $0.name == "\(counter)" }) { counter += 1 }
        layers.append(OwlLayer(name: "\(counter)"))
        persist()
    }

    private func toggleVisible(_ layer: OwlLayer) {
        guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        layers[index].visible.toggle()
        persist()
    }

    private func toggleLocked(_ layer: OwlLayer) {
        guard layer.id != currentID, layers.count > 1,
              let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        layers[index].locked.toggle()
        persist()
        if layers[index].locked, let selection = session.selection,
           let item = session.selectedItem, OwlLayers.isLocked(item) {
            _ = selection
            session.canvas?.select(nil)
        }
    }

    private func remove(_ layer: OwlLayer) {
        layers.removeAll { $0.id == layer.id }
        if currentID == layer.id, let first = layers.first {
            currentID = first.id
            OwlLayers.setCurrent(first.id, notebook: session.document.id)
        }
        persist()
    }

    private func persist() {
        OwlLayers.save(layers, notebook: session.document.id)
        session.canvas?.refreshItemViews()
    }
}

/// An opacity slider over a checkerboard, as ZoomNotes draws it: the colour washes out to the board.
struct OwlOpacitySlider: View {
    @Binding var value: Double
    var settled: (Double) -> Void = { _ in }

    var body: some View {
        ZStack {
            Checkerboard()
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .frame(height: 18)
                .accessibilityHidden(true)
            Slider(value: $value, in: 0...1) { editing in
                if !editing { settled(value) }
            }
            .tint(Color.accentColor)
        }
        .frame(height: 36)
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
    @State private var scrubbing: Double?

    var body: some View {
        if let id = recorder.playingID,
           let recording = recorder.recordings.first(where: { $0.id == id }) {
            HStack(spacing: 12) {
                Button {
                    if recorder.isPaused { recorder.resume() } else { recorder.pause() }
                } label: {
                    Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill")
                        .font(.title3)
                }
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
                Button { recorder.stopPlayback() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(maxWidth: 520)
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
    @State private var showingBookmarks = false

    var body: some View {
        VStack(spacing: 2) {
            railButton("视角回退", symbol: "arrow.uturn.backward") { session.viewBack() }
                .disabled(!session.viewHistory.canBack)
                .opacity(session.viewHistory.canBack ? 1 : 0.35)
                .accessibilityIdentifier("editor.view.back")
            railButton("视角前进", symbol: "arrow.uturn.forward") { session.viewForward() }
                .disabled(!session.viewHistory.canForward)
                .opacity(session.viewHistory.canForward ? 1 : 0.35)
                .accessibilityIdentifier("editor.view.forward")
            railButton("视图书签", symbol: "bookmark") { showingBookmarks = true }
                .accessibilityIdentifier("editor.bookmarks.open")
            Rectangle().fill(Color.hairline).frame(width: 22, height: 1).padding(.vertical, 2)
                .accessibilityHidden(true)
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
        }
        .padding(.vertical, 6).padding(.horizontal, 3)
        .board(in: RoundedRectangle.plate)
        .sheet(isPresented: $showingBookmarks) {
            OwlViewBookmarksPanel(session: session)
                .presentationBackground(Color.board)
                .presentationCompactAdaptation(.popover)
        }
    }

    private func railButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(Color.ink)
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }
}
