import SwiftUI
import UIKit
import PencilKit

enum OwlClipboard {
    /// 原位副本： new identity, same place, and the video time label
    /// kept, so the copy still jumps the player (D03).
    static func duplicate(_ item: PageItem) -> PageItem {
        var copy = item
        copy.id = UUID()
        // owlVideoShotID and the rest of raw ride along untouched.
        copy.raw["owlLocked"] = nil
        return copy
    }

    /// The payload round-trips: every item serialises and parses back
    /// with its content intact. Cut checks this before deleting, so a
    /// failed copy never loses the original (D03 剪切先确认载荷）.
    static func payloadIsSound(_ items: [PageItem]) -> Bool {
        guard !items.isEmpty else { return false }
        return items.allSatisfy { item in
            guard let data = try? item.json.serialized(pretty: false),
                  let parsed = try? JSONValue.parse(data),
                  let back = PageItem(json: parsed) else { return false }
            return back.content == item.content
        }
    }

}

/// A clip request belongs to the presenter that opened it. No competing
/// notification subscribers in the second pane or another window.
struct OwlClipDrop: Identifiable, Equatable {
    let id = UUID()
    let pageID: UUID
    let point: CGPoint
}

@MainActor
final class OwlClipLibrary: ObservableObject {
    static let shared = OwlClipLibrary()
    @Published private(set) var index = OwlClipIndex()
    @Published private(set) var problem: String?
    private let store = OwlClipStore(directory: StorageRoot.live.url.appending(path: "Clips", directoryHint: .isDirectory))
    private var tail: Task<Void, Never>?

    private init() {
        enqueue { self.index = try await self.store.open() }
    }

    // Preserve the order of copy / trim / clear even when a large picture
    // takes longer to serialize than the next selection.
    private func enqueue(_ operation: @escaping @MainActor () async throws -> Void) {
        let earlier = tail
        tail = Task { @MainActor in
            await earlier?.value
            do {
                try await operation()
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    func save(items: [PageItem], ink: PKDrawing?, history: Bool, session: EditorSession, automatic: Bool) {
        let notebook = session.document.id
        let folder = session.document.package.assetsDirectory
        enqueue { [weak session] in
            do {
                let clip = try await Task.detached(priority: .utility) {
                    try OwlClip.snapshot(items: items, ink: ink, notebook: notebook, folder: folder)
                }.value
                self.index = try await self.store.add(clip, history: history)
                if !automatic { session?.owlNotice(history ? "已记入剪辑历史" : "已存入剪辑库，可反复粘贴") }
            } catch {
                let prefix = automatic ? "已拷贝，未记入历史" : "未保存剪辑"
                session?.owlNotice(prefix + "（" + error.localizedDescription + "）")
                throw error
            }
        }
    }

    func edit(_ change: OwlClipStore.Change) {
        enqueue { self.index = try await self.store.apply(change) }
    }

    func fetch(_ id: UUID) async throws -> OwlClip {
        await tail?.value
        return try await store.read(id)
    }
}

struct OwlClipLibraryView: View {
    @ObservedObject private var library = OwlClipLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var history: Bool
    @State private var query = ""
    @State private var pending: OwlClipStore.Change?
    @State private var confirmation = ""
    @State private var editing: UUID?
    @State private var draft = ""
    @State private var movie: OwlClipCard?
    let session: EditorSession
    let drop: OwlClipDrop?

    init(session: EditorSession, history: Bool = false, drop: OwlClipDrop? = nil) {
        self.session = session
        self.drop = drop
        _history = State(initialValue: history)
    }

    private var cards: [OwlClipCard] { library.index.list(history: history) }
    private var filtered: [OwlClipCard] {
        query.isEmpty ? cards : cards.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack {
                Text("剪辑库").font(.headline)
                Spacer()
                Button("完成") { dismiss() }.frame(minHeight: 44)
            }
            Picker("剪辑类别", selection: $history) {
                Text("已保存").tag(false)
                Text("拷贝历史").tag(true)
            }
            .pickerStyle(.segmented)
            .onChange(of: history) { _ in query = "" }
            HStack {
                TextField("搜索剪辑", text: $query).textFieldStyle(.roundedBorder)
                Button("清空", role: .destructive) {
                    confirmation = history ? "清空全部拷贝历史？" : "清空全部已保存剪辑？"
                    pending = .clear(history: history)
                }
                .disabled(cards.isEmpty || !query.isEmpty)
            }
            if history {
                Stepper("历史容量 · \(library.index.capacity) 条", value: Binding(get: {
                    library.index.capacity
                }, set: { count in
                    if count < cards.count {
                        confirmation = "移除最早的 \(cards.count - count) 条历史？"
                        pending = .capacity(count)
                    } else {
                        library.edit(.capacity(count))
                    }
                }), in: 1...50)
                .font(.subheadline)
            }
            if let error = library.problem {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            ScrollView {
                if filtered.isEmpty {
                    Text(!query.isEmpty ? "没有匹配的剪辑" : history ? "拷贝后可在此再次粘贴。" : "选择笔迹或对象后点「存入剪辑库」，也可从历史中收藏。")
                        .font(.subheadline).foregroundStyle(Color.textSecondary).padding(.vertical)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: Space.x2)],
                          alignment: .leading, spacing: Space.x2) {
                    ForEach(filtered) { clip in tile(clip) }
                }
            }
            Text("轻点缩略图粘贴。笔迹和图片可跨笔记使用，音视频和页内链接保留原笔记引用。只清理此处的副本，不会删除页面内容。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
        .padding(Space.x3)
        .frame(maxWidth: 560, maxHeight: 640)
        .background(Color.board)
        .notice("这个旧剪辑附带影片", isPresented: Binding(get: { movie != nil },
                             set: { if !$0 { movie = nil } })) {
            if let card = movie {
                OwlAction("连同影片粘贴") { paste(card, includeMovie: true) }
                OwlAction("仅粘贴封面和其他内容") { paste(card, includeMovie: false) }
                OwlAction("取消", role: .cancel) {}
            }
        }
        .notice("剪辑名称", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            if let id = editing {
                OwlField("名称", text: $draft)
                OwlAction("取消", role: .cancel) {}
                OwlAction("保存") {
                    library.edit(.rename(id, draft))
                }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .notice(confirmation, isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            if let action = pending {
                OwlAction("取消", role: .cancel) {}
                OwlAction("确认移除", role: .destructive) { library.edit(action) }
                OwlMessage("此操作不能撤销。已粘贴到笔记里的内容不受影响。")
            }
        }
    }

    private func paste(_ clip: OwlClipCard, includeMovie: Bool) {
        guard let target = drop ?? session.owlClipCentre() else {
            session.owlNotice("请先打开可编辑的页面")
            return
        }
        session.owlPasteClip(clip.id, at: target, includeMovie: includeMovie)
        dismiss()
    }

    private func tile(_ clip: OwlClipCard) -> some View {
        VStack(spacing: 2) {
            Button {
                if clip.containsMovie == true { movie = clip }
                else { paste(clip, includeMovie: false) }
            } label: {
                Group {
                    if let data = clip.thumbnailPNG, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Image(systemName: "doc.on.clipboard").font(.title2).foregroundStyle(Color.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 84, maxHeight: 84)
                .background(Color.well, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline, lineWidth: 1) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(session.document.isReadOnly)
            .accessibilityLabel(Text("粘贴剪辑 \(clip.name)"))
            HStack(spacing: 2) {
                VStack(alignment: .leading) {
                    Text(clip.name).font(.caption).lineLimit(1)
                    Text(clip.savedAt, style: .time).font(.caption2).foregroundStyle(Color.textSecondary)
                }
                Spacer(minLength: 0)
                Menu {
                    if clip.history {
                        Button("移入已保存") { library.edit(.promote(clip.id)) }
                    }
                    Button("重命名") { draft = clip.name; editing = clip.id }
                    Button("删除", role: .destructive) {
                        confirmation = "删除「\(clip.name)」？"
                        pending = .remove(clip.id)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                }.accessibilityLabel("管理剪辑 \(clip.name)")
            }
        }
    }
}

/// Long-press menus (D03): blank page and in-selection. The actions are
/// callbacks; PageStack/EditorView presents and performs them.
enum OwlObjectLongPress {
    static let note = Notification.Name("owlluna.object.longPress")
    static let itemIDKey = "itemID"
}

struct OwlBlankLongPressMenu: View {
    var canPaste: Bool
    var paste: () -> Void
    var insert: () -> Void
    var newText: () -> Void
    var pageActions: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("粘贴", "doc.on.clipboard", enabled: canPaste, action: paste)
            row("插入", "plus.square", enabled: true, action: insert)
            row("新文字", "textformat", enabled: true, action: newText)
            row("页操作", "doc", enabled: true, action: pageActions)
        }
        .padding(Space.x2)
        .frame(width: 220)
        .background(Color.board)
    }

    private func row(_ title: String, _ symbol: String, enabled: Bool,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Color.ink : Color.textSecondary)
        .disabled(!enabled)
        .accessibilityIdentifier("editor.longPress.blank.\(title)")
    }
}

struct OwlSelectionLongPressMenu: View {
    var cut: () -> Void
    var copy: () -> Void
    var copyAsImage: () -> Void
    var duplicateInPlace: () -> Void
    var saveToLibrary: () -> Void
    var more: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("剪切", "scissors", cut)
            row("复制", "doc.on.doc", copy)
            row("复制为图片", "photo", copyAsImage)
            row("原位副本", "plus.square.on.square", duplicateInPlace)
            row("存入剪辑库", "tray.and.arrow.down", saveToLibrary)
            row("更多", "ellipsis.circle", more)
        }
        .padding(Space.x2)
        .frame(width: 220)
        .background(Color.board)
    }

    private func row(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
        .accessibilityIdentifier("editor.longPress.selection.\(title)")
    }
}
