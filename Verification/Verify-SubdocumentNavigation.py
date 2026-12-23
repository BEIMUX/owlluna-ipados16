"""Compile the app's session routing against a small synchronous canvas and
document. Exercise viewport, tool, entry, page identity and window isolation."""
from pathlib import Path
import subprocess
import tempfile

app = Path(__file__).resolve().parents[1] / "OwlLuna"
insert = (app / "Editor/OwlInsertE.swift").read_text()
saved = insert[insert.index("struct OwlSubReturn"):insert.index("    /// \"子文档第")]
session = (app / "Editor/EditorSession.swift").read_text()
changes = session[session.index("    func pageDidChange("):session.index("    private func notePage(")]
titles = (app / "Canvas/PageLinks.swift").read_text()
preview = titles[titles.index("struct OwlSubPreview:"):titles.index("    init(pages: [NotebookPage]")]
preview += "    init(pages: [NotebookPage], notebooks: [UUID: String]?) {}\n}\n"
runtime = r'''
import Foundation
#if os(Linux)
extension String { init(localized value: String) { self = value } }
#endif
enum Value { case bool(Bool), entries([Value]), entry(PageItem)
    var arrayValue: [Value]? { if case .entries(let values) = self { return values }; return nil }
    subscript(_ key: String) -> Value? { key == "kind" ? self : nil }
    var boolValue: Bool? { switch self { case .bool(let b): return b; default: return nil } }
}
struct PageItem {
    enum Content { case subpage(UUID), text(String) }
    var id = UUID(), raw = [String: Value]()
    var content: Content
    var subpageID: UUID? { switch content { case .subpage(let id): return id; default: return nil } }
    var owlOpacity = 1.0
    var text: Text? { if case .text(let str) = content { return Text(string: str) }; return nil }
    var table: Text? { nil }
    var subpageTitle: String { "同名" }
    var owlLocked = false
}
extension Value { var stringValue: String? { if case .entry(let item) = self, item.subpageID != nil { return "subpage" }; return nil } }
struct Text { var string: String; var typedText: String { string } }
extension PageItem { init?(json: Value) { guard case .entry(let item) = json else { return nil }; self = item } }
struct NotebookPage {
    var id = UUID(), owlParentID: UUID?, owlSubDocID: UUID?, owlSubTitle: String?
    var extra: [String: Value] { ["items": .entries(items.map(Value.entry))] }
    var owlSubPreviewFollows = false, items = [PageItem]()
}
struct ItemSelection: Equatable { var pageID: UUID, itemID: UUID }
struct EditorPlace: Equatable {
    var pageID: UUID, point: CGPoint, share: CGPoint = .zero, zoom: Double
    var isAtPageTop = false
}
enum EditorMode { case writing, focus, presenting }
typealias OwlTabToolState = Int
enum OwlTabStates {
    static func snapshot(session: EditorSession) -> Int { session.tool }
    static func restoreTools(_ value: Int, session: EditorSession) { session.tool = value }
}
struct Layer { var visible: Bool; var opacity: Double }
enum OwlLayerLogic {
    static func resolve(tagged: String?, in layers: [Int]) -> Layer? { nil }
    static func isProtected(tagged: String?, in layers: [Int]) -> Bool { false } }
enum OwlLayers { static func layers(forPage: NotebookPage, notebook: UUID) -> [Int] { [] } }
enum LegacyAccessibility { struct Announcement { init(_ text: String) {} ; func post() {} } }
final class Canvas {
    var location: EditorPlace?, selection: ItemSelection?
    func place() -> EditorPlace? { location }
    func select(_ target: ItemSelection?) { selection = target }
    func visibleCenter(ofPage: Int) -> CGPoint? { nil }
}
final class Document {
    let id = UUID()
    var pages = [NotebookPage](), isReadOnly = false, isSetAside = false
    var undoManager: Document { self }
    func beginUndoGrouping() {}
    func endUndoGrouping() {}
    func setActionName(_ name: String) {}
    func updatePage(_ id: UUID, actionName: String, _ change: (inout NotebookPage) -> Void) {
        let i = index(of: id)!
        change(&pages[i])
    }
    func updateItems(onPage id: UUID, actionName: String, _ change: (inout [PageItem]) -> Void) {
        let i = index(of: id)!
        change(&pages[i].items)
    }
    func noteCurrentPage(_ i: Int) {}
    func removePages(_ ids: [UUID], actionName: String) { pages.removeAll { ids.contains($0.id) } }
    func index(of id: UUID) -> Int? { pages.firstIndex { $0.id == id } }
    func newPage(after index: Int?) -> NotebookPage { NotebookPage() }
}
final class EditorSession {
    let document = Document()
    var notebookTitles: [UUID: String]? { nil }
    var canvas: Canvas? = Canvas(), currentPage = 0, selection: ItemSelection?
    var mode = EditorMode.writing, tool = 1, owlEditNotice: String?, linkReturn: UUID?
    var owlSubReturns = [OwlSubReturn](), owlSubLastViewed = [UUID: UUID](), owlNavigatingSubpage = false
    var shownPage: NotebookPage? { document.pages[currentPage] }
    var selectedItem: PageItem? { shownPage?.items.first { $0.id == selection?.itemID } }
    func notePage(_ index: Int) {}
    func enter(_ mode: EditorMode) { self.mode = mode }
    func restoreView(_ place: EditorPlace) { canvas?.location = place; pageDidChange(document.index(of: place.pageID)!) }
    func go(to index: Int, animated: Bool) { pageDidChange(index) }
    func owlRefreshSubpagePreviews() {}
'''
tests = r'''
}
let a = UUID(), b = UUID(), b2 = UUID(), c = UUID()
let link = PageItem(content: .subpage(b)), nested = PageItem(content: .subpage(c))
let pages = [NotebookPage(id: a, items: [link]), NotebookPage(id: b, owlParentID: a, owlSubDocID: b),
             NotebookPage(), NotebookPage(id: b2, owlParentID: a, owlSubDocID: b, items: [nested]),
             NotebookPage(id: c, owlParentID: b2, owlSubDocID: c)]
let first = EditorSession(), other = EditorSession()
first.document.pages = pages
other.document.pages = pages
let view = EditorPlace(pageID: a, point: CGPoint(x: 110, y: 170), zoom: 2.3)
first.canvas?.location = view
first.selection = ItemSelection(pageID: a, itemID: link.id)
first.owlSetSubPreview(pageID: b, follow: true)
first.enterSubpage(b, from: a, entryID: link.id)
precondition(first.owlPageCount == 2 && first.owlPageNumber == 1)
precondition(first.owlAdjacentPage(from: 1, delta: 1) == 3)
first.owlGoToNumber(2)
first.tool = 2
first.mode = .focus
let inner = EditorPlace(pageID: b2, point: CGPoint(x: 96, y: 280), zoom: 1.8)
first.canvas?.location = inner
first.enterSubpage(c, from: b2, entryID: nested.id)
first.tool = 3
precondition(first.owlSubReturns.count == 2 && first.owlPageCount == 1)
precondition(first.owlAdjacentPage(from: 4, delta: -1) == nil)
other.enterSubpage(b, from: a, entryID: link.id)
first.leaveSubpage()
precondition(first.shownPage?.id == b2 && first.canvas?.location == inner && first.tool == 2)
precondition(first.canvas?.selection?.itemID == nested.id)
first.leaveSubpage()
precondition(first.shownPage?.id == a && first.canvas?.location == view && first.tool == 1)
precondition(first.mode == .writing && first.canvas?.selection?.itemID == link.id)
precondition(other.owlSubReturns.count == 1 && other.shownPage?.id == b)
first.enterSubpage(b, from: a, entryID: link.id)
precondition(first.shownPage?.id == b2)
first.enterSubpage(c, from: b2, entryID: nested.id)
first.owlJumpToAncestor(0)
precondition(first.shownPage?.id == a && first.owlSubReturns.isEmpty)
var cards = first.document.pages
let pin = PageItem(content: .subpage(b))
cards[0].items.append(pin)
cards[1].items.append(PageItem(content: .text("first")))
cards[3].items.append(PageItem(content: .text("second")))
cards[3].items.append(PageItem(content: .text("invisible"), owlOpacity: 0))
let snapshot = LinkTitles(editorPages: cards, session: first)
let secondWindow = LinkTitles(editorPages: cards, session: other)
precondition(snapshot.previews[link.id]?.lines == ["second"])
precondition(snapshot.previews[pin.id]?.lines == ["first"])
precondition(secondWindow.previews[link.id]?.lines == ["first"])
first.document.pages[0].items[0].owlLocked = true
precondition(!first.owlDeletePages([b]) && first.document.pages.count == 5)
first.document.pages[0].items[0].owlLocked = false
precondition(first.owlDeletePages([b]) && first.document.pages[0].items.first?.subpageID == b2)
precondition(!first.owlDeletePages([b2]))
precondition(first.owlDeletePages([b2], whole: b))
precondition(first.document.pages[0].items.isEmpty && first.document.pages.last?.owlParentID == a)
print("Nested editor: 230% return, tools, entries, isolated routes, same-name previews, sibling paging and deletion passed")
'''
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(runtime + changes + "}\n" + preview + saved + tests)
    subprocess.run(["swiftc", "-swift-version", "6", app / "Editor/OwlSubdocumentTree.swift",
                    app / "Editor/OwlSubdocumentNavigation.swift", main, "-o", Path(tmp) / "check"], check=True)
    subprocess.run([Path(tmp) / "check"], check=True)
