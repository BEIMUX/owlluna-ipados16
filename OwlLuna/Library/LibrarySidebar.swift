import SwiftUI

struct LibrarySidebar: View {
    @Binding var scope: LibraryScope?
    @Binding var showingSettings: Bool
    /// Hides the sidebar; nil where it can't be hidden.
    var hideSidebar: (() -> Void)?
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var changes: LibraryChangeCenter
    @Environment(\.undoManager) private var undoManager
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @IndexQuery(sort: \FolderRecord.sortIndex) private var folders: [FolderRecord]
    @IndexQuery(filter: { $0.deletedAt == nil }) private var notebooks: [NotebookRecord]
    @State private var editingFolder: FolderRecord?
    @State private var creatingFolder = false
    @State private var creatingInside: FolderRecord?
    @State private var folderName = ""
    @State private var shelfDraft: SmartShelfDraft?
    @State private var renamingTag: String?
    @State private var removingTag: String?
    @State private var tagName = ""
    @State private var hovering: UUID?
    @State private var addingTo: UUID?
    @AppStorage("sidebar.collapsedFolders") private var collapsedRaw = ""

    private var collapsed: Set<UUID> { Set(collapsedRaw.split(separator: ",").compactMap { UUID(uuidString: String($0)) }) }

    @AppStorage(SettingsKey.librarySort) private var sort: LibrarySortOrder = .opened
    @AppStorage(SettingsKey.librarySortReversed) private var reversed = false
    @AppStorage("owlTagCloths") private var tagData = Data()
    @State private var filterText = ""
    private var colors: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: tagData)) ?? [:]
    }

    private func setColor(_ cloth: ClothColor?, for name: String) {
        var values = colors
        values[Tags.key(name)] = cloth?.rawValue
        if let encoded = try? JSONEncoder().encode(values) { tagData = encoded }
    }

    private func cloth(_ name: String) -> ClothColor {
        let key = Tags.key(name)
        if let saved = colors[key], let cloth = ClothColor(rawValue: saved) { return cloth }
        let palette = ClothColor.allCases
        let index = key.utf8.reduce(0) { ($0 * 31 + Int($1)) % palette.count }
        return palette[index]
    }

    private func folderTags(_ tree: FolderTree) -> [UUID: [String]] {
        var result: [UUID: Set<String>] = [:]
        for record in notebooks {
            guard let id = record.folder?.id else { continue }
            let names = record.tags + (record.isLocked ? [] : record.pageTags)
            for key in [id] + tree.ancestors(of: id) {
                result[key, default: []].formUnion(names.map(Tags.key))
            }
        }
        return result.mapValues { Array($0.sorted().prefix(6)) }
    }

    private var filterControls: some View {
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.textSecondary)
                TextField("搜索文件夹或标签", text: $filterText)
                    .accessibilityIdentifier("sidebar.filter")
                if !filterText.isEmpty { Button("清除") { filterText = "" }.buttonStyle(.borderless) }
            }
            HStack(spacing: 4) {
                ForEach([LibrarySortOrder.title, .modified, .created, .size]) { option in
                    Button {
                        if sort == option { reversed.toggle() } else { sort = option; reversed = false }
                    } label: {
                        HStack(spacing: 1) {
                            Text(sortName(option)).lineLimit(1).minimumScaleFactor(0.75)
                            if sort == option {
                                Image(systemName: (option == .title) != reversed ? "arrow.up" : "arrow.down").font(.caption2)
                            }
                        }.font(.caption).frame(maxWidth: .infinity, minHeight: 34)
                        .background(sort == option ? Color.accentColor.opacity(0.14) : Color.well,
                                    in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.borderless).accessibilityIdentifier("sidebar.sort." + option.rawValue)
                }
            }
        }
    }

    private func sortName(_ option: LibrarySortOrder) -> String {
        switch option {
        case .title: return "名称"
        case .created: return "创建"
        case .modified: return "修改"
        case .size: return "大小"
        case .opened: return "打开"
        }
    }

    private func toggle(_ folder: FolderRecord) {
        var ids = collapsed
        if !ids.insert(folder.id).inserted { ids.remove(folder.id) }
        collapsedRaw = ids.map(\.uuidString).sorted().joined(separator: ",")
    }

    /// One pass over the notebooks for every count, instead of one per folder.
    private var counts: (favorites: Int, recent: Int, unfiled: Int, byFolder: [UUID: Int]) {
        var favorites = 0, recent = 0, unfiled = 0
        var byFolder: [UUID: Int] = [:]
        for notebook in notebooks {
            if notebook.isFavorite { favorites += 1 }
            if notebook.lastOpenedAt != nil { recent += 1 }
            if let id = notebook.folder?.id { byFolder[id, default: 0] += 1 } else { unfiled += 1 }
        }
        return (favorites, recent, unfiled, byFolder)
    }

    @ViewBuilder
    private var librarySection: some View {
        let summary = counts
        Section {
            row(String(localized: "All notebooks"), icon: "books.vertical", count: notebooks.count).scoped(.all, chosen: scope)
            row("最近打开", icon: "clock.arrow.circlepath", count: summary.recent).scoped(.recent, chosen: scope)
                .accessibilityIdentifier("sidebar.recent")
            row("未分类", icon: "tray", count: summary.unfiled).scoped(.unfiled, chosen: scope)
                .accessibilityIdentifier("sidebar.unfiled")
            row(String(localized: "Favourites"), icon: "star", count: summary.favorites).scoped(.favorites, chosen: scope)
            row(String(localized: "Recently deleted"), icon: "trash", count: nil, bounces: changes.trashBumps).scoped(.trash, chosen: scope)
        }
    }

    private struct FolderEntry: Identifiable {
        let row: FolderTree.Row
        let folder: FolderRecord
        let strip: [String]
        let count: Int
        var id: UUID { row.id }
    }

    private func entries(in tree: FolderTree) -> [FolderEntry] {
        let byID: [UUID: FolderRecord] = Dictionary(folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let strips = folderTags(tree)
        let totals = counts.byFolder
        let matches = tree.matchingRows(filterText, collapsed: collapsed)
        var entries: [FolderEntry] = []
        for row in matches {
            guard let folder = byID[row.id] else { continue }
            let count = tree.subtree(row.id).reduce(0) { sum, id in sum + (totals[id] ?? 0) }
            entries.append(FolderEntry(row: row, folder: folder, strip: strips[row.id] ?? [], count: count))
        }
        return entries
    }

    private func folderCell(_ entry: FolderEntry, tree: FolderTree) -> some View {
        let folder = entry.folder
        let presented = Binding<Bool>(get: { addingTo == folder.id }, set: { if !$0 { addingTo = nil } })
        return folderRow(folder, row: entry.row, tree: tree, strip: entry.strip, count: entry.count)
            .scoped(.folder(folder.id), chosen: scope)
            .dropDestination(for: NotebookReference.self) { items, _ in
                let ids = Set(items.map(\.id))
                let moved = notebooks.filter { ids.contains($0.id) }
                changes.move(moved, to: folder, in: store, undoManager: undoManager)
                return !moved.isEmpty
            } isTargeted: { springLoad(folder.id, held: $0) }
            .heldMenu(Text(folder.name)) { folderMenu(folder, tree: tree) }
            .addToShelf(folder, isPresented: presented) {
                changes.move($0, to: folder, in: store, undoManager: undoManager)
            }
    }

    private var folderSection: some View {
        let tree = FolderTree(folders: folders)
        let rows = entries(in: tree)
        return Section {
            ForEach(rows) { entry in
                folderCell(entry, tree: tree)
                    .moveDisabled(!filterText.isEmpty)
            }
            .onMove { offsets, destination in
                guard filterText.isEmpty else { return }
                store.moveFolders(rows.map(\.folder), from: offsets, to: destination)
            }
            Button { folderName = ""; creatingInside = nil; creatingFolder = true } label: {
                addLabel("New Folder", systemImage: "folder.badge.plus")
            }
            .background(CellFocusRing(shown: true))
            .listRowBackground(Color.clear)
        } header: {
            Text("Shelves").metaStyle(.footnote).sidebarInset()
        }
    }

    @ViewBuilder
    private func tagSections(_ tags: [TagCount]) -> some View {
        // Tags appear once something is tagged; a shelf saved earlier stays reachable after its tags have gone.
        if !tags.isEmpty || !store.smartShelves.isEmpty {
            Section {
                ForEach(store.smartShelves) { shelf in
                    smartRow(shelf)
                        .scoped(.smart(shelf.id), chosen: scope)
                        .heldMenu(Text(shelf.name)) { smartMenu(shelf, tags: tags) }
                }
                if !tags.isEmpty {
                    Button { shelfDraft = SmartShelfDraft(tags: tags.map(\.name)) } label: {
                        addLabel("New Smart Shelf", systemImage: "plus.rectangle.on.rectangle")
                    }
                    .accessibilityIdentifier("sidebar.newSmartShelf")
                    .background(CellFocusRing(shown: true))
                    .listRowBackground(Color.clear)
                }
            } header: {
                Text("Smart shelves").metaStyle(.footnote).sidebarInset()
            }
        }
        if !tags.isEmpty {
            Section {
                ForEach(tags.filter { filterText.isEmpty || $0.name.localizedCaseInsensitiveContains(filterText) }) { tag in
                    tagRow(tag)
                        .scoped(.tag(tag.name), chosen: scope)
                        .heldMenu(Text(tag.name)) { tagMenu(tag) }
                }
            } header: {
                Text("Tags").metaStyle(.footnote).sidebarInset()
            }
        }
    }

    private var sidebarList: some View {
        List(selection: $scope) {
            Section { filterControls }
            librarySection
            folderSection
            tagSections(Tags.counts(notebooks))
        }
        .scrollContentBackground(.hidden)
        .background(Color.surface)
        .tint(Color.sidebarTint)
        .navigationTitle("OwlLuna")
        // With a board button of its own, the system's is taken out here as well as over the shelves: iPadOS 27 keeps it otherwise.
        .legacyHideSidebarToggle(hideSidebar != nil)
        .modifier(SidebarHeader {
            if let hideSidebar {
                Button(action: hideSidebar) { Label("Hide Sidebar", systemImage: "sidebar.leading") }
                    .accessibilityIdentifier("ToggleSidebar")
            }
            Button { showingSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                .keyboardShortcut(",", modifiers: .command)
                .accessibilityIdentifier("sidebar.settings")
        })
    }

    private var folderDialogs: some View {
        sidebarList
        .notice("新建文件夹", isPresented: $creatingFolder, message: creatingInside.map { ("上级文件夹为「\($0.name)」") }) {
            OwlField("名称", text: $folderName)
            OwlAction("取消", role: .cancel) {}
            OwlAction("创建") {
                let cloth = creatingInside?.cloth ?? ClothColor.allCases[folders.count % ClothColor.allCases.count]
                if let folder = store.createFolder(name: folderName, cloth: cloth, parent: creatingInside) {
                    if let creatingInside, collapsed.contains(creatingInside.id) { toggle(creatingInside) }
                    scope = .folder(folder.id)
                }
            }
        }
        .notice("重命名文件夹", isPresented: Binding(isPresent: $editingFolder)) {
            OwlField("名称", text: $folderName)
            OwlAction("取消", role: .cancel) {}
            OwlAction("保存") { if let editingFolder { store.renameFolder(editingFolder, to: folderName) } }
        }
    }

    var body: some View {
        folderDialogs
        .notice("重命名标签", isPresented: Binding(isPresent: $renamingTag),
                message: (String(localized: "Every notebook and page carrying it takes the new name."))) {
            OwlField("名称", text: $tagName)
            OwlAction("取消", role: .cancel) {}
            OwlAction("保存") {
                if let old = renamingTag, let name = store.renameTag(old, to: tagName) {
                    if colors[Tags.key(name)] == nil { setColor(cloth(old), for: name) }
                    if Tags.key(name) != Tags.key(old) { setColor(nil, for: old) }
                    if scope == .tag(old) { scope = .tag(name) }
                }
            }
        }
        .notice((removingTag.map { String(localized: "Remove “\($0)” from every notebook and page?") } ?? ""),
                isPresented: Binding(isPresent: $removingTag), message: (String(localized: "This can't be undone."))) {
            OwlAction("取消", role: .cancel) {}
            OwlAction("移除标签", role: .destructive) {
                guard let tag = removingTag else { return }
                if scope == .tag(tag) { scope = .all }
                store.renameTag(tag, to: nil)
                setColor(nil, for: tag)
            }
        }
        .sheet(item: $shelfDraft) { draft in
            SmartShelfEditor(draft: draft) { name, tags, match in
                if let shelf = draft.shelf {
                    store.updateSmartShelf(shelf.id, name: name, tags: tags, match: match)
                } else if let made = store.createSmartShelf(name: name, tags: tags, match: match) {
                    scope = .smart(made.id)
                }
            }
            .presentationCornerRadius(Radius.sheet)
            .appModels()
        }
    }

    /// A notebook held over a shelf for a moment opens it, so it can be dropped in among the others there.
    private func springLoad(_ id: UUID, held: Bool) {
        if held { hovering = id } else if hovering == id { hovering = nil }
        guard held, scope != .folder(id) else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            if hovering == id { scope = .folder(id) }
        }
    }

    private func tagRow(_ tag: TagCount) -> some View {
        HStack {
            RoundedRectangle(cornerRadius: 3).fill(cloth(tag.name).color).frame(width: 14, height: 14)
            row(tag.name, icon: "tag", count: tag.count)
        }
            .accessibilityLabel(String(localized: "\(tag.name), tag, \(tag.count) notebooks"))
            .accessibilityIdentifier("tag.\(tag.name)")
    }

    private func smartRow(_ shelf: SmartShelf) -> some View {
        row(shelf.name, icon: "line.3.horizontal.decrease.circle", count: nil)
            .accessibilityLabel(String(localized: "\(shelf.name), smart shelf"))
            .accessibilityValue(Text(shelf.tags.formatted(.list(type: shelf.match == .all ? .and : .or))))
            .accessibilityIdentifier("smart.\(shelf.name)")
    }

    @ViewBuilder
    private func tagMenu(_ tag: TagCount) -> some View {
        OwlLunaMenu {
            ForEach(ClothColor.allCases) { choice in
                Button { setColor(choice, for: tag.name) } label: {
                    Label { Text(choice.displayName) } icon: { SpineChip(cloth: choice, width: 12) }
                }
            }
        } label: { Label("标签颜色", systemImage: "paintpalette") }
        Button { tagName = tag.name; renamingTag = tag.name } label: { Label("Rename Tag…", systemImage: "pencil") }
        Button(role: .destructive) { removingTag = tag.name } label: { Label("Remove Tag from Everything", systemImage: "tag.slash") }
    }

    @ViewBuilder
    private func smartMenu(_ shelf: SmartShelf, tags: [TagCount]) -> some View {
        Button { shelfDraft = SmartShelfDraft(shelf: shelf, tags: tags.map(\.name)) } label: { Label("Edit…", systemImage: "pencil") }
        Button(role: .destructive) {
            if scope == .smart(shelf.id) { scope = .all }
            store.deleteSmartShelf(shelf.id)
        } label: { Label("Delete", systemImage: "trash") }
    }

    private func row(_ title: String, icon: String, count: Int?, bounces: Int = 0) -> some View {
        HStack {
            if dynamicTypeSize.isAccessibilitySize {
                Text(title)
            } else {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: icon)
                        .legacyBounce(value: bounces)
                        .legacyRemoveSymbolEffects(reduceMotion)
                        .foregroundStyle(RowInk(resting: .sidebarTint))
                }
            }
            Spacer()
            countLabel(count)
        }
        .foregroundStyle(RowInk(resting: .ink))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count.map { $0 > 0 ? "\(title), \($0)" : title } ?? title)
        .accessibilityAddTraits(.isButton)
    }

    /// A row's count, left off when there's none and at the accessibility sizes.
    @ViewBuilder
    private func countLabel(_ count: Int?) -> some View {
        if let count, count > 0, !dynamicTypeSize.isAccessibilitySize {
            // Formatted here: a Text given a format style resolves it through an attributed string, slow at launch.
            Text(count.formatted(.number.locale(locale))).font(.subheadline.monospacedDigit())
        }
    }

    /// The words of a button that adds a shelf, with its symbol unless the text is at an accessibility size.
    private func addLabel(_ title: LocalizedStringKey, systemImage: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                Text(title)
            } else {
                Label(title, systemImage: systemImage)
            }
        }
        .sidebarInset()
    }

    /// A folder inside another is indented under it; one that holds folders has a chevron that folds them away.
    private func folderRow(_ folder: FolderRecord, row: FolderTree.Row, tree: FolderTree, strip: [String], count: Int) -> some View {
        let folded = collapsed.contains(folder.id)
        return HStack(spacing: Space.x3) {
            SpineChip(cloth: folder.cloth)
            VStack(alignment: .leading, spacing: 4) {
                Text(folder.name).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                if !strip.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(strip, id: \.self) { key in
                            RoundedRectangle(cornerRadius: 2).fill(cloth(key).color).frame(width: 12, height: 6)
                        }
                    }.accessibilityHidden(true)
                }
            }
            Spacer()
            countLabel(count)
            if row.hasChildren {
                Button { withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { toggle(folder) } } label: {
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .rotationEffect(.degrees(folded ? -90 : 0))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .padding(-8)
                .foregroundStyle(RowInk(resting: .textSecondary))
                .accessibilityHidden(true)
            }
        }
        .padding(.leading, CGFloat(row.depth) * Space.x4)
        .foregroundStyle(RowInk(resting: .ink))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(folder.name), folder, \(count) notebooks"))
        .accessibilityValue(tree.parent(of: folder.id).map { String(localized: "Inside \(tree.name(of: $0))") } ?? "")
        .accessibilityAddTraits(.isButton)
        .accessibilityActions {
            if row.hasChildren { Button(folded ? "Show Folders Inside" : "Hide Folders Inside") { toggle(folder) } }
        }
        .accessibilityIdentifier("folder.\(folder.name)")
    }

    @ViewBuilder
    private func folderMenu(_ folder: FolderRecord, tree: FolderTree) -> some View {
        Button { addingTo = folder.id } label: { Label("Add Notebooks…", systemImage: "books.vertical") }
        Button { folderName = folder.name; editingFolder = folder } label: { Label("Rename", systemImage: "pencil") }
        if tree.canAddFolder(inside: folder.id) {
            Button { folderName = ""; creatingInside = folder; creatingFolder = true } label: { Label("New Folder Inside", systemImage: "folder.badge.plus") }
        }
        let places = folders.filter { $0.id != folder.parentID && tree.canMove(folder.id, into: $0.id) }
        if folder.parentID != nil || !places.isEmpty {
            OwlLunaMenu {
                if folder.parentID != nil {
                    Button { store.moveFolder(folder, into: nil) } label: { Label("Top Level", systemImage: "arrow.up.to.line") }
                }
                ForEach(places) { place in
                    Button(tree.path(of: place.id)) { store.moveFolder(folder, into: place) }
                }
            } label: { Label("Move Into", systemImage: "arrow.turn.down.right") }
        }
        Button { store.sortFoldersByName(folders) } label: { Label("Sort Shelves A to Z", systemImage: "textformat") }
        OwlLunaMenu {
            OwlLunaPicker(selection: Binding(get: { folder.cloth }, set: { store.setCloth($0, for: folder) })) {
                ForEach(ClothColor.allCases) { cloth in
                    Label { Text(cloth.displayName) } icon: { SpineChip(cloth: cloth, width: 12) }.owlLunaTag(cloth)
                }
            }
        } label: { Label("Spine Colour", systemImage: "paintpalette") }
        Button(role: .destructive) {
            if scope == .folder(folder.id) { scope = .all }
            changes.deleteFolder(folder, in: store, undoManager: undoManager)
        } label: { Label("Delete Folder", systemImage: "trash") }
    }
}

private extension View {
    /// Tags a row with its scope, and lays the one on show on cloth cut as square as the controls. The cloth stands in for the focus ring.
    func scoped(_ value: LibraryScope, chosen: LibraryScope?) -> some View {
        sidebarInset()
            .owlLunaTag(value)
            .environment(\.rowChosen, value == chosen)
            .background(CellFocusRing(shown: false))
            .listRowBackground(RowCloth().opacity(value == chosen ? 1 : 0).padding(.horizontal, Space.x2))
    }

    /// A Mac's list sets a row's words on the edge of the chosen row's cloth; this keeps them inside it, as an iPad's margins do.
    func sidebarInset() -> some View {
        padding(.horizontal, Device.isMac ? Space.x2 : 0)
    }
}

private extension EnvironmentValues {
    var rowChosen: Bool {
        get { self[LegacyRowChosenKey.self] }
        set { self[LegacyRowChosenKey.self] = newValue }
    }
}

/// A sidebar row's colour: its own at rest, the cloth's ink on the row that is chosen.
private struct RowInk: ShapeStyle {
    let resting: Color

    func resolve(in environment: EnvironmentValues) -> Color { environment.rowChosen ? .onPrimaryCloth : resting }
}

/// The cobalt cloth under the chosen row, woven and edged like the cloth buttons.
private struct RowCloth: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle.plate
        shape.fill(Color.primaryCloth)
            .overlay {
                if contrast != .increased {
                    shape.fill(ImagePaint(image: ClothWeave.tile, scale: 1))
                    shape.strokeBorder(ClothWeave.bevel, lineWidth: 1)
                }
            }
    }
}

/// Shows or hides the focus ring UIKit draws round the list cell this sits in, which `focusEffectDisabled` doesn't reach.
private struct CellFocusRing: UIViewRepresentable {
    let shown: Bool

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { probe.shown = shown }

    final class Probe: UIView {
        var shown = true { didSet { apply() } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            guard let cell = sequence(first: self as UIView, next: \.superview).first(where: { $0 is UICollectionViewCell }),
                  (cell.focusEffect != nil) != shown else { return }
            cell.focusEffect = shown ? UIFocusHaloEffect() : nil
        }
    }
}

/// The sidebar's bar tints whatever sits in it on iPadOS 26 and later, so there the title and its buttons are a row of their own.
private struct SidebarHeader<Buttons: View>: ViewModifier {
    @ViewBuilder var buttons: Buttons

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) {
                    HStack(spacing: Space.x2) {
                        // On a Mac the traffic lights are here.
                        if !Device.isMac {
                            Text("OwlLuna")
                                .font(.headline)
                                .foregroundStyle(Color.ink)
                                .lineLimit(1)
                                .accessibilityAddTraits(.isHeader)
                        }
                        Spacer(minLength: Space.x2)
                        buttons.buttonStyle(.plateIcon)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .padding(.leading, Space.x5)
                    .padding(.trailing, Space.x3)
                    .padding(.top, MacTitlebar.headerTopPadding)
                    .padding(.bottom, Space.x2)
                    .background(Color.surface)
                }
        } else {
            content
                .barGround(.surface)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) { buttons.buttonStyle(.plateIcon) }
                }
        }
    }
}

struct SpineChip: View {
    let cloth: ClothColor
    var width: CGFloat = 7
    var body: some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(cloth.color)
            .frame(width: width, height: 20)
            .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.2)).frame(width: 2) }
            .clipShape(RoundedRectangle(cornerRadius: 1.5))
            .overlay { RoundedRectangle(cornerRadius: 1.5).strokeBorder(RowInk(resting: .hairline), lineWidth: 1) }
            .accessibilityHidden(true)
    }
}

private struct LegacyRowChosenKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}
