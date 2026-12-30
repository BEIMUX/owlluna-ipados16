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
assert editor.count('OwlEditorDocumentPicker(request: request') == 1
assert '.id(request.id)' in editor and '.sheet(item: filePickerBinding)' not in editor
assert 'host.present(picker, animated: true)' in picker
assert picker.index("self.parent.submit(request.id)") < picker.index("host.present(picker, animated: true)")
assert "if picker.presentingViewController != nil { return }" not in picker
assert "private weak var active: UIDocumentPickerViewController" not in picker
assert 'host.viewIfLoaded?.window === window' in picker
assert 'picker.viewIfLoaded?.window === window' in picker
assert '!picker.isBeingPresented' in picker and 'picker.dismiss(animated: false)' not in picker
assert 'presentationControllerDidDismiss' in picker and 'guard active === picker' in picker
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
''' + model[model.index('enum OwlDocumentImport {'):model.index('    static let types:')] + '}\n'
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
    # Exercise the actual import loop with Core Graphics' 1-based contract.
    # Distinct fake page widths expose off-by-one errors even in a subset.
    store = (base / "Library/LibraryStore.swift").read_text()
    start = store.index("    static func pages(at url: URL, file: String, selectedPages:")
    loop = store[start:store.index("\n    }", start) + 6]
    path.write_text('''import Foundation
typealias CFURL = URL
struct CGPDFDocument {
    let numberOfPages: Int
    init?(_ url: URL) { numberOfPages = Int(url.lastPathComponent)! }
    func page(at number: Int) -> Int? { (1...numberOfPages).contains(number) ? number : nil }
}
enum ImportError: Error { case invalidPDF, locked, empty }
enum Background { case pdf(file: String, index: Int) }
enum Color { case white }
enum Value { case array([Value]), number(Double) }
struct NotebookPage {
    let background: Background, paperColor: Color, size: Int
    var extra: [String:Value] = [:]
}
enum PageRenderer { static func displaySize(of page: Int) -> Int { page * 100 } }
enum PDFImport {
    typealias Progress = (Double) -> Void
    static func isLocked(_ doc: CGPDFDocument) -> Bool { false }
    static func addLinks(to: inout [NotebookPage], from: URL, file: String, progress: Progress?) {}
    static func addOutline(to: inout [NotebookPage], from: URL, file: String) {}
''' + loop + '''
}
func verify(_ count: Int, _ selected: [Int]?, _ expected: [Int]) throws {
    let pages = try PDFImport.pages(at: URL(fileURLWithPath: String(count)), file: "test.pdf", selectedPages: selected)
    precondition(pages.count == expected.count)
    for (page, i) in zip(pages, expected) {
        if case let .pdf(_, index) = page.background {
            precondition(index == i && page.size == (i+1)*100 && page.extra.isEmpty)
        }
    }
}
try verify(1, nil, [0])
try verify(2, nil, [0,1])
try verify(6, [5,0,3,0], [5,0,3])
do { try verify(3, [3], []); fatalError() } catch ImportError.invalidPDF {}
''')
    subprocess.run(["swift", str(path)], check=True)
    print("PASS: 1-based page adapter, single, multiple, reordered and invalid selections (test double)")
print("PASS: file routes, static editor wiring and presenter state. UIKit requires iPad.")
