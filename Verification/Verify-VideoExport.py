"""Run production Foundation-only video export routines, including reader markup."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = root / "OwlLuna"
links = (src / "Services/ExportLinks.swift").read_text()
reader = (src / "Services/NotebookHTML.swift").read_text()
integration = (src / "Editor/OwlVideoIntegration.swift").read_text()
json_value = (src / "Storage/JSONValue.swift").read_text()

def section(text, start, end):
    begin = text.index(start)
    return text[begin:text.index(end, begin)]

# The simulator test exercises the actual page, layer visibility and file writer.
# Here only the surrounding UIKit/PencilKit dependencies are omitted.
harness = "\n".join([
    "#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif",
    json_value[:json_value.index("/// A string written as")], "}",
    "struct PageItem { var raw: [String: JSONValue] }",
    "@MainActor final class OwlNotebookVideo {",
    section(integration, "struct TimeAnchor:", "func anchorLabel"), "}",
    "struct RecordingEntry { let id: UUID; let name: String }",
    "struct ExportLinks {",
    section(links, "enum Destination {", "let input:"),
    section(links, "struct TimeTarget {", "/// The editor stores"),
    section(links, "static func isWebURL", "/// The renderer's compact"), "}",
    "enum NotebookHTML {",
    section(reader, "private static func escape", "private static func head"),
    reader[reader.index("private static func metadata"):],
    r'''
extension NotebookHTML {
    static func check() throws {
        let page = UUID()
        let yt = OwlVideoSource(id: UUID(), title: "lesson <one>",
            location: .youtube(videoID: "AAAAAAAAAAA", playlistID: "PL1234567890", initialIndex: 1))
        let fields: [String: JSONValue] = ["source": .string(yt.id.uuidString), "ms": .number(201800),
            "episode": .number(3), "videoID": .string("BBBBBBBBBBB")]
        let invalid: [[String: JSONValue]] = [["ms": .number(-1)], ["ms": .number(.infinity)],
            ["ms": .number(1.3)], ["episode": .number(3.2)], ["videoID": .string("?")]]
        let values = [JSONValue.object(fields)] + invalid.map { replacement in
            .object(fields.merging(replacement) { _, value in value })
        }
        let points = OwlNotebookVideo.anchors(of: PageItem(raw: ["owlTimeAnchors": .array(values)]))
        precondition(points.count == 1)
        let point = points[0]
        let mark = OwlVideoBookmark(sourceID: point.sourceID, episode: point.episode,
            milliseconds: point.milliseconds, pageID: page, videoID: point.videoID)
        let watch = ExportLinks.webVideo(yt, mark: mark)!.absoluteString
        precondition(watch.contains("v=BBBBBBBBBBB") && watch.contains("t=201s") && !watch.contains("index="))
        let old = OwlVideoBookmark(sourceID: yt.id, episode: 3, milliseconds: 0, pageID: page)
        precondition(ExportLinks.webVideo(yt, mark: old) == nil)
        precondition(ExportLinks.youtubeEmbed(yt, mark: old) == nil)
        let list = try OwlVideoSource.fromLink("https://www.youtube.com/playlist?list=PL1234567890&index=3")
        let confirmed = OwlVideoBookmark(sourceID: list.id, episode: nil, milliseconds: 201800, pageID: page,
                                         videoID: "BBBBBBBBBBB", origin: "manual")
        let named = ExportLinks.webVideo(list, mark: confirmed)!
        precondition(named.path == "/watch" && named.query == "v=BBBBBBBBBBB&list=PL1234567890&t=201s")
        precondition(ExportLinks.youtubeEmbed(list, mark: confirmed)?.path == "/embed/BBBBBBBBBBB")
        let unknown = OwlVideoBookmark(sourceID: list.id, episode: 3, milliseconds: 201800, pageID: page)
        let menu = ExportLinks.webVideo(list, mark: unknown)!
        precondition(menu.path == "/playlist" && menu.query == "list=PL1234567890")
        precondition(ExportLinks.youtubeEmbed(list, mark: unknown) == nil)
        let card = OwlVideoSource(id: UUID(), title: "web",
            location: .direct(url: URL(string: "https://example.org/course#lesson")!), isWebCard: true)
        let second = OwlVideoBookmark(sourceID: card.id, milliseconds: 7654, pageID: page, origin: "manual")
        let times = [ExportLinks.TimeTarget(target: .video(yt, mark), title: yt.title),
                     ExportLinks.TimeTarget(target: .video(card, second), title: card.title)]
        let html = timeChoices(times, id: "times-0-0", pageID: page, excludeMedia: false)
        precondition(html.contains("href=\"https://example.org/course#lesson\"") && !html.contains("data-direct="))
        precondition(html.contains("lesson &lt;one&gt;") && html.contains("embed/BBBBBBBBBBB"))
        let local = OwlVideoSource(id: UUID(), title: "local", location: .local(filename: "lesson.mp4"))
        let target = ExportLinks.Destination.video(local,
            OwlVideoBookmark(sourceID: local.id, milliseconds: 2745, pageID: page))
        precondition(action(target, title: "", style: "").contains("data-seconds=\"2.745\""))
        precondition(!action(target, title: "", style: "", excludeMedia: true).contains("data-local"))
        let item = UUID()
        let rows = times.map { metadata($0.target, page: page, item: item, label: $0.title) }
        let json = dataBlock(title: "</script>", pages: [], links: rows, bytes: 42)
        precondition(json.components(separatedBy: "</script>").count == 2)
        let data = Data(json.drop(while: { $0 != ">" }).dropFirst().dropLast(9).utf8)
        let notebook = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let parsed = notebook["links"] as! [[String: Any]]
        precondition(parsed.compactMap { $0["milliseconds"] as? Int } == [201800, 7654])
        precondition(parsed.compactMap { $0["videoID"] as? String } == ["BBBBBBBBBBB"])
        print("Object time anchors, video links, reader markup and JSON passed.")
    }
}
try NotebookHTML.check()
''',
])
with tempfile.TemporaryDirectory() as temporary:
    directory = Path(temporary)
    main = directory / "main.swift"
    main.write_text(harness)
    executable = directory / "reader-tests"
    subprocess.run(["swiftc", str(src / "Editor/OwlVideoModels.swift"), str(main), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, cwd=directory)
