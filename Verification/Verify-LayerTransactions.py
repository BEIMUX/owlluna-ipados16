"""Run the production page projection, layer mutation and undo closures with
small in-memory page, stroke and undo-manager doubles. No UIKit or simulator."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

app = Path(__file__).resolve().parents[1] / "OwlLuna"
source = (app / "Editor/OwlExtras.swift").read_text()
doc = (app / "Editor/NotebookDocument.swift").read_text()
model = (app / "Models/NotebookManifest.swift").read_text()
def block(text, a, b):
    start = text.index(a)
    return text[start:text.index(b, start)]

runtime = r'''
import Foundation
enum ManifestCodec {
    static func encodeDate(_ date: Date) -> JSONValue { .null }
    static func parseDate(_ value: String) -> Date? { nil }
}
struct PageItem: Equatable {
    var id = UUID(), raw = [String: JSONValue]()
    var title = ""
}
struct NotebookPage: Equatable {
    var id = UUID(), items = [PageItem](), extra = [String: JSONValue]()
    var isBoard = false
    var inkHash: String?
}
struct PKDrawing: Equatable { var strokes: [String] }
struct Manifest { var pages: [NotebookPage], extra = [String: JSONValue]() }
enum OwlConnectorLayout { static func reconciled(_ items: [PageItem]) -> [PageItem] { items } }
final class Undo {
    var steps: [() -> Void] = []
    func registerUndo(withTarget target: Document, handler: @escaping (Document) -> Void) {
        steps.append { handler(target) }
    }
    func setActionName(_ name: String) {}
    func undo() { steps.removeLast()() }
}
''' + block(model, 'func fnv1a(', 'extension NotebookPage') + block(
    source, '// MARK: - Layers （图层）', '    static func strokeKey(') + r'''
    static func strokeKey(_ stroke: String) -> String { stroke }
''' + block(source, '    static func exportPage(', '    /// A canvas commit') + r'''
}
final class Document {
    let id = UUID(), undoManager = Undo()
    var isReadOnly = false, isSetAside = false, damagedPages = Set<UUID>()
    var manifest = Manifest(pages: (0..<4).map { _ in NotebookPage() })
    var pages: [NotebookPage] { manifest.pages }
    var drawings = [UUID: PKDrawing]()
    func index(of id: UUID) -> Int? { pages.firstIndex { $0.id == id } }
    func loadedInk(_ id: UUID) -> PKDrawing? { drawings[id] }
    func ink(_ id: UUID) async -> PKDrawing { drawings[id]! }
    func replaceInk(_ id: UUID, with drawing: PKDrawing) { drawings[id] = drawing }
    func structureChanged() {}
    static func layerCopies(of items: [PageItem], layerID: UUID) -> [PageItem] {
        items.map { PageItem(raw: ["layer": .string(layerID.uuidString)], title: $0.title) }
    }
''' + block(doc, '    func writableLayer(on', '    private func registerPagesRestore') + block(doc, '    func copyLayerItems(', '    /// The notebook\'s copy') + r'''
}

@main struct Tests {
    static func main() async {
        let doc = Document()
        let ids = doc.pages.map(\.id)
        let base = OwlLayer(name: "base"), notes = OwlLayer(name: "notes")
        let master = OwlLayer(name: "header", isMaster: true, excludedPageIDs: [ids[2]])
        let shared = [base, notes, master]
        OwlLayers.adopt(shared, notebook: doc.id)
        for i in ids.indices {
            doc.manifest.pages[i].items = [PageItem(raw: ["layer": .string(notes.id.uuidString)], title: "local")]
            doc.manifest.pages[i].extra["owlInkLayers"] = .object(["pen": .string(notes.id.uuidString)])
            doc.drawings[ids[i]] = PKDrawing(strokes: ["old", "pen"])
        }
        doc.manifest.pages[2].items.append(PageItem(raw: ["layer": .string(master.id.uuidString)], title: "first"))
        func output(_ i: Int) -> [PageItem] {
            OwlLayers.exportPage(doc.pages[i], allPages: doc.pages, notebook: doc.id).items
        }
        precondition(ids.indices.map { output($0).count } == [2, 2, 1, 2])
        doc.manifest.pages[2].items[1].title = "updated"
        precondition(ids.indices.map { output($0).contains { $0.title == "updated" } } == [true,true,false,true])
        OwlLayers.setCurrent(notes.id, notebook: doc.id)
        doc.setIndependentLayers(true, pageID: ids[1])
        var local = shared
        local[1].visible = false
        doc.editLayerDefinitions(local, localPage: ids[1])
        precondition(output(1).map(\.title) == ["updated"] && output(0).count == 2)
        // #22: hidden unlocked layer remains writable; only locked blocks writing.
        precondition(doc.writableLayer(on: ids[1])?.id == notes.id && doc.writableLayer(on: ids[0])?.id == notes.id)
        local[1].locked = true
        doc.editLayerDefinitions(local, localPage: ids[1])
        precondition(doc.writableLayer(on: ids[1])?.id == base.id && doc.writableLayer(on: ids[0])?.id == notes.id)
        local[1].locked = false
        local[1].visible = true
        local[1].opacity = 0.25
        doc.editLayerDefinitions(local, localPage: ids[1])
        precondition(output(1).first { $0.title == "local" }?.raw["owlExportLayerOpacity"] == .number(0.25))
        let before = doc.pages
        var promoted = notes
        promoted.isMaster = true
        doc.editLayerDefinitions([base, promoted, master], localPage: nil)
        let privateID = doc.pages[1].items[0].raw["layer"]!.uuidValue!
        precondition(privateID != notes.id)
        precondition(OwlLayers.inkLayerMap(of: doc.pages[1])["pen"] == privateID.uuidString)
        precondition(!OwlLayers.masterItems(in: doc.pages, notebook: doc.id).contains { $0.id == before[1].items[0].id })
        doc.undoManager.undo()
        precondition(doc.pages == before && OwlLayers.layers(notebook: doc.id) == shared)
        let copied = doc.copyLayerItems(notes, from: ids[0], to: [ids[3]])
        precondition(copied == 1 && doc.pages[3].items.count == 2)
        doc.undoManager.undo()
        precondition(doc.pages == before)
        let removed = await doc.removeLayer(local[1], localPage: ids[1], keepContent: false)
        precondition(removed && doc.pages[1].items.isEmpty && doc.drawings[ids[1]]?.strokes == ["old"])
        precondition(doc.pages[0] == before[0] && doc.drawings[ids[0]]?.strokes == ["old","pen"])
        doc.undoManager.undo()
        precondition(doc.pages == before && doc.drawings[ids[1]]?.strokes == ["old","pen"])
        doc.undoManager.undo()
        precondition(doc.pages[1].items.isEmpty)
        doc.undoManager.undo()
        let moved = await doc.removeLayer(notes, localPage: nil, keepContent: true)
        precondition(moved && doc.pages[1] == before[1] && doc.pages[0].items[0].raw["layer"]?.uuidValue == base.id)
        precondition(OwlLayers.inkLayerMap(of: doc.pages[0])["pen"] == base.id.uuidString)
        doc.undoManager.undo()
        precondition(doc.pages == before && OwlLayers.layers(notebook: doc.id) == shared)
        let deleted = await doc.removeLayer(notes, localPage: nil, keepContent: false)
        precondition(deleted && doc.pages[1] == before[1] && doc.drawings[ids[1]]?.strokes == ["old","pen"])
        precondition(doc.drawings[ids[0]]?.strokes == ["old"])
        doc.undoManager.undo()
        precondition(doc.pages == before && OwlLayers.layers(notebook: doc.id) == shared)
        doc.damagedPages.insert(ids[0])
        let refused = await doc.removeLayer(notes, localPage: nil, keepContent: false)
        precondition(!refused && doc.pages == before && OwlLayers.layers(notebook: doc.id) == shared)
        let extra = OwlLayer(name: "new local")
        doc.editLayerDefinitions(local + [extra], localPage: ids[1])
        OwlLayers.setCurrent(extra.id, notebook: doc.id, page: doc.pages[1])
        precondition(doc.writableLayer(on: ids[1]) == extra && doc.writableLayer(on: ids[0]) == notes)
        doc.setIndependentLayers(false, pageID: ids[1])
        precondition(OwlLayers.layers(notebook: doc.id).contains(extra) && OwlLayers.pageLayers(of: doc.pages[1]) == nil)
        doc.undoManager.undo()
        precondition(!OwlLayers.layers(notebook: doc.id).contains(extra) && OwlLayers.pageLayers(of: doc.pages[1])?.last == extra)
        print("PASS: four-page master exclusion, local visibility, layer deletion scope, ink undo, redo and rejoin")
    }
}
'''
with TemporaryDirectory() as folder:
    src = Path(folder) / "Transactions.swift"
    src.write_text(runtime)
    exe = Path(folder) / "LayerChecks"
    subprocess.run(["swiftc", "-swift-version", "5", app / "Editor/OwlLayerLogic.swift",
                    app / "Storage/JSONValue.swift", src, "-o", exe], check=True)
    subprocess.run([exe], check=True)
