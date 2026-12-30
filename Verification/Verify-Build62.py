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
struct NotebookPage {
    var size: CGSize
    var extra: [String: JSONValue] = [:]
    var isBoard: Bool { extra["board"]?.boolValue == true }
}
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
assert 'registerInkUndo' in src('Editor/NotebookDocument.swift').split('func applyExtent')[1].split('// MARK: Layer content')[0]
