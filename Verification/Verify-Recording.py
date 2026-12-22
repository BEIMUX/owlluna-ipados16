"""Run production split/merge bookkeeping and object lookup without an audio device."""
from pathlib import Path
import tempfile
import subprocess

root = Path(__file__).resolve().parents[1] / 'OwlLuna'
def section(path, left, right):
    source = (root / path).read_text()
    start = source.index(left)
    return source[start:source.index(right, start)]

model = section('Storage/JSONValue.swift', 'import Foundation', '    var dateValue:') + '}\n'
model += '''
struct PageItem { var raw: [String: JSONValue] }
struct RecordingEntry {
    var id = UUID()
    var file: String
    var extra = [String: JSONValue]()
    var title: String?
    var name: String { "Test" }
'''
model += section('Editor/Replay.swift', '    var marksMs:', '    /// F04 pause') + '}\n'
model += '''
struct NotebookPackage {
    func finishRecording(_ item: RecordingEntry, keepingUnreadable: Bool) async -> RecordingEntry? {
        await Task.yield()
        return item.file == "missing" ? nil : item
    }
}
struct Manifest {
    var recordings = [RecordingEntry]()
    var unfinishedRecordings = [RecordingEntry]()
}
@MainActor final class Harness {
    var fileReadOnly = false, isSetAside = false
    var package = NotebookPackage(), manifest = Manifest()
    var note: String?
    func noteRecordingStopped(_ message: String) { note = message }
    func structureChanged() {}
'''
model += section('Editor/NotebookRecorder.swift', '    struct Anchor:', '    /// Stamp the current')
model += section('Editor/NotebookDocument.swift', '    private var pendingWork:', '\n') + chr(10)
model += section('Editor/NotebookDocument.swift', '    func perform(_ work:', '    // MARK: Saving')
model += section('Editor/NotebookDocument.swift', '    func finishRecording(', '    func noteRecordingStopped(')
model += '''
    static func check(_ merged: Bool, missing: Bool) async {
        let session = Harness()
        var parts = ["first", missing ? "missing" : "middle", "last"].map { RecordingEntry(file: $0) }
        parts[0].extra["marksMs"] = .array([.number(33), .number(33), .number(-1), .number(1e30)])
        precondition(parts[0].marksMs == [33])
        let first = parts[0].id, last = parts[2].id
        let item = PageItem(raw: ["owlRecAnchors": .array([
            .object(["recording": .string(first.uuidString), "ms": .number(220),
                     "part": .string(last.uuidString), "partMs": .number(20)]),
            .object(["recording": .string(first.uuidString), "ms": .number(1e30)])])])
        session.manifest.unfinishedRecordings = parts + [RecordingEntry(file: "unrelated")]
        session.finishRecording(parts[0], parts: parts) { files, _ in
            await Task.yield()
            precondition(files == parts.map { $0.file })
            return merged ? "whole" : nil
        }
        await session.finishPendingWork()
        precondition(session.manifest.unfinishedRecordings.map { $0.file } == ["unrelated"])
        let saved = session.manifest.recordings
        let expected = merged ? ["whole"] : (missing ? ["first", "last"] : ["first", "middle", "last"])
        precondition(saved.map { $0.file } == expected)
        precondition((session.note == nil) == merged)
        let anchor = Anchor(recordingID: merged ? first : last, milliseconds: merged ? 220 : 20)
        precondition(anchors(of: item, recordings: saved) == [anchor])
        if !merged { precondition(anchors(of: item, recordings: [saved[0]]).isEmpty) }
    }
}
@main struct Test {
    static func main() async {
        await Harness.check(true, missing: false)
        await Harness.check(false, missing: false)
        await Harness.check(false, missing: true)
        print("PASS recording merge, split, missing part, object timestamps and corrupt markers")
    }
}
'''
with tempfile.TemporaryDirectory() as scratch:
    path = Path(scratch) / 'Recording.swift'
    path.write_text(model)
    binary = path.with_suffix('')
    subprocess.run(['swiftc', '-parse-as-library', str(path), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True, cwd=scratch)
