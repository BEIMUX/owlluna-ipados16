"""可移植的原生工具参数、ZIP 解包及页面资源排序测试。"""
from pathlib import Path
import subprocess
import tempfile
import zipfile

root = Path(__file__).resolve().parents[1]
src = {p.stem: p.read_text() for p in (root/'OwlLuna').rglob('*.swift')}
assert not any('.fileImporter(' in s for s in src.values())
picker = src['OwlFilePresentation']
assert 'OwlSystemDocumentPickerCoordinator.shared.open' in picker
assert 'types, asCopy: true' in picker and 'picker.viewIfLoaded' not in picker
assert 'picker.delegate = nil' not in picker and 'dismantleUIView' not in picker
assert 'didPickDocumentsAt: [file]' in (root/'OwlLunaTests/OwlFileImportTests.swift').read_text()
assert 'importShelfFile' in src['ShelfView'] and 'OwlGoodNotesImport.pages' in src['OwlDocumentImport']
assert 'case .goodNotes' in src['OwlDocumentImport']
panel = src['OwlExtras'].split('struct OwlLayersPanel:')[1].split('private func layerRow')[0]
assert 'listHeight' in panel and '.frame(height: 40)' in panel
assert panel.count('.fixedSize(horizontal: false, vertical: true)') >= 7
assert '.layoutPriority(1)\n        .background(Color.board)' in src['ZNProgressiveChrome']
assert 'inkScale: CGFloat = 8' in src['PageStackViews']
assert 'coordinateScale: PageCanvasView.inkScale' in src['ToolPreset']
assert 'canvas.pageZoom' in src['PressureEraser']

# 使用实际工厂。替身仅记录送入 PencilKit 的宽度，真机下限另由 XCTest 校验。
factory = (root/'Verification/Verify-Build60.py').read_text()
stub = factory.split('model = """', 1)[1].split('""" + factory')[0]
pen = src['ToolPreset']
swift = stub + pen[pen.index('    static let leastWidth'):pen.index('    /// This pen with its width')]
swift += pen[pen.index('    func tool(zoom: CGFloat) -> PKInkingTool?'):pen.index('    var widthName:')]
swift += """
}
UserDefaults.standard.set(false, forKey: "znPenScaleWithZoom")
var previous: CGFloat = 0
for width in [0.15,0.25,0.5,0.8,1.5] {
    let pen = ToolPreset(inkType: .pen, width: width, uiColor: Color(alpha: 0))
    let live = pen.tool(zoom: 1, coordinateScale: 8)!
    precondition(live.width > previous && live.width / 8 == width && live.color.alpha > 0)
    previous = live.width
}
struct OwlDocumentError: Error { init(_ s: String) {} }
"""
# 编译包含 UUID 关联值的实际工具选择枚举、画笔查询和画布入口。
swift += pen[pen.index("enum ToolChoice:"):pen.index("/// The eraser takes whole strokes")]
swift += """
typealias PKTool = PKInkingTool
enum PageCanvasView { static let inkScale: CGFloat = 8 }
struct CanvasTest {
    let choice: ToolChoice
    let selected: ToolPreset
    func preset(_ id: UUID) -> ToolPreset? { selected }
    func tool(zoom: CGFloat) -> PKTool { PKTool(.pen, color: Color(alpha: 1), width: 999) }
"""
swift += pen[pen.index("    var pen: ToolPreset? {"):pen.index("    func preset(_ id: UUID)")]
swift += pen[pen.index("    func canvasTool(zoom: CGFloat)"):pen.index("    @Published private(set) var temporaryEraserReturn")]
swift += """
}
for width in [0.15,0.25,0.5,0.8,1.5] {
    let pen = ToolPreset(inkType: .pen, width: width, uiColor: Color(alpha: 1))
    precondition(CanvasTest(choice: .pen(UUID()), selected: pen).canvasTool(zoom: 1).width == 8 * width)
    for choice: ToolChoice in [.lasso, .eraser] {
        precondition(CanvasTest(choice: choice, selected: pen).canvasTool(zoom: 1).width == 999)
    }
}
"""
# 仅用 ZIP_STORED。Linux 没有 Apple Compression，遇到压缩分支立即失败。
archive = src['ZoomNotesImport'].split('enum ZoomNotesImportError')[1].split('struct HTMLImport')[0]
archive = archive.split('    var errorDescription')[0] + '}\nenum ZipArchive' + archive.split('enum ZipArchive')[1]
archive = archive.split('        var out = Data(count: Int(entry.uncompressed))')[0] + '        fatalError()\n    }\n    private static func centralDirectory' + archive.split('    private static func centralDirectory')[1]
swift += 'enum ZoomNotesImportError' + archive.replace(': LocalizedError', ': Error')
notes = src['OwlGoodNotesImport']
swift += '\n' + notes[notes.index('    static func resources'):notes.index('    static func pages')].replace('static func resources', 'func resources')
swift += """
let files = try resources(URL(fileURLWithPath: "test.goodnotes"), in: URL(fileURLWithPath: "unpacked"))
precondition(files.map { $0.lastPathComponent } == ["10.pdf", "2.pdf"])
let data = try Data(contentsOf: files[0])
precondition(data.starts(with: "%PDF-".utf8))
"""
assert "effectiveFilter.allows" in src["PageStack"] and "eraseObjects" in src["PenOptions"]
assert "ZNTextStyle.current.assignedLayerName" in src["EditorSession"]
assert "ZNDockGroup.next" in src["ZNCollectionDock"] and "→" in src["ZNCollectionDock"]
assert "page: source.page, ink: source.ink" in src["OwlVideoGrab"]
swift += '\n' + src['ZNAlignment'] + '\n' + src['OwlLayerLogic']
swift += '\n' + src["ZNCollectionDock"].split("    static func next",1)[1].split("\n",1)[0].join(["func next",""]) + '\n'
swift += pen[pen.index("    enum Filter:"):pen.index("    var highlighterOnly")]
swift += """
struct NotebookPage { var items: [Int] }
struct PKDrawing { var strokes = [Int]() }
""" + src["OwlVideoGrab"].split("enum OwlGrab {", 1)[1].split("    /// Render", 1)[0].replace("static func source", "func source") + """
let result = source(page: NotebookPage(items: [2]), ink: PKDrawing(strokes: [1]), backgroundOnly: true)
precondition(result.page.items.isEmpty && result.ink.strokes.isEmpty)
precondition(next(4,count: 5) == 0 && next(0,count: 5) == 1 && next(0,count: 0) == 0)
let layer = OwlLayer(name: "批注", visible: false)
let master = OwlLayer(name: "批注", isMaster: true)
precondition(OwlLayerLogic.assigned(name: "批注", legacy: nil, in: [master,layer]) == layer)
precondition(OwlLayerLogic.assigned(name: "批注", legacy: layer.id, in: [master]) == nil)
let grid = ZNAlignment(moving: CGRect(x: 18,y: 14,width: 10,height: 8), targets: [CGRect(x: 30,y: 13,width: 20,height: 10)], tolerance: 4)
precondition(grid.offset.width == 2 && grid.y == 18)
precondition(Filter.pencil.allows(.pencil) && !Filter.pencil.allows(.pen))
precondition(Filter.pen.allows(.pen) && !Filter.pen.allows(.marker))
precondition(Filter.marker.allows(.marker) && Filter.all.allows(.pencil))
"""
swift = swift.replace("case pen, pencil, marker, monoline", "case pen, pencil, marker, monoline, fountainPen")
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    with zipfile.ZipFile(path/'test.goodnotes', 'w') as bundle:
        bundle.writestr('manifest.json', '{"pageOrder":["10.pdf","2.pdf"]}')
        for name in ['2.pdf','10.pdf','thumbnail.pdf']:
            bundle.writestr('attachments/'+name, b'%PDF-1.4\n%%EOF')
    (path/'main.swift').write_text(swift)
    subprocess.run(['swiftc','main.swift','-o','test61'], cwd=tmp, check=True)
    subprocess.run(['./test61'], cwd=tmp, check=True)
print("PASS: Build 61 原生笔参数、文件委托契约、GoodNotes 归档解包顺序、面板尺寸与 Z2 过滤、路由、轮换、吸附和底图选择")
