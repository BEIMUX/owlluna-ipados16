import SwiftUI
import UIKit

/// 可复用剪辑库 (D03) plus the clipboard rules around it: duplicate
/// keeps the video time label jumpable, cut validates its payload
/// before deleting, missing assets land as named placeholders, and
/// paste with nothing to paste is unavailable.
///
/// Wiring: OwlEditMenu's duplicate should call `OwlClipboard.duplicate`
/// (it currently clears `owlVideoShotID`), its cut should call
/// `OwlClipboard.cut` (copy → validate → delete, else keep), and the
/// long-press menus below should be shown by PageStack/EditorView for
/// blank-page and in-selection long presses.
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

    /// Cut as copy-validate-delete. Returns the items to delete, or nil
    /// (keep everything) when the payload does not round-trip.
    static func cut(_ items: [PageItem], copy: ([PageItem]) -> Void) -> [PageItem]? {
        guard payloadIsSound(items) else { return nil }
        copy(items)
        return items
    }

    /// Whether paste has anything to paste (D03 无内容粘贴不可用）.
    @MainActor static var canPaste: Bool {
        UIPasteboard.general.hasImages
            || !(UIPasteboard.general.string ?? "").isEmpty
            || !OwlClipLibrary.shared.clips.isEmpty
    }

    /// A named placeholder for an item whose asset file is missing, so
    /// the page shows what is gone instead of a blank (D03 资源缺失占位）.
    static func placeholder(for item: PageItem) -> PageItem {
        var copy = item
        copy.id = UUID()
        let name = item.assetFile ?? "未知文件"
        copy.content = .text(TextBox(string: "资源缺失：\(name)"))
        copy.raw["owlMissingAsset"] = .string(name)
        return copy
    }
}

/// One saved clip: its items as JSON (the same shape the clipboard
/// carries), a thumbnail, a name and the day it was saved.
struct OwlClip: Identifiable, Codable {
    var id = UUID()
    var name: String
    var itemJSON: [String]
    var thumbnailPNG: Data?
    var savedAt = Date()

    var items: [PageItem] {
        itemJSON.compactMap { text in
            (try? JSONValue.parse(Data(text.utf8))).flatMap(PageItem.init(json:))
        }
    }
}

@MainActor
final class OwlClipLibrary: ObservableObject {
    static let shared = OwlClipLibrary()
    @Published private(set) var clips: [OwlClip] = []

    private static let key = "owlClipLibrary"
    /// Posted with the clip's id when the reader asks to paste it.
    /// Wiring: EditorView/PageStack observes and inserts the items.
    static let pasteNote = Notification.Name("owlluna.clipLibrary.paste")
    static let clipIDKey = "clipID"
    static let pasteTokenKey = "pasteToken"
    private var claimedPasteTokens: Set<UUID> = []

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([OwlClip].self, from: data) {
            clips = saved
        }
    }

    @discardableResult
    func save(items: [PageItem], name: String, thumbnail: UIImage? = nil) -> OwlClip? {
        guard OwlClipboard.payloadIsSound(items) else { return nil }
        let clip = OwlClip(name: name,
                           itemJSON: items.map {
                               String(decoding: (try? $0.json.serialized(pretty: false)) ?? Data(),
                                      as: UTF8.self)
                           },
                           thumbnailPNG: thumbnail?.pngData())
        clips.insert(clip, at: 0)
        persist()
        return clip
    }

    func delete(_ id: UUID) {
        clips.removeAll { $0.id == id }
        persist()
    }

    func clear() {
        clips = []
        persist()
    }

    func requestPaste(_ clip: OwlClip) {
        NotificationCenter.default.post(name: Self.pasteNote, object: nil,
                                        userInfo: [Self.clipIDKey: clip.id, Self.pasteTokenKey: UUID()])
    }

    /// One paste request is claimed by exactly one editor, however many
    /// panels/windows are listening (D03).
    func claimPaste(_ note: Notification) -> OwlClip? {
        guard let token = note.userInfo?[Self.pasteTokenKey] as? UUID,
              claimedPasteTokens.insert(token).inserted,
              let id = note.userInfo?[Self.clipIDKey] as? UUID else { return nil }
        if claimedPasteTokens.count > 64 { claimedPasteTokens = [token] }
        return clips.first { $0.id == id }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(clips) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

/// The clip library panel: thumbnails, paste, delete, clear (D03).
struct OwlClipLibraryView: View {
    @ObservedObject private var library = OwlClipLibrary.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack {
                Text("剪辑库").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                Spacer()
                if !library.clips.isEmpty {
                    Button("清空", role: .destructive) { library.clear() }
                        .font(.subheadline)
                        .frame(minHeight: 36)
                }
            }
            if library.clips.isEmpty {
                Text("还没有剪辑。选中对象后存入剪辑库，可反复粘贴。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: Space.x2)],
                          alignment: .leading, spacing: Space.x2) {
                    ForEach(library.clips) { clip in
                        VStack(spacing: Space.x1) {
                            Button { library.requestPaste(clip) } label: {
                                Group {
                                    if let data = clip.thumbnailPNG, let image = UIImage(data: data) {
                                        Image(uiImage: image).resizable().scaledToFit()
                                    } else {
                                        Image(systemName: "doc.on.clipboard")
                                            .font(.title2).foregroundStyle(Color.textSecondary)
                                    }
                                }
                                .frame(width: 96, height: 72)
                                .background(Color.well, in: RoundedRectangle.plate)
                                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline, lineWidth: 1) }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("粘贴剪辑 \(clip.name)"))
                            HStack(spacing: Space.x1) {
                                Text(clip.name).font(.caption).lineLimit(1)
                                    .foregroundStyle(Color.ink)
                                Spacer(minLength: 0)
                                Button { library.delete(clip.id) } label: {
                                    Image(systemName: "trash").font(.caption)
                                        .frame(width: 28, height: 28).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.textSecondary)
                                .accessibilityLabel(Text("删除剪辑 \(clip.name)"))
                            }
                            .frame(width: 96)
                        }
                    }
                }
            }
        }
        .padding(Space.x3)
        .frame(width: 360)
        .background(Color.board)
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
