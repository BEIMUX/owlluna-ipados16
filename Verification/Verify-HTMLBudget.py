"""Compile the production HTML estimate with small stand-ins for page drawing and routing."""
from pathlib import Path
import tempfile
import subprocess

root = Path(__file__).resolve().parents[1]
source = (root / "OwlLuna/Services/NotebookHTML.swift").read_text()
budget = source[source.index("    static let budget ="):source.index("    static func export(")]
code = r"""
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
struct RecordingEntry { let file: String }
struct OwlVideoSource {
    enum Location { case local(String), online }
    let location: Location
    func url(in dir: URL) -> URL? {
        guard case .local(let file) = location else { return nil }
        return dir.appendingPathComponent(file, isDirectory: false)
    }
}
struct Library { let sources: [OwlVideoSource] }
struct Item {
    var localVideoFile: String?
    var link: ExportLinks.Destination?
    var times: [ExportLinks.TimeTarget] = []
    var visible = true
    var clipped = false
}
struct Page {
    let id = UUID()
    var items: [Item]
    let size = CGSize(width: 720, height: 900)
}
struct Package { let assetsDirectory: URL }
enum NotebookExporter {
    struct Options { enum Area { case pageOnly, everything } }
    struct Input {
        let package: Package
        var pages: [Page], allPages: [Page]
        var recordings: [RecordingEntry]
        var videos: Library?
        var includeObjectMedia = true, includeObjectLinks = true, includeEntireMediaLibrary = false
        func exportContent(for page: Page) -> (Page, Int) {
            var output = page
            output.items = output.items.filter { $0.visible }
            return (output, 0)
        }
    }
}
enum Whiteboard {
    static func exportPage(_ page: Page, ink: Int, includingSurroundings: Bool) -> Page {
        var output = page
        if !includingSurroundings { output.items = page.items.filter { !$0.clipped } }
        return output
    }
}
struct LinkTitles {
    init(pages: [Page]) {}
    func title(for link: ExportLinks.Destination) -> String { "" }
}
struct ExportLinks {
    enum Destination { case video(OwlVideoSource, Int), recording(RecordingEntry), missing }
    struct TimeTarget { let target: Destination }
    let input: NotebookExporter.Input
    init(_ input: NotebookExporter.Input) { self.input = input }
    static func visibleBox(_ item: Item, pageSize: CGSize) -> CGRect? { .zero }
    static func rect(_ item: Item, link: Destination, pageSize: CGSize, title: String) -> CGRect? { .zero }
    func hotspotLink(for item: Item) -> Destination? { input.includeObjectLinks ? item.link : nil }
    func destination(_ destination: Destination) -> Destination { destination }
    func timeTargets(for item: Item, pageID: UUID) -> [TimeTarget] { input.includeObjectLinks ? item.times : [] }
}
enum NotebookHTML {
""" + budget + r"""
}
let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
for (name, count) in [("clip.mp4",12),("recording.m4a",18),("hidden.mp4",45),("other.mp4",30)] {
    try Data(repeating: 3, count: count).write(to: dir.appendingPathComponent(name))
}
let vid = OwlVideoSource(location: .local("clip.mp4"))
let rec = RecordingEntry(file:"recording.m4a")
let privateVid = OwlVideoSource(location: .local("hidden.mp4"))
let page = Page(items: [Item(localVideoFile:"clip.mp4"),
                        Item(times:[.init(target:.video(vid,1)),.init(target:.video(vid,2))]),
                        Item(link:.recording(rec),clipped:true),Item(localVideoFile:"hidden.mp4",visible:false)])
let other = Page(items:[Item(localVideoFile:"other.mp4")])
var input = NotebookExporter.Input(package:Package(assetsDirectory:dir),pages:[page],allPages:[page,other],
    recordings:[rec],videos:Library(sources:[vid,privateVid,.init(location:.online)]))
let first = NotebookHTML.estimate(input)
precondition(first.mediaBytes == 12 && first.bytes == 900016 && first.decodePeakBytes == 900028)
input.includeEntireMediaLibrary = true
precondition(NotebookHTML.estimate(input,area:.everything).mediaBytes == 30)
input.pages.append(other)
precondition(NotebookHTML.estimate(input,area:.everything).mediaBytes == 105)
input.includeEntireMediaLibrary = false
precondition(NotebookHTML.estimate(input,area:.everything).mediaBytes == 60)
input.includeObjectLinks = false
precondition(NotebookHTML.estimate(input,area:.everything).mediaBytes == 42)
input.includeObjectMedia = false
precondition(NotebookHTML.estimate(input).mediaBytes == 0)
input.pages = Array(repeating: page,count:166)
precondition(!NotebookHTML.estimate(input).overBudget)
input.pages.append(other)
precondition(NotebookHTML.estimate(input).overBudget)
print("HTML estimate: sparse scope, deduplication, clipping, library consent and budget passed")
"""
with tempfile.TemporaryDirectory() as work:
    main = Path(work) / "main.swift"
    main.write_text(code)
    executable = Path(work) / "test"
    subprocess.run(["swiftc", str(main), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, cwd=work)
