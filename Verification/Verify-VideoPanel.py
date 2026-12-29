"""Compile the app's panel, pair resolution, anchor decoder and layer guards on Linux or macOS."""
from pathlib import Path
import subprocess
import tempfile

src = Path(__file__).resolve().parents[1] / "OwlLuna"
integration = (src / "Editor/OwlVideoIntegration.swift").read_text()
edit = (src / "Editor/OwlEditMenu.swift").read_text()
json = (src / "Storage/JSONValue.swift").read_text()

def section(text, start, end):
    pos = text.index(start)
    return text[pos:text.index(end, pos)]

harness = "\n".join([
    "#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif",
    json[:json.index("/// A string written as")], "}",
    """
    struct PageItem: Equatable {
        struct Link: Equatable { var owlVideoID: UUID? }
        enum Content { case unknown, known }
        var id = UUID()
        var source: String?
        var link: Link?
        var assetFile: String?
        var raw: [String: JSONValue] = [:]
        var owlGroupID: UUID?
        var owlVideoShotID: UUID?
        var hasOwlVideoShotMetadata: Bool { owlVideoShotID != nil }
        var owlLocked = false
        var isPDFLink = false
        var content: Content = .known
        var center = CGPoint.zero
        var size = CGSize(width: 100, height: 44)
        var rotation: CGFloat = 0
    }
    """,
    "extension PageItem {", section(edit, "static func owlPageEditIDs(", "\n}"), "}",
    "@MainActor final class OwlNotebookVideo {",
    section(integration, "struct TimeAnchor:", "func anchorLabel"), "}",
    section(integration, "struct OwlVideoPanelIndex {", "// MARK: - Video panel"),
    r'''
func verify() throws {
    let first = UUID(), second = UUID()
    let video = try OwlVideoSource.fromLink("https://youtu.be/BBBBBBBBBBB")
    let mark = OwlVideoBookmark(sourceID: video.id, milliseconds: 201800, pageID: first)
    let library = OwlVideoLibrary(sources: [video], bookmarks: [mark])
    let base = OwlLayer(name: "base")
    let hidden = OwlLayer(name: "hidden", visible: false)
    let master = OwlLayer(name: "master", isMaster: true)
    let layers = [base, hidden, master]
    func allowed(_ items: [PageItem]) -> Set<UUID> { PageItem.owlPageEditIDs(items, layers: layers) }
    let shot = PageItem(source: "owlVideoMark", assetFile: "shot.png")
    let label = PageItem(source: "owlVideoMark", link: .init(owlVideoID: mark.id), owlVideoShotID: shot.id)
    let pair = OwlVideoItemPairs([shot, label])
    for angle in [0.0, Double.pi/2, 0.43] {
        var image = shot
        image.size = CGSize(width: 360, height: 240)
        image.rotation = CGFloat(angle)
        image.center = CGPoint(x: 230, y: 320)
        let bounds = 120 * abs(cos(angle)) + 180 * abs(sin(angle))
        let chip = OwlVideoItemPairs.labelCenter(shot: image, label: CGSize(width: 65, height: 15))
        precondition(abs(Double(chip.y) - 7.5 - (320 + bounds) - 2) < 0.001)
    }
    func clone() -> [PageItem] {
        let mapping = [shot.id: UUID(), label.id: UUID()]
        return [shot, label].map { pair.retargeted($0, copyIDs: mapping) }
    }
    let same = clone(), across = clone()
    let one = [shot, label] + same
    let anchor: JSONValue = .object(["source": .string(video.id.uuidString), "ms": .number(73012),
                                      "videoID": .string("BBBBBBBBBBB"), "origin": .string("manual")])
    let other: JSONValue = .object(["source": .string(video.id.uuidString), "ms": .number(0)])
    let opaque: JSONValue = .object(["future": .string("keep me")])
    let note = PageItem(raw: ["owlTimeAnchors": .array([opaque, anchor, other]), "title": .string("note")])
    let two = across + [note]
    var panel = OwlVideoPanelIndex(library: library, complete: true)
    panel.append(page: first, number: 1, items: one, rawCount: one.count) { allowed(one) }
    panel.append(page: second, number: 2, items: two, rawCount: two.count) { allowed(two) }
    precondition(panel.complete && panel.canRemoveSource(video))
    precondition(panel.rows.count == 5 && Set(panel.rows.map(\.id)).count == 5)
    precondition(panel.rows.map(\.pageNumber) == [1, 1, 2, 2, 2])
    precondition(panel.rows.map(\.numberOnPage) == [1, 2, 1, 2, 3])
    let copy = panel.rows[1], moved = panel.rows[2], bound = panel.rows[3]
    precondition(moved.id.page == second && moved.chip?.pageID == first)
    precondition(panel.current(moved, in: Array(two.reversed())) == 1)
    precondition(panel.removing(copy, from: first, items: one, editable: allowed(one)) == [shot, label, same[0]])
    precondition(panel.removing(moved, from: second, items: two, editable: allowed(two)) == [across[0], note])
    precondition(panel.removing(moved, from: first, items: one, editable: allowed(one)) == nil)
    precondition(panel.removing(moved, from: second, items: two + [across[1]], editable: allowed(two)) == nil)
    var changed = two
    changed[1].link = .init(owlVideoID: UUID())
    precondition(panel.removing(moved, from: second, items: changed, editable: allowed(changed)) == nil)
    precondition(bound.id.anchorSlot == 1 && bound.moment.milliseconds == 73012)
    var expected = note
    expected.raw["owlTimeAnchors"] = .array([opaque, other])
    precondition(panel.removing(bound, from: second, items: two, editable: allowed(two)) == across + [expected])
    changed = across + [expected]
    precondition(panel.removing(bound, from: second, items: changed, editable: allowed(changed)) == nil)
    for layer in [hidden, master, base] {
        var locked = two
        locked[0].raw["layer"] = .string(layer.id.uuidString)
        if layer == base { locked[0].owlLocked = true }
        precondition(panel.removing(moved, from: second, items: locked, editable: allowed(locked)) == nil)
        var read = OwlVideoPanelIndex(library: library, complete: true)
        read.append(page: second, number: 1, items: locked, rawCount: locked.count) { allowed(locked) }
        precondition(read.rows[0].protected && !read.canRemoveSource(video))
    }
    var duplicate = library
    duplicate.bookmarks.append(mark)
    precondition(!OwlVideoPanelIndex(library: duplicate, complete: true).complete)
    panel.append(page: UUID(), number: 3, items: [], rawCount: 1) { [] }
    precondition(!panel.complete && !panel.canRemoveSource(video))
    precondition(panel.removing(copy, from: first, items: one, editable: allowed(one)) == nil)
    print("Video panel passed: copies, page moves, time bindings, stale targets, protected pairs and unreadable data.")
}
try verify()
''',
])
with tempfile.TemporaryDirectory() as temporary:
    root = Path(temporary)
    main = root / "main.swift"
    main.write_text(harness)
    binary = root / "video-panel"
    subprocess.run(["swiftc", "-swift-version", "6", src / "Editor/OwlVideoModels.swift", src / "Editor/OwlLayerLogic.swift",
                    src / "Models/OwlVideoItemPairs.swift", main, "-o", binary], check=True)
    subprocess.run([binary], check=True, cwd=root)
