import SwiftUI

/// Workspaces (A05): named snapshots of the tool set, the gesture settings
/// and the bar layout, switched as one. The main workspace always exists and
/// cannot be deleted. Switching first captures the live state into the
/// workspace being left — so hiding a tool (say the table) while in 上课,
/// switching to 绘图 and back keeps it hidden there — then applies the
/// target. Page content is never touched: a hidden tool's objects stay in
/// the document. Input device, appearance and backup stay global, as the
/// spec's layering has it; pens themselves stay on the shared shelf.
@MainActor
final class OwlWorkspaces: ObservableObject {
    static let shared = OwlWorkspaces()

    enum Value: Codable, Equatable {
        case string(String), number(Double), bool(Bool)
    }

    struct Snapshot: Codable, Equatable {
        var extras: [String] = []
        var order: [String] = []
        var gestures: [String: Value] = [:]
        var bars: [String: Value] = [:]
        /// A05: fixed-slot order/visibility and tray style ride along.
        var fixedOrder: [String] = []
        var fixedHidden: [String] = []
        var trayStyle: String = OwlTrayStyle.single.rawValue

        init() {}
        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            extras = try box.decodeIfPresent([String].self, forKey: .extras) ?? []
            order = try box.decodeIfPresent([String].self, forKey: .order) ?? []
            gestures = try box.decodeIfPresent([String: Value].self, forKey: .gestures) ?? [:]
            bars = try box.decodeIfPresent([String: Value].self, forKey: .bars) ?? [:]
            fixedOrder = try box.decodeIfPresent([String].self, forKey: .fixedOrder) ?? []
            fixedHidden = try box.decodeIfPresent([String].self, forKey: .fixedHidden) ?? []
            trayStyle = try box.decodeIfPresent(String.self, forKey: .trayStyle)
                ?? OwlTrayStyle.single.rawValue
        }
    }

    struct Profile: Codable, Identifiable, Equatable {
        var id = UUID()
        var name: String
        var isMain = false
        var snapshot = Snapshot()
        var folderID: UUID?
        var hidden: Set<String>?
        var quickCount: Int?
        func shows(_ key: String) -> Bool { hidden?.contains(key) != true }
    }

    enum Preset: String, CaseIterable {
        case classRoom = "上课", drawing = "绘图", reading = "阅读", review = "批注"
    }

    private struct Stored: Codable {
        var version = 1
        var profiles: [Profile]
        var currentID: UUID
    }

    @Published private(set) var profiles: [Profile]
    @Published private(set) var currentID: UUID
    private let defaults: UserDefaults

    private static let storageKey = "owlWorkspaces.v1"

    var current: Profile { profiles.first { $0.id == currentID } ?? profiles[0] }
    var main: Profile { profiles.first(where: \.isMain) ?? profiles[0] }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let stored = try? JSONDecoder().decode(Stored.self, from: data),
           stored.version == 1, !stored.profiles.isEmpty {
            // Unknown or unreadable configurations are rejected whole: the
            // live settings below become the main workspace instead of
            // half-applying something this build doesn't understand.
            var loaded = stored.profiles
            var seen = Set<UUID>()
            loaded = loaded.filter { seen.insert($0.id).inserted }
            if !loaded.contains(where: \.isMain) { loaded[0].isMain = true }
            profiles = loaded
            currentID = loaded.contains { $0.id == stored.currentID } ? stored.currentID : loaded.first(where: \.isMain)!.id
            // The live state is the current workspace's truth (it is what
            // the toolbox and defaults already hold, e.g. after the app was
            // killed mid-edit); fold it in without applying anything.
            captureLive()
            persist()
        } else {
            let live = Self.liveSnapshot(defaults: defaults)
            var seeded = [Profile(name: "主工作区", isMain: true, snapshot: live)]
            seeded += Preset.allCases.map { Self.preset($0, base: live) }
            profiles = seeded
            currentID = seeded[0].id
            persist()
        }
    }

    // MARK: Switching and editing

    func switchTo(_ id: UUID) {
        guard id != currentID, let target = profiles.first(where: { $0.id == id }) else { return }
        captureLive()
        currentID = id
        defaults.set(target.quickCount ?? 5, forKey: ZNPencilQuickKeys.topBarQuickCount)
        apply(target.snapshot)
        persist()
    }

    func bind(_ id: UUID, folder: UUID?) {
        guard let i = profiles.firstIndex(where: { $0.id == id }) else { return }
        var edited = profiles
        if let folder {
            for j in edited.indices where edited[j].folderID == folder { edited[j].folderID = nil }
        }
        edited[i].folderID = folder
        profiles = edited
        persist()
    }

    func activate(folder: UUID?, tree: FolderTree) {
        guard let folder else { return }
        for id in [folder] + tree.ancestors(of: folder) {
            if let match = profiles.first(where: { $0.folderID == id }) {
                switchTo(match.id)
                return
            }
        }
    }

    func show(_ key: String, in id: UUID, enabled: Bool) {
        guard let i = profiles.firstIndex(where: { $0.id == id }) else { return }
        var hidden = profiles[i].hidden ?? []
        if enabled { hidden.remove(key) } else { hidden.insert(key) }
        profiles[i].hidden = hidden
        persist()
    }

    func setCount(_ count: Int, in id: UUID) {
        guard let i = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[i].quickCount = min(9, max(0, count))
        if id == currentID { defaults.set(profiles[i].quickCount, forKey: ZNPencilQuickKeys.topBarQuickCount) }
        persist()
    }

    /// A custom workspace copied from the one in use right now.
    @discardableResult
    func create(name: String) -> Profile? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        captureLive()
        let profile = Profile(name: name, snapshot: current.snapshot, hidden: current.hidden, quickCount: current.quickCount)
        profiles.append(profile)
        persist()
        return profile
    }

    /// Re-adds a preset that was deleted; a no-op while one of that name exists.
    func addPreset(_ preset: Preset) {
        guard !profiles.contains(where: { $0.name == preset.rawValue }) else { return }
        captureLive()
        profiles.append(Self.preset(preset, base: main.snapshot))
        persist()
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = name
        persist()
    }

    /// The main workspace and the one in use cannot be deleted: switch away
    /// first, so deleting never strands the editor without a workspace.
    @discardableResult
    func delete(_ id: UUID) -> Bool {
        guard id != currentID, let index = profiles.firstIndex(where: { $0.id == id }),
              !profiles[index].isMain else { return false }
        profiles.remove(at: index)
        persist()
        return true
    }

    /// Shows or hides one tool in a workspace. Editing the workspace in use
    /// applies at once; editing another only changes its saved snapshot.
    func setExtra(_ id: UUID, _ extra: ToolExtra, shown: Bool) {
        guard extra != .layers, let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        if id == currentID { captureLive() }
        var extras = Set(profiles[index].snapshot.extras)
        if shown { extras.insert(extra.rawValue) } else { extras.remove(extra.rawValue) }
        profiles[index].snapshot.extras = ToolExtra.allCases.filter { extras.contains($0.rawValue) }.map(\.rawValue)
        if id == currentID { apply(profiles[index].snapshot) }
        persist()
    }

    /// Back to the main workspace's snapshot, keeping name and identity.
    func resetToMain(_ id: UUID) {
        guard let index = profiles.firstIndex(where: { $0.id == id }), !profiles[index].isMain else { return }
        if main.id == currentID { captureLive() }
        let original = main
        profiles[index].snapshot = original.snapshot
        profiles[index].hidden = original.hidden
        setCount(original.quickCount ?? 5, in: id)
        if id == currentID { apply(profiles[index].snapshot) }
        persist()
    }

    /// Whether a part of this workspace still matches the main one
    /// （继承） or has been changed away from it （已覆盖）.
    func inherits(_ profile: Profile, part: KeyPath<Snapshot, [String]>) -> Bool {
        Set(profile.snapshot[keyPath: part]) == Set(main.snapshot[keyPath: part])
    }

    func inheritsGestures(_ profile: Profile) -> Bool { profile.snapshot.gestures == main.snapshot.gestures }
    func inheritsBars(_ profile: Profile) -> Bool { profile.snapshot.bars == main.snapshot.bars }

    // MARK: Capture and apply

    private func captureLive() {
        guard let index = profiles.firstIndex(where: { $0.id == currentID }) else { return }
        profiles[index].quickCount = defaults.object(forKey: ZNPencilQuickKeys.topBarQuickCount) as? Int ?? 5
        profiles[index].snapshot = Self.liveSnapshot(defaults: defaults)
    }

    private func apply(_ snapshot: Snapshot) {
        let clean = Self.sanitized(snapshot)
        Toolbox.shared.applyWorkspace(
            extras: clean.extras.compactMap(ToolExtra.init(rawValue:)),
            order: clean.order.compactMap(ToolExtra.init(rawValue:)))
        for (key, value) in clean.gestures { Self.write(value, key: key, defaults: defaults) }
        for (key, value) in clean.bars { Self.write(value, key: key, defaults: defaults) }
        defaults.set(clean.fixedOrder, forKey: OwlFixedSlots.orderKey)
        defaults.set(clean.fixedHidden, forKey: OwlFixedSlots.hiddenKey)
        defaults.set(clean.trayStyle, forKey: OwlTrayStyle.storageKey)
        NotificationCenter.default.post(name: .owlFixedSlotsDidChange, object: nil)
        NotificationCenter.default.post(name: .owlTrayStyleDidChange, object: nil)
    }

    private func persist() {
        let stored = Stored(profiles: profiles, currentID: currentID)
        if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: Self.storageKey) }
    }

    private static func write(_ value: Value, key: String, defaults: UserDefaults) {
        switch value {
        case .string(let text): defaults.set(text, forKey: key)
        case .number(let number): defaults.set(number, forKey: key)
        case .bool(let flag): defaults.set(flag, forKey: key)
        }
    }

    // MARK: The keys a workspace owns

    /// Gesture settings: Pencil/finger tap actions and the drawing gestures.
    private static let gestureActions: [(key: String, fallback: GestureAction)] = [
        (SettingsKey.pencilDoubleTap, .eraser),
        (SettingsKey.pencilSqueeze, .system),
        (SettingsKey.fingerDoubleTap, .fitPage),
        (SettingsKey.twoFingerTap, .undo),
        (SettingsKey.threeFingerTap, .redo),
    ]
    private static let gestureFlags: [(key: String, fallback: Bool)] = [
        (SettingsKey.topTapScrolls, false),
        (SettingsKey.scribbleErases, false),
        (SettingsKey.circleSelects, true),
        (SettingsKey.snapsShapes, true),
        (SettingsKey.snapsHighlighter, true),
    ]
    /// Bar layout: tray/collection/favourites/contextual/page-rail/recording
    /// bar edges and places, tab row, favourites bar, handedness.
    private static let barEdges: [(key: String, fallback: String)] = [
        ("owlToolTrayEdge", "bottom"),
        ("owlCollectionTrayEdge", ""),
        ("owlContextualTopBar.edge", "top"),
        ("owlContextualBottomBar.edge", "bottom"),
        ("owlPageRail.edge", "leading"),
        ("owlRecordingBar.edge", "bottom"),
        ("owlFavoritesBar.edge", "top"),
    ]
    private static let barNumbers: [(key: String, fallback: Double, range: ClosedRange<Double>)] = [
        ("owlToolTrayAlong", 0, -2000...2000),
        ("owlToolTrayFloatX", 0.5, 0...1),
        ("owlToolTrayFloatY", 0.8, 0...1),
        ("owlCollectionTrayAlong", 0, -2000...2000),
        ("owlCollectionTrayFloatX", 0.5, 0...1),
        ("owlCollectionTrayFloatY", 0.7, 0...1),
        ("owlContextualTopBar.along", 0, -2000...2000),
        ("owlContextualBottomBar.along", 0, -2000...2000),
        ("owlPageRail.along", 0, -2000...2000),
        ("owlRecordingBar.along", 0, -2000...2000),
        ("owlFavoritesBar.along", 0, -2000...2000),
    ]
    private static let barFlags: [(key: String, fallback: Bool)] = [
        ("owlCollectionTrayInnerLane", false),
        ("owlFavoritesBarShown", false),
        ("owlShowTabs", true),
        (SettingsKey.leftHanded, false),
    ]

    private static func liveSnapshot(defaults: UserDefaults) -> Snapshot {
        var snapshot = Snapshot()
        snapshot.extras = ToolExtra.allCases.filter(Toolbox.shared.extras.contains).map(\.rawValue)
        snapshot.order = Toolbox.shared.shortcutOrder.map(\.rawValue)
        for (key, fallback) in gestureActions {
            snapshot.gestures[key] = .string(GestureAction.setting(key, default: fallback, defaults: defaults).rawValue)
        }
        for (key, fallback) in gestureFlags {
            snapshot.gestures[key] = .bool(defaults.object(forKey: key) as? Bool ?? fallback)
        }
        for (key, fallback) in barEdges {
            snapshot.bars[key] = .string(defaults.string(forKey: key) ?? fallback)
        }
        for (key, fallback, _) in barNumbers {
            snapshot.bars[key] = .number(defaults.object(forKey: key) as? Double ?? fallback)
        }
        for (key, fallback) in barFlags {
            snapshot.bars[key] = .bool(defaults.object(forKey: key) as? Bool ?? fallback)
        }
        snapshot.fixedOrder = OwlFixedSlots.order.map(\.rawValue)
        snapshot.fixedHidden = OwlFixedSlots.hidden.map(\.rawValue).sorted()
        snapshot.trayStyle = OwlTrayStyle.current.rawValue
        return snapshot
    }

    /// Only known keys and values survive: an imported or stale snapshot can
    /// never write arbitrary defaults or hide the layers/settings entry.
    private static func sanitized(_ snapshot: Snapshot) -> Snapshot {
        var clean = Snapshot()
        var seen = Set<String>()
        clean.extras = snapshot.extras.filter { ToolExtra(rawValue: $0) != nil && seen.insert($0).inserted }
        if !clean.extras.contains(ToolExtra.layers.rawValue) { clean.extras.append(ToolExtra.layers.rawValue) }
        seen = []
        clean.order = snapshot.order.filter { $0 != ToolExtra.layers.rawValue && ToolExtra(rawValue: $0) != nil && seen.insert($0).inserted }
        clean.order += ToolExtra.allCases.map(\.rawValue).filter { $0 != ToolExtra.layers.rawValue && seen.insert($0).inserted }
        for (key, fallback) in gestureActions {
            if case .string(let raw)? = snapshot.gestures[key], GestureAction(rawValue: raw) != nil {
                clean.gestures[key] = .string(raw)
            } else {
                clean.gestures[key] = .string(fallback.rawValue)
            }
        }
        for (key, fallback) in gestureFlags {
            if case .bool(let flag)? = snapshot.gestures[key] { clean.gestures[key] = .bool(flag) }
            else { clean.gestures[key] = .bool(fallback) }
        }
        let edges: Set<String> = ["top", "bottom", "leading", "trailing"]
        for (key, fallback) in barEdges {
            if case .string(let edge)? = snapshot.bars[key], edges.contains(edge) || (edge.isEmpty && fallback.isEmpty) {
                clean.bars[key] = .string(edge)
            } else {
                clean.bars[key] = .string(fallback)
            }
        }
        for (key, fallback, range) in barNumbers {
            if case .number(let number)? = snapshot.bars[key], number.isFinite {
                clean.bars[key] = .number(min(max(number, range.lowerBound), range.upperBound))
            } else {
                clean.bars[key] = .number(fallback)
            }
        }
        for (key, fallback) in barFlags {
            if case .bool(let flag)? = snapshot.bars[key] { clean.bars[key] = .bool(flag) }
            else { clean.bars[key] = .bool(fallback) }
        }
        let fixed = OwlCatalogueCommandID.resolve(snapshot.fixedOrder).commands
            .filter { OwlFixedSlots.defaults.contains($0) }
        clean.fixedOrder = (fixed + OwlFixedSlots.defaults.filter { !fixed.contains($0) }).map(\.rawValue)
        clean.fixedHidden = OwlCatalogueCommandID.resolve(snapshot.fixedHidden).commands
            .filter { $0 != .pen && OwlFixedSlots.defaults.contains($0) }.map(\.rawValue)
        clean.trayStyle = (OwlTrayStyle(rawValue: snapshot.trayStyle) ?? .single).rawValue
        return clean
    }

    private static func preset(_ preset: Preset, base: Snapshot) -> Profile {
        var snapshot = sanitized(base)
        func tools(_ shown: [ToolExtra], orderFirst: [ToolExtra]) {
            snapshot.extras = shown.map(\.rawValue)
            let rest = ToolExtra.allCases.filter { $0 != .layers && !orderFirst.contains($0) }
            snapshot.order = (orderFirst + rest).map(\.rawValue)
        }
        switch preset {
        case .classRoom:
            // Video and annotation to hand; table/sub-page/symbols put away.
            tools([.video, .picture, .text, .link, .penColor, .layers],
                  orderFirst: [.video, .picture, .text, .link, .penColor])
            snapshot.bars["owlFavoritesBarShown"] = .bool(true)
            snapshot.bars["owlToolTrayEdge"] = .string("bottom")
            snapshot.bars["owlShowTabs"] = .bool(true)
        case .drawing:
            // Shapes, ruler, colours, symbols — and the table visible again.
            tools([.shapes, .ruler, .penColor, .penCollections, .picture, .sticker, .tape, .symbols, .table, .zoomWindow, .layers],
                  orderFirst: [.shapes, .ruler, .penColor, .picture, .sticker, .symbols, .table])
            snapshot.gestures[SettingsKey.circleSelects] = .bool(true)
            snapshot.bars["owlFavoritesBarShown"] = .bool(false)
            snapshot.bars["owlToolTrayEdge"] = .string("trailing")
        case .review:
            tools([.text, .penColor, .picture, .shapes, .link, .layers], orderFirst: [.penColor, .text, .shapes, .picture, .link])
            snapshot.bars["owlFavoritesBarShown"] = .bool(true)
        case .reading:
            tools([.text, .link, .tape, .zoomWindow, .layers],
                  orderFirst: [.text, .link, .tape, .zoomWindow])
            snapshot.gestures[SettingsKey.fingerDoubleTap] = .string(GestureAction.zoomWindow.rawValue)
            snapshot.bars["owlFavoritesBarShown"] = .bool(false)
            snapshot.bars["owlToolTrayEdge"] = .string("bottom")
        }
        return Profile(name: preset.rawValue, snapshot: snapshot)
    }
}

/// Managing workspaces: tap a name to switch, edit its tools in the detail,
/// create a custom one from the current state. Reached from Settings and
/// from the editor's existing More menu — no new bar.
struct OwlWorkspacesView: View {
    var showsDone = false
    @ObservedObject private var workspaces = OwlWorkspaces.shared
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var deleting: OwlWorkspaces.Profile?
    @State private var editingID: UUID?

    var body: some View {
        List {
            // ZoomNotes 9.5.0 p.126 下图：MAIN WORKSPACE 分区（当前项 ✓ + ⓘ 编辑）
            // 与 WORKSPACES 分区，点名称切换、左滑删除非当前工作区。
            Section {
                ForEach(workspaces.profiles.filter(\.isMain)) { profile in
                    workspaceRow(profile)
                }
            } header: {
                Text("主工作区")
            }
            Section {
                ForEach(workspaces.profiles.filter { !$0.isMain }) { profile in
                    workspaceRow(profile)
                }
            } header: {
                Text("工作区")
            } footer: {
                Text("点名称切换。切换时先把当前工具、手势和栏布局存回离开的工作区，再应用目标工作区的。隐藏工具不会删页面里已有的内容；主工作区不可删，正在用的要先切走才能删。")
            }

            Section("新建") {
                HStack(spacing: Space.x3) {
                    TextField("自定义工作区名称", text: $newName)
                        .accessibilityIdentifier("workspace.newName")
                    Button("从当前复制") {
                        if workspaces.create(name: newName) != nil { newName = "" }
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("workspace.create")
                }
                ForEach(OwlWorkspaces.Preset.allCases, id: \.self) { preset in
                    if !workspaces.profiles.contains(where: { $0.name == preset.rawValue }) {
                        Button("添加预设「\(preset.rawValue)」") { workspaces.addPreset(preset) }
                    }
                }
            }
        }
        .navigationTitle("工作区")
        .navigationBarTitleDisplayMode(.inline)
        .background {
            NavigationLink(isActive: Binding(get: { editingID != nil },
                                             set: { if !$0 { editingID = nil } })) {
                if let editingID {
                    OwlWorkspaceDetailView(profileID: editingID)
                }
            } label: { EmptyView() }
            .hidden()
        }
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.buttonStyle(.owlLuna(.primary, inBar: true))
                }
                .boardBackground()
            }
        }
        .notice("删除工作区「\(deleting?.name ?? "")」？它的工具、手势和栏布局设置会一起删掉，笔记内容不受影响。",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            OwlAction("删除", role: .destructive) {
                if let deleting { workspaces.delete(deleting.id) }
                deleting = nil
            }
            OwlAction("取消", role: .cancel) { deleting = nil }
        }
    }

    @ViewBuilder
    private func workspaceRow(_ profile: OwlWorkspaces.Profile) -> some View {
        HStack(spacing: Space.x3) {
            Button { workspaces.switchTo(profile.id) } label: {
                HStack(spacing: Space.x3) {
                    Image(systemName: profile.id == workspaces.currentID ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(profile.id == workspaces.currentID ? Color.accentColor : Color.textSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name).foregroundStyle(Color.ink)
                        Text(summary(profile)).font(.footnote).foregroundStyle(Color.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("workspace.switch.\(profile.name)")
            // Not a NavigationLink in the row: in a List that
            // would claim the whole row's tap from the switch.
            Button { editingID = profile.id } label: {
                Image(systemName: "info.circle")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("编辑工作区\(profile.name)"))
            .accessibilityIdentifier("workspace.edit.\(profile.name)")
        }
        .swipeActions(edge: .trailing) {
            if !profile.isMain && profile.id != workspaces.currentID {
                Button(role: .destructive) { deleting = profile } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        }
    }

    private func summary(_ profile: OwlWorkspaces.Profile) -> String {
        let tools = profile.snapshot.extras.count
        let gestures = workspaces.inheritsGestures(profile) ? "手势继承" : "手势已覆盖"
        let bars = workspaces.inheritsBars(profile) ? "栏布局继承" : "栏布局已覆盖"
        return (profile.isMain ? "主工作区 · " : "") + "\(tools) 项工具 · \(gestures) · \(bars)"
    }
}

private struct OwlBarRegion: Identifiable {
    struct Entry: Identifiable {
        let id: String
        let title: String
        init(_ id: String, _ title: String) { self.id = id; self.title = title }
    }
    let id: String
    let entries: [Entry]
    static let all: [OwlBarRegion] = [
        .init(id: "顶栏", entries: [
            Entry("undo", "撤销"),
            Entry("redo", "重做"),
            Entry("delete", "删除选区"),
            Entry("settings", "工具设置"),
            Entry("tools", "工具总表"),
            Entry("add", "添加"),
            Entry("number", "页码"),
            Entry("pages", "页面管理"),
            Entry("pencil", "触控笔"),
            Entry("video", "视频"),
            Entry("share", "分享"),
            Entry("quick.0", "扫描"),
            Entry("quick.1", "尺规"),
            Entry("quick.2", "插图"),
            Entry("quick.3", "链接"),
            Entry("quick.4", "原始比例"),
            Entry("quick.5", "书签"),
            Entry("quick.6", "子页"),
            Entry("quick.7", "表格"),
            Entry("quick.8", "形状")
        ]),
        .init(id: "调色栏", entries: [
            Entry("preview", "笔触预览"),
            Entry("colours", "快捷颜色"),
            Entry("width.0", "线宽 0.25"),
            Entry("width.1", "线宽 0.5"),
            Entry("width.2", "线宽 1"),
            Entry("width.3", "线宽 2"),
            Entry("width.4", "线宽 3.5"),
            Entry("width.5", "线宽 6"),
            Entry("width.6", "线宽 10")
        ]),
        .init(id: "全屏栏", entries: [
            Entry("focus.prev", "上一页"),
            Entry("focus.next", "下一页"),
            Entry("focus.pages", "页面管理")
        ]),
        .init(id: "页面栏", entries: [
            Entry("prev", "上一页"),
            Entry("pageNumber", "跳转页码"),
            Entry("nextOrAdd", "下一页或加页"),
            Entry("exitSubpage", "回到上级"),
            Entry("outlines", "目录"),
            Entry("pageSettings", "纸张设置"),
            Entry("properties", "文档属性")
        ]),
        .init(id: "文本栏", entries: [
            Entry("bold", "粗体"),
            Entry("italic", "斜体"),
            Entry("underline", "下划线"),
            Entry("faces", "字体"),
            Entry("size", "字号预设"),
            Entry("alignment", "对齐"),
            Entry("lists", "列表")
        ]),
        .init(id: "底栏", entries: OwlFavorite.allCases.map { Entry("favorite." + $0.rawValue, $0.title) })
    ]
}

private struct OwlWorkspaceDetailView: View {
    @IndexQuery(sort: \FolderRecord.sortIndex) private var folders: [FolderRecord]
    @State private var query = ""
    private func matches(_ name: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query)
    }

    private func visibility(_ profile: OwlWorkspaces.Profile, _ key: String) -> Binding<Bool> {
        Binding(get: { profile.shows(key) }, set: { workspaces.show(key, in: profile.id, enabled: $0) })
    }

    @ViewBuilder private func configuration(_ profile: OwlWorkspaces.Profile) -> some View {
        let tree = FolderTree(folders: folders)
        Section {
            Picker("绑定文件夹", selection: Binding<UUID?>(get: { profile.folderID }, set: {
                workspaces.bind(profile.id, folder: $0)
            })) {
                Text("不绑定").tag(nil as UUID?)
                ForEach(tree.ordered, id: \.self) { id in Text(tree.path(of: id)).tag(Optional(id)) }
            }
        } footer: {
            Text("打开文件夹内的笔记时自动切换工作台。优先采用子文件夹的绑定，同一文件夹的新绑定会取代原绑定。")
        }
        Section("画笔") {
            ForEach(OwlPenKind.allCases.filter { matches($0.displayName) }) { kind in
                Toggle(kind.displayName, isOn: visibility(profile, "pen." + kind.rawValue))
            }
        }
        Section("界面按钮") {
            ForEach(OwlBarRegion.all) { region in
                DisclosureGroup(region.id, isExpanded: expansion(region.id)) {
                    if region.id == "顶栏" {
                        Stepper("快捷按钮数量 \(profile.quickCount ?? 5)", value: Binding(
                            get: { profile.quickCount ?? 5 },
                            set: { workspaces.setCount($0, in: profile.id) }), in: 0...9)
                    }
                    ForEach(region.entries.filter { matches($0.title) || matches(region.id) }) { entry in
                        Toggle(entry.title, isOn: visibility(profile, entry.id))
                            .accessibilityIdentifier("workspace.button." + entry.id)
                    }
                }
            }
        }
    }

    @State private var expanded = Set<String>()
    private func expansion(_ region: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(region) || !query.isEmpty }, set: { open in
            if open { expanded.insert(region) } else { expanded.remove(region) }
        })
    }

    let profileID: UUID
    @ObservedObject private var workspaces = OwlWorkspaces.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var confirmingDelete = false

    private var profile: OwlWorkspaces.Profile? { workspaces.profiles.first { $0.id == profileID } }

    var body: some View {
        List {
            if let profile {
                Section("名称") {
                    HStack(spacing: Space.x3) {
                        TextField("工作区名称", text: $name)
                        Button("改名") { workspaces.rename(profile.id, to: name) }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || name == profile.name)
                    }
                    if profile.id != workspaces.currentID {
                        Button("切换到此工作区") { workspaces.switchTo(profile.id) }
                            .accessibilityIdentifier("workspace.detail.switch")
                    } else {
                        Text("正在使用").foregroundStyle(Color.textSecondary)
                    }
                }

                Section {
                    ForEach(ToolExtra.allCases.filter { $0 != .layers && matches($0.title) }) { extra in
                        Toggle(isOn: Binding(
                            get: { profile.snapshot.extras.contains(extra.rawValue) },
                            set: { workspaces.setExtra(profile.id, extra, shown: $0) })) {
                            Label(extra.title, systemImage: extra.symbol)
                        }
                        .accessibilityIdentifier("workspace.tool.\(extra.rawValue)")
                    }
                } header: {
                    Text("工具集")
                } footer: {
                    Text("关掉的工具从工具栏隐藏，页面里已有的同类内容（例如表格）不会丢。图层入口始终保留。")
                }

                configuration(profile)
                Section {
                    LabeledContent("手势", value: workspaces.inheritsGestures(profile) ? "继承主工作区" : "已覆盖")
                    LabeledContent("栏布局", value: workspaces.inheritsBars(profile) ? "继承主工作区" : "已覆盖")
                } header: {
                    Text("手势与栏布局")
                } footer: {
                    Text("切到这个工作区后，在设置里改手势、拖动各栏到想要的位置，切换离开时会自动存回这个工作区。")
                }

                if !profile.isMain {
                    Section {
                        Button("恢复为主工作区的设置") { workspaces.resetToMain(profile.id) }
                        if profile.id != workspaces.currentID {
                            Button("删除此工作区", role: .destructive) { confirmingDelete = true }
                        }
                    }
                }
            } else {
                Text("这个工作区已删除。").foregroundStyle(Color.textSecondary)
            }
        }
        .toggleStyle(.owlLuna)
        .searchable(text: $query, prompt: "搜索工具和按钮")
        .navigationTitle(profile?.name ?? "工作区")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = profile?.name ?? "" }
        .notice("删除此工作区？它的设置会一起删掉，笔记内容不受影响。",
                            isPresented: $confirmingDelete) {
            OwlAction("删除", role: .destructive) {
                if workspaces.delete(profileID) { dismiss() }
            }
            OwlAction("取消", role: .cancel) {}
        }
    }
}
