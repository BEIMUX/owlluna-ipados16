"""Run production bookmark timers against a recording canvas, without UIKit."""
from pathlib import Path
import tempfile
import subprocess

editor = Path(__file__).resolve().parents[1] / "OwlLuna" / "Editor"
source = (editor / 'EditorPlace.swift').read_text().replace('import CoreGraphics', '')
source += '''
enum LegacyAccessibility {
    struct Announcement {
        init(_ text: String) {}
        func post() {}
    }
}
enum Mode { case writing, presenting }
@MainActor final class Canvas {
    var fitted: [Int] = []
    var restored: [EditorPlace] = []
    func present(page: Int) { fitted.append(page) }
    func restore(place: EditorPlace) { restored.append(place) }
}
@MainActor final class EditorSession {
    let ids = [UUID(), UUID()]
    var mode: Mode = .writing
    var bookmarkPlayback: OwlBookmarkPlayback?
    var bookmarkPlaybackTask: Task<Void, Never>?
    var bookmarkViewTask: Task<Void, Never>?
    var bookmarkPlaybackGeneration = 0
    var owlEditNotice: String?
    var place: EditorPlace?
    var document: EditorSession { self }
    var canvas: Canvas? = Canvas()
    var layers = ["one": true]
    func currentLayerVisibility() -> [String: Bool] { layers }
    func applyLayerVisibility(_ layer: [String: Bool]?) { if let layer { layers = layer } }
    func index(of id: UUID) -> Int? { ids.firstIndex(of: id) }
    func enter(_ mode: Mode) { self.mode = mode }
    func pageDidChange(_ index: Int) {}
'''
playback = (editor / 'OwlBookmarkPlayback.swift').read_text()
source += playback[playback.index('    func startBookmarkPlayback('):]
source += '''
@main struct Test {
    @MainActor static func main() async {
        let session = EditorSession()
        let canvas = session.canvas!
        let original = EditorPlace(pageID: session.ids[0], point: .zero, share: .zero, zoom: 1)
        let view = EditorPlace(pageID: session.ids[1], point: .zero, share: .zero, zoom: 2.5)
        let a = OwlViewBookmark(name: "A", place: view, layerVisibility: ["one": false])
        let b = OwlViewBookmark(name: "B", place: original)
        session.place = original
        session.startBookmarkPlayback([a, b], holdSeconds: 4, loops: false, fitPageFirst: true)
        precondition(canvas.fitted == [1])
        session.toggleBookmarkPlaybackPause()
        await session.bookmarkViewTask?.value
        precondition(canvas.restored == [view] && session.layers == ["one": false])
        session.stepBookmarkPlayback(1)
        let replaced = session.bookmarkViewTask
        session.stepBookmarkPlayback(-1)
        await replaced?.value
        await session.bookmarkViewTask?.value
        precondition(canvas.restored == [view, view])
        session.stopBookmarkPlayback()
        await session.bookmarkViewTask?.value
        precondition(canvas.restored.last == original && session.layers == ["one": true])
        session.startBookmarkPlayback([a], holdSeconds: 4, loops: false, fitPageFirst: true)
        await session.bookmarkViewTask?.value
        precondition(canvas.restored.last == view)
        session.stopBookmarkPlayback()
        let cancelled = session.bookmarkViewTask
        session.startBookmarkPlayback([a], holdSeconds: 4, loops: false, fitPageFirst: false)
        await cancelled?.value
        precondition(canvas.restored.last == view)
        session.stopBookmarkPlayback()
        await session.bookmarkViewTask?.value
        print("PASS bookmark fit, pause, skip, layer visibility, stop, rapid restart")
    }
}
'''
with tempfile.TemporaryDirectory() as scratch:
    path = Path(scratch) / 'Playback.swift'
    path.write_text(source)
    binary = path.with_suffix('')
    subprocess.run(['swiftc', '-parse-as-library', str(path), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True, cwd=scratch)
