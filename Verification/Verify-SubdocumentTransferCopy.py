"""Compile the shipping Build 43 subdocument transfer, PDF/expand copy,
and NotebookPage.duplicated() code against minimal in-memory doubles on Linux/macOS.

Exercises:
- Cross-page mixed lasso selection (objects + ink) into a multi-page subdocument
- Two strokes sharing the same InkLasso key (index-based splitting) + empty stroke arrays
- Whole-operation rejection on locked items, protected layers, master items, subpage entries,
  partial table/chart/connector selections, damaged pages, cross-level selections, read-only docs
- Grouped objects, comments, legacy & modern video screenshot/timecard pairs, off-paper items
- Single-step Undo and Redo for both transfer and copy
- PDF-to-subdocument (current level only, no re-absorption of children), B05 duplicated() regression,
  master stripping BEFORE duplicated() (no dangling references), masterCopy retention,
  internal/external/repeated-PDF links, table/chart/window/connector remapping, owlPDFNotes new IDs
- Nested expand-to-parent with full ancestor/sibling cycle degradation to ordinary links
- Async copy cancellation and mid-copy source mutation / inkEditRevision / damaged-page guards
"""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

root = Path(__file__).resolve().parents[1]
app = root / "OwlLuna"


def strip_pencilkit(path: Path, dst: Path) -> Path:
    text = path.read_text()
    lines = []
    for line in text.splitlines():
        if line.strip() == "import PencilKit":
            continue
        if line.strip() == "import CoreGraphics":
            lines.append("import Foundation")
            continue
        lines.append(line)
    dst.write_text("\n".join(lines) + "\n")
    return dst


manifest_src = (app / "Models/NotebookManifest.swift").read_text()
dup_start = manifest_src.index("    func duplicated(pageMap:")
dup_end = manifest_src.index("    static let pdfThumbnailPrefix", dup_start)
duplicated_body = manifest_src[dup_start:dup_end]

shape_src = (app / "Models/OwlShapeConnector.swift").read_text()
ret_start = shape_src.index("    static func retargeted(")
ret_end = shape_src.index("\n    }", ret_start) + 6
retargeted_body = shape_src[ret_start:ret_end]

harness = r'''
import Foundation

enum ManifestCodec {
    static func encodeDate(_ date: Date) -> JSONValue { .null }
    static func parseDate(_ value: String) -> Date? { nil }
}

// MARK: - Minimal doubles for PencilKit / UI / Document types

struct PKStroke: Equatable, Hashable {
    var id: Int
    var key: String
}

struct PKDrawing: Equatable {
    var strokes: [PKStroke] = []
}

enum InkLasso {
    static func key(_ stroke: PKStroke) -> String { stroke.key }
}

enum OwlSubpageArt {
    static let defaultSize = CGSize(width: 140, height: 100)
}

struct PageLink: Equatable, Hashable {
    enum Destination: Equatable, Hashable {
        case page(UUID)
        case notebook(UUID, page: UUID?, name: String)
        case web(URL)
    }
    var destination: Destination
    var label: String
    var owlVideoID: UUID?

    init(_ destination: Destination, label: String, owlVideoID: UUID? = nil) {
        self.destination = destination
        self.label = label
        self.owlVideoID = owlVideoID
    }
    init(target: UUID, label: String) {
        self.destination = .page(target)
        self.label = label
    }
    var target: UUID? {
        if case .page(let id) = destination { return id }
        return nil
    }
}

struct ShapeSpec: Equatable, Hashable {
    var windowPageID: UUID?
}

struct ConnectorSpec: Equatable, Hashable {
    var freeStart: CGPoint = .zero
    var freeEnd: CGPoint = CGPoint(x: 10, y: 10)
    var sourceID: UUID?
    var targetID: UUID?
    var sourceBroken = false
    var targetBroken = false
}

struct OwlChartSpec: Equatable, Hashable {
    var sourceTableID: UUID?
    var sourceCellIDs: [String] = []
}

struct PageItem: Equatable, Hashable {
    enum Content: Equatable, Hashable {
        case text(String)
        case image(String)
        case link(PageLink)
        case subpage(UUID)
        case shape(ShapeSpec)
        case connector(ConnectorSpec)
        case table
        case unknown
    }
    var id: UUID = UUID()
    var content: Content
    var center: CGPoint = CGPoint(x: 100, y: 100)
    var size: CGSize = CGSize(width: 80, height: 40)
    var rotation: CGFloat = 0
    var raw: [String: JSONValue] = [:]
    var owlLocked: Bool = false
    var isPDFLink: Bool = false
    var owlGroupID: UUID?
    var attachedLink: PageLink?
    var owlCellBinding: (tableID: UUID, row: Int, col: Int, dx: Double, dy: Double)?
    var owlChart: OwlChartSpec?
    var source: String?

    static func == (lhs: PageItem, rhs: PageItem) -> Bool {
        lhs.id == rhs.id && lhs.content == rhs.content && lhs.center == rhs.center &&
        lhs.size == rhs.size && lhs.rotation == rhs.rotation && lhs.raw == rhs.raw &&
        lhs.owlLocked == rhs.owlLocked && lhs.isPDFLink == rhs.isPDFLink &&
        lhs.owlGroupID == rhs.owlGroupID && lhs.attachedLink == rhs.attachedLink &&
        lhs.owlCellBinding?.tableID == rhs.owlCellBinding?.tableID &&
        lhs.owlCellBinding?.row == rhs.owlCellBinding?.row &&
        lhs.owlCellBinding?.col == rhs.owlCellBinding?.col &&
        lhs.owlChart == rhs.owlChart && lhs.source == rhs.source
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    init(id: UUID = UUID(), content: Content, center: CGPoint = CGPoint(x: 100, y: 100),
         size: CGSize = CGSize(width: 80, height: 40)) {
        self.id = id
        self.content = content
        self.center = center
        self.size = size
    }

    init?(json: JSONValue) { nil }

    var subpageID: UUID? { if case .subpage(let id) = content { return id }; return nil }
    var link: PageLink? { if case .link(let l) = content { return l }; return nil }
    var shape: ShapeSpec? { if case .shape(let s) = content { return s }; return nil }
    var connector: ConnectorSpec? { if case .connector(let c) = content { return c }; return nil }
    var assetFile: String? { if case .image(let f) = content { return f }; return nil }

    var subpageTitle: String {
        get { raw["subTitle"]?.stringValue ?? "" }
        set { raw["subTitle"] = .string(newValue) }
    }
    var owlVideoShotID: UUID? {
        get { raw["owlVideoShotID"]?.uuidValue }
        set { raw["owlVideoShotID"] = newValue.map { .string($0.uuidString) } }
    }
    var hasOwlVideoShotMetadata: Bool { raw["owlVideoShotID"] != nil }
}

enum OwlConnectorLayout {
''' + retargeted_body + r'''
}

enum PageBackground: Equatable, Hashable {
    case blank
    case pdf(file: String, index: Int)
}

struct NotebookPage: Equatable, Hashable, Identifiable {
    var id: UUID = UUID()
    var background: PageBackground = .blank
    var paperID: UUID? = nil
    var size: CGSize = CGSize(width: 600, height: 800)
    var inkHash: String? = nil
    var day: String? = nil
    var extra: [String: JSONValue] = [:]
    var items: [PageItem] = []
    var owlParentID: UUID? = nil
    var owlSubDocID: UUID? = nil
    var owlSubTitle: String? = nil
    var owlSubPreviewFollows: Bool = false

    var hasItems: Bool { !items.isEmpty }

''' + duplicated_body + r'''
}

extension OwlSubdocumentTree {
    init(notebookPages pages: [NotebookPage]) {
        self.init(pages.map { Page(id: $0.id, parent: $0.owlParentID, group: $0.owlSubDocID) })
    }
}

enum OwlLayers {
    static var sharedByNotebook: [UUID: [OwlLayer]] = [:]

    static func layers(notebook: UUID) -> [OwlLayer] {
        sharedByNotebook[notebook] ?? []
    }

    static func layers(forPage page: NotebookPage, notebook: UUID) -> [OwlLayer] {
        let shared = layers(notebook: notebook)
        if let raw = page.extra["owlPageLayers"],
           let data = try? raw.serialized(pretty: false),
           let local = try? JSONDecoder().decode([OwlLayer].self, from: data) {
            return OwlLayerLogic.definitions(shared: shared, local: local)
        }
        return shared
    }

    static func encode(_ layers: [OwlLayer]) -> JSONValue {
        let data = try! JSONEncoder().encode(layers)
        return try! JSONValue.parse(data)
    }

    static func inkLayerMap(of page: NotebookPage) -> [String: String] {
        guard let map = page.extra["owlInkLayers"]?.objectValue else { return [:] }
        var result: [String: String] = [:]
        for (k, v) in map { if let s = v.stringValue { result[k] = s } }
        return result
    }

    static func isMaster(_ item: PageItem, notebook: UUID) -> Bool {
        OwlLayerLogic.resolve(tagged: item.raw["layer"]?.stringValue, in: layers(notebook: notebook))?.isMaster == true
            && item.raw["layer"] != nil
    }

    static func isMasterCopy(_ item: PageItem) -> Bool {
        item.raw["masterCopy"]?.boolValue == true
    }
}

struct ItemSelection: Equatable {
    var pageID: UUID
    var itemID: UUID
}

final class GroupedUndoManager {
    private var undoStack: [[() -> Void]] = []
    private var redoStack: [[() -> Void]] = []
    private var currentGroup: [() -> Void]? = nil
    private var isUndoing = false
    private var isRedoing = false
    var lastActionName: String = ""

    func beginUndoGrouping() { currentGroup = [] }
    func endUndoGrouping() {
        guard let group = currentGroup else { return }
        currentGroup = nil
        guard !group.isEmpty else { return }
        if isUndoing {
            redoStack.append(group)
        } else {
            undoStack.append(group)
            if !isRedoing { redoStack.removeAll() }
        }
    }

    func registerUndo(_ op: @escaping () -> Void) {
        if currentGroup != nil {
            currentGroup?.append(op)
        } else if isUndoing {
            redoStack.append([op])
        } else {
            undoStack.append([op])
            if !isRedoing { redoStack.removeAll() }
        }
    }

    func setActionName(_ name: String) { lastActionName = name }

    func undo() {
        guard let group = undoStack.popLast() else { return }
        isUndoing = true
        beginUndoGrouping()
        for op in group.reversed() { op() }
        endUndoGrouping()
        isUndoing = false
    }

    func redo() {
        guard let group = redoStack.popLast() else { return }
        isRedoing = true
        beginUndoGrouping()
        for op in group.reversed() { op() }
        endUndoGrouping()
        isRedoing = false
    }
}

final class FakeCanvas {
    var strokeIndices: [UUID: [Int]]? = [:]
    var selection: ItemSelection?
    var clearedInk = false

    func subdocumentStrokeIndices() -> [UUID: [Int]]? { strokeIndices }
    func visibleCenter(ofPage index: Int) -> CGPoint { CGPoint(x: 200 + CGFloat(index) * 10, y: 300) }
    func clearInkSelection() { clearedInk = true }
    func select(_ sel: ItemSelection?) { selection = sel }
}

final class NotebookDocument {
    let id = UUID()
    var pages: [NotebookPage] = []
    var inks: [UUID: PKDrawing] = [:]
    var isReadOnly = false
    var isSetAside = false
    var damagedPages: Set<UUID> = []
    var activeLayerByPage: [UUID: OwlLayer] = [:]
    var defaultActiveLayer: OwlLayer
    var inkEditRevision: UInt64 = 0
    let undoManager = GroupedUndoManager()
    var onInkLoad: ((UUID) async -> Void)? = nil
    var pendingTasks: [Task<Void, Never>] = []

    init(activeLayer: OwlLayer) { self.defaultActiveLayer = activeLayer }

    func index(of id: UUID) -> Int? { pages.firstIndex { $0.id == id } }
    func loadedInk(_ id: UUID) -> PKDrawing? { inks[id] }
    func writableLayer(on id: UUID) -> OwlLayer? {
        let layer = activeLayerByPage[id] ?? defaultActiveLayer
        return OwlLayerLogic.isWritable(layer) ? layer : nil
    }
    func newPage(after index: Int) -> NotebookPage { NotebookPage() }

    func ink(_ id: UUID) async -> PKDrawing {
        if let hook = onInkLoad { await hook(id) }
        // Simulate disk load populating inkHash without incrementing inkEditRevision
        if let i = index(of: id) { pages[i].inkHash = "loaded-\(id.uuidString.prefix(6))" }
        return inks[id] ?? PKDrawing()
    }

    func perform(_ work: @escaping () async -> Void) {
        pendingTasks.append(Task { await work() })
    }

    func waitAll() async {
        while !pendingTasks.isEmpty {
            let task = pendingTasks.removeFirst()
            await task.value
        }
    }

    func setInk(_ id: UUID, _ drawing: PKDrawing) {
        inkEditRevision &+= 1
        inks[id] = drawing
    }

    @discardableResult
    func updateLasso(ink: [UUID: PKDrawing], items: [UUID: [PageItem]], actionName: String) -> Bool {
        let touched = Set(ink.keys).union(items.keys)
        guard !isReadOnly, !touched.isEmpty, touched.allSatisfy({ index(of: $0) != nil }) else { return false }
        var prevInk: [UUID: PKDrawing] = [:]
        var prevItems: [UUID: [PageItem]] = [:]
        for (id, d) in ink {
            guard let old = inks[id] else { return false }
            prevInk[id] = old
            setInk(id, d)
        }
        for (id, list) in items {
            guard let i = index(of: id) else { return false }
            prevItems[id] = pages[i].items
            pages[i].items = list
        }
        undoManager.registerUndo { [weak self] in
            _ = self?.updateLasso(ink: prevInk, items: prevItems, actionName: actionName)
        }
        return true
    }

    func insertPages(_ newPages: [NotebookPage], at position: Int, ink: [UUID: PKDrawing] = [:], actionName: String) {
        guard !isReadOnly, !newPages.isEmpty else { return }
        let idx = min(max(position, 0), pages.count)
        for (id, d) in ink { setInk(id, d) }
        pages.insert(contentsOf: newPages, at: idx)
        let ids = newPages.map(\.id)
        undoManager.registerUndo { [weak self] in
            self?.removePages(ids, actionName: actionName)
        }
    }

    func removePages(_ ids: [UUID], actionName: String) {
        let removed = pages.enumerated().filter { ids.contains($0.element.id) }
        pages.removeAll { ids.contains($0.id) }
        undoManager.registerUndo { [weak self] in
            guard let self else { return }
            for entry in removed { self.pages.insert(entry.element, at: min(entry.offset, self.pages.count)) }
            self.undoManager.registerUndo { [weak self] in self?.removePages(ids, actionName: actionName) }
        }
    }

    func updateItems(onPage id: UUID, actionName: String, _ mutate: (inout [PageItem]) -> Void) {
        guard let i = index(of: id) else { return }
        let before = pages[i].items
        mutate(&pages[i].items)
        let after = pages[i].items
        undoManager.registerUndo { [weak self] in
            self?.restoreItems(onPage: id, to: before, redo: after, actionName: actionName)
        }
    }

    private func restoreItems(onPage id: UUID, to target: [PageItem], redo: [PageItem], actionName: String) {
        guard let i = index(of: id) else { return }
        pages[i].items = target
        undoManager.registerUndo { [weak self] in
            self?.restoreItems(onPage: id, to: redo, redo: target, actionName: actionName)
        }
    }
}

final class EditorSession {
    let document: NotebookDocument
    var canvas: FakeCanvas? = FakeCanvas()
    var currentPage: Int = 0
    var selection: ItemSelection? = nil
    var owlHasLasso = false
    var owlLassoObjects: [UUID: Set<UUID>] = [:]
    var lassoObjectCount = 0
    var owlEditNotice: String? = nil
    var owlSubCopyToken: UUID? = nil
    struct SubReturn { var childDocID: UUID }
    var owlSubReturns: [SubReturn] = []
    var owlSubLastViewed: [UUID: UUID] = [:]
    var owlSubFollowsSelection = false
    var targetsResult: (UUID, [PageItem])? = nil

    init(document: NotebookDocument) { self.document = document }
    var shownPage: NotebookPage? { document.pages.indices.contains(currentPage) ? document.pages[currentPage] : nil }
    var selectedItem: PageItem? {
        guard let selection, let i = document.index(of: selection.pageID) else { return nil }
        return document.pages[i].items.first { $0.id == selection.itemID }
    }
    func owlTargets() -> (UUID, [PageItem])? { targetsResult }
    func owlNotice(_ message: String) { owlEditNotice = message }
    func owlClearMulti() { owlLassoObjects = [:]; owlHasLasso = false; lassoObjectCount = 0 }
    func owlRefreshSubpagePreviews() {}
    func owlEditableSubpageEntry() -> Bool { selectedItem?.subpageID != nil && !document.isReadOnly }
    func owlSubDocPages(of childID: UUID) -> [NotebookPage] {
        guard let child = document.pages.first(where: { $0.id == childID }),
              let docID = child.owlSubDocID else { return [] }
        return document.pages.filter { $0.owlSubDocID == docID }
    }
}

// MARK: - Build 43 Test Suite

@main
struct Build43Tests {
    static func main() async {
        await testCrossPageMixedTransferAndUndoRedo()
        await testDuplicateStrokeKeyAndEmptyArray()
        await testTransferRejectsProtectedPartialAndCrossLevel()
        await testPDFToSubdocumentMasterStripLinksAndB05()
        await testNestedExpandCycleDegradeAndLayerGuard()
        await testAsyncCopyCancelAndMutationGuards()
        print("PASS: Build 43 subdocument transfer, duplicate stroke keys, protected rejection, screenshot/timecard pairs, undo/redo, PDF copy, master strip, nested cycle guard, cancel and mutation checks")
    }

    static func testCrossPageMixedTransferAndUndoRedo() async {
        let base = OwlLayer(name: "基础")
        let localExtra = OwlLayer(name: "页独立层")
        let doc = NotebookDocument(activeLayer: base)
        OwlLayers.sharedByNotebook[doc.id] = [base]

        var p1 = NotebookPage(size: CGSize(width: 600, height: 800))
        var p2 = NotebookPage(size: CGSize(width: 500, height: 700))
        let mid = NotebookPage(size: CGSize(width: 600, height: 800))
        p2.extra["owlPageLayers"] = OwlLayers.encode([base, localExtra])

        // Page 1: grouped items + comment + legacy video screenshot/chip pair + untouched survivor + off-paper item
        let grp = UUID()
        var g1 = PageItem(content: .text("组A"), center: CGPoint(x: 80, y: 80))
        g1.owlGroupID = grp
        var g2 = PageItem(content: .text("组B"), center: CGPoint(x: 120, y: 80))
        g2.owlGroupID = grp
        var comment = PageItem(content: .text("批注"))
        comment.raw["owlCommentFor"] = .string(g1.id.uuidString)

        // Legacy Build 18 pair: unrotated chip directly 2pt above screenshot with same left edge
        let vidID = UUID()
        var chip = PageItem(content: .link(PageLink(.web(URL(string: "https://example.com")!), label: "01:20", owlVideoID: vidID)),
                            center: CGPoint(x: 100, y: 150), size: CGSize(width: 80, height: 20))
        chip.source = OwlVideoItemPairs.markSource
        var shot = PageItem(content: .image("shot.png"),
                            center: CGPoint(x: 110, y: 202), size: CGSize(width: 100, height: 80))
        shot.source = OwlVideoItemPairs.markSource
        let offPaper = PageItem(content: .text("纸外"), center: CGPoint(x: 920, y: -40))
        let survivor = PageItem(content: .text("保留"))
        p1.items = [g1, g2, comment, chip, shot, offPaper, survivor]

        // Page 2: item on local independent layer + survivor + strokes
        var p2Item = PageItem(content: .text("页2独立对象"))
        p2Item.raw["layer"] = .string(localExtra.id.uuidString)
        let p2Keep = PageItem(content: .text("页2保留"))
        p2.items = [p2Item, p2Keep]
        p2.extra["owlInkLayers"] = .object(["k1": .string(localExtra.id.uuidString)])

        doc.pages = [p1, mid, p2]
        let s1 = PKStroke(id: 1, key: "p1s1"), s2 = PKStroke(id: 2, key: "p1s2")
        let s3 = PKStroke(id: 3, key: "k1"), s4 = PKStroke(id: 4, key: "k2")
        doc.inks[p1.id] = PKDrawing(strokes: [s1, s2])
        doc.inks[p2.id] = PKDrawing(strokes: [s3, s4])

        let beforePages = doc.pages
        let beforeInks = doc.inks

        let session = EditorSession(document: doc)
        session.currentPage = 0
        session.owlHasLasso = true
        // Select only g1 (must pull g2 + comment), only chip (must pull shot), plus offPaper on p1; p2Item on p2
        session.owlLassoObjects = [p1.id: [g1.id, chip.id, offPaper.id], p2.id: [p2Item.id]]
        session.lassoObjectCount = 4
        session.canvas?.strokeIndices = [p1.id: [0], p2.id: [0]]

        session.owlMoveSelectionToSubpage()
        precondition(doc.pages.count == 5, "Expected 2 inserted child pages")
        let c1 = doc.pages[1], c2 = doc.pages[2]
        precondition(c1.size == p1.size && c2.size == p2.size)
        precondition(c1.owlSubDocID != nil && c1.owlSubDocID == c2.owlSubDocID)
        precondition(c1.owlParentID == p1.id && c2.owlParentID == p1.id)
        precondition(c2.extra["owlPageLayers"] == p2.extra["owlPageLayers"])
        precondition(c2.extra["owlInkLayers"]?.objectValue?["k1"]?.stringValue == localExtra.id.uuidString)
        // Check video pair materialized explicit owlVideoShotID on moved chip
        let movedChip = c1.items.first { $0.id == chip.id }
        precondition(movedChip?.owlVideoShotID == shot.id, "Legacy video pair must materialize owlVideoShotID")
        precondition(Set(c1.items.map(\.id)) == [g1.id, g2.id, comment.id, chip.id, shot.id, offPaper.id])
        precondition(c1.items.first { $0.id == offPaper.id }?.center == offPaper.center)
        // Check survivors + entries on original pages
        precondition(doc.pages[0].items.count == 2 && doc.pages[0].items[0].id == survivor.id && doc.pages[0].items[1].subpageID == c1.id)
        precondition(doc.pages[4].items.count == 2 && doc.pages[4].items[0].id == p2Keep.id && doc.pages[4].items[1].subpageID == c2.id)
        // Check ink split
        precondition(doc.inks[p1.id]?.strokes == [s2] && doc.inks[c1.id]?.strokes == [s1])
        precondition(doc.inks[p2.id]?.strokes == [s4] && doc.inks[c2.id]?.strokes == [s3])

        // Single undo restores everything completely
        doc.undoManager.undo()
        precondition(doc.pages == beforePages, "Single undo must restore original pages")
        precondition(doc.inks[p1.id] == beforeInks[p1.id] && doc.inks[p2.id] == beforeInks[p2.id])

        // Single redo reapplies everything
        doc.undoManager.redo()
        precondition(doc.pages.count == 5 && doc.inks[c1.id]?.strokes == [s1] && doc.inks[p1.id]?.strokes == [s2])
    }

    static func testDuplicateStrokeKeyAndEmptyArray() async {
        let base = OwlLayer(name: "基础")
        let doc = NotebookDocument(activeLayer: base)
        OwlLayers.sharedByNotebook[doc.id] = [base]

        var p = NotebookPage()
        p.extra["owlInkLayers"] = .object(["dupKey": .string(base.id.uuidString)])
        let a = PKStroke(id: 10, key: "dupKey")
        let b = PKStroke(id: 11, key: "dupKey") // Same key as `a`!
        doc.pages = [p]
        doc.inks[p.id] = PKDrawing(strokes: [a, b])

        let session = EditorSession(document: doc)
        // Passing an empty object set alongside index [0] must succeed and move ONLY stroke index 0
        let ok = session.owlMoveSubpageContents(objects: [p.id: []], strokes: [p.id: [0]])
        precondition(ok, "Empty object set with valid stroke index must succeed")
        precondition(doc.pages.count == 2)
        precondition(doc.inks[p.id]?.strokes == [b], "Second stroke sharing the same key must stay on original page")
        precondition(doc.inks[doc.pages[1].id]?.strokes == [a], "Only selected index 0 should move to child")
        precondition(doc.pages[1].extra["owlInkLayers"]?.objectValue?["dupKey"]?.stringValue == base.id.uuidString)

        // Passing an empty stroke array for an object-only page must not spuriously fail
        var obj = PageItem(content: .text("仅对象"))
        obj.raw["layer"] = .string(base.id.uuidString)
        doc.pages[0].items.append(obj)
        let ok2 = session.owlMoveSubpageContents(objects: [p.id: [obj.id]], strokes: [p.id: []])
        precondition(ok2, "Empty stroke array for page with selected objects must not fail")
    }

    static func testTransferRejectsProtectedPartialAndCrossLevel() async {
        let base = OwlLayer(name: "基础")
        let lockedLayer = OwlLayer(name: "锁层", locked: true)
        let master = OwlLayer(name: "母版", isMaster: true)
        let doc = NotebookDocument(activeLayer: base)
        OwlLayers.sharedByNotebook[doc.id] = [base, lockedLayer, master]

        var p = NotebookPage()
        let okItem = PageItem(content: .text("普通"))
        var lockedItem = PageItem(content: .text("锁住")); lockedItem.owlLocked = true
        var onLockedLayer = PageItem(content: .text("锁层项")); onLockedLayer.raw["layer"] = .string(lockedLayer.id.uuidString)
        var onMaster = PageItem(content: .text("母版项")); onMaster.raw["layer"] = .string(master.id.uuidString)
        let subEntry = PageItem(content: .subpage(UUID()))
        let table = PageItem(content: .table)
        var cellBound = PageItem(content: .text("格内")); cellBound.owlCellBinding = (table.id, 0, 0, 0, 0)
        var chart = PageItem(content: .text("图表")); chart.owlChart = OwlChartSpec(sourceTableID: table.id, sourceCellIDs: ["c1"])
        let boxA = PageItem(content: .text("端A")), boxB = PageItem(content: .text("端B"))
        let conn = PageItem(content: .connector(ConnectorSpec(sourceID: boxA.id, targetID: boxB.id)))
        p.items = [okItem, lockedItem, onLockedLayer, onMaster, subEntry, table, cellBound, chart, boxA, boxB, conn]
        p.extra["owlInkLayers"] = .object(["lockedStroke": .string(lockedLayer.id.uuidString)])

        var subPage = NotebookPage()
        subPage.owlParentID = p.id
        subPage.owlSubDocID = subPage.id
        let subObj = PageItem(content: .text("子页项"))
        subPage.items = [subObj]

        doc.pages = [p, subPage]
        doc.inks[p.id] = PKDrawing(strokes: [PKStroke(id: 1, key: "okStroke"), PKStroke(id: 2, key: "lockedStroke")])
        let snapshot = doc.pages
        let inkSnapshot = doc.inks
        let session = EditorSession(document: doc)

        // All of these MUST reject completely with zero side effects
        precondition(!session.owlMoveSubpageContents(objects: [p.id: [okItem.id, lockedItem.id]], strokes: [:]))
        precondition(!session.owlMoveSubpageContents(objects: [p.id: [okItem.id, onLockedLayer.id]], strokes: [:]))
        precondition(!session.owlMoveSubpageContents(objects: [p.id: [okItem.id, onMaster.id]], strokes: [:]))
        precondition(!session.owlMoveSubpageContents(objects: [p.id: [okItem.id, subEntry.id]], strokes: [:]))
        precondition(!session.owlMoveSubpageContents(objects: [p.id: [table.id]], strokes: [:]))          // missing cellBound & chart
        precondition(!session.owlMoveSubpageContents(objects: [p.id: [table.id, cellBound.id]], strokes: [:])) // missing chart
        precondition(!session.owlMoveSubpageContents(objects: [p.id: [conn.id, boxA.id]], strokes: [:])) // missing boxB
        precondition(!session.owlMoveSubpageContents(objects: [p.id: [okItem.id]], strokes: [p.id: [0, 1]])) // locked stroke
        precondition(!session.owlMoveSubpageContents(objects: [p.id: [okItem.id], subPage.id: [subObj.id]], strokes: [:])) // cross-level
        doc.damagedPages.insert(p.id)
        precondition(!session.owlMoveSubpageContents(objects: [p.id: [okItem.id]], strokes: [:]))
        doc.damagedPages.removeAll()
        doc.isReadOnly = true
        precondition(!session.owlMoveSubpageContents(objects: [p.id: [okItem.id]], strokes: [:]))
        doc.isReadOnly = false

        precondition(doc.pages == snapshot && doc.inks == inkSnapshot, "Rejected moves must never mutate anything")

        // Complete selection of table+cellBound+chart+boxA+boxB+conn succeeds atomically!
        precondition(session.owlMoveSubpageContents(
            objects: [p.id: [table.id, cellBound.id, chart.id, boxA.id, boxB.id, conn.id]], strokes: [:]))
        precondition(doc.pages.count == 3 && doc.pages[1].items.count == 6)
    }

    static func testPDFToSubdocumentMasterStripLinksAndB05() async {
        let base = OwlLayer(name: "基础")
        let master = OwlLayer(name: "母版", isMaster: true)
        let doc = NotebookDocument(activeLayer: base)
        OwlLayers.sharedByNotebook[doc.id] = [base, master]

        let externalPage = NotebookPage(background: .blank)
        var pdf1 = NotebookPage(background: .pdf(file: "book.pdf", index: 0))
        // Repeated PDF sheet (same file & index 0) to verify no cross-page collision
        let pdf2 = NotebookPage(background: .pdf(file: "book.pdf", index: 0))
        // Existing child PDF page that must NOT be silently re-absorbed on root conversion
        var existingChildPDF = NotebookPage(background: .pdf(file: "book.pdf", index: 1))
        existingChildPDF.owlParentID = pdf1.id
        existingChildPDF.owlSubDocID = existingChildPDF.id

        // Master item on pdf1 + normal connector & comment referencing it (must NOT dangle after strip!)
        var masterBox = PageItem(content: .text("母版源"))
        masterBox.raw["layer"] = .string(master.id.uuidString)
        var masterCopy = PageItem(content: .text("母版本地副本"))
        masterCopy.raw["layer"] = .string(master.id.uuidString)
        masterCopy.raw["masterCopy"] = .bool(true)
        let normalTarget = PageItem(content: .text("普通目标"))
        let connFromMaster = PageItem(content: .connector(ConnectorSpec(sourceID: masterBox.id, targetID: normalTarget.id)))
        var commentOnMaster = PageItem(content: .text("母版评论"))
        commentOnMaster.raw["owlCommentFor"] = .string(masterBox.id.uuidString)

        // Internal link to pdf2, notebook link to pdf2, external link to externalPage, window to pdf2
        let internalLink = PageItem(content: .link(PageLink(target: pdf2.id, label: "到第2页")))
        let nbLink = PageItem(content: .link(PageLink(.notebook(doc.id, page: pdf2.id, name: "本本"), label: "同本")))
        let extLink = PageItem(content: .link(PageLink(target: externalPage.id, label: "外部页")))
        let windowShape = PageItem(content: .shape(ShapeSpec(windowPageID: pdf2.id)))
        let table = PageItem(content: .table)
        var bound = PageItem(content: .text("绑定")); bound.owlCellBinding = (table.id, 1, 2, 0.5, 0.5)
        var chart = PageItem(content: .text("图")); chart.owlChart = OwlChartSpec(sourceTableID: table.id, sourceCellIDs: ["a"])
        let selfSub = PageItem(content: .subpage(pdf1.id)) // points to parent/copied set -> must degrade to link

        pdf1.items = [masterBox, masterCopy, normalTarget, connFromMaster, commentOnMaster,
                      internalLink, nbLink, extLink, windowShape, table, bound, chart, selfSub]
        let origNoteID = UUID()
        pdf1.extra["owlPDFNotes"] = .array([.object([
            "id": .string(origNoteID.uuidString),
            "rect": .string("10,20,30,40"),
            "customVendorField": .string("keepMe")
        ])])

        doc.pages = [externalPage, pdf1, pdf2, existingChildPDF]
        doc.inks[pdf1.id] = PKDrawing(strokes: [PKStroke(id: 1, key: "pdf1k")])
        doc.inks[pdf2.id] = PKDrawing(strokes: [PKStroke(id: 2, key: "pdf2k")])

        // B05 regression: ordinary duplicated() must also regenerate owlPDFNotes ID & keep unknown fields
        let b05Copy = pdf1.duplicated(pageMap: [pdf1.id: UUID(), pdf2.id: UUID()], notebookID: doc.id)
        let b05Note = b05Copy.extra["owlPDFNotes"]?.arrayValue?.first?.objectValue
        precondition(b05Note?["id"]?.uuidValue != nil && b05Note?["id"]?.uuidValue != origNoteID)
        precondition(b05Note?["customVendorField"]?.stringValue == "keepMe")

        let session = EditorSession(document: doc)
        session.currentPage = 1 // pdf1
        session.owlSubDocFromPDF(allPages: true)
        await doc.waitAll()

        // Must copy ONLY the 2 root-level PDF pages (pdf1, pdf2), NOT existingChildPDF
        precondition(doc.pages.count == 6, "Expected 2 copied PDF subpages, got \(doc.pages.count)")
        let copy1 = doc.pages[2], copy2 = doc.pages[3]
        precondition(copy1.owlParentID == pdf1.id && copy2.owlParentID == pdf1.id)
        precondition(copy1.owlSubDocID != nil && copy1.owlSubDocID == copy2.owlSubDocID)
        precondition(copy1.background == .pdf(file: "book.pdf", index: 0) && copy2.background == .pdf(file: "book.pdf", index: 0))
        precondition(doc.inks[copy1.id]?.strokes.count == 1 && doc.inks[copy2.id]?.strokes.count == 1)

        // Master source stripped, masterCopy retained, and NO dangling reference on connFromMaster / commentOnMaster!
        let copyItemIDs = Set(copy1.items.map(\.id))
        precondition(!copy1.items.contains { if case .text("母版源") = $0.content { return true }; return false })
        precondition(copy1.items.contains { if case .text("母版本地副本") = $0.content { return OwlLayers.isMasterCopy($0) }; return false })
        let copiedConn = copy1.items.first { $0.connector != nil }!
        precondition(copiedConn.connector?.sourceID == nil, "Connector end referencing stripped master item must become free, not dangling!")
        precondition(copiedConn.connector?.targetID != nil && copyItemIDs.contains(copiedConn.connector!.targetID!))
        let copiedComment = copy1.items.first { if case .text("母版评论") = $0.content { return true }; return false }!
        precondition(copiedComment.raw["owlCommentFor"] == nil, "Comment referencing stripped master item must be cleared, not dangling!")

        // Internal links & window remap to copy2; external link stays on externalPage; selfSub degraded to link
        precondition(copy1.items.contains { $0.link?.destination == .page(copy2.id) && $0.link?.label == "到第2页" })
        precondition(copy1.items.contains { $0.link?.destination == .notebook(doc.id, page: copy2.id, name: "本本") })
        precondition(copy1.items.contains { $0.link?.destination == .page(externalPage.id) && $0.link?.label == "外部页" })
        precondition(copy1.items.contains { $0.shape?.windowPageID == copy2.id })
        precondition(!copy1.items.contains { $0.subpageID != nil }, "Self/copied-set subpage entry must degrade to link")

        // Table binding and chart source remapped to copied table
        let copiedTable = copy1.items.first { $0.content == .table }!
        let copiedBound = copy1.items.first { $0.owlCellBinding != nil }!
        let copiedChart = copy1.items.first { $0.owlChart != nil }!
        precondition(copiedBound.owlCellBinding?.tableID == copiedTable.id && copiedChart.owlChart?.sourceTableID == copiedTable.id)

        // PDF notes got fresh ID & preserved custom fields
        let copiedNote = copy1.extra["owlPDFNotes"]?.arrayValue?.first?.objectValue
        precondition(copiedNote?["id"]?.uuidValue != nil && copiedNote?["id"]?.uuidValue != origNoteID)
        precondition(copiedNote?["customVendorField"]?.stringValue == "keepMe")

        // Single undo removes both copied pages and entry on pdf1
        doc.undoManager.undo()
        precondition(doc.pages.count == 4 && doc.pages[1].items.count == pdf1.items.count)
    }

    static func testNestedExpandCycleDegradeAndLayerGuard() async {
        let base = OwlLayer(name: "基础")
        let hidden = OwlLayer(name: "隐藏", visible: false)
        let doc = NotebookDocument(activeLayer: base)
        OwlLayers.sharedByNotebook[doc.id] = [base]

        let root = NotebookPage()
        var b1 = NotebookPage(); b1.owlParentID = root.id; b1.owlSubDocID = b1.id
        var b2 = NotebookPage(); b2.owlParentID = root.id; b2.owlSubDocID = b1.id
        var c1 = NotebookPage(); c1.owlParentID = b1.id; c1.owlSubDocID = c1.id
        var d1 = NotebookPage(); d1.owlParentID = root.id; d1.owlSubDocID = d1.id

        // c1 holds shared subpage previews pointing at b2 (parent's sibling!), root (ancestor!), and d1 (unrelated!)
        let toB2 = PageItem(content: .subpage(b2.id))
        let toRoot = PageItem(content: .subpage(root.id))
        let toD1 = PageItem(content: .subpage(d1.id))
        c1.items = [toB2, toRoot, toD1]

        let entryToC = PageItem(content: .subpage(c1.id))
        b1.items = [entryToC]
        doc.pages = [root, b1, b2, c1, d1]

        let session = EditorSession(document: doc)
        session.currentPage = 1 // b1
        session.selection = ItemSelection(pageID: b1.id, itemID: entryToC.id)
        session.owlExpandSubDocument()
        await doc.waitAll()

        precondition(doc.pages.count == 6, "Expanded copy of c1 should be inserted after b1")
        let expanded = doc.pages[2]
        precondition(expanded.owlParentID == root.id && expanded.owlSubDocID == b1.id)
        // Ancestor (root) and parent-sibling (b2) subpage entries MUST be degraded to ordinary links; d1 stays .subpage!
        precondition(!expanded.items.contains { $0.subpageID == b2.id || $0.subpageID == root.id })
        precondition(expanded.items.contains { $0.link?.target == b2.id })
        precondition(expanded.items.contains { $0.link?.target == root.id })
        precondition(expanded.items.contains { $0.subpageID == d1.id })
        // Return link placed on visible writable normal layer
        let back = expanded.items.first { $0.link?.target == b1.id && $0.link?.label == "返回父页" }
        precondition(back != nil && back?.raw["layer"]?.uuidValue == base.id)

        // When c1 has ONLY hidden local layers, expanding must reject cleanly without inserting anything
        doc.undoManager.undo()
        precondition(doc.pages.count == 5)
        doc.pages[3].extra["owlPageLayers"] = OwlLayers.encode([hidden])
        session.selection = ItemSelection(pageID: b1.id, itemID: entryToC.id)
        session.owlExpandSubDocument()
        await doc.waitAll()
        precondition(doc.pages.count == 5, "Must reject expand when copy has no writable visible normal layer")
    }

    static func testAsyncCopyCancelAndMutationGuards() async {
        let base = OwlLayer(name: "基础")
        let doc = NotebookDocument(activeLayer: base)
        OwlLayers.sharedByNotebook[doc.id] = [base]

        let pdf = NotebookPage(background: .pdf(file: "a.pdf", index: 0))
        doc.pages = [pdf]
        let session = EditorSession(document: doc)
        session.currentPage = 0

        // 1. Cancel mid-copy -> no orphan pages, token cleared
        doc.onInkLoad = { _ in session.owlCancelSubCopy() }
        session.owlSubDocFromPDF(allPages: true)
        await doc.waitAll()
        precondition(doc.pages.count == 1 && session.owlSubCopyToken == nil && doc.pages[0].items.isEmpty)

        // 2. Source ink edited mid-copy (inkEditRevision bumped) -> rejected cleanly
        doc.onInkLoad = { id in doc.setInk(id, PKDrawing(strokes: [PKStroke(id: 9, key: "late")])) }
        session.owlSubDocFromPDF(allPages: true)
        await doc.waitAll()
        precondition(doc.pages.count == 1 && doc.pages[0].items.isEmpty, "Mid-copy ink edit must abort copy")

        // 3. Source item mutated mid-copy -> rejected cleanly
        doc.onInkLoad = { _ in doc.pages[0].items.append(PageItem(content: .text("中途改动"))) }
        session.owlSubDocFromPDF(allPages: true)
        await doc.waitAll()
        precondition(doc.pages.count == 1 && doc.pages[0].items.count == 1, "Mid-copy page edit must abort copy")

        // 4. Source marked damaged during load -> rejected cleanly
        doc.onInkLoad = { id in doc.damagedPages.insert(id) }
        session.owlSubDocFromPDF(allPages: true)
        await doc.waitAll()
        precondition(doc.pages.count == 1, "Damaged page ink must abort copy")
    }
}
'''

with TemporaryDirectory() as tmp:
    work = Path(tmp)
    sources = [
        strip_pencilkit(app / "Storage/JSONValue.swift", work / "JSONValue.swift"),
        strip_pencilkit(app / "Editor/OwlLayerLogic.swift", work / "OwlLayerLogic.swift"),
        strip_pencilkit(app / "Editor/OwlSubdocumentTree.swift", work / "OwlSubdocumentTree.swift"),
        strip_pencilkit(app / "Models/OwlVideoItemPairs.swift", work / "OwlVideoItemPairs.swift"),
        strip_pencilkit(app / "Editor/OwlSubdocumentTransfer.swift", work / "OwlSubdocumentTransfer.swift"),
        strip_pencilkit(app / "Editor/OwlSubdocumentCopy.swift", work / "OwlSubdocumentCopy.swift"),
    ]
    main = work / "tests.swift"
    main.write_text(harness)
    binary = work / "subdoc_transfer_copy"
    subprocess.run(["swiftc", "-parse-as-library", *[str(s) for s in sources], str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
