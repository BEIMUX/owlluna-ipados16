import SwiftUI

/// ZoomNotes-style bookmarks: saved views (page + point + zoom), not just pages.
/// Saving keeps where the reader is now; tapping one goes back to exactly that view.
struct OwlViewBookmarksPanel: View {
    @ObservedObject var session: EditorSession
    @State private var bookmarks: [OwlViewBookmark] = []
    @State private var managing = false
    @State private var renaming: OwlViewBookmark?
    @State private var draft = ""
    @State private var status: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            rule
            if bookmarks.isEmpty {
                VStack(spacing: Space.x2) {
                    Image(systemName: "bookmark").font(.title2).foregroundStyle(Color.textSecondary)
                    Text("还没有视图书签。\n先把页面移到想保存的位置和缩放，再点「保存当前视图」。")
                        .font(.subheadline).foregroundStyle(Color.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(Space.x4)
            } else {
                List {
                    ForEach(bookmarks) { bookmark in
                        row(bookmark)
                            .listRowBackground(Color.board)
                            .listRowInsets(EdgeInsets(top: 1, leading: Space.x3, bottom: 1, trailing: Space.x3))
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { remove(bookmark) } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button { beginRename(bookmark) } label: { Label("改名", systemImage: "pencil") }
                                    .tint(Color.accentColor)
                            }
                    }
                    .onMove { from, to in
                        bookmarks.move(fromOffsets: from, toOffset: to)
                        persist()
                    }
                    .onDelete { offsets in
                        bookmarks.remove(atOffsets: offsets)
                        persist()
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(managing ? .active : .inactive))
                .accessibilityIdentifier("editor.bookmarks.list")
            }
            rule
            footer
        }
        .frame(idealWidth: 366, maxWidth: 400, idealHeight: 460, maxHeight: 600)
        .background(Color.board)
        .foregroundStyle(Color.ink)
        .onAppear { bookmarks = OwlViewBookmarks.all(notebook: session.document.id) }
        .alert("书签名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("名称", text: $draft)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if let renaming, let index = bookmarks.firstIndex(where: { $0.id == renaming.id }) {
                    let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty {
                        bookmarks[index].name = name
                        persist()
                    }
                }
                renaming = nil
            }
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("视图书签").font(.headline).accessibilityAddTraits(.isHeader)
                Text("保存当前页、位置和缩放，点一下回到那个视图")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
            Spacer(minLength: 0)
            Button("完成") { dismiss() }
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("editor.bookmarks.done")
        }
        .padding(.horizontal, Space.x3)
        .frame(minHeight: 54)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let status {
                Text(status).font(.footnote).foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, Space.x2)
                    .accessibilityIdentifier("editor.bookmarks.status")
            }
            HStack(spacing: 0) {
                Button(action: saveCurrent) {
                    Label("保存当前视图", systemImage: "bookmark.fill")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .accessibilityIdentifier("editor.bookmarks.save")
                if !bookmarks.isEmpty {
                    Button { managing.toggle() } label: {
                        Label(managing ? "完成排序" : "管理", systemImage: managing ? "checkmark" : "line.3.horizontal")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .accessibilityIdentifier("editor.bookmarks.manage")
                }
            }
            .font(.subheadline)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Space.x3)
    }

    private var rule: some View { Rectangle().fill(Color.hairline).frame(height: 1).allowsHitTesting(false) }

    private func row(_ bookmark: OwlViewBookmark) -> some View {
        let page = session.document.index(of: bookmark.place.pageID)
        return Button {
            session.jump(to: bookmark)
            dismiss()
        } label: {
            HStack(spacing: Space.x3) {
                Image(systemName: "bookmark.fill").foregroundStyle(Color.accentColor).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bookmark.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(detail(bookmark, page: page))
                        .font(.caption.monospacedDigit()).foregroundStyle(Color.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                    .foregroundStyle(Color.textSecondary)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(page == nil)
        .accessibilityHint(Text(page == nil ? "这一页已被删除" : "回到保存的视图"))
        .accessibilityActions {
            Button("改名") { beginRename(bookmark) }
            Button("删除") { remove(bookmark) }
        }
    }

    private func detail(_ bookmark: OwlViewBookmark, page: Int?) -> String {
        let zoom = bookmark.place.zoom.formatted(.number.precision(.fractionLength(0...1)))
        let when = bookmark.createdAt.formatted(date: .abbreviated, time: .shortened)
        guard let page else { return "原页已删除 · \(when)" }
        return "第 \(page + 1) 页 · 缩放 \(zoom)× · \(when)"
    }

    private func saveCurrent() {
        guard let place = session.place else {
            status = "现在还读不到当前视图，稍后再试。"
            return
        }
        let page = session.document.index(of: place.pageID).map { $0 + 1 } ?? session.currentPage + 1
        let bookmark = OwlViewBookmark(name: "第 \(page) 页视图 \(bookmarks.count + 1)", place: place)
        bookmarks.append(bookmark)
        persist()
        status = "已保存「\(bookmark.name)」。点它就能回到这个位置和缩放。"
        UISelectionFeedbackGenerator().selectionChanged()
        if let status { LegacyAccessibility.Announcement(status).post() }
    }

    private func beginRename(_ bookmark: OwlViewBookmark) {
        draft = bookmark.name
        renaming = bookmark
    }

    private func remove(_ bookmark: OwlViewBookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
        persist()
    }

    private func persist() {
        OwlViewBookmarks.save(bookmarks, notebook: session.document.id)
    }
}
