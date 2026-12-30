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
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    with zipfile.ZipFile(path/'test.goodnotes', 'w') as bundle:
        bundle.writestr('manifest.json', '{"pageOrder":["10.pdf","2.pdf"]}')
        for name in ['2.pdf','10.pdf','thumbnail.pdf']:
            bundle.writestr('attachments/'+name, b'%PDF-1.4\n%%EOF')
    (path/'main.swift').write_text(swift)
    subprocess.run(['swiftc','main.swift','-o','test61'], cwd=tmp, check=True)
    subprocess.run(['./test61'], cwd=tmp, check=True)
print("PASS: Build 61 原生笔参数、文件委托契约、GoodNotes 归档解包顺序与面板尺寸约束")
