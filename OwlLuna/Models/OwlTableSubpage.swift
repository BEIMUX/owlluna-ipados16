import Foundation
import CoreGraphics

extension NotebookPage {
    /// The page this page is a sub-page of (ZoomNotes sub-documents), if it is one.
    /// Older builds keep it as an unknown key.
    var owlParentID: UUID? {
        get { extra["owlParent"]?.uuidValue }
        set { extra["owlParent"] = newValue.map { .string($0.uuidString) } }
    }

    /// A sub-page's own name, shown on its preview in the parent page.
    var owlSubTitle: String? {
        get { extra["owlSubTitle"]?.stringValue }
        set { extra["owlSubTitle"] = newValue.map(JSONValue.string) }
    }
}

extension PageItem {
    var table: OwlTable? {
        if case .table(let table) = content { return table }
        return nil
    }

    /// The child page a sub-page preview opens.
    var subpageID: UUID? {
        if case .subpage(let id) = content { return id }
        return nil
    }

    /// The name on a sub-page preview, kept with the preview so it draws without the child page.
    var subpageTitle: String {
        get { raw["owlSubTitle"]?.stringValue ?? "" }
        set { raw["owlSubTitle"] = newValue.isEmpty ? nil : .string(newValue) }
    }

    /// A link attached to any object (ZoomNotes polygon links): tapping the object follows it,
    /// while the object itself stays a picture, text box, table or whatever it was.
    /// A link item carries its destination in its content instead and has none of these.
    var attachedLink: PageLink? {
        get {
            guard link == nil, let object = raw["owlLink"]?.objectValue else { return nil }
            let label = object["label"]?.stringValue ?? ""
            if let url = object["url"]?.stringValue.flatMap(WebAddress.url(from:)) {
                return PageLink(.web(url), label: label)
            }
            if let notebook = object["notebook"]?.uuidValue {
                return PageLink(.notebook(notebook, page: object["page"]?.uuidValue,
                                          name: object["name"]?.stringValue ?? ""), label: label)
            }
            if let target = object["target"]?.uuidValue {
                return PageLink(target: target, label: label)
            }
            return nil
        }
        set {
            guard let newValue else { raw["owlLink"] = nil; return }
            var object: [String: JSONValue] = ["label": .string(newValue.label)]
            switch newValue.destination {
            case .page(let target):
                object["target"] = .string(target.uuidString)
            case .notebook(let notebook, let page, let name):
                object["notebook"] = .string(notebook.uuidString)
                object["page"] = page.map { .string($0.uuidString) }
                object["name"] = .string(name)
            case .web(let url):
                object["url"] = .string(url.absoluteString)
            }
            raw["owlLink"] = .object(object)
        }
    }

    /// What tapping this object opens, whether it is a link tab or an object with a link attached.
    var tapLink: PageLink? { link ?? attachedLink }
}

/// The symbol library (ZoomNotes Symbols): built-in glyphs to place, plus any object the
/// reader saved from a page, kept across notebooks. A saved symbol is the object's own
/// stored form, so placing it again makes a fresh copy of the same thing.
enum OwlSymbolLibrary {
    struct Saved: Identifiable, Hashable, Sendable {
        var id: UUID
        var name: String
        /// The saved object's stored form (`PageItem.json`), as text.
        var itemJSON: String
    }

    /// Glyphs offered out of the box; placing one makes a text box holding it, sized to read.
    static let glyphs: [(name: String, glyph: String)] = [
        ("星标", "★"), ("勾选", "✓"), ("叉号", "✕"), ("重点", "※"), ("箭头", "→"),
        ("双箭头", "⇒"), ("圆圈", "○"), ("方框", "□"), ("三角", "△"), ("菱形", "◇"),
        ("心形", "♥"), ("音符", "♪"), ("问号", "？"), ("感叹", "！"), ("序号一", "①"),
        ("序号二", "②"), ("序号三", "③"), ("约等于", "≈"), ("不等于", "≠"), ("角度", "∠"),
    ]

    private static let key = "owlSymbolLibrary"

    static func saved(defaults: UserDefaults = .standard) -> [Saved] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([Stored].self, from: data) else { return [] }
        return list.map { Saved(id: $0.id, name: $0.name, itemJSON: $0.itemJSON) }
    }

    @discardableResult
    static func add(_ item: PageItem, name: String, defaults: UserDefaults = .standard) -> Saved? {
        guard let data = try? item.json.serialized(pretty: false) else { return nil }
        let symbol = Saved(id: UUID(), name: name, itemJSON: String(decoding: data, as: UTF8.self))
        var list = saved(defaults: defaults)
        list.insert(symbol, at: 0)
        store(list, defaults: defaults)
        return symbol
    }

    static func remove(_ id: UUID, defaults: UserDefaults = .standard) {
        store(saved(defaults: defaults).filter { $0.id != id }, defaults: defaults)
    }

    /// One saved symbol a step earlier or later in its strip's order.
    static func move(_ id: UUID, by step: Int, defaults: UserDefaults = .standard) {
        var list = saved(defaults: defaults)
        guard step == -1 || step == 1, let from = list.firstIndex(where: { $0.id == id }),
              list.indices.contains(from + step) else { return }
        list.swapAt(from, from + step)
        store(list, defaults: defaults)
    }

    /// Swap two saved symbols' places (reordering inside one set strip,
    /// where neighbours in the whole library may belong to another set).
    static func swap(_ first: UUID, _ second: UUID, defaults: UserDefaults = .standard) {
        var list = saved(defaults: defaults)
        guard let a = list.firstIndex(where: { $0.id == first }),
              let b = list.firstIndex(where: { $0.id == second }), a != b else { return }
        list.swapAt(a, b)
        store(list, defaults: defaults)
    }

    /// A fresh copy of a saved symbol, ready to place: new identity, same look and size.
    static func item(from symbol: Saved) -> PageItem? {
        guard let value = try? JSONValue.parse(Data(symbol.itemJSON.utf8)),
              var item = PageItem(json: value) else { return nil }
        item.id = UUID()
        return item
    }

    /// Sync landing (H04): replace saved symbols with the merged list.
    static func replaceSaved(_ list: [Saved], defaults: UserDefaults = .standard) {
        store(list, defaults: defaults)
    }

    private struct Stored: Codable {
        var id: UUID
        var name: String
        var itemJSON: String
    }

    private static func store(_ list: [Saved], defaults: UserDefaults) {
        let stored = list.map { Stored(id: $0.id, name: $0.name, itemJSON: $0.itemJSON) }
        if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: key) }
    }
}
