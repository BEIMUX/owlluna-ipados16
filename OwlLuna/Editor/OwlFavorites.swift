import SwiftUI

/// One favourite function: a button in the favourites bar that runs at a tap.
/// The pool is the ZoomNotes selection functions the reader reaches for most;
/// the bar itself is theirs to add to, remove from and reorder.
extension Notification.Name {
    static let owlFavoritesDidChange = Notification.Name("OwlFavoritesDidChange")
}

enum OwlFavorite: String, CaseIterable, Identifiable {
    case goPage, copy, cut, paste, pasteInPlace, pasteReplace, pasteAsImage
    case addLink, editImage, scanCorrect, moveToCurrentLayer, opacity
    case group, ungroup, lock, unlock, unlockAll, createSymbol, useStyle
    case moveToFront, moveToBack, pdfLink, pageStyle, layers, symbols, table
    case editMenu, selectAll, duplicate, delete, grab, comment, align, size
    case flipHorizontal, rotate, filter, applyStyle, clearPage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .goPage: return String(localized: "定位页")
        case .copy: return String(localized: "拷贝")
        case .cut: return String(localized: "剪切")
        case .paste: return String(localized: "粘贴")
        case .pasteInPlace: return String(localized: "同位粘贴")
        case .pasteReplace: return String(localized: "粘贴替换")
        case .pasteAsImage: return String(localized: "以图片粘贴")
        case .addLink: return String(localized: "添加链接")
        case .editImage: return String(localized: "编辑图片")
        case .scanCorrect: return String(localized: "扫描校正")
        case .moveToCurrentLayer: return String(localized: "移到当前图层")
        case .opacity: return String(localized: "透明度")
        case .group: return String(localized: "组")
        case .ungroup: return String(localized: "取消组")
        case .lock: return String(localized: "锁定")
        case .unlock: return String(localized: "解锁")
        case .unlockAll: return String(localized: "解锁所有")
        case .createSymbol: return String(localized: "创建新符号")
        case .useStyle: return String(localized: "使用所选样式")
        case .moveToFront: return String(localized: "移到最前")
        case .moveToBack: return String(localized: "移到最后")
        case .pdfLink: return String(localized: "PDF链接可编辑")
        case .pageStyle: return String(localized: "页面样式")
        case .layers: return String(localized: "图层")
        case .symbols: return String(localized: "符号库")
        case .table: return String(localized: "表格")
        case .editMenu: return String(localized: "编辑菜单")
        case .selectAll: return String(localized: "全选")
        case .duplicate: return String(localized: "复制")
        case .delete: return String(localized: "删除")
        case .grab: return String(localized: "抓图")
        case .comment: return String(localized: "评论")
        case .align: return String(localized: "对齐")
        case .size: return String(localized: "尺寸更改")
        case .flipHorizontal: return String(localized: "水平翻转")
        case .rotate: return String(localized: "旋转90°")
        case .filter: return String(localized: "按类型过滤")
        case .applyStyle: return String(localized: "应用当前样式")
        case .clearPage: return String(localized: "清空本页")
        }
    }

    var symbol: String {
        switch self {
        case .goPage: return "arrow.right.to.line"
        case .copy: return "doc.on.doc"
        case .cut: return "scissors"
        case .paste: return "doc.on.clipboard"
        case .pasteInPlace: return "doc.on.clipboard.fill"
        case .pasteReplace: return "arrow.triangle.2.circlepath"
        case .pasteAsImage: return "photo.on.rectangle"
        case .addLink: return "link"
        case .editImage: return "photo.badge.gearshape"
        case .scanCorrect: return "doc.viewfinder"
        case .moveToCurrentLayer: return "square.3.layers.3d.down.forward"
        case .opacity: return "circle.lefthalf.filled"
        case .group: return "square.grid.2x2"
        case .ungroup: return "square.grid.2x2.fill"
        case .lock: return "lock"
        case .unlock: return "lock.open"
        case .unlockAll: return "lock.open.fill"
        case .createSymbol: return "seal"
        case .useStyle: return "eyedropper"
        case .moveToFront: return "square.3.layers.3d.top.filled"
        case .moveToBack: return "square.3.layers.3d.bottom.filled"
        case .pdfLink: return "doc.richtext"
        case .pageStyle: return "doc.plaintext"
        case .layers: return "square.3.layers.3d"
        case .symbols: return "face.smiling"
        case .table: return "tablecells"
        case .editMenu: return "list.bullet.rectangle"
        case .selectAll: return "checkmark.circle"
        case .duplicate: return "plus.square.on.square"
        case .delete: return "trash"
        case .grab: return "camera.viewfinder"
        case .comment: return "text.bubble"
        case .align: return "align.horizontal.left"
        case .size: return "arrow.up.left.and.arrow.down.right"
        case .flipHorizontal: return "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .rotate: return "rotate.right"
        case .filter: return "line.3.horizontal.decrease.circle"
        case .applyStyle: return "paintbrush"
        case .clearPage: return "eraser"
        }
    }

    /// Runs the function now; panels go through the session's request so the
    /// chrome opens them anchored over the bar.
    /// Functions that act on the pick: with nothing picked they say so
    /// instead of silently doing nothing (the bar has no disabled state).
    private var needsTargets: Bool {
        switch self {
        case .copy, .cut, .moveToCurrentLayer, .group, .ungroup, .lock, .unlock,
             .moveToFront, .moveToBack, .duplicate, .delete, .grab,
             .flipHorizontal, .rotate, .applyStyle, .useStyle,
             .editImage, .scanCorrect, .opacity, .createSymbol, .pdfLink,
             .comment, .align, .size:
            return true
        case .goPage, .paste, .pasteInPlace, .pasteReplace, .pasteAsImage,
             .addLink, .unlockAll, .pageStyle, .layers, .symbols, .table,
             .editMenu, .selectAll, .filter, .clearPage:
            return false
        }
    }

    @MainActor
    func perform(in session: EditorSession) {
        if needsTargets, session.owlTargets() == nil, session.owlHasLasso {
            switch self {
            case .duplicate, .delete, .rotate, .flipHorizontal, .size: break
            case .copy, .cut, .moveToCurrentLayer:
                guard session.owlLassoObjects.isEmpty else { session.owlNotice("请分页面操作"); return }
            default:
                session.owlNotice(session.owlLassoObjects.isEmpty
                    ? "已选中手写笔迹。「\(title)」需要图片、文字框等页面对象"
                    : "「\(title)」需要同一页上的对象，请分页面操作")
                return
            }
        } else if needsTargets, session.owlTargets() == nil {
            session.owlNotice(String(localized: "先选中页面上的对象，再点「\(title)」"))
            return
        }
        switch self {
        case .goPage: session.owlPanelRequest = .goPage
        case .copy: session.owlCopyTargets()
        case .cut: session.owlCutTargets()
        case .paste: session.owlPaste()
        case .pasteInPlace: session.owlPaste(inPlace: true)
        case .pasteReplace: session.owlPaste(replacing: true)
        case .pasteAsImage: session.owlPasteAsImage()
        case .addLink: session.owlPanelRequest = .addLink
        case .editImage: session.owlPanelRequest = .imageEdit
        case .scanCorrect: session.owlPanelRequest = .scanCorrect
        case .moveToCurrentLayer: session.owlMoveTargetsToCurrentLayer()
        case .opacity: session.owlPanelRequest = .opacity
        case .group: session.owlGroupTargets()
        case .ungroup: session.owlUngroupTargets()
        case .lock: session.owlSetLocked(true)
        case .unlock: session.owlSetLocked(false)
        case .unlockAll: session.owlUnlockAll()
        case .createSymbol: session.owlPanelRequest = .saveSymbol
        case .useStyle: session.owlUseStyleOfSelected()
        case .moveToFront: session.owlOrderTargets(.front)
        case .moveToBack: session.owlOrderTargets(.back)
        case .pdfLink: session.owlPanelRequest = .pdfLink
        case .pageStyle: session.owlPanelRequest = .pageStyle
        case .layers: session.owlPanelRequest = .layers
        case .symbols: session.owlPanelRequest = .symbols
        case .table: session.owlPanelRequest = .table
        case .editMenu: session.owlPanelRequest = .editMenu
        case .selectAll: session.owlSelectAll()
        case .duplicate: session.owlDuplicateTargets()
        case .delete: session.owlDeleteTargets()
        case .grab: session.owlGrabTargets()
        case .comment: session.owlPanelRequest = .comment
        case .align: session.owlPanelRequest = .align
        case .size: session.owlPanelRequest = .size
        case .flipHorizontal: session.owlFlipTargets(horizontal: true)
        case .rotate: session.owlRotateTargets(degrees: 90)
        case .filter: session.owlPanelRequest = .filter
        case .applyStyle: session.owlApplyStyleToSelected()
        case .clearPage: session.owlClearPage()
        }
    }
}

/// The favourites bar's contents, kept in UserDefaults in the reader's order.
enum OwlFavoritesStore {
    private static let key = "owlFavoritesBar"
    static let starters: [OwlFavorite] = [
        .editMenu, .copy, .paste, .pasteInPlace, .addLink, .editImage,
        .moveToCurrentLayer, .group, .lock, .moveToFront, .symbols, .table,
    ]

    static func load(defaults: UserDefaults = .standard) -> [OwlFavorite] {
        guard let raw = defaults.stringArray(forKey: key) else { return starters }
        let list = raw.compactMap(OwlFavorite.init(rawValue:))
        return list
    }

    static func save(_ list: [OwlFavorite], defaults: UserDefaults = .standard) {
        defaults.set(list.map(\.rawValue), forKey: key)
    }
}

/// The favourites collection as a strip under the top rows, opened from its
/// block in the top bar (never from the More menu). It is one tray row tall
/// (ToolTray.height, like the other top rows) and overlays the page, so the
/// three top rows keep their height. Tap runs a function; the + beside the
/// collection, the slider, or a long-press opens the editor, where the full
/// 39-function pool is added from, removed and reordered (persisted).
struct OwlFavoritesBar: View {
    @ObservedObject private var workspace = OwlWorkspaces.shared
    @ObservedObject var session: EditorSession
    /// Standing on a side edge: the same strip in a column.
    var vertical = false
    /// The pane it stands in, so the strip is as long as its content
    /// needs and only scrolls when the pane itself is shorter.
    var room: CGSize = .zero
    var edit: () -> Void
    var collapse: () -> Void
    @State private var favorites: [OwlFavorite] = OwlFavoritesStore.load()
    @State private var gate = TrayHoldGate()

    private var visibleFavorites: [OwlFavorite] {
        favorites.filter { workspace.current.shows("favorite." + $0.rawValue) }
    }

    private var barLength: CGFloat {
        let needed = CGFloat(visibleFavorites.count) * (vertical ? ToolTray.button : 56) + 128
        let available = vertical ? room.height : room.width
        return available > 0 ? min(available, max(280, needed)) : max(280, needed)
    }

    private var rule: some View {
        Rectangle().fill(Color.hairline)
            .frame(width: vertical ? 24 : 1, height: vertical ? 1 : 24)
    }

    var body: some View {
        (vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))) {
            collapseButton
            rule
            favoritesStrip
            rule
            addButton
            editButton
        }
        .padding(vertical ? .vertical : .horizontal, Space.x2)
        .frame(width: vertical ? 64 : barLength, height: vertical ? barLength : ToolTray.height)
        .board(in: RoundedRectangle.bar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("常用功能"))
        .accessibilityIdentifier("editor.favorites.bar")
        .onReceive(NotificationCenter.default.publisher(for: .owlFavoritesDidChange)) { _ in
            favorites = OwlFavoritesStore.load()
        }
    }
}

/// Editing the favourites strip: remove, reorder, add from the full pool.
struct OwlFavoritesEditPanel: View {
    var close: () -> Void
    @State private var favorites: [OwlFavorite] = OwlFavoritesStore.load()
    @State private var draggingFavorite: OwlFavorite?

    var body: some View {
        PanelChrome(fill: Color.board, done: close) {
            Text("常用功能集合")
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x4) {
                    Text("点上方格子移除，点下方格子添加，长按拖动排序。")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                    currentList
                    Divider()
                    Text("添加功能").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    addGrid
                    Button("恢复默认集合") {
                        favorites = OwlFavoritesStore.starters
                        persist()
                    }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                }
                .padding(Space.x4)
            }
            .frame(minWidth: 0, idealWidth: 400, maxWidth: 440, minHeight: 0, idealHeight: 460, maxHeight: 620)
        }
        .accessibilityIdentifier("editor.favorites.editPanel")
    }

    private var currentList: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Space.x2)], spacing: Space.x2) {
            ForEach(Array(favorites.enumerated()), id: \.element.id) { index, favorite in
                Button { remove(favorite) } label: {
                    HStack(spacing: Space.x1) {
                        Image(systemName: favorite.symbol)
                        Text(favorite.title).lineLimit(2)
                        Image(systemName: "minus.circle").foregroundStyle(Color.tomato)
                    }
                    .font(.caption)
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, Space.x1)
                    .frame(maxWidth: .infinity, minHeight: OwlChromeMetrics.hit)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("移除\(favorite.title)"))
                .onDrag {
                    draggingFavorite = favorite
                    return OwlToolbarDrag.provider(type: .favorites)
                }
                .onDrop(of: [OwlToolbarDrag.Kind.favorites.rawValue], isTargeted: nil) { _ in
                    defer { draggingFavorite = nil }
                    guard let dragged = draggingFavorite, let from = favorites.firstIndex(of: dragged),
                          let to = favorites.firstIndex(of: favorite), to != from else { return false }
                    favorites.remove(at: from)
                    favorites.insert(dragged, at: to)
                    persist()
                    return true
                }
                .accessibilityActions {
                    if index > 0 { Button("上移") { move(index, by: -1) } }
                    if index + 1 < favorites.count { Button("下移") { move(index, by: 1) } }
                }
            }
            if favorites.isEmpty {
                Text("集合是空的，从下面添加。").font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
    }

    private var addGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Space.x2)], spacing: Space.x2) {
            ForEach(OwlFavorite.allCases.filter { !favorites.contains($0) }) { favorite in
                Button { add(favorite) } label: {
                    HStack(spacing: Space.x1) {
                        Image(systemName: "plus.circle")
                        Text(favorite.title).lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, Space.x2)
                    .frame(maxWidth: .infinity, minHeight: OwlChromeMetrics.hit)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("添加\(favorite.title)"))
            }
        }
    }

    private func persist() {
        OwlFavoritesStore.save(favorites)
        NotificationCenter.default.post(name: .owlFavoritesDidChange, object: nil)
    }

    private func add(_ favorite: OwlFavorite) {
        favorites.append(favorite)
        persist()
    }

    private func remove(_ favorite: OwlFavorite) {
        favorites.removeAll { $0 == favorite }
        persist()
    }

    private func move(_ index: Int, by step: Int) {
        let target = index + step
        guard favorites.indices.contains(index), favorites.indices.contains(target) else { return }
        favorites.swapAt(index, target)
        persist()
    }
}

// MARK: - Symbol sets

/// Symbol sets (ZoomNotes symbol folders): named groups a saved symbol belongs
/// to, kept beside the library in UserDefaults. Built-in glyphs have their own
/// sets too, by kind.
enum OwlSymbolSets {
    struct Set_: Identifiable, Codable, Hashable {
        var id = UUID()
        var name: String
        var parentID: UUID?
    }

    static func path(_ id: UUID, in list: [Set_]) -> [Set_] {
        var seen = Set<UUID>()
        var result = [Set_]()
        var cursor: UUID? = id
        while let current = cursor, seen.insert(current).inserted,
              let set = list.first(where: { $0.id == current }) {
            result.append(set)
            cursor = set.parentID
        }
        return result.reversed()
    }

    static func title(_ id: UUID, in list: [Set_]) -> String {
        path(id, in: list).map(\.name).joined(separator: " › ")
    }

    static func reparent(_ id: UUID, to target: UUID?, defaults: UserDefaults = .standard) {
        var list = sets(defaults: defaults)
        guard let row = list.firstIndex(where: { $0.id == id }) else { return }
        if let target {
            let ancestors = path(target, in: list)
            guard !ancestors.isEmpty, !ancestors.contains(where: { $0.id == id }) else { return }
        }
        list[row].parentID = target
        save(list, defaults: defaults)
    }

    private static let setsKey = "owlSymbolSets"
    private static let memberKey = "owlSymbolSetMembers"

    static func sets(defaults: UserDefaults = .standard) -> [Set_] {
        guard let data = defaults.data(forKey: setsKey),
              let list = try? JSONDecoder().decode([Set_].self, from: data) else { return [] }
        var seen = Set<UUID>()
        var clean = list.filter { seen.insert($0.id).inserted }
        for i in clean.indices {
            guard let parent = clean[i].parentID else { continue }
            let id = clean[i].id
            if !seen.contains(parent) || path(parent, in: clean).contains(where: { $0.id == id }) {
                clean[i].parentID = nil
            }
        }
        return clean
    }

    @discardableResult
    static func create(name: String, parentID: UUID? = nil, defaults: UserDefaults = .standard) -> Set_ {
        let set = Set_(name: name, parentID: parentID)
        save(sets(defaults: defaults) + [set], defaults: defaults)
        return set
    }

    static func rename(_ id: UUID, to name: String, defaults: UserDefaults = .standard) {
        var list = sets(defaults: defaults)
        if let index = list.firstIndex(where: { $0.id == id }) {
            list[index].name = name
            save(list, defaults: defaults)
        }
    }

    /// One symbol set a step up or down the strip list.
    static func move(_ id: UUID, by step: Int, defaults: UserDefaults = .standard) {
        var list = sets(defaults: defaults)
        guard step == -1 || step == 1, let from = list.firstIndex(where: { $0.id == id }),
              list.indices.contains(from + step) else { return }
        list.swapAt(from, from + step)
        save(list, defaults: defaults)
    }

    static func remove(_ id: UUID, defaults: UserDefaults = .standard) {
        var list = sets(defaults: defaults)
        let parent = list.first(where: { $0.id == id })?.parentID
        list.removeAll { $0.id == id }
        for i in list.indices where list[i].parentID == id { list[i].parentID = parent }
        save(list, defaults: defaults)
        var members = membership(defaults: defaults)
        members = members.filter { $0.value != id.uuidString }
        storeMembership(members, defaults: defaults)
    }

    private static func save(_ list: [Set_], defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: setsKey)
        }
    }

    /// symbolID -> setID, both as strings.
    static func membership(defaults: UserDefaults = .standard) -> [String: String] {
        defaults.dictionary(forKey: memberKey) as? [String: String] ?? [:]
    }

    private static func storeMembership(_ members: [String: String], defaults: UserDefaults) {
        defaults.set(members, forKey: memberKey)
    }

    static func setID(of symbolID: UUID, defaults: UserDefaults = .standard) -> UUID? {
        membership(defaults: defaults)[symbolID.uuidString].flatMap(UUID.init(uuidString:))
    }

    static func assign(symbolID: UUID, to setID: UUID?, defaults: UserDefaults = .standard) {
        var members = membership(defaults: defaults)
        members[symbolID.uuidString] = setID?.uuidString
        storeMembership(members, defaults: defaults)
    }

    /// Overwrite a saved symbol's stored object, keeping its name and set.
    static func overwrite(symbolID: UUID, itemJSON: String, defaults: UserDefaults = .standard) {
        // The library's own store is private; go through its public add/remove
        // by re-adding under the same name, then pointing membership at the new id.
        guard let old = OwlSymbolLibrary.saved(defaults: defaults).first(where: { $0.id == symbolID }),
              let value = try? JSONValue.parse(Data(itemJSON.utf8)),
              let item = PageItem(json: value),
              let added = OwlSymbolLibrary.add(item, name: old.name, defaults: defaults) else { return }
        assign(symbolID: added.id, to: setID(of: symbolID, defaults: defaults), defaults: defaults)
        OwlSymbolLibrary.remove(symbolID, defaults: defaults)
    }

    /// Sync landing (H04): replace sets + membership with the merged ones.
    static func replaceAll(sets list: [Set_], membership members: [String: String],
                           defaults: UserDefaults = .standard) {
        save(list, defaults: defaults)
        storeMembership(members, defaults: defaults)
    }

    /// Built-in glyph sets, by kind.
    static let glyphSets: [(name: String, glyphs: [String])] = [
        ("标记", ["★", "✓", "✕", "※", "♥", "♪"]),
        ("形状", ["○", "□", "△", "◇"]),
        ("箭头", ["→", "⇒"]),
        ("序号", ["①", "②", "③"]),
        ("数学", ["≈", "≠", "∠", "？", "！"]),
    ]
}

/// Picking which set a symbol lands in, with a way to make a new set inline.
struct OwlSymbolSetPicker: View {
    @Binding var selected: UUID?
    @State private var sets: [OwlSymbolSets.Set_] = OwlSymbolSets.sets()
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            ScrollView(.horizontal) {
                HStack(spacing: Space.x2) {
                    chip("未分组", id: nil)
                    ForEach(sets) { set in
                        chip(OwlSymbolSets.title(set.id, in: sets), id: set.id)
                    }
                }
            }
            .scrollIndicators(.hidden)
            HStack(spacing: Space.x2) {
                TextField("新符号集名称", text: $newName)
                    .padding(.horizontal, Space.x3)
                    .frame(minHeight: 40)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                Button("创建集") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    let set = OwlSymbolSets.create(name: name)
                    sets = OwlSymbolSets.sets()
                    selected = set.id
                    newName = ""
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .font(.subheadline)
        }
    }

    private func chip(_ title: String, id: UUID?) -> some View {
        Button { selected = id } label: {
            Text(title)
                .font(.subheadline.weight(selected == id ? .semibold : .regular))
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Space.x3)
                .frame(minHeight: 36)
                .background(selected == id ? Color.well : Color.paper, in: Capsule())
                .overlay { Capsule().strokeBorder(selected == id ? Color.accentColor : Color.hairline) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private extension OwlFavoritesBar {
    var collapseButton: some View {
        Button { if !gate.tapSuppressed { collapse() } } label: {
            Label("收起常用功能", systemImage: "chevron.up")
                .labelStyle(.iconOnly)
                .frame(width: ToolTray.button, height: ToolTray.button)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.textSecondary)
        .trayHold(gate: gate) { edit() }
        .recordsPanelTrigger()
        .accessibilityIdentifier("editor.favorites.collapse")
    }

    /// Adding sits beside the collection itself, up top: it opens the same
    /// editor panel (add from the 39 pool, remove, reorder, persisted).
    var addButton: some View {
        Button { if !gate.tapSuppressed { edit() } } label: {
            Label("添加常用功能", systemImage: "plus")
                .labelStyle(.iconOnly)
                .frame(width: ToolTray.button, height: ToolTray.button)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.textSecondary)
        .trayHold(gate: gate) { edit() }
        .recordsPanelTrigger()
        .accessibilityIdentifier("editor.favorites.add")
    }

    var editButton: some View {
        Button { if !gate.tapSuppressed { edit() } } label: {
            Label("编辑常用功能", systemImage: "slider.horizontal.3")
                .labelStyle(.iconOnly)
                .frame(width: ToolTray.button, height: ToolTray.button)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.textSecondary)
        .trayHold(gate: gate) { edit() }
        .recordsPanelTrigger()
        .accessibilityIdentifier("editor.favorites.edit")
    }

    var favoritesStrip: some View {
        ScrollView(vertical ? .vertical : .horizontal) {
            (vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))) {
                ForEach(visibleFavorites) { favorite in
                    favoriteButton(favorite)
                }
                if favorites.isEmpty {
                    Text("点 + 或长按添加常用功能")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                        .padding(.horizontal, Space.x3)
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: vertical ? .vertical : .horizontal)
    }

    func favoriteButton(_ favorite: OwlFavorite) -> some View {
        Button {
            guard !gate.tapSuppressed else { return }
            favorite.perform(in: session)
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            VStack(spacing: 1) {
                Image(systemName: favorite.symbol).font(.subheadline)
                Text(favorite.title).font(.caption2).lineLimit(1)
            }
            .frame(width: vertical ? 56 : nil, height: ToolTray.button)
            .frame(minWidth: vertical ? nil : 48)
            .padding(.horizontal, vertical ? 0 : Space.x1)
            .foregroundStyle(Color.ink)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .trayHold(gate: gate) { edit() }
        .accessibilityLabel(Text(favorite.title))
        .recordsPanelTrigger()
        .accessibilityIdentifier("editor.favorites.\(favorite.rawValue)")
    }
}
