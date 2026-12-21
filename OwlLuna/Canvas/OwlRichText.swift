import Foundation
import UIKit

/// 富文本 (D05/D06): per-range style runs and paragraph settings for a
/// text box, stored in the item's `raw["owlRich"]` so they travel with
/// the document, copies and exports. The renderer reaches them through
/// `OwlRichTextRegistry` (keyed by item id + text fingerprint) because
/// `PageText.draw` only receives the box; `PageItem.owlDrawText` is the
/// direct API for the renderer to adopt.
/// Wiring: PageItemRenderer should call `item.owlDrawText(...)` (or
/// register on every item change) so a fingerprint never goes stale.
struct OwlRichText: Codable, Equatable {
    struct Run: Codable, Equatable {
        var start: Int
        var length: Int
        var bold: Bool?
        var italic: Bool?
        var underline: Bool?
        var strike: Bool?
        /// Packed RGBA tint, as pens pack colour.
        var tint: UInt32?
        var sizeScale: Double?
    }
    struct Paragraph: Codable, Equatable {
        var line: Int
        /// Stable identity for headings/目录定位 (D06 段落ID).
        var id: String = UUID().uuidString
        /// 0 body, 1...3 heading levels.
        var heading: Int = 0
        var indent: Int = 0
        var lineSpacing: Double = 1.0
    }
    var runs: [Run] = []
    var paragraphs: [Paragraph] = []
    var wrapEnabled = false
    var wrapGap: Double = 8

    static let rawKey = "owlRich"

    func encoded() -> String? {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }
    static func decoded(_ text: String?) -> OwlRichText? {
        text.flatMap { try? JSONDecoder().decode(OwlRichText.self, from: Data($0.utf8)) }
    }

    mutating func paragraph(forLine line: Int) -> Paragraph {
        if let found = paragraphs.first(where: { $0.line == line }) { return found }
        let made = Paragraph(line: line)
        paragraphs.append(made)
        return made
    }

    /// Applies a style to a character range, splitting existing runs at
    /// the range edges so only the selection changes (D05 选区样式）.
    mutating func apply(_ change: (inout Run) -> Void, to range: NSRange) {
        guard range.length > 0 else { return }
        var next: [Run] = []
        for run in runs {
            let runRange = NSRange(location: run.start, length: run.length)
            let overlap = NSIntersectionRange(runRange, range)
            if overlap.length == 0 { next.append(run); continue }
            if run.start < range.location {
                var head = run; head.length = range.location - run.start; next.append(head)
            }
            let tailStart = NSMaxRange(range)
            if NSMaxRange(runRange) > tailStart {
                var tail = run
                tail.start = tailStart
                tail.length = NSMaxRange(runRange) - tailStart
                next.append(tail)
            }
        }
        var styled = Run(start: range.location, length: range.length)
        // Inherit what the range already had where the change is silent.
        if let existing = runs.first(where: {
            NSIntersectionRange(NSRange(location: $0.start, length: $0.length), range).length > 0
        }) {
            styled.bold = existing.bold; styled.italic = existing.italic
            styled.underline = existing.underline; styled.strike = existing.strike
            styled.tint = existing.tint; styled.sizeScale = existing.sizeScale
        }
        change(&styled)
        next.append(styled)
        runs = next.sorted { $0.start < $1.start }
    }

    /// 混合值： the distinct values of one attribute across a range;
    /// more than one reads as 多种 in the strip.
    func values<T: Equatable>(in range: NSRange, _ key: KeyPath<Run, T?>) -> [T] {
        var found: [T] = []
        for run in runs where NSIntersectionRange(
            NSRange(location: run.start, length: run.length), range).length > 0 {
            if let value = run[keyPath: key], !found.contains(value) { found.append(value) }
        }
        return found
    }
    func isMixed<T: Equatable>(in range: NSRange, _ key: KeyPath<Run, T?>) -> Bool {
        values(in: range, key).count > 1
    }
}

extension PageItem {
    var owlRich: OwlRichText? {
        get { OwlRichText.decoded(raw[OwlRichText.rawKey]?.stringValue) }
        set {
            raw[OwlRichText.rawKey] = newValue?.encoded().map(JSONValue.string)
            if let text { OwlRichTextRegistry.register(id: id, text: text.string, rich: newValue) }
        }
    }
}

/// item id + text fingerprint → rich settings, for the draw path.
enum OwlRichTextRegistry {
    private static var store: [String: OwlRichText] = [:]
    private static let lock = NSLock()

    private static func key(id: UUID?, text: String) -> String {
        "\(id?.uuidString ?? "-")|\(text.hashValue)|\(text.count)"
    }
    static func register(id: UUID?, text: String, rich: OwlRichText?) {
        lock.lock(); defer { lock.unlock() }
        if let rich { store[key(id: id, text: text)] = rich }
        else { store.removeValue(forKey: key(id: id, text: text)) }
    }
    static func rich(id: UUID?, text: String) -> OwlRichText? {
        lock.lock(); defer { lock.unlock() }
        return store[key(id: id, text: text)]
    }
}

/// 切本草稿/光标 (D05): the editing draft (box + rich + cursor) per
/// notebook+item, so leaving and returning restores place.
/// Wiring: PageStack reports the cursor range on selection change and
/// restores it when the editor reopens.
enum OwlTextDraftStore {
    struct Draft: Codable {
        var string: String
        var richJSON: String?
        var cursorLocation: Int
        var cursorLength: Int
    }
    private static func key(notebook: UUID, item: UUID) -> String {
        "owlTextDraft.\(notebook.uuidString).\(item.uuidString)"
    }
    static func save(_ draft: Draft, notebook: UUID, item: UUID) {
        if let data = try? JSONEncoder().encode(draft) {
            UserDefaults.standard.set(data, forKey: key(notebook: notebook, item: item))
        }
    }
    static func load(notebook: UUID, item: UUID) -> Draft? {
        UserDefaults.standard.data(forKey: key(notebook: notebook, item: item))
            .flatMap { try? JSONDecoder().decode(Draft.self, from: $0) }
    }
    static func clear(notebook: UUID, item: UUID) {
        UserDefaults.standard.removeObject(forKey: key(notebook: notebook, item: item))
    }
}

/// 标题目录 (D06): heading paragraphs with stable ids, a jump target
/// and a back stack.
struct OwlHeading: Identifiable, Equatable {
    var id: String
    var itemID: UUID
    var line: Int
    var level: Int
    var title: String
}

enum OwlHeadingIndex {
    static func headings(in items: [PageItem]) -> [OwlHeading] {
        items.flatMap { item -> [OwlHeading] in
            guard let text = item.text, let rich = item.owlRich else { return [] }
            let lines = text.string.components(separatedBy: "\n")
            return rich.paragraphs.filter { $0.heading > 0 }.compactMap { paragraph in
                guard lines.indices.contains(paragraph.line) else { return nil }
                return OwlHeading(id: paragraph.id, itemID: item.id, line: paragraph.line,
                                  level: paragraph.heading, title: lines[paragraph.line])
            }
        }
    }

    private static let backKey = "owlHeadingBackStack"
    static func pushBack(_ headingID: String) {
        var stack = UserDefaults.standard.stringArray(forKey: backKey) ?? []
        stack.append(headingID)
        UserDefaults.standard.set(Array(stack.suffix(20)), forKey: backKey)
    }
    static func popBack() -> String? {
        var stack = UserDefaults.standard.stringArray(forKey: backKey) ?? []
        let last = stack.popLast()
        UserDefaults.standard.set(stack, forKey: backKey)
        return last
    }
}

/// 绕排 (D06): exclusion rects (images/shapes) in the text box's own
/// coordinates; NSLayoutManager reflows round them and reports overflow.
enum OwlTextWrap {
    struct Result {
        var lineFragments: [CGRect]
        var overflow: Bool
    }

    static func layout(attributed: NSAttributedString, size: CGSize,
                       exclusions: [CGRect], gap: CGFloat) -> Result {
        let storage = NSTextStorage(attributedString: attributed)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: size)
        container.lineFragmentPadding = 0
        container.exclusionPaths = exclusions.map {
            UIBezierPath(rect: $0.insetBy(dx: -gap, dy: -gap / 2))
        }
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        var fragments: [CGRect] = []
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) {
            rect, _, _, _, _ in fragments.append(rect)
        }
        let used = manager.usedRect(for: container)
        let overflow = used.height > size.height + 0.5
            || manager.glyphRange(for: container).length < manager.numberOfGlyphs
        return Result(lineFragments: fragments, overflow: overflow)
    }

    /// Exclusions for a text item from the page's other objects, in the
    /// text box's coordinates. Only objects overlapping the box count.
    static func exclusions(for textItem: PageItem, among items: [PageItem]) -> [CGRect] {
        let box = CGRect(x: textItem.center.x - textItem.size.width / 2,
                         y: textItem.center.y - textItem.size.height / 2,
                         width: textItem.size.width, height: textItem.size.height)
        return items.filter { $0.id != textItem.id }.compactMap { other in
            let otherBox = CGRect(x: other.center.x - other.size.width / 2,
                                  y: other.center.y - other.size.height / 2,
                                  width: other.size.width, height: other.size.height)
            let overlap = box.intersection(otherBox)
            guard !overlap.isNull, overlap.width > 4, overlap.height > 4 else { return nil }
            return overlap.offsetBy(dx: -box.minX, dy: -box.minY)
        }
    }
}

/// 集合协调 (D06): when the keyboard is up and the format strip and a
/// collection tray would collide, the collection folds (its group is
/// kept) rather than a second format bar appearing at the bottom.
enum OwlCollectionCoordination {
    static func resolve(collectionFrame: CGRect?, formatFrame: CGRect?,
                        keyboardTop: CGFloat?) -> (foldCollection: Bool, showSecondFormatBar: Bool) {
        guard let collectionFrame, let formatFrame else { return (false, false) }
        let collides = collectionFrame.intersects(formatFrame)
            || (keyboardTop.map { collectionFrame.maxY > $0 } ?? false)
        return (collides, false)
    }
    /// Posted when the collection should fold to make room; the group
    /// selection is untouched, so it recalls as it was.
    static let foldNote = Notification.Name("owlluna.collection.foldForKeyboard")
}

/// 双击空白整页框 / 两指双击插字 (D06) requests for the page stack.
enum OwlTextInsertRequest {
    static let fullPageNote = Notification.Name("owlluna.text.fullPageBox")
    static let twoFingerNote = Notification.Name("owlluna.text.twoFingerInsert")
    static let twoFingerKey = "owlTwoFingerInsertEnabled"
    static var twoFingerEnabled: Bool {
        get { UserDefaults.standard.object(forKey: twoFingerKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: twoFingerKey) }
    }
}

/// 取消快照 (D05): the box+rich as editing began; cancel restores them
/// and posts for the page stack to discard the live editor text.
/// Wiring: PageStack observes `note` and finishes without committing.
enum OwlTextEditingCancel {
    static let note = Notification.Name("owlluna.text.cancelEditing")
}

extension EditorSession {
    /// Replaces the selected item wholesale (rich text, binding), as
    /// one undo step.
    func owlReplaceItem(_ replacement: PageItem) {
        guard let selection, selection.itemID == replacement.id else { return }
        document.updateItems(onPage: selection.pageID, actionName: "文字格式") { items in
            if let index = items.firstIndex(where: { $0.id == replacement.id }) {
                items[index] = replacement
            }
        }
        canvas?.refreshItemViews()
    }
}
