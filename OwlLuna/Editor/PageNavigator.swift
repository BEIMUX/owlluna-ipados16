import SwiftUI

struct PageNavigator: View {
    @ObservedObject var session: EditorSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var goToPage = ""
    @FocusState private var goToFocused: Bool
    @State private var tab = Tab.pages
    @State private var folds = OutlineFolds()
    @State private var barRoom = CGFloat.infinity
    @State private var tabsWidth: CGFloat = 0
    @State private var doneWidth: CGFloat = 0
    @State private var tagging: TagTarget?
    /// The pages ticked while selecting, nil while not selecting. A fresh navigator never is.
    @State private var selection: PageSelection?
    @State private var confirmingDelete = false
    @State private var duplicating = false
    @State private var selectAllWidth: CGFloat = 0
    @State private var countWidth: CGFloat = 0
    @State private var footWidth: CGFloat = 0
    /// Counts the moves made from the Move card, each of which the grid scrolls to.
    @State private var landings = 0
    /// An export of just the ticked pages, on its way.
    @State private var exportJob: ExportJob?
    @EnvironmentObject private var store: LibraryStore
    @ObservedObject private var pageClipboard = OwlPageClipboard.shared
    @State private var pickingMoveTarget = false
    @State private var pageActionNotice: String?
    /// Grid or list in the Pages tab; the grid reads the same key.
    @AppStorage("owlPageManagerListLayout") private var listLayout = false

    enum Tab { case pages, bookmarks, contents, subpages }

    private var document: NotebookDocument { session.document }
    private var currentPage: Int { session.currentPage }
    /// Contents is always there (hand-added outline entries live in it); Sub-pages joins once the
    /// notebook has a sub-page to show in its tree.
    private var hasSubpages: Bool { document.pages.contains { $0.owlParentID != nil } }
    private var tabs: [Tab] {
        hasSubpages ? [.pages, .bookmarks, .contents, .subpages] : [.pages, .bookmarks, .contents]
    }
    /// The tabs leave a phone's bar no room beside Select, the layout toggle, Add and Done, so
    /// there they take a row under it. The reserve is those trailing buttons and their spacing.
    private var tabsFitBar: Bool { barRoom >= tabsWidth + doneWidth + 240 }
    /// Larger text, longer words and narrow windows leave no room for the field beside the tabs, so there it sits under the bar.
    private var goToFitsBar: Bool { tabsFitBar && dynamicTypeSize <= .large && barRoom >= goToWidth + tabsWidth + doneWidth + 240 }
    private let goToWidth: CGFloat = 176
    private var selecting: Bool { selection != nil }
    private var pageIDs: [UUID] { document.pages.map(\.id) }
    private var everyPageSelected: Bool { (selection?.count ?? 0) > 0 && selection?.count == document.pages.count }
    /// Select All keeps its words where the bar has room for them beside the count and Done.
    private var selectAllFitsBar: Bool { barRoom >= selectAllWidth + countWidth + doneWidth + 140 }
    /// The foot bar's actions keep their words where all six fit, and show their symbols where they don't.
    private var footWordsFit: Bool { barRoom >= footWidth + 64 }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .pages:
            PageGrid(session: session, selection: $selection, landings: landings, open: open)
                .safeAreaInset(edge: .top, spacing: 0) { if !goToFitsBar, !selecting { goToRow } }
        case .bookmarks: NotebookBookmarks(session: session, open: open)
        case .contents: NotebookContents(session: session, folds: $folds, open: open)
        case .subpages: SubpageTree(session: session, open: open)
        }
    }

    private var measuredContent: some View {
        tabContent
            .safeAreaInset(edge: .top, spacing: 0) { if !tabsFitBar, !selecting { tabsRow } }
            .background(Color.desk)
            .background {
                tabPicker(inBar: true)
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tabsWidth = $0 }
                    .hidden()
                if let selection { selectionMeasures(selection) }
            }
            .background {
                if let selection, !document.isReadOnly {
                    PageSelectionKeys(everything: everyPageSelected, canDelete: !selection.isEmpty, undoManager: document.undoManager,
                                      selectAll: { animated { self.selection?.selectAll(pageIDs) } },
                                      done: endSelection, delete: { confirmingDelete = true },
                                      released: { session.canvas?.reclaimKeys() })
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barRoom = $0 }
    }

    var body: some View {
        NavigationStack {
            measuredContent
            .task(id: document.pages.count) { await session.readContents() }
            .legacyOnChange(of: session.contents, initial: true) { _, entries in
                var fresh = OutlineFolds(entries)
                if let here = fresh.entry(holding: currentPage, places: document.places) { fresh.open(to: here) }
                folds = fresh
            }
            .legacyOnChange(of: tab) { _, _ in selection = nil }
            .legacyOnChange(of: hasSubpages) { _, has in if !has, tab == .subpages { tab = .pages } }
            .legacyOnChange(of: pageIDs) { _, ids in selection?.keep(only: ids) }
            .legacyOnChange(of: selecting, initial: true) { _, on in if on, document.isReadOnly { selection = nil } }
            .navigationTitle(Text(document.pageCountText))
            .navigationBarTitleDisplayMode(.inline)
            .barGround(Color.desk)
            .toolbar {
                if let selection {
                    PageSelectionTopBar(count: selection.count, everything: everyPageSelected, words: selectAllFitsBar,
                                        selectAll: { animated { self.selection?.selectAll(pageIDs) } },
                                        deselectAll: { animated { self.selection?.clear() } },
                                        invert: { animated { self.selection?.invert(in: pageIDs) } },
                                        done: endSelection, doneWidth: { doneWidth = $0 })
                } else {
                    browsingBar
                }
            }
            .toolbar {
                if selection != nil {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        pageActionsMenu
                    }
                    .boardBackground()
                }
            }
            .toolbar {
                if let selection {
                    PageSelectionFootBar(count: selection.count, pageCount: document.pages.count, words: footWordsFit, isDuplicating: duplicating,
                                         move: movePicked, duplicate: duplicatePicked,
                                         tag: { tagging = .pages(picked()) },
                                         export: exportPicked,
                                         insertBefore: { insertBesidePicked(before: true) },
                                         insertAfter: { insertBesidePicked(before: false) },
                                         bookmark: picked().count == 1 ? toggleBookmarkPicked : nil,
                                         bookmarked: picked().first.flatMap { id in
                                             document.pages.first { $0.id == id }?.bookmark
                                         } != nil,
                                         makeSubpages: canMakeSubpages ? makePickedSubpages : nil,
                                         promote: picked().contains(where: { id in
                                             document.pages.first { $0.id == id }?.owlParentID != nil
                                         }) ? promotePicked : nil,
                                         delete: { confirmingDelete = true })
                }
            }
            .notice(deleteTitle, isPresented: $confirmingDelete, message: deleteMessage) {
                Button("Cancel", role: .cancel) {}
                Button(role: .destructive, action: deletePicked) {
                    (selection?.count ?? 0) == 1 ? Text("Delete Page") : Text("Delete Pages")
                }
            }
            .sheet(isPresented: $pickingMoveTarget) {
                BesidePicker(current: document.id, title: "搬到哪一本") { targetID in
                    let ids = picked()
                    Task {
                        pageActionNotice = await session.movePages(ids, toNotebook: targetID, store: store)
                            ?? "已搬到目标笔记本末尾。"
                        if pageActionNotice?.hasPrefix("已搬") == true { endSelection() }
                    }
                }
                .presentationCornerRadius(Radius.sheet)
                .appModels()
            }
            .notice("页面操作", isPresented: Binding(get: { pageActionNotice != nil },
                                                    set: { if !$0 { pageActionNotice = nil } }),
                    message: Text(pageActionNotice ?? "")) {
                Button("好", role: .cancel) { pageActionNotice = nil }
            }
            .sheet(item: $exportJob) { job in
                ExportSheet(job: job).presentationCornerRadius(Radius.sheet).appModels()
            }
            .sheet(item: $tagging, onDismiss: { if selecting { endSelection() } }) { target in
                EditorTagSheet(document: document, target: target)
                    .presentationCornerRadius(Radius.sheet)
                    .appModels()
                    .presentationDetents([.medium, .large])
                    .presentationBackground(Color.surface)
            }
        }
        .interactiveDismissDisabled(selection?.isEmpty == false)
    }

    @ToolbarContentBuilder
    private var browsingBar: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            HStack(spacing: Space.x2) {
                if tab == .pages {
                    Button { listLayout.toggle() } label: {
                        Label(listLayout ? "Grid" : "List",
                              systemImage: listLayout ? "square.grid.2x2" : "list.bullet")
                    }
                    .buttonStyle(.plateIcon)
                    .accessibilityHint(Text(listLayout ? "Shows pages as a grid of thumbnails"
                                                       : "Shows pages as a list"))
                    .accessibilityIdentifier("navigator.layout")
                    Button {
                        animated { selection = PageSelection() }
                    } label: {
                        Label("Select", systemImage: "checkmark.rectangle.portrait")
                    }
                    .buttonStyle(.owlLuna(.secondary, inBar: true))
                    .labelStyle(.titleOnly)
                    .disabled(document.isReadOnly)
                    .accessibilityHint(Text("Selects pages to move, duplicate, export or delete together. Holding a page also starts selecting."))
                    .accessibilityIdentifier("navigator.select")
                    Button { session.addPage(after: document.pages.count - 1) } label: {
                        Label("Add Page", systemImage: "plus")
                    }
                    .buttonStyle(.plateIcon)
                    .disabled(document.isReadOnly)
                }
                Button("Done") { dismiss() }
                    .buttonStyle(.owlLuna(.primary, inBar: true))
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { doneWidth = $0 }
            }
        }
        .boardBackground()
        if tabsFitBar {
            ToolbarItem(placement: .principal) {
                tabPicker(inBar: true)
                    .fixedSize()
                    .accessibilityIdentifier("navigator.tabs")
            }
            .boardBackground()
        }
        if tab == .pages, goToFitsBar {
            ToolbarItem(placement: .navigationBarLeading) {
                OwlLunaSearchField(prompt: "Go to page", text: $goToPage, systemImage: "number", isSearch: false, clears: false, identifier: "navigator.goto",
                                  focus: $goToFocused) {
                    if pageNumber != nil {
                        Button(action: go) {
                            Image(systemName: "arrow.right")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(Color.onPrimaryCloth)
                                .frame(width: 28, height: 28)
                                .background(Color.primaryCloth, in: RoundedRectangle.thumb)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Go"))
                        .accessibilityIdentifier("navigator.go")
                    }
                }
                .keyboardType(.numbersAndPunctuation)
                .onSubmit(go)
                .frame(width: goToWidth)
            }
            .boardBackground()
        }
    }

    private func tabPicker(inBar: Bool) -> some View {
        OwlLunaSegmentedPicker("Show", selection: $tab, options: tabs, inBar: inBar) { tab in
            switch tab {
            case .pages: Text("Pages")
            case .bookmarks: Text("Bookmarks")
            case .contents: Text("Contents")
            case .subpages: Text("Sub-pages")
            }
        }
    }

    private var tabsRow: some View {
        tabPicker(inBar: false)
            .accessibilityIdentifier("navigator.tabs")
            .padding(.horizontal, Space.x5)
            .padding(.top, Space.x2)
            .padding(.bottom, Space.x1)
            .background(Color.desk)
    }

    private func open(_ index: Int) {
        dismiss()
        session.go(to: index)
    }

    private var goToRow: some View {
        HStack(spacing: Space.x3) {
            TextField("Go to page", text: $goToPage, prompt: Text("Go to page").foregroundColor(Color.textSecondary))
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.go)
                .focused($goToFocused)
                .onSubmit(go)
                .accessibilityLabel(Text("Go to page"))
                .accessibilityIdentifier("navigator.goto")
                .padding(.vertical, Space.x2)
                .owlLunaField(focused: goToFocused) { goToFocused = true }
            Button("Go", action: go)
                .accessibilityIdentifier("navigator.go")
                .buttonStyle(.owlLuna(.primary))
                .disabled(pageNumber == nil)
        }
        .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? Space.x4 : Space.x5)
        .padding(.vertical, Space.x2)
        .background(Color.desk)
    }

    private var pageNumber: Int? {
        guard let number = Int(goToPage.trimmingCharacters(in: .whitespaces)), (1...max(document.pages.count, 1)).contains(number) else { return nil }
        return number
    }

    private func go() {
        guard let number = pageNumber else { return }
        open(number - 1)
    }

    // MARK: Selecting

    /// The widths that say whether the bars' words fit, measured off screen.
    @ViewBuilder
    private func selectionMeasures(_ selection: PageSelection) -> some View {
        Button("Deselect All") {}
            .buttonStyle(.owlLuna(.secondary, inBar: true))
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { selectAllWidth = $0 }
            .hidden()
        PageSelectionCount(count: selection.count)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { countWidth = $0 }
            .hidden()
        PageSelectionFootMeasure()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { footWidth = $0 }
            .hidden()
    }

    private func animated(_ change: () -> Void) {
        withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), change)
    }

    private func endSelection() {
        animated { selection = nil }
    }

    private func picked() -> [UUID] { selection?.ordered(in: pageIDs) ?? [] }

    /// The pages stay selected where they land, so they can be moved again.
    private func movePicked(toSlot slot: Int, saying announcement: String) {
        let ids = picked()
        guard !ids.isEmpty else { return }
        animated { document.movePages(ids, toSlot: slot) }
        landings += 1
        LegacyAccessibility.Announcement(announcement).post()
    }


    /// B05 page operations beyond move/duplicate/delete: cut, copy,
    /// paste before/after, carry whole pages to another notebook,
    /// rotate, and save as paper.
    private var pageActionsMenu: some View {
        OwlLunaMenu(Text("页面操作")) {
            Button {
                let ids = picked()
                Task { await session.copyPagesToClipboard(ids); pageActionNotice = "已复制 \(ids.count) 页，可粘贴到任意页前后。" }
            } label: { Label("复制页面", systemImage: "doc.on.doc") }
                .disabled(picked().isEmpty)
            Button {
                let ids = picked()
                Task { await session.cutPagesToClipboard(ids); endSelection() }
            } label: { Label("剪切页面", systemImage: "scissors") }
                .disabled(picked().isEmpty)
            if !pageClipboard.isEmpty {
                Button {
                    if let first = picked().first, let index = document.index(of: first) {
                        _ = session.pastePages(before: true, at: index)
                    }
                } label: { Label("粘贴到所选页之前（\(pageClipboard.count) 页）", systemImage: "doc.badge.plus") }
                Button {
                    if let last = picked().last, let index = document.index(of: last) {
                        _ = session.pastePages(before: false, at: index)
                    }
                } label: { Label("粘贴到所选页之后（\(pageClipboard.count) 页）", systemImage: "doc.badge.plus") }
            }
            MenuBreak()
            Button { pickingMoveTarget = true } label: {
                Label("整页搬到另一本…", systemImage: "arrow.right.doc.on.clipboard")
            }
            .disabled(picked().isEmpty)
            Button {
                for id in picked() { session.rotatePage(id) }
            } label: { Label("旋转所选页 90°", systemImage: "rotate.right") }
                .disabled(picked().isEmpty)
            if picked().count == 1, let only = picked().first {
                Button {
                    Task {
                        pageActionNotice = await session.savePageAsPaper(
                            only, name: "\(document.title) 第 \((document.index(of: only) ?? 0) + 1) 页",
                            store: store) ?? "已存为纸样，在页面设置的自备纸张里可选。"
                    }
                } label: { Label("存为纸样", systemImage: "doc.plaintext") }
            }
        } label: {
            Label("页面操作", systemImage: "ellipsis.circle")
        }
        .buttonStyle(.plateIcon)
        .accessibilityIdentifier("navigator.selection.pageActions")
    }

    private func duplicatePicked() {
        let ids = picked()
        guard !ids.isEmpty, !duplicating else { return }
        duplicating = true
        Task {
            await document.duplicatePages(ids)
            duplicating = false
            endSelection()
        }
    }

    private func deletePicked() {
        let ids = picked()
        guard !ids.isEmpty else { return }
        guard session.owlDeletePages(ids, actionName: ids.count == 1 ? String(localized: "Delete Page") : String(localized: "Delete Pages")) else { return }
        endSelection()
    }

    private var deleteTitle: Text {
        let count = selection?.count ?? 0
        if count == 1 { return Text("Delete this page?") }
        return everyPageSelected ? Text("Delete all \(count) pages?") : Text("Delete \(count) pages?")
    }

    private var deleteMessage: Text {
        everyPageSelected
            ? Text("The pages go with their ink and objects, and the notebook keeps one blank page. You can undo this.")
            : Text("The pages go with their ink and objects. You can undo this.")
    }

    /// Only the ticked pages leave, in notebook order; links to pages left behind keep their look
    /// and stop jumping, which the export sheet counts and says.
    private func exportPicked(_ format: ExportJob.Format) {
        let ids = Set(picked())
        guard !ids.isEmpty else { return }
        if format == .html {
            // Keep the ticks from the page list, and give large notebooks
            // the same media and budget choices as the main export panel.
            let job = ExportJob(document: document, format: .html, choosing: true)
            job.selectedIndices = Set(document.pages.indices.filter { ids.contains(document.pages[$0].id) })
            guard !job.selectedIndices.isEmpty else { return }
            job.extra.expandSubdocuments = false
            exportJob = job
        } else {
            exportJob = ExportJob(document: document, format: format,
                                  pages: document.pages.filter { ids.contains($0.id) })
        }
    }

    private func insertBesidePicked(before: Bool) {
        let ids = picked()
        guard let first = ids.first, let last = ids.last,
              let firstIndex = document.index(of: first),
              let lastIndex = document.index(of: last) else { return }
        if before { session.addPage(before: firstIndex) } else { session.addPage(after: lastIndex) }
        endSelection()
    }

    private func toggleBookmarkPicked() {
        guard let id = picked().first,
              let page = document.pages.first(where: { $0.id == id }) else { return }
        document.setBookmark(page.bookmark == nil ? "" : nil, forPage: id)
    }

    /// The page on show can adopt the ticked pages unless it is one of them.
    private var canMakeSubpages: Bool {
        guard document.pages.indices.contains(currentPage) else { return false }
        return !picked().contains(document.pages[currentPage].id)
    }

    private func makePickedSubpages() {
        guard document.pages.indices.contains(currentPage) else { return }
        document.setParent(of: picked(), to: document.pages[currentPage].id,
                           actionName: String(localized: "Make Sub-pages"))
        endSelection()
    }

    private func promotePicked() {
        document.setParent(of: picked(), to: nil,
                           actionName: String(localized: "Move to Top Level"))
        endSelection()
    }
}
