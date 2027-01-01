"""运行真实页面尺寸、序列化、色盘和目录移动逻辑。"""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

root = Path(__file__).resolve().parents[1]
def src(path):
    return (root / 'OwlLuna' / path).read_text()

board = src('Canvas/Whiteboard.swift')
outline = src('Editor/NotebookOutline.swift')
json = src('Storage/JSONValue.swift').split('extension JSONValue: Codable')[0]
model = json.replace('var dateValue: Date? { stringValue.flatMap(ManifestCodec.parseDate) }', '') + """
enum Whiteboard { static let side: CGFloat = 40000; static let size = CGSize(width: side, height: side)
static let sheet = CGSize(width: 612, height: 792) }
struct NotebookPage: Equatable {
    var size: CGSize
    var extra: [String: JSONValue] = [:]
    var id = UUID()
    var inkHash: String?
    var items: [TestItem] = []
    var hasItems: Bool { !items.isEmpty }
    var isBoard: Bool { extra["board"]?.boolValue == true }
}
struct TestItem: Equatable { var center: CGPoint }
""" + board[board.index('struct OwlPageExtent'):board.index('/// A whiteboard')] + outline[outline.index('struct OwlOutlineEntry:'):]
model += r"""
let size = CGSize(width: 600, height: 800)
var page = NotebookPage(size: size)
var expanded = OwlPageExtent(base: size, horizontal: 25, vertical: 10, wide: true, guide: false)
page.extent = expanded
precondition(page.size == CGSize(width: 1500, height: 960) && page.extent == expanded)
let start = page.extent.origin
precondition(start == CGPoint(x: 150, y: 80))
expanded.board = true
page.extent = expanded
precondition(page.isBoard && page.extent == expanded && page.size == Whiteboard.size)
let middle = page.extent.origin
expanded.board = false
page.extent = expanded
precondition(page.extent.origin == start && middle.y + 400 == 20000)
page.extent = OwlPageExtent(base: size)
precondition(page.extra.isEmpty && page.size == size)
let box = CGRect(x: -15, y: 400, width: 1200, height: 1601)
let cells = OwlPageExtent.grid(box, sheet: size)
precondition(cells.count == 6 && cells[1].minX == cells[0].maxX && cells[2].minY == cells[0].maxY)
precondition(cells.reduce(CGRect.null) { $0.union($1) }.contains(box))
precondition(OwlPageExtent.grid(.null, sheet: size).isEmpty)
precondition(OwlPageExtent.grid(CGRect(origin: .zero, size: Whiteboard.size), sheet: size).isEmpty)

func item(_ name: String, _ level: Int) -> OwlOutlineEntry {
    OwlOutlineEntry(title: name, pageID: UUID(), level: level)
}
let a = item("课程", 0), b = item("第一课", 1), c = item("复习", 0)
var h = item("视频", 2)
h.headingKey = "视频对应的段落"
let rows = [a,b,h,c]
precondition(OwlOutlineTree.moving(rows, id: a.id, under: h.id) == nil)
precondition(OwlOutlineTree.moving(rows, id: a.id, under: a.id) == nil)
let moved = OwlOutlineTree.moving(rows, id: b.id, under: c.id)!
precondition(moved.map(\.id) == [a.id,c.id,b.id,h.id] && moved.map(\.level) == [0,0,1,2])
precondition(OwlOutlineTree.shown(moved, folded: [c.id]) == [0,1])
precondition(OwlOutlineTree.reordering(rows,index: 0,by: 1) == [c,a,b,h])
precondition(OwlOutlineTree.removing(rows,at: 0).map(\.level) == [0,1,0])
precondition(moved.compactMap { OwlOutlineEntry(json: $0.json) } == moved)
h.title = "更新后的分集"
precondition(OwlOutlineTree.linked(moved,headings:[h]).last == h)
precondition(OwlOutlineTree.linked(moved,headings:[]).count == 3)
precondition(OwlOutlineTree.moving(moved, id: b.id, under: nil)!.map(\.level) == [0,0,0,1])
print("通过：页面往返、留白、拆页、目录防循环、子树移动、标题同步与回读")
"""

# 直接编译应用中的修改、撤销与重做方法。Linux 以坐标样本替代 PKDrawing，
# 以严格检查登记时机的栈替代系统 UndoManager，不模拟 UIKit 或真实存盘。
doc = src('Editor/NotebookDocument.swift')
transaction = doc[doc.index('    func applyExtent('):doc.index('    // MARK: Layer content')]
model += r"""
#if !canImport(CoreGraphics)
struct CGAffineTransform {
    let translationX: CGFloat, y: CGFloat
}
extension CGPoint {
    func applying(_ t: CGAffineTransform) -> CGPoint {
        CGPoint(x: x + t.translationX, y: y + t.y)
    }
}
#else
import CoreGraphics
#endif
struct PKDrawing {
    var strokes: [CGPoint]
    func transformed(using change: CGAffineTransform) -> Self {
        Self(strokes: strokes.map { $0.applying(change) })
    }
}
extension Whiteboard {
    static func contentBounds(of page: NotebookPage, ink: PKDrawing) -> CGRect? {
        (page.items.map(\.center) + ink.strokes).map { CGRect(origin: $0, size: CGSize(width: 1, height: 1)) }
            .reduce(nil as CGRect?) { current, rect in current?.union(rect) ?? rect }
    }
}
final class History {
    var active = false
    var entries: [() -> Void] = []
    func beginUndoGrouping() { precondition(!active); active = true }
    func endUndoGrouping() { precondition(active); active = false }
    func setActionName(_ name: String) { precondition(active && !name.isEmpty) }
    func registerUndo(withTarget doc: Document, handler: @escaping (Document) -> Void) {
        precondition(active)
        entries.append { handler(doc) }
    }
    func reverse() {
        beginUndoGrouping()
        entries.removeLast()()
        endUndoGrouping()
    }
}
final class Observer {
    var calls = 0
    func document(_ doc: Document, didReplaceInkOf id: UUID) {
        precondition(doc.pages[0].items.first?.center == doc.drawing?.strokes.first)
        calls += 1
    }
}
struct Manifest { var pages: [NotebookPage] }
final class Document {
    var manifest: Manifest
    var pages: [NotebookPage] { manifest.pages }
    var drawing: PKDrawing?
    let undoManager = History()
    var inkObserver: Observer? = Observer()
    var isReadOnly = false, isSetAside = false
    var damagedPages = Set<UUID>()
    init(_ original: NotebookPage) { manifest = Manifest(pages: [original, NotebookPage(size: original.size)]) }
    func index(of id: UUID) -> Int? { pages.firstIndex { $0.id == id } }
    func loadedInk(_ id: UUID) -> PKDrawing? { drawing }
    func setInk(_ id: UUID, _ ink: PKDrawing) { drawing = ink }
    func structureChanged() { precondition(pages[0].items.first?.center == drawing?.strokes.first) }
    func inkChanged() {}
""" + transaction + r"""
}
let origin = CGPoint(x: 22, y: 55)
let original = NotebookPage(size: size, items: [TestItem(center: origin)])
let doc = Document(original)
let other = doc.pages[1]
precondition(!doc.applyExtent(expanded, on: original))
doc.drawing = PKDrawing(strokes: [origin])
doc.isReadOnly = true
precondition(!doc.applyExtent(expanded, on: original))
doc.isReadOnly = false
doc.damagedPages.insert(original.id)
precondition(!doc.applyExtent(expanded, on: original))
doc.damagedPages.removeAll()
var invalid = expanded
invalid.horizontal = .infinity
precondition(!doc.applyExtent(invalid, on: original))
doc.manifest.pages[0].inkHash = "loaded"
var stale = original
stale.items[0].center.x += 1
precondition(!doc.applyExtent(expanded, on: stale))
precondition(doc.undoManager.entries.isEmpty)
precondition(doc.applyExtent(expanded, on: original))
precondition(doc.pages[0].inkHash == "loaded")
precondition(!doc.applyExtent(expanded, on: original))
precondition(doc.undoManager.entries.count == 1 && !doc.undoManager.active)
precondition(doc.drawing?.strokes == [CGPoint(x: 172, y: 135)])
doc.manifest.pages[0].inkHash = "saved"
for _ in 0..<100 {
    doc.undoManager.reverse()
    precondition(doc.drawing?.strokes == [origin] && doc.pages[0].size == size)
    doc.undoManager.reverse()
    precondition(doc.drawing?.strokes == [CGPoint(x: 172, y: 135)] && doc.pages[0].extent == expanded)
}
precondition(doc.pages[0].inkHash == "saved" && doc.pages[1] == other)
precondition(doc.inkObserver?.calls == 201)
var white = expanded
white.board = true
precondition(doc.applyExtent(white, on: doc.pages[0]))
precondition(doc.applyExtent(original.extent, on: doc.pages[0]))
precondition(doc.drawing?.strokes == [origin] && doc.pages[0].items == original.items)
print("通过：同步页面变更、只读/过期/损坏拒绝、对象与笔迹、100 轮撤销重做、白板往返（替身）")
"""
with TemporaryDirectory() as folder:
    path = Path(folder) / 'main.swift'
    path.write_text(model)
    subprocess.run(['swiftc', str(path), '-o', folder + '/verify'], check=True)
    subprocess.run([folder + '/verify'], check=True)

palette = src('Editor/OwlPenPaletteViews.swift')
assert 'UIPasteboard.general.image' in palette and 'OwlEyedropper.dominantColours' in palette
assert 'owlDockedPalette' in palette and 'owlDockedPalette' in src('Editor/ToolTray.swift')
assert 'OwlOutlineTree.moving' in src('Editor/NotebookContents.swift')
assert 'OwlLayers.exportInk' in src('Editor/PaperDrawer.swift')
assert 'await ' not in transaction
assert 'document.loadedInk(original.id) == nil' in src('Editor/PaperDrawer.swift')
