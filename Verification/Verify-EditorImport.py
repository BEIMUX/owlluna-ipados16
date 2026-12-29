"""Compile production file routing and check picker wiring. UIKit is covered on iPad."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
base = Path(__file__).resolve().parents[1] / 'OwlLuna'
editor = (base / 'Editor/EditorView.swift').read_text()
model = (base / 'Library/OwlDocumentImport.swift').read_text()
picker = (base / 'Editor/OwlFilePresentation.swift').read_text()
assert 'case .importWord: queuePageFile(filter: .word)' in editor
assert 'case .pageFile(_, .word): return OwlDocumentImport.wordTypes' in picker
assert editor.count('.sheet(item: filePickerBinding)') == 1
assert 'UIDocumentPickerViewController(forOpeningContentTypes: request.target.types' in picker
assert 'case .pageFile(_, .pdf): return [.pdf]' in picker
assert 'case .pageFile(_, .image): return [.image]' in picker
assert 'filePresentation.take(id)' in editor
assert 'case .importPDF: queuePageFile(filter: .pdf)' in editor
assert 'case .importImage: queuePageFile(filter: .image)' in editor
for text in ['insertPanels(on: moreButton)', 'editor.more.importFile', 'editor.insert.file',
             'enqueueFile(videoOnly ? .pageVideo(page.id) : .pageFile(page.id, filter))', '.owlPresenter($pickerQueue',
             'importFileOnPage(url, pageID: id', 'session.insertPageFile(url, kind: kind, pageID: id']:
    assert text in editor, text
assert editor.index('editor.insert.file') < editor.index('addRow("Page Before Current"')
assert editor.count('Button { queuePageFile() }') >= 2
assert 'insert(pages, at: try position() + 1' in model
assert 'let index = document.index(of: pageID)' in model
assert 'staged.removeAll()' in model
# Use a small image-type stand-in on Linux. Apple tests use real UTType.
with TemporaryDirectory() as folder:
    path = Path(folder) / 'routes.swift'
    path.write_text('''import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#else
enum UTType {
    case image
    init?(filenameExtension ext: String) {
        guard ext == "png" else { return nil }
        self = .image
    }
    func conforms(to other: Self) -> Bool { self == other }
}
#endif
''' + model[model.index('enum OwlDocumentImport {'):model.index('    static var types:')] + '}\n'
        + model[model.index('enum OwlPageFile {'):model.index('extension EditorSession {')] + '''
func route(_ ext: String) -> OwlPageFile { .classify(URL(fileURLWithPath: "/tmp/课件." + ext)) }
for ext in ["md","MARKDOWN","CSV","tsv","pptx","xlsx","docx","DOC","xls","ppt"] { precondition(route(ext) == .office) }
for ext in ["m4v","MOV","MP4"] { precondition(route(ext) == .video) }
precondition(route("PDF") == .pdf && route("PNG") == .image)
precondition(route("exe") == .unsupported && route("pdf.zip") == .unsupported)
precondition(OwlPageFile.classify(URL(string: "https://example.com/a.pdf")!) == .unsupported)
''')
    subprocess.run(['swift', str(path)], check=True)
    executable = Path(folder) / "presenter"
    subprocess.run(["swiftc", str(base / "Design/OwlPresenter.swift"),
                    str(base.parent / "Verification/OwlPresenterTests.swift"), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
print("PASS: file routes, static editor wiring and presenter state. UIKit requires iPad.")
