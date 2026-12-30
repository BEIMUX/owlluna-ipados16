import SwiftUI

/// The navigator's Contents tab: the contents an imported PDF came with, set like a printed contents page,
/// and under it the outline added by hand (B05). Chapters fold, and the entry the page on show falls under
/// is marked. Hand entries point at pages by ID; deleting a page leaves its entry asking for repair.
struct NotebookContents: View {
    @ObservedObject var session: EditorSession
    @Binding var folds: OutlineFolds
    let open: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var adding = false
    @State private var headingTick = 0
    @State private var collapsed: Set<UUID> = []
    @State private var dropHint = ""
    @State private var renaming: OwlOutlineEntry?
    @State private var draftTitle = ""

    private var document: NotebookDocument { session.document }

    var body: some View {
        let places = document.places
        let shown = folds.shown.filter { places[$0.pageID] != nil }
        let here = folds.mark(for: session.currentPage, places: places)?.id
        // A list with nothing to fold keeps no column for the chevrons.
        let folding = folds.entries.contains { $0.parent != nil }
        let manual = treeRows
        ScrollViewReader { proxy in
            Ledger {
                if !shown.isEmpty {
                    LegacyPanelSection {
                        ForEach(shown) { entry in
                            row(entry, page: places[entry.pageID] ?? 0, isHere: entry.id == here, folding: folding)
                                .id(entry.id)
                        }
                    } header: {
                        Text("Contents")
                    }
                }
                LegacyPanelSection {
                    HStack {
                        Button("全部展开") { collapsed.removeAll(); folds.foldAll(false) }
                        Spacer()
                        Button("全部折叠") { collapsed = Set(manual.map(\.id)); folds.foldAll(true) }
                    }.buttonStyle(.borderless)
                    if headingBackAvailable {
                        Button("返回上一标题") {
                            if let id = OwlHeadingIndex.popBack(),
                               let row = headingRows.first(where: { $0.heading.id == id }) { openHeading(row) }
                            headingTick += 1
                        }
                    }
                    if !dropHint.isEmpty { Text(dropHint).font(.caption).foregroundStyle(Color.tomato) }
                    ForEach(OwlOutlineTree.shown(manual, folded: collapsed), id: \.self) { index in
                        treeRow(manual, index, places: places)
                    }
                    if !document.isReadOnly && !manual.isEmpty {
                        Text("拖到这里移至最外层").font(.caption)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(Color.well, in: RoundedRectangle.plate)
                            .dropDestination(for: String.self) { tokens, _ in drop(tokens, under: nil) }
                    }
                    if !document.isReadOnly {
                        Button {
                            draftTitle = currentPageTitle
                            adding = true
                        } label: {
                            Label("Add Current Page", systemImage: "plus")
                                .foregroundStyle(Color.ink)
                        }
                        .accessibilityHint(Text("Adds an outline entry pointing at the page on show"))
                        .accessibilityIdentifier("navigator.outline.add")
                    }
                } header: {
                    Text("Outline")
                } footer: {
                    if manual.isEmpty {
                        Text("Entries you add point at a page and stay with it when pages move. Hold an entry to rename, indent, reorder or delete it; deleting an entry never deletes its page.")
                    }
                }
            }
            .onAppear { if let here { proxy.scrollTo(here, anchor: .center) } }
        }
        .accessibilityIdentifier("navigator.contents")
        .notice("添加到大纲", isPresented: $adding,
                message: (String(localized: "Pointing at page \(session.currentPage + 1)."))) {
            OwlField("标题", text: $draftTitle)
            OwlAction("取消", role: .cancel) {}
            OwlAction("添加", action: addCurrentPage)
                .disabled(draftTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .notice("重命名大纲条目", isPresented: Binding(isPresent: $renaming)) {
            OwlField("标题", text: $draftTitle)
            OwlAction("取消", role: .cancel) {}
            OwlAction("保存", action: saveRename)
                .disabled(draftTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    /// D06 目录跳转： heading paragraphs across the notebook, in page
    /// order, each pointing at its page and text box.
    private var headingRows: [(page: Int, heading: OwlHeading)] {
        _ = headingTick
        return document.pages.enumerated().flatMap { index, page in
            OwlHeadingIndex.headings(in: page.items).map { (page: index, heading: $0) }
        }
    }

    private func key(_ heading: OwlHeading) -> String { heading.itemID.uuidString + "/" + heading.id }

    private var treeRows: [OwlOutlineEntry] {
        let entries = headingRows.map { row -> OwlOutlineEntry in
            var bytes = row.heading.itemID.uuid
            var paragraph = UUID(uuidString: row.heading.id)?.uuid ?? UUID(uuid: (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)).uuid
            withUnsafeMutableBytes(of: &bytes) { destination in
                withUnsafeBytes(of: &paragraph) { source in
                    for i in 0..<16 { destination[i] ^= source[i] }
                }
            }
            if UUID(uuidString: row.heading.id) == nil {
                bytes.14 ^= UInt8(truncatingIfNeeded: row.heading.line >> 8)
                bytes.15 ^= UInt8(truncatingIfNeeded: row.heading.line)
            }
            var entry = OwlOutlineEntry(id: UUID(uuid: bytes), title: row.heading.title,
                                        pageID: document.pages[row.page].id, level: row.heading.level - 1)
            entry.headingKey = key(row.heading)
            return entry
        }
        return OwlOutlineTree.linked(document.owlOutline, headings: entries)
    }

    private func drop(_ tokens: [String], under parent: UUID?) -> Bool {
        guard !document.isReadOnly, let token = tokens.first, token.hasPrefix("owl-outline/"),
              let id = UUID(uuidString: String(token.dropFirst(12))) else { return false }
        return reparent(id, under: parent)
    }

    @discardableResult private func reparent(_ id: UUID, under parent: UUID?) -> Bool {
        guard !document.isReadOnly,
              let result = OwlOutlineTree.moving(treeRows, id: id, under: parent) else {
            dropHint = "不能移入自身或子目录，目录最多可嵌套 32 层。"
            return false
        }
        document.setOwlOutline(result, actionName: "移动目录")
        if let parent { collapsed.remove(parent) }
        dropHint = ""
        headingTick += 1
        return true
    }

    private func treeRow(_ rows: [OwlOutlineEntry], _ index: Int, places: [UUID: Int]) -> some View {
        let entry = rows[index]
        let folded = collapsed.contains(entry.id)
        let parent = index + 1 < rows.count && rows[index + 1].level > entry.level
        return HStack(spacing: 2) {
            if parent {
                Button {
                    if folded { collapsed.remove(entry.id) } else { collapsed.insert(entry.id) }
                } label: {
                    Image(systemName: folded ? "chevron.right" : "chevron.down").frame(width: 32, height: 40)
                }.buttonStyle(.plain).accessibilityLabel(Text(folded ? "展开" : "折叠"))
            }
            manualRow(entry, at: index, of: rows, places: places)
            if !document.isReadOnly {
                Image(systemName: "line.3.horizontal").frame(width: 34, height: 40)
                    .contentShape(Rectangle()).draggable("owl-outline/" + entry.id.uuidString)
                    .accessibilityLabel(Text("拖动目录"))
            }
        }
        .padding(.leading, CGFloat(min(entry.level, 8)) * 14)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { tokens, _ in drop(tokens, under: entry.id) }
    }

    private func openHeading(_ row: (page: Int, heading: OwlHeading)) {
        let page = document.pages[row.page]
        open(row.page)
        if let target = page.items.first(where: { $0.id == row.heading.itemID }) {
            session.showVideoNote(on: page, at: target.center)
        }
    }

    private var headingBackAvailable: Bool {
        _ = headingTick
        return !(UserDefaults.standard.stringArray(forKey: "owlHeadingBackStack") ?? []).isEmpty
    }

    private var currentPageTitle: String {
        guard document.pages.indices.contains(session.currentPage) else { return "" }
        return document.pages[session.currentPage].bookmarkTitle(number: session.currentPage + 1)
    }

    private func addCurrentPage() {
        guard document.pages.indices.contains(session.currentPage) else { return }
        let title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        document.setOwlOutline(treeRows + [
            OwlOutlineEntry(title: title, pageID: document.pages[session.currentPage].id)
        ], actionName: String(localized: "Add Outline Entry"))
    }

    private func saveRename() {
        guard let renaming else { return }
        let title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        update(renaming.id) { $0.title = title }
    }

    private func update(_ id: UUID, _ change: (inout OwlOutlineEntry) -> Void) {
        var entries = treeRows
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
        document.setOwlOutline(entries)
    }

    private func manualRow(_ entry: OwlOutlineEntry, at index: Int, of entries: [OwlOutlineEntry],
                           places: [UUID: Int]) -> some View {
        let page = places[entry.pageID]
        let isHere = page == session.currentPage
        return Button {
            if let headingKey = entry.headingKey,
               let row = headingRows.first(where: { key($0.heading) == headingKey }) {
                OwlHeadingIndex.pushBack(row.heading.id)
                headingTick += 1
                openHeading(row)
            } else if let page { open(page) }
        } label: {
            HStack(alignment: .lastTextBaseline, spacing: Space.x2) {
                Text(entry.title)
                    .font(isHere ? .body.weight(.semibold) : .body)
                    .foregroundStyle(page == nil ? Color.textSecondary : Color.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                DotLeader()
                    .stroke(Color.textSecondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.01, 5]))
                    .frame(minWidth: Space.x4)
                    .frame(height: 1.5)
                if let page {
                    Text(page + 1, format: .number)
                        .font(.body.weight(isHere ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(isHere ? Color.ink : Color.textSecondary)
                } else {
                    Label("Page deleted", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Color.tomato)
                }
            }
        }
        .buttonStyle(ContentsRowStyle(leading: Space.x3))
        .accessibilityIdentifier("navigator.outline." + entry.id.uuidString)
        .overlay(alignment: .leading) { if isHere { Rectangle().fill(Color.accentColor).frame(width: 3) } }
        .ledgerFlush()
        .accessibilityLabel(page.map { Text("\(entry.title), page \($0 + 1)") }
                            ?? Text("\(entry.title), page deleted"))
        .accessibilityHint(page == nil ? Text("Hold to point this entry at the page on show")
                                       : Text("Opens this page"))
        .heldMenu(Text(entry.title), when: !document.isReadOnly) {
            if entry.headingKey == nil {
                Button {
                    draftTitle = entry.title
                    renaming = entry
                } label: { Label("重命名…", systemImage: "pencil") }
                if page == nil, document.pages.indices.contains(session.currentPage) {
                    Button {
                        update(entry.id) { $0.pageID = document.pages[session.currentPage].id }
                    } label: { Label("指向当前页", systemImage: "scope") }
                }
            }
            if let up = OwlOutlineTree.reordering(entries, index: index, by: -1) {
                Button { document.setOwlOutline(up) } label: { Label("上移", systemImage: "arrow.up") }
            }
            if let down = OwlOutlineTree.reordering(entries, index: index, by: 1) {
                Button { document.setOwlOutline(down) } label: { Label("下移", systemImage: "arrow.down") }
            }
            if let previous = entries.prefix(index).last(where: { $0.level <= entry.level }),
               previous.level == entry.level {
                Button { reparent(entry.id, under: previous.id) } label: { Label("缩进", systemImage: "increase.indent") }
            }
            if entry.level > 0 {
                Button {
                    let ancestor = entries.prefix(index).last { $0.level == entry.level - 2 }
                    reparent(entry.id, under: ancestor?.id)
                } label: { Label("减少缩进", systemImage: "decrease.indent") }
            }
            if entry.headingKey == nil {
                MenuBreak()
                Button(role: .destructive) {
                    document.setOwlOutline(OwlOutlineTree.removing(entries, at: index), actionName: "删除目录条目")
                } label: { Label("删除条目", systemImage: "trash") }
            }
        }
    }

    private func row(_ entry: OutlineEntry, page: Int, isHere: Bool, folding: Bool) -> some View {
        HStack(spacing: 0) {
            if folds.hasParts(entry) {
                foldButton(entry)
            } else if folding {
                Color.clear.frame(width: 44)
            }
            Button { open(page) } label: {
                HStack(alignment: .lastTextBaseline, spacing: Space.x2) {
                    Text(entry.title)
                        .font(entry.level == 0 || isHere ? .body.weight(.semibold) : .body)
                        .foregroundStyle(Color.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                    DotLeader()
                        .stroke(Color.textSecondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.01, 5]))
                        .frame(minWidth: Space.x4)
                        .frame(height: 1.5)
                    Text(page + 1, format: .number)
                        .font(.body.weight(isHere ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(isHere ? Color.ink : Color.textSecondary)
                }
            }
            .buttonStyle(ContentsRowStyle(leading: folding ? 0 : Space.x3))
            .accessibilityLabel(Text("\(entry.title), page \(page + 1)"))
            .accessibilityValue(isHere ? Text("Current") : Text(verbatim: ""))
            .accessibilityHint(Text("Opens this page"))
        }
        .padding(.leading, CGFloat(entry.level) * Space.x5)
        .overlay(alignment: .leading) { if isHere { Rectangle().fill(Color.accentColor).frame(width: 3) } }
        .ledgerFlush()
    }

    private func foldButton(_ entry: OutlineEntry) -> some View {
        let folded = folds.isFolded(entry)
        return Button {
            withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { folds.toggle(entry) }
        } label: {
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Color.textSecondary)
                .rotationEffect(.degrees(folded ? 0 : 90))
                .frame(width: 44)
                .frame(minHeight: 44, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(folded ? Text("Show Sections Under \(entry.title)") : Text("Hide Sections Under \(entry.title)"))
    }
}

/// The part of a contents row that opens its page: touched to the row's edges, and darker under the finger.
private struct ContentsRowStyle: ButtonStyle {
    let leading: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.leading, leading)
            .padding(.trailing, Space.x3)
            .padding(.vertical, Space.x2)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background { if configuration.isPressed { Color.well } }
            .contentShape(Rectangle())
    }
}

/// The dots a printed contents page runs from a title to its page number.
private struct DotLeader: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

/// The navigator's Sub-pages tab (ZoomNotes' Sub-pages view): the whole page hierarchy as a tree.
/// Triangles fold a page's sub-pages away, a tap opens the page, and holding a sub-page renames it
/// or lifts it back to the top level. Pages whose parent is gone stand at the top, marked.
struct SubpageTree: View {
    @ObservedObject var session: EditorSession
    let open: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var folded: Set<UUID> = []
    @State private var renaming: UUID?
    @State private var draftTitle = ""

    private var document: NotebookDocument { session.document }

    var body: some View {
        let pages = document.pages
        let ids = Set(pages.map(\.id))
        let children = Dictionary(grouping: pages.filter { $0.owlParentID.map(ids.contains) == true },
                                  by: { $0.owlParentID! })
        let roots = pages.filter { $0.owlParentID.map(ids.contains) != true }
        Ledger {
            LegacyPanelSection {
                ForEach(roots) { page in
                    rows(page, level: 0, children: children, seen: [])
                }
            } header: {
                Text("Sub-pages")
            } footer: {
                Text("Sub-pages sit under the page they belong to. Hold one to rename it or move it back to the top level.")
            }
        }
        .accessibilityIdentifier("navigator.subpages")
        .notice("重命名子页面", isPresented: Binding(isPresent: $renaming)) {
            OwlField("名称", text: $draftTitle)
            OwlAction("取消", role: .cancel) {}
            OwlAction("保存", action: saveRename)
        }
    }

    /// One page and, unless folded, everything under it. `seen` keeps a parent cycle from recursing forever.
    private func rows(_ page: NotebookPage, level: Int, children: [UUID: [NotebookPage]],
                      seen: Set<UUID>) -> AnyView {
        let kids = children[page.id] ?? []
        return AnyView(Group {
            row(page, level: level, hasChildren: !kids.isEmpty)
            if !folded.contains(page.id), !seen.contains(page.id) {
                ForEach(kids) { child in
                    rows(child, level: level + 1, children: children, seen: seen.union([page.id]))
                }
            }
        })
    }

    private func row(_ page: NotebookPage, level: Int, hasChildren: Bool) -> some View {
        let index = document.index(of: page.id) ?? 0
        let isCurrent = index == session.currentPage
        let orphan = page.owlParentID != nil && level == 0
        return HStack(spacing: 0) {
            if hasChildren {
                Button {
                    withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) {
                        if folded.remove(page.id) == nil { folded.insert(page.id) }
                    }
                } label: {
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Color.textSecondary)
                        .rotationEffect(.degrees(folded.contains(page.id) ? 0 : 90))
                        .frame(width: 36)
                        .frame(minHeight: 44, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(folded.contains(page.id) ? Text("Show Sub-pages") : Text("Hide Sub-pages"))
            } else {
                Color.clear.frame(width: 36)
            }
            Button { open(index) } label: {
                HStack(spacing: Space.x2) {
                    Image(systemName: level == 0 ? "doc" : "doc.on.doc")
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityHidden(true)
                    Text(title(of: page, number: index + 1))
                        .font(isCurrent ? .body.weight(.semibold) : .body)
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                    if orphan {
                        Text("Parent deleted").font(.footnote).foregroundStyle(Color.tomato)
                    }
                    Spacer(minLength: Space.x3)
                    Text(index + 1, format: .number).monospacedDigit().foregroundStyle(Color.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(ContentsRowStyle(leading: 0))
            .accessibilityLabel(Text("\(title(of: page, number: index + 1)), page \(index + 1)"))
            .accessibilityHint(Text("Opens this page"))
        }
        .padding(.leading, CGFloat(level) * Space.x5)
        .overlay(alignment: .leading) { if isCurrent { Rectangle().fill(Color.accentColor).frame(width: 3) } }
        .ledgerFlush()
        .heldMenu(Text(title(of: page, number: index + 1)), when: !document.isReadOnly && level > 0) {
            Button {
                draftTitle = page.owlSubTitle ?? ""
                renaming = page.id
            } label: { Label("Rename…", systemImage: "pencil") }
            Button {
                document.setParent(of: [page.id], to: nil,
                                   actionName: String(localized: "Move to Top Level"))
            } label: { Label("Move to Top Level", systemImage: "arrow.turn.up.left") }
        }
    }

    private func title(of page: NotebookPage, number: Int) -> String {
        if let title = page.owlSubTitle, !title.isEmpty { return title }
        return page.bookmarkTitle(number: number)
    }

    private func saveRename() {
        guard let renaming else { return }
        let name = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        document.updatePage(renaming, actionName: String(localized: "子页面改名")) {
            $0.owlSubTitle = name.isEmpty ? nil : name
        }
    }
}
