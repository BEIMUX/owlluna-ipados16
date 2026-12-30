import SwiftUI
import PDFKit

extension NotebookPage {
    /// The bookmark's name, empty when it hasn't been given one; nil when the page isn't bookmarked.
    var bookmark: String? {
        get { extra["bookmark"]?.stringValue }
        set { extra["bookmark"] = newValue.map(JSONValue.string) }
    }

    /// What a bookmark is called in lists: its name, the journal date, or the page number.
    func bookmarkTitle(number: Int) -> String {
        if let bookmark, !bookmark.isEmpty { return bookmark }
        if let spoken = day.flatMap(DailyJournal.spokenDay) { return spoken }
        return String(localized: "Page \(number)")
    }
}

extension NotebookDocument {
    /// One undo step for any change to a page's pictures and stickers, or for a whole `run` of them.
    func updateItems(onPage pageID: UUID, actionName: String, run: UUID? = nil, _ change: (inout [PageItem]) -> Void) {
        guard let index = index(of: pageID) else { return }
        var items = pages[index].items
        change(&items)
        // Connectors follow their objects in the same undo step: moving or
        // deleting a bound object updates (or freezes) the line with it, so
        // one undo restores object and line together, rebound.
        items = OwlConnectorLayout.reconciled(items)
        guard items != pages[index].items else { return }
        updatePage(pageID, actionName: actionName, run: run) { $0.items = items }
    }

    /// Whether any page is a page of an imported PDF, whose text can be selected.
    var hasPDFPages: Bool {
        pages.contains { if case .pdf = $0.background { true } else { false } }
    }

    func setBookmark(_ name: String?, forPage pageID: UUID) {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = index(of: pageID), pages[index].bookmark != name else { return }
        updatePage(pageID, actionName: name == nil ? String(localized: "Remove Bookmark") : String(localized: "Bookmark")) { $0.bookmark = name }
    }
}

struct OutlineEntry: Identifiable, Hashable, Sendable {
    /// Its place in the list.
    let id: Int
    let title: String
    let level: Int
    let pageID: UUID
    /// The entry this one is listed under.
    var parent: Int?
}

/// The table of contents an imported PDF came with, mapped onto the notebook's pages.
enum PDFOutlineReader {
    static func entries(pages: [NotebookPage], assets: URL) -> [OutlineEntry] {
        var pageIDs: [String: [Int: UUID]] = [:]
        var files: [String] = []
        for page in pages {
            guard case .pdf(let file, let index) = page.background else { continue }
            if pageIDs[file] == nil { files.append(file) }
            pageIDs[file, default: [:]][index] = page.id
        }
        var entries: [OutlineEntry] = []
        for file in files {
            guard let pdf = PDFDocument(url: assets.appending(path: file)), let root = pdf.outlineRoot, let ids = pageIDs[file] else { continue }
            collect(root, depth: 0, under: nil, in: pdf, ids: ids, into: &entries)
        }
        return entries
    }

    /// An entry whose own page is gone is left out, and what was under it moves up to the nearest entry still listed.
    private static func collect(_ node: PDFOutline, depth: Int, under parent: OutlineEntry?, in pdf: PDFDocument, ids: [Int: UUID],
                                into entries: inout [OutlineEntry]) {
        for index in 0..<node.numberOfChildren {
            guard let child = node.child(at: index), entries.count < 2000 else { continue }
            let title = child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var listed = parent
            if !title.isEmpty, let page = child.destination?.page, let pageID = ids[pdf.index(for: page)] {
                let entry = OutlineEntry(id: entries.count, title: title, level: min(parent.map { $0.level + 1 } ?? 0, 4), pageID: pageID, parent: parent?.id)
                entries.append(entry)
                listed = entry
            }
            if depth < 6 { collect(child, depth: depth + 1, under: listed, in: pdf, ids: ids, into: &entries) }
        }
    }
}

/// A PDF's contents with chapters that fold: which entries are on show, and which one a page falls under.
struct OutlineFolds: Equatable {
    private(set) var entries: [OutlineEntry] = []
    private(set) var folded: Set<Int> = []
    private var parents: Set<Int> = []

    /// Every entry with others under it starts folded.
    init(_ entries: [OutlineEntry] = []) {
        self.entries = entries
        parents = Set(entries.compactMap(\.parent))
        folded = parents
    }

    func hasParts(_ entry: OutlineEntry) -> Bool { parents.contains(entry.id) }
    func isFolded(_ entry: OutlineEntry) -> Bool { folded.contains(entry.id) }
    mutating func foldAll(_ fold: Bool) { folded = fold ? parents : [] }

    /// The entries with nothing folded over them, in order.
    var shown: [OutlineEntry] {
        var hidden = Set<Int>()
        return entries.filter { entry in
            guard let parent = entry.parent, folded.contains(parent) || hidden.contains(parent) else { return true }
            hidden.insert(entry.id)
            return false
        }
    }

    mutating func toggle(_ entry: OutlineEntry) {
        guard hasParts(entry) else { return }
        if folded.remove(entry.id) == nil { folded.insert(entry.id) }
    }

    /// Unfolds `entry` and everything it is listed under.
    mutating func open(to entry: OutlineEntry) {
        folded.remove(entry.id)
        for above in chain(above: entry) { folded.remove(above.id) }
    }

    /// The entry a page falls under: the last one that begins on that page or before it.
    func entry(holding page: Int, places: [UUID: Int]) -> OutlineEntry? {
        var found: (entry: OutlineEntry, start: Int)?
        for entry in entries {
            guard let start = places[entry.pageID], start <= page, start >= found?.start ?? 0 else { continue }
            found = (entry, start)
        }
        return found?.entry
    }

    /// The row to mark for a page: the entry it falls under, or the folded one that entry is put away in.
    func mark(for page: Int, places: [UUID: Int]) -> OutlineEntry? {
        guard let entry = entry(holding: page, places: places) else { return nil }
        return chain(above: entry).last { folded.contains($0.id) } ?? entry
    }

    /// What `entry` is listed under, the nearest first.
    private func chain(above entry: OutlineEntry) -> [OutlineEntry] {
        var chain: [OutlineEntry] = [], below = entry
        while let id = below.parent, id < below.id, let above = entries.first(where: { $0.id == id }) {
            chain.append(above)
            below = above
        }
        return chain
    }
}

extension NotebookDocument {
    /// Where each page is in the notebook.
    var places: [UUID: Int] {
        Dictionary(pages.enumerated().map { ($0.element.id, $0.offset) }) { first, _ in first }
    }
}

/// The navigator's second tab: the pages you bookmarked, then the pages you tagged.
struct NotebookBookmarks: View {
    @ObservedObject var session: EditorSession
    let open: (Int) -> Void
    @State private var renaming: UUID?
    @State private var name = ""

    private var document: NotebookDocument { session.document }

    private func pages(where include: (NotebookPage) -> Bool) -> [(index: Int, page: NotebookPage)] {
        document.pages.enumerated().filter { include($0.element) }.map { (index: $0.offset, page: $0.element) }
    }

    var body: some View {
        let bookmarks = pages(where: { $0.bookmark != nil }), tagged = pages(where: { !$0.tags.isEmpty })
        Group {
            if bookmarks.isEmpty, tagged.isEmpty {
                ScrollView {
                    EmptyPlate("No Bookmarks Yet", systemImage: "bookmark",
                               message: Text("Tap the small ribbon beside the page number to bookmark a page. Bookmarks and tagged pages are listed here."))
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                Ledger {
                    if !bookmarks.isEmpty {
                        LegacyPanelSection {
                            ForEach(bookmarks, id: \.page.id) { item in bookmarkRow(item.page, at: item.index) }
                        } header: {
                            Text("Bookmarks")
                        }
                    }
                    if !tagged.isEmpty { TaggedPagesSection(pages: tagged, open: open) }
                }
            }
        }
        .notice("书签名称", isPresented: Binding(isPresent: $renaming)) {
            OwlField("名称", text: $name)
            OwlAction("取消", role: .cancel) {}
            OwlAction("保存") { if let renaming { document.setBookmark(name, forPage: renaming) } }
        }
        .accessibilityIdentifier("navigator.bookmarks")
    }

    private func bookmarkRow(_ page: NotebookPage, at index: Int) -> some View {
        Button { open(index) } label: {
            HStack(spacing: Space.x3) {
                Image(systemName: "bookmark.fill").foregroundStyle(Color.mustard).accessibilityHidden(true)
                Text(page.bookmarkTitle(number: index + 1)).foregroundStyle(Color.ink)
                Spacer(minLength: Space.x3)
                Text(index + 1, format: .number).monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("\(page.bookmarkTitle(number: index + 1)), page \(index + 1)"))
        .accessibilityHint(Text("Opens this page"))
        .ledgerSwipe {
            if !document.isReadOnly {
                Button(role: .destructive) { removeBookmark(page) } label: { Label("Remove", systemImage: "bookmark.slash") }
                Button { rename(page) } label: { Label("Rename", systemImage: "pencil") }
            }
        }
        .heldMenu(Text("Bookmark"), when: !document.isReadOnly) {
            if !document.isReadOnly {
                Button { rename(page) } label: { Label("Rename…", systemImage: "pencil") }
                Button(role: .destructive) { removeBookmark(page) } label: { Label("Remove Bookmark", systemImage: "bookmark.slash") }
            }
        }
    }

    private func rename(_ page: NotebookPage) {
        name = page.bookmark ?? ""
        renaming = page.id
    }

    private func removeBookmark(_ page: NotebookPage) {
        document.setBookmark(nil, forPage: page.id)
    }
}

/// An outline entry added by hand in the page manager (B05): a title pointing at a page by ID, so
/// reordering pages renumbers it and deleting the page leaves it visibly in need of repair, not
/// pointing at whatever page took the place. `level` is its indent, 0 at the top.
struct OwlOutlineEntry: Identifiable, Equatable, Sendable {
    var id: UUID
    var title: String
    var pageID: UUID
    var level: Int
    var headingKey: String?

    init(id: UUID = UUID(), title: String, pageID: UUID, level: Int = 0) {
        self.id = id
        self.title = title
        self.pageID = pageID
        self.level = min(max(level, 0), 31)
    }

    init?(json: JSONValue) {
        guard let id = json["id"]?.uuidValue, let title = json["title"]?.stringValue,
              let pageID = json["page"]?.uuidValue else { return nil }
        self.init(id: id, title: title, pageID: pageID, level: json["level"]?.intValue ?? 0)
        headingKey = json["headingKey"]?.stringValue
    }

    var json: JSONValue {
        var fields: [String: JSONValue] = ["id": .string(id.uuidString), "title": .string(title),
                 "page": .string(pageID.uuidString), "level": .number(Double(level))]
        if let headingKey { fields["headingKey"] = .string(headingKey) }
        return .object(fields)
    }
}

/// 与旧版本相同的先序序列。移动与折叠以整棵子树为单位。
enum OwlOutlineTree {
    typealias Entry = OwlOutlineEntry

    static func end(_ rows: [Entry], _ index: Int) -> Int {
        var j = index + 1
        while j < rows.count && rows[j].level > rows[index].level { j += 1 }
        return j
    }

    static func shown(_ rows: [Entry], folded: Set<UUID>) -> [Int] {
        var result: [Int] = []
        var i = 0
        while i < rows.count {
            result.append(i)
            i = folded.contains(rows[i].id) ? end(rows, i) : i + 1
        }
        return result
    }

    static func moving(_ rows: [Entry], id: UUID, under parent: UUID?) -> [Entry]? {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return nil }
        let range = i..<end(rows, i)
        var rest = rows
        rest.removeSubrange(range)
        var level = 0, target = rest.count
        if let parent {
            guard let p = rest.firstIndex(where: { $0.id == parent }) else { return nil }
            level = rest[p].level + 1
            target = end(rest, p)
        }
        let delta = level - rows[i].level
        let branch = rows[range].map { row -> Entry in
            var copy = row
            copy.level += delta
            return copy
        }
        guard branch.allSatisfy({ $0.level < 32 }) else { return nil }
        rest.insert(contentsOf: branch, at: target)
        return rest
    }

    static func reordering(_ rows: [Entry], index i: Int, by step: Int) -> [Entry]? {
        let stop = end(rows, i)
        var target = stop
        if step < 0 {
            target = i - 1
            while target >= 0 && rows[target].level > rows[i].level { target -= 1 }
        }
        guard rows.indices.contains(target), rows[target].level == rows[i].level else { return nil }
        let a = min(target, i), b = max(target, i)
        let last = end(rows, b)
        var copy = rows
        copy.replaceSubrange(a..<last, with: Array(rows[b..<last]) + Array(rows[a..<b]))
        return copy
    }

    static func removing(_ rows: [Entry], at index: Int) -> [Entry] {
        var result = rows
        for i in (index + 1)..<end(rows, index) { result[i].level -= 1 }
        result.remove(at: index)
        return result
    }

    static func linked(_ saved: [Entry], headings: [Entry]) -> [Entry] {
        var fresh: [String: Entry] = [:]
        for row in headings { if let key = row.headingKey { fresh[key] = row } }
        var result: [Entry] = []
        var removed: [Int] = []
        for var row in saved {
            while let last = removed.last, last >= row.level { removed.removeLast() }
            if let key = row.headingKey {
                guard let current = fresh.removeValue(forKey: key) else { removed.append(row.level); continue }
                row.title = current.title
                row.pageID = current.pageID
            }
            row.level = min(max(0, row.level - removed.count), (result.last?.level ?? -1) + 1)
            result.append(row)
        }
        var ceiling = 0
        for var row in headings {
            guard let key = row.headingKey, fresh.removeValue(forKey: key) != nil else { continue }
            row.level = min(row.level, ceiling)
            ceiling = row.level + 1
            result.append(row)
        }
        return result
    }
}
