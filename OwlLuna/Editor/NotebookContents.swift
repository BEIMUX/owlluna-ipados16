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
    @State private var renaming: OwlOutlineEntry?
    @State private var draftTitle = ""

    private var document: NotebookDocument { session.document }

    var body: some View {
        let places = document.places
        let shown = folds.shown.filter { places[$0.pageID] != nil }
        let here = folds.mark(for: session.currentPage, places: places)?.id
        // A list with nothing to fold keeps no column for the chevrons.
        let folding = folds.entries.contains { $0.parent != nil }
        let manual = document.owlOutline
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
                if !headingRows.isEmpty {
                    LegacyPanelSection {
                        ForEach(headingRows, id: \.heading.id) { row in
                            Button {
                                OwlHeadingIndex.pushBack(row.heading.id)
                                headingTick += 1
                                openHeading(row)
                            } label: {
                                HStack(alignment: .lastTextBaseline, spacing: Space.x2) {
                                    Text(row.heading.title)
                                        .font(row.page == session.currentPage ? .body.weight(.semibold) : .body)
                                        .foregroundStyle(Color.ink)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .layoutPriority(1)
                                    Spacer(minLength: Space.x2)
                                    Text("\(row.page + 1)")
                                        .font(.body.monospacedDigit())
                                        .foregroundStyle(Color.textSecondary)
                                }
                                .padding(.leading, CGFloat(max(row.heading.level - 1, 0)) * 16)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("navigator.heading.\(row.heading.id)")
                        }
                        if headingBackAvailable {
                            Button {
                                if let id = OwlHeadingIndex.popBack(),
                                   let row = headingRows.first(where: { $0.heading.id == id }) {
                                    openHeading(row)
                                }
                                headingTick += 1
                            } label: {
                                Label("返回上一标题", systemImage: "arrow.uturn.backward")
                                    .foregroundStyle(Color.ink)
                            }
                            .accessibilityIdentifier("navigator.heading.back")
                        }
                    } header: {
                        Text("标题目录")
                    }
                }
                LegacyPanelSection {
                    ForEach(Array(manual.enumerated()), id: \.element.id) { index, entry in
                        manualRow(entry, at: index, of: manual, places: places)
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
        .notice("Add to Outline", isPresented: $adding,
                message: Text("Pointing at page \(session.currentPage + 1).")) {
            TextField("Title", text: $draftTitle)
        } actions: {
            Button("Cancel", role: .cancel) {}
            Button("Add", action: addCurrentPage)
                .disabled(draftTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .notice("Rename Outline Entry", isPresented: Binding(isPresent: $renaming)) {
            TextField("Title", text: $draftTitle)
        } actions: {
            Button("Cancel", role: .cancel) {}
            Button("Save", action: saveRename)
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
        document.setOwlOutline(document.owlOutline + [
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
        var entries = document.owlOutline
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
        document.setOwlOutline(entries)
    }

    private func manualRow(_ entry: OwlOutlineEntry, at index: Int, of entries: [OwlOutlineEntry],
                           places: [UUID: Int]) -> some View {
        let page = places[entry.pageID]
        let isHere = page == session.currentPage
        return Button {
            if let page { open(page) }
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
        .padding(.leading, CGFloat(entry.level) * Space.x5)
        .overlay(alignment: .leading) { if isHere { Rectangle().fill(Color.accentColor).frame(width: 3) } }
        .ledgerFlush()
        .accessibilityLabel(page.map { Text("\(entry.title), page \($0 + 1)") }
                            ?? Text("\(entry.title), page deleted"))
        .accessibilityHint(page == nil ? Text("Hold to point this entry at the page on show")
                                       : Text("Opens this page"))
        .heldMenu(Text(entry.title), when: !document.isReadOnly) {
            Button {
                draftTitle = entry.title
                renaming = entry
            } label: { Label("Rename…", systemImage: "pencil") }
            if page == nil, document.pages.indices.contains(session.currentPage) {
                Button {
                    update(entry.id) { $0.pageID = document.pages[session.currentPage].id }
                } label: { Label("Point at Current Page", systemImage: "scope") }
            }
            if index > 0 {
                Button { move(entry, by: -1) } label: { Label("Move Up", systemImage: "arrow.up") }
            }
            if index < entries.count - 1 {
                Button { move(entry, by: 1) } label: { Label("Move Down", systemImage: "arrow.down") }
            }
            if entry.level < 4, index > 0, entry.level <= entries[index - 1].level {
                Button { update(entry.id) { $0.level += 1 } } label: { Label("Indent", systemImage: "increase.indent") }
            }
            if entry.level > 0 {
                Button { update(entry.id) { $0.level -= 1 } } label: { Label("Outdent", systemImage: "decrease.indent") }
            }
            MenuBreak()
            Button(role: .destructive) {
                document.setOwlOutline(document.owlOutline.filter { $0.id != entry.id },
                                       actionName: String(localized: "Delete Outline Entry"))
            } label: { Label("Delete Entry", systemImage: "trash") }
        }
    }

    private func move(_ entry: OwlOutlineEntry, by step: Int) {
        var entries = document.owlOutline
        guard let index = entries.firstIndex(where: { $0.id == entry.id }),
              entries.indices.contains(index + step) else { return }
        entries.swapAt(index, index + step)
        document.setOwlOutline(entries)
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
        .notice("Rename Sub-page", isPresented: Binding(isPresent: $renaming)) {
            TextField("Name", text: $draftTitle)
        } actions: {
            Button("Cancel", role: .cancel) {}
            Button("Save", action: saveRename)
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
