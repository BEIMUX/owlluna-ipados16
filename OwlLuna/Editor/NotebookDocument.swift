import Combine
import Foundation
import PencilKit
import os

/// Tells the canvas layer when the model replaced a page's ink (undo, redo, duplicate), so a live canvas can show it.
@MainActor
protocol InkObserver: AnyObject {
    func document(_ document: NotebookDocument, didReplaceInkOf pageID: UUID)
}

struct DocumentNotice: Identifiable, Hashable, Sendable {
    enum Kind: Sendable { case quarantined, recovered, readOnly, unreadablePages, saveFailed, newerVersion, keptCopy, recordingStopped, onlyPencilDraws, twoFingersScroll }
    let id = UUID()
    let kind: Kind
    let message: String
}

enum SaveState: Equatable, Sendable {
    case saved
    case pending
    case saving
    case failed(String, retryIn: Duration)
}

@MainActor
final class NotebookDocument: ObservableObject {
    let id: UUID
    let package: NotebookPackage
    @Published private(set) var manifest: NotebookManifest
    @Published private(set) var saveState: SaveState = .saved
    @Published private(set) var notices: [DocumentNotice] = []
    @Published private(set) var damagedPages: Set<UUID> = []
    /// Saved by a newer version: this build must not write it at all.
    let fileReadOnly: Bool
    /// B04 只读全覆盖： file protection OR the reader's own read-only
    /// switch. Every mutation guard in this document reads this, so
    /// ink (finger drawing included), pages, items, drag-in landings
    /// and undo restores are all refused at the document layer.
    var isReadOnly: Bool { fileReadOnly || OwlUserReadOnly.isOn(id) }
    var isUserReadOnly: Bool { !fileReadOnly && OwlUserReadOnly.isOn(id) }
    /// A sync swapped newer files in under it: it writes nothing more, and its editor opens the notebook again.
    @Published private(set) var isSetAside = false

    let undoManager = DocumentUndoManager()
    /// The run the newest undo step belongs to, and how many steps had been taken when it was.
    private var lastRun: (id: UUID, page: UUID, step: Int)?
    private var heaviestEditedPage = 0
    weak var inkObserver: InkObserver?
    private var layerObserver: NSObjectProtocol?
    /// The editor's recorder, so closing a window can stop a recording before the last save.
    weak var recorder: NotebookRecorder?
    /// Called after any change to the page list or a page's appearance, including undo and redo.
    var onStructureChange: (() -> Void)?
    /// Called after a save that changed what the library shows while the notebook is open (title, pages,
    /// cover, favourite, trash, folder, tags). Ink-only saves skip it; closing the editor indexes everything.
    var onSaved: ((NotebookManifest) -> Void)?
    /// Called after a save that wrote ink, with the pages left holding ink and when they were written.
    var onInkSaved: (([UUID], Date) -> Void)?
    /// Called after every save that wrote something, so a sync can send the notebook while it is open.
    var onWritten: (() -> Void)?
    var retryBase: Duration = .seconds(1)
    var saveDelay: Duration = .seconds(1.2)
    /// However often edits push the debounce back, a pending save starts within this long.
    var maxSaveLatency: Duration = .seconds(5)

    private var inks: [UUID: Ink] = [:]
    private var loading: [UUID: Load] = [:]
    private var recentlyUsed: [UUID] = []
    private var pinned: Set<UUID> = []
    private var editedSinceOpen: Set<UUID> = []
    private var inkModifiedAt: Date?
    private var manifestVersion = 0
    var masterPreviewVersion: Int {
        OwlLayers.cachedLayers(notebook: id)?.contains(where: { $0.isMaster }) == true ? manifestVersion : 0
    }
    private var savedManifestVersion = 0
    private var pendingSave: Task<Void, Never>?
    private var pendingDeadline: ContinuousClock.Instant?
    private var pendingSince: ContinuousClock.Instant?
    private var activeSave: Task<Bool, Never>?
    private var failures = 0
    private var indexedSignature: IndexSignature
    private var pendingWork: [UUID: Task<Void, Never>] = [:]
    private let signposter = OSSignposter(category: "document")

    /// How many clean, loaded pages are kept in memory before the least recently used are released.
    /// Pages with a live canvas and pages with unsaved ink are never released.
    var inkCacheLimit = 24

    private struct Ink {
        var drawing: PKDrawing
        var version = 0
        var savedVersion = 0
        var isDirty: Bool { version != savedVersion }
    }

    private struct Load {
        let token: UUID
        let task: Task<PKDrawing?, Never>
        var isRequired: Bool
    }

    /// The manifest fields the library shows while the notebook is open.
    private struct IndexSignature: Equatable {
        let title: String
        let pageCount: Int
        let cover: CoverSpec
        let isFavorite: Bool
        let deletedAt: Date?
        let folderID: UUID?
        let firstPage: String?
        let tags: [String]
        let pageTags: [String]

        init(_ manifest: NotebookManifest) {
            title = manifest.title
            pageCount = manifest.pages.count
            cover = manifest.cover
            isFavorite = manifest.library.isFavorite
            deletedAt = manifest.library.deletedAt
            folderID = manifest.library.folderID
            firstPage = manifest.pages.first.map { "\($0.id.uuidString)-\($0.appearanceKey)" }
            tags = manifest.library.tags
            pageTags = manifest.pages.compactMap { page in
                let tags = page.tags
                return tags.isEmpty ? nil : "\(page.id.uuidString) \(Tags.joined(tags))"
            }
        }
    }

    init(package: NotebookPackage, load: ManifestLoad) {
        id = package.id
        self.package = package
        manifest = load.manifest
        fileReadOnly = load.isReadOnly
        indexedSignature = IndexSignature(load.manifest)
        // A notebook that arrives (sync/backup) carrying the read-only
        // mark opens read-only here too.
        if load.manifest.library.extra[OwlUserReadOnly.manifestKey]?.boolValue == true {
            OwlUserReadOnly.set(true, for: id)
        }
        undoManager.editingAllowed = { [weak self] in
            guard let self else { return false }
            return !self.isReadOnly && !self.isSetAside
        }
        undoManager.levelsOfUndo = UndoBudget.levels.upperBound
        if manifest.pages.isEmpty, !isReadOnly {
            manifest.pages = [manifest.defaults.newPage()]
            manifestVersion += 1
        }
        if load.needsSave, !isReadOnly { manifestVersion += 1 }
        for file in load.quarantined {
            notices.append(DocumentNotice(kind: .quarantined, message: String(localized: "A damaged file (\(file)) was set aside and kept. The notebook opened from its last good copy.")))
        }
        if !load.recoveredPageIDs.isEmpty {
            notices.append(DocumentNotice(kind: .recovered, message: String(localized: "Recovered \(load.recoveredPageIDs.count) pages written just before the app last quit. They're at the end.")))
        }
        if !manifest.opaquePages.isEmpty {
            notices.append(DocumentNotice(kind: .unreadablePages, message: String(localized: "\(manifest.opaquePages.count) pages were made by a newer version of OwlLuna and are hidden here. They're kept unchanged.")))
        }
        if fileReadOnly {
            notices.append(DocumentNotice(kind: .readOnly, message: String(localized: "This notebook was saved by a newer version of OwlLuna, so it opens read-only.")))
        } else if isUserReadOnly {
            notices.append(DocumentNotice(kind: .readOnly, message: OwlUserReadOnly.reason(title: manifest.title)))
        }
        for recording in load.adoptedRecordings {
            notices.append(DocumentNotice(kind: .recordingStopped, message: RecordingStop.quit.message(at: recording.duration)))
        }
        OwlLayers.endMasterEdit(notebook: id)
        // Layer definitions travel in the manifest; UserDefaults is the working cache.
        // A manifest that carries them wins (the notebook may have come from elsewhere);
        // otherwise the cache's definitions are written in on the next save.
        if let carried = OwlLayers.manifestLayers(in: manifest.extra) {
            OwlLayers.adopt(carried, notebook: id)
        } else if !isReadOnly, let cached = OwlLayers.cachedLayers(notebook: id) {
            manifest.extra["owlLayers"] = OwlLayers.manifestValue(cached)
            manifestVersion += 1
        }
        layerObserver = NotificationCenter.default.addObserver(
            forName: .owlLayersDidChange, object: id, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isReadOnly,
                      let layers = OwlLayers.cachedLayers(notebook: self.id) else { return }
                let value = OwlLayers.manifestValue(layers)
                guard self.manifest.extra["owlLayers"] != value else { return }
                self.manifest.extra["owlLayers"] = value
                self.manifestVersion += 1
                self.scheduleSave()
            }
        }
        if manifestVersion != savedManifestVersion { scheduleSave(after: .zero) }
        #if DEBUG
        SaveInterruption.opened(self)
        #endif
    }

    static func open(_ id: UUID, root: StorageRoot) async throws -> NotebookDocument {
        let package = NotebookPackage(root: root, id: id)
        let read = await package.takeRecoveryNote(into: try await package.readManifest())
        let load = await PDFImport.linking(await package.adoptUnfinishedRecordings(read), in: package)
        return NotebookDocument(package: package, load: load)
    }

    var pages: [NotebookPage] { manifest.pages }
    var title: String { manifest.title }

    /// Ink left behind by a removed page doesn't count: it's kept in memory for redo and saved if the page comes back.
    var hasUnsavedChanges: Bool {
        manifestVersion != savedManifestVersion || inkModifiedAt != nil
            || inks.contains { $0.value.isDirty && index(of: $0.key) != nil }
    }

    var saveFailureReason: String? {
        if case .failed(let reason, _) = saveState { return reason }
        return nil
    }

    func index(of pageID: UUID) -> Int? { manifest.pages.firstIndex { $0.id == pageID } }

    // MARK: Ink

    func hasUnsavedInk(_ pageID: UUID) -> Bool { inks[pageID]?.isDirty ?? false }

    /// The page's ink if it's in memory.
    func loadedInk(_ pageID: UUID) -> PKDrawing? {
        inks[pageID]?.drawing
    }

    /// Loads a page's ink off the main thread. Damaged files are quarantined and the page starts empty.
    func ink(_ pageID: UUID) async -> PKDrawing {
        while true {
            if let ink = inks[pageID] {
                touch(pageID)
                return ink.drawing
            }
            var load = loading[pageID] ?? startLoad(pageID, required: true)
            if !load.isRequired {
                load.isRequired = true
                loading[pageID] = load
            }
            if let drawing = await load.task.value { return drawing }
        }
    }

    /// Loads pages near the viewport ahead of time and drops queued prefetches the viewport has moved away from.
    /// A load someone is waiting for is never cancelled.
    func prefetchInk(_ ids: [UUID]) {
        let wanted = Set(ids)
        for (pageID, load) in loading where !load.isRequired && !wanted.contains(pageID) {
            load.task.cancel()
            loading[pageID] = nil
        }
        for pageID in ids where inks[pageID] == nil && loading[pageID] == nil {
            _ = startLoad(pageID, required: false)
        }
    }

    /// Pages with a live canvas. Their ink stays in memory so a stroke's undo always has the page it replaced.
    func pinInk(_ ids: Set<UUID>) {
        pinned = ids
    }

    /// Lets go of every page's ink that is saved and has no live canvas, for when memory runs short.
    func releaseCleanInk() {
        for (pageID, ink) in inks where !ink.isDirty && !pinned.contains(pageID) {
            inks[pageID] = nil
            recentlyUsed.removeAll { $0 == pageID }
        }
    }

    private func startLoad(_ pageID: UUID, required: Bool) -> Load {
        let token = UUID()
        let package = package
        let task = Task(priority: required ? .userInitiated : .utility) { [weak self] () -> PKDrawing? in
            let result = await package.readInk(pageID)
            return self?.finishLoading(pageID, token: token, result)
        }
        let load = Load(token: token, task: task, isRequired: required)
        loading[pageID] = load
        return load
    }

    private func finishLoading(_ pageID: UUID, token: UUID, _ result: InkLoad) -> PKDrawing? {
        if loading[pageID]?.token == token { loading[pageID] = nil }
        if let existing = inks[pageID] { return existing.drawing }
        var drawing = PKDrawing()
        switch result {
        case .cancelled:
            return nil
        case .empty:
            break
        case .ink(let loaded, let hash):
            drawing = loaded
            if let index = index(of: pageID), manifest.pages[index].inkHash != hash {
                manifest.pages[index].inkHash = hash
                manifestVersion += 1
                scheduleSave()
            }
        case .quarantined(let file):
            damagedPages.insert(pageID)
            let message = index(of: pageID).map { String(localized: "The ink on page \($0 + 1) couldn't be read. The original file was kept as \(file), and the page starts empty.") }
                ?? String(localized: "The ink on a page couldn't be read. The original file was kept as \(file), and the page starts empty.")
            notices.append(DocumentNotice(kind: .quarantined, message: message))
            if let index = index(of: pageID) {
                manifest.pages[index].inkHash = nil
                manifestVersion += 1
            }
        }
        inks[pageID] = Ink(drawing: drawing)
        BenchProbes.phase("inkLoaded")
        touch(pageID)
        return drawing
    }

    private func touch(_ pageID: UUID) {
        if let position = recentlyUsed.lastIndex(of: pageID) { recentlyUsed.remove(at: position) }
        recentlyUsed.append(pageID)
        guard recentlyUsed.count > inkCacheLimit else { return }
        for candidate in recentlyUsed.prefix(recentlyUsed.count - inkCacheLimit)
        where inks[candidate]?.isDirty == false && !pinned.contains(candidate) {
            inks[candidate] = nil
            recentlyUsed.removeAll { $0 == candidate }
        }
    }

    /// The stroke-end path: record the new drawing, register undo against the document, debounce a save.
    func canvasDidChangeInk(_ pageID: UUID, to drawing: PKDrawing, onlyCurrentLayer: Bool = false,
                            assignedLayerID: UUID? = nil) {
        guard !isReadOnly else { return }
        let before = inks[pageID]?.drawing
        // The canvas held a layer-faded display copy: protected (hidden/locked) strokes are
        // restored exactly, other strokes get their original alpha back, and strokes new to
        // the page are tagged with the pen's assigned layer (or the current layer).
        var drawing = drawing
        if let before, let index = index(of: pageID) {
            let reconciled = OwlLayers.reconciled(before: before, incoming: drawing,
                                                  page: manifest.pages[index], notebook: id,
                                                  onlyCurrentLayer: onlyCurrentLayer,
                                                  assignedLayerID: assignedLayerID)
            drawing = reconciled.ink
            writeInkLayerMap(reconciled.map, pageID: pageID)
        }
        setInk(pageID, drawing)
        if let before { registerInkUndo(pageID, restoring: before, then: drawing) }
        inkChanged()
        recorder?.noteInk(onPage: pageID)
        if editedSinceOpen.insert(pageID).inserted {
            Task.detached(priority: .utility) { await HandwritingIndexer.shared.cancel(page: pageID) }
        }
    }

    /// Changes on edits and undo, but never when disk loads fill the cache.
    private(set) var inkEditRevision: UInt64 = 0

    private func setInk(_ pageID: UUID, _ drawing: PKDrawing) {
        inkEditRevision &+= 1
        var ink = inks[pageID] ?? Ink(drawing: drawing)
        ink.drawing = drawing
        ink.version &+= 1
        inks[pageID] = ink
        touch(pageID)
    }

    /// Ink edits date the notebook when they're saved, without touching the observed manifest on every stroke.
    private func inkChanged() {
        inkModifiedAt = .now
        scheduleSave()
    }

    private func registerInkUndo(_ pageID: UUID, restoring before: PKDrawing, then after: PKDrawing) {
        undoManager.registerUndo(withTarget: self) { document in
            document.replaceInk(pageID, with: before)
            document.registerInkUndo(pageID, restoring: after, then: before)
        }
        undoManager.setActionName(String(localized: "Ink"))
    }

    /// Replaces a page's ink from the model side and tells a live canvas to show it. The copy matters: given an
    /// earlier version of a drawing it has seen, PencilKit brings the later strokes back with the next stroke.
    func replaceInk(_ pageID: UUID, with drawing: PKDrawing) {
        guard !isReadOnly, !isSetAside, index(of: pageID) != nil else { return }
        setInk(pageID, PKDrawing(strokes: drawing.strokes))
        inkObserver?.document(self, didReplaceInkOf: pageID)
        inkChanged()
    }

    /// Replaces the ink of several pages as one undo step, for ink moved between pages. Every page named must have
    /// its ink in memory; one that hasn't leaves the whole change undone.
    @discardableResult
    func updateInk(_ changes: [UUID: PKDrawing], actionName: String, copiedFrom: [String: String] = [:]) -> Bool {
        updateLasso(ink: changes, items: [:], actionName: actionName, copiedFrom: copiedFrom)
    }

    private func writeInkLayerMap(_ map: [String: String], pageID: UUID) {
        guard let index = index(of: pageID) else { return }
        let value: JSONValue? = map.isEmpty ? nil : .object(map.mapValues(JSONValue.string))
        guard manifest.pages[index].extra["owlInkLayers"] != value else { return }
        manifest.pages[index].extra["owlInkLayers"] = value
        manifestVersion += 1
        scheduleSave()
    }

    /// A mixed lasso action is one save and one undo. Store exact manifest entries (including
    /// fields from newer builds) and both directions of the ink change, even after cache eviction.
    private struct LassoContent {
        var ink: [UUID: PKDrawing]
        var items: [UUID: JSONValue?]
        // Store only the changed keys. A long page's entire layer map
        // should not be retained for every edit in its undo history.
        var tags: [UUID: [String: JSONValue?]] = [:]
    }

    @discardableResult
    func updateLasso(ink: [UUID: PKDrawing], items: [UUID: [PageItem]], actionName: String, copiedFrom: [String: String] = [:]) -> Bool {
        let touched = Set(ink.keys).union(items.keys)
        guard !isReadOnly, !touched.isEmpty, touched.allSatisfy({ index(of: $0) != nil }) else { return false }
        let oldInk = ink.keys.compactMap { id in inks[id].map { (id, $0.drawing) } }
        guard oldInk.count == ink.count else { return false }
        var before = LassoContent(ink: Dictionary(uniqueKeysWithValues: oldInk), items: [:])
        var after = LassoContent(ink: ink, items: [:])
        for (pageID, drawing) in ink {
            guard let i = index(of: pageID) else { return false }
            let page = manifest.pages[i]
            guard let previous = before.ink[pageID],
                  let map = OwlLayers.taggingArrivals(drawing, previous: previous, page: page, allPages: manifest.pages,
                                                       notebook: id, copiedFrom: copiedFrom) else { continue }
            let old = page.extra["owlInkLayers"]?.objectValue ?? [:]
            for (key, layer) in map where old[key]?.stringValue != layer {
                before.tags[pageID, default: [:]].updateValue(old[key], forKey: key)
                after.tags[pageID, default: [:]].updateValue(.string(layer), forKey: key)
            }
        }
        for (id, replacement) in items {
            guard let index = index(of: id) else { return false }
            var page = manifest.pages[index]
            before.items.updateValue(page.extra["items"], forKey: id)
            page.items = OwlConnectorLayout.reconciled(replacement)
            after.items.updateValue(page.extra["items"], forKey: id)
        }
        applyLasso(after, restoring: before, actionName: actionName)
        return true
    }

    private func applyLasso(_ next: LassoContent, restoring previous: LassoContent, actionName: String) {
        guard !isReadOnly else { return }
        guard Set(next.ink.keys).union(next.items.keys).allSatisfy({ index(of: $0) != nil }) else { return }
        for (id, drawing) in next.ink { setInk(id, PKDrawing(strokes: drawing.strokes)) }
        if !next.items.isEmpty || !next.tags.isEmpty {
            var revised = manifest
            for (id, tags) in next.tags {
                guard let i = index(of: id) else { continue }
                var map = revised.pages[i].extra["owlInkLayers"]?.objectValue ?? [:]
                for (key, value) in tags { map[key] = value }
                revised.pages[i].extra["owlInkLayers"] = map.isEmpty ? nil : .object(map)
            }
            for (id, items) in next.items {
                if let index = index(of: id) { revised.pages[index].extra["items"] = items }
            }
            manifest = revised
        }
        undoManager.registerUndo(withTarget: self) { $0.applyLasso(previous, restoring: next, actionName: actionName) }
        undoManager.setActionName(actionName)
        for id in next.ink.keys { inkObserver?.document(self, didReplaceInkOf: id) }
        if !next.ink.isEmpty { inkChanged() }
        if !next.items.isEmpty || !next.tags.isEmpty { structureChanged() }
    }

    // MARK: Pages

    /// Swaps one page for an edited copy of itself (a sub-page's new name), as one undo step.
    func replacePage(_ page: NotebookPage) {
        guard !isReadOnly, let index = index(of: page.id) else { return }
        let before = manifest.pages[index]
        guard before != page else { return }
        manifest.pages[index] = page
        structureChanged()
        undoManager.registerUndo(withTarget: self) { $0.replacePage(before) }
        undoManager.setActionName(String(localized: "子页面改名"))
    }

    func insertPages(_ newPages: [NotebookPage], at index: Int, ink: [UUID: PKDrawing] = [:], actionName: String = String(localized: "Add Page")) {
        guard !isReadOnly, !newPages.isEmpty else { return }
        let position = min(max(index, 0), manifest.pages.count)
        for (pageID, drawing) in ink { setInk(pageID, drawing) }
        manifest.pages.insert(contentsOf: newPages, at: position)
        structureChanged()
        let ids = newPages.map(\.id)
        undoManager.registerUndo(withTarget: self) { document in
            document.removePages(ids, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    func removePages(_ ids: [UUID], actionName: String = String(localized: "Delete Page")) {
        guard !isReadOnly else { return }
        let removed = manifest.pages.enumerated().filter { ids.contains($0.element.id) }.map { (offset: $0.offset, page: $0.element) }
        guard !removed.isEmpty else { return }
        let placeholder = removed.count == manifest.pages.count ? manifest.defaults.newPage() : nil
        applyRemoval(removed, placeholder: placeholder, actionName: actionName)
    }

    /// Removing every page leaves one blank page. Redo re-applies exactly the same change, same placeholder
    /// included, so later redo steps still find the pages they refer to.
    private func applyRemoval(_ removed: [(offset: Int, page: NotebookPage)], placeholder: NotebookPage?, actionName: String) {
        let ids = Set(removed.map(\.page.id))
        manifest.pages.removeAll { ids.contains($0.id) }
        if let placeholder, manifest.pages.isEmpty { manifest.pages = [placeholder] }
        structureChanged()
        undoManager.registerUndo(withTarget: self) { document in
            document.undoRemoval(removed, placeholder: placeholder, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    private func undoRemoval(_ removed: [(offset: Int, page: NotebookPage)], placeholder: NotebookPage?, actionName: String) {
        if let placeholder { manifest.pages.removeAll { $0.id == placeholder.id } }
        for (offset, page) in removed {
            manifest.pages.insert(page, at: min(offset, manifest.pages.count))
        }
        structureChanged()
        undoManager.registerUndo(withTarget: self) { document in
            document.applyRemoval(removed, placeholder: placeholder, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    func movePage(from source: Int, to destination: Int) {
        guard !isReadOnly, manifest.pages.indices.contains(source), manifest.pages.indices.contains(destination), source != destination else { return }
        let page = manifest.pages.remove(at: source)
        manifest.pages.insert(page, at: destination)
        structureChanged()
        undoManager.registerUndo(withTarget: self) { $0.movePage(from: destination, to: source) }
        undoManager.setActionName(String(localized: "Move Page"))
    }

    /// Moves several pages together, in their own order, into the gap at `slot` (see `PageOrder.moving`).
    /// One undo step. False when the order would not change.
    @discardableResult
    func movePages(_ ids: [UUID], toSlot slot: Int) -> Bool {
        guard !isReadOnly else { return false }
        let order = manifest.pages.map(\.id), moving = Set(ids)
        let moved = PageOrder.moving(moving, toSlot: slot, in: order)
        guard moved != order else { return false }
        let several = order.filter(moving.contains).count > 1
        applyOrder(moved, actionName: several ? String(localized: "Move Pages") : String(localized: "Move Page"))
        return true
    }

    /// Pages the order doesn't name stay, after the ones it does, as they were; names that aren't pages are skipped.
    private func applyOrder(_ order: [UUID], actionName: String) {
        guard !isReadOnly else { return }
        let before = manifest.pages.map(\.id)
        let known = Dictionary(manifest.pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var named = Set<UUID>()
        let pages = order.compactMap { named.insert($0).inserted ? known[$0] : nil } + manifest.pages.filter { !named.contains($0.id) }
        guard pages.count == manifest.pages.count, pages.map(\.id) != before else { return }
        manifest.pages = pages
        structureChanged()
        undoManager.registerUndo(withTarget: self) { $0.applyOrder(before, actionName: actionName) }
        undoManager.setActionName(actionName)
    }

    /// Copies several pages and sets the copies down together after the last of them, in their order.
    /// One undo step. Returns where the first copy went. A page deleted while the ink loads isn't copied.
    @discardableResult
    func duplicatePages(_ ids: [UUID]) async -> Int? {
        guard !isReadOnly else { return nil }
        let chosen = Set(ids)
        var loaded: [UUID: PKDrawing] = [:]
        for page in manifest.pages where chosen.contains(page.id) { loaded[page.id] = await ink(page.id) }
        guard !isReadOnly, !isSetAside else { return nil }
        // The whole set is mapped before any copy is made, so links
        // between copied pages are rewritten to the copies (B05) and
        // links out of the set keep their original target. One insert,
        // one undo step; undo/redo remove and re-insert these same
        // copies, so their identities and rewritten links survive.
        let pageMap = Dictionary(uniqueKeysWithValues: manifest.pages
            .filter { chosen.contains($0.id) && (inks[$0.id]?.drawing ?? loaded[$0.id]) != nil }
            .map { ($0.id, UUID()) })
        var copies: [NotebookPage] = [], inked: [UUID: PKDrawing] = [:], last: Int?
        var copiedGroups: [UUID: UUID] = [:]
        for (index, page) in manifest.pages.enumerated() where chosen.contains(page.id) {
            guard let drawing = inks[page.id]?.drawing ?? loaded[page.id] else { continue }
            var copy = page.duplicated(pageMap: pageMap, notebookID: id)
            if let group = page.owlSubDocID {
                if let parent = page.owlParentID, pageMap[parent] != nil {
                    let newGroup = copiedGroups[group] ?? pageMap[group] ?? copy.id
                    copiedGroups[group] = newGroup
                    copy.owlSubDocID = newGroup
                } else {
                    copy.owlSubDocID = group
                }
            }
            copy.inkHash = nil
            copies.append(copy)
            if !drawing.strokes.isEmpty { inked[copy.id] = drawing }
            last = index
        }
        guard let last else { return nil }
        insertPages(copies, at: last + 1, ink: inked, actionName: copies.count > 1 ? String(localized: "Duplicate Pages") : String(localized: "Duplicate Page"))
        return last + 1
    }

    /// Sets the tags of several pages as one undo step. Pages not named keep theirs.
    func setTags(_ tags: [UUID: [String]], actionName: String = String(localized: "Tag Pages")) {
        guard !isReadOnly else { return }
        var before: [UUID: [String]] = [:]
        for (pageID, names) in tags {
            let names = Tags.merged(names)
            guard let index = index(of: pageID), manifest.pages[index].tags != names else { continue }
            before[pageID] = manifest.pages[index].tags
            manifest.pages[index].tags = names
        }
        guard !before.isEmpty else { return }
        structureChanged()
        undoManager.registerUndo(withTarget: self) { $0.setTags(before, actionName: actionName) }
        undoManager.setActionName(actionName)
    }

    /// The outline entries added by hand in the page manager (B05), kept in the manifest's extra
    /// so older builds carry them untouched. PDF contents are read from the PDF, not stored here.
    var owlOutline: [OwlOutlineEntry] {
        (manifest.extra["owlOutline"]?.arrayValue ?? []).compactMap(OwlOutlineEntry.init(json:))
    }

    /// Replaces the hand-added outline as one undo step. Deleting an entry never deletes its page.
    func setOwlOutline(_ entries: [OwlOutlineEntry], actionName: String = String(localized: "Outline")) {
        guard !isReadOnly else { return }
        let before = owlOutline
        guard before != entries else { return }
        manifest.extra["owlOutline"] = entries.isEmpty ? nil : .array(entries.map(\.json))
        structureChanged()
        undoManager.registerUndo(withTarget: self) { $0.setOwlOutline(before, actionName: actionName) }
        undoManager.setActionName(actionName)
    }

    /// Moves pages between sub-page levels together, as one undo step: under `parent`, or back to
    /// the top level when it is nil. A page can't become its own ancestor, so pages that already
    /// contain `parent` (or are it) are left where they are.
    func setParent(of ids: [UUID], to parent: UUID?, actionName: String = String(localized: "Move Pages")) {
        guard !isReadOnly else { return }
        let chosen = Set(ids)
        var before: [UUID: UUID?] = [:]
        for index in manifest.pages.indices where chosen.contains(manifest.pages[index].id) {
            let page = manifest.pages[index]
            guard page.owlParentID != parent, page.id != parent,
                  !isAncestor(page.id, of: parent) else { continue }
            before[page.id] = .some(page.owlParentID)
            manifest.pages[index].owlParentID = parent
        }
        guard !before.isEmpty else { return }
        structureChanged()
        undoManager.registerUndo(withTarget: self) { document in
            document.restoreParents(before, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    private func restoreParents(_ parents: [UUID: UUID?], actionName: String) {
        guard !isReadOnly else { return }
        var before: [UUID: UUID?] = [:]
        for index in manifest.pages.indices {
            guard let parent = parents[manifest.pages[index].id] else { continue }
            before[manifest.pages[index].id] = .some(manifest.pages[index].owlParentID)
            manifest.pages[index].owlParentID = parent
        }
        guard !before.isEmpty else { return }
        structureChanged()
        undoManager.registerUndo(withTarget: self) { $0.restoreParents(before, actionName: actionName) }
        undoManager.setActionName(actionName)
    }

    /// Whether `ancestor` already contains `page` through sub-page parents.
    private func isAncestor(_ ancestor: UUID, of page: UUID?) -> Bool {
        var seen: Set<UUID> = []
        var current = page
        while let id = current, seen.insert(id).inserted {
            if id == ancestor { return true }
            current = manifest.pages.first { $0.id == id }?.owlParentID
        }
        return false
    }

    /// Returns where the copy went.
    @discardableResult
    func duplicatePage(at index: Int) async -> Int? {
        guard !isReadOnly, manifest.pages.indices.contains(index) else { return nil }
        let original = manifest.pages[index]
        let drawing = await ink(original.id)
        guard !isReadOnly, !isSetAside, let position = self.index(of: original.id) else { return nil }
        var copy = manifest.pages[position].duplicated(pageMap: [original.id: UUID()], notebookID: id)
        copy.owlSubDocID = original.owlSubDocID
        copy.inkHash = nil
        let drawingToCopy = inks[original.id]?.drawing ?? drawing
        insertPages([copy], at: position + 1, ink: drawingToCopy.strokes.isEmpty ? [:] : [copy.id: drawingToCopy], actionName: String(localized: "Duplicate Page"))
        return position + 1
    }

    /// A new page for inserting after `index`: it matches that page's paper when it's a template page or the user's own paper,
    /// and otherwise uses the notebook's defaults.
    func newPage(after index: Int?, template: PaperTemplate? = nil) -> NotebookPage {
        var page = manifest.defaults.newPage()
        // The reader's page default: a custom size, or a named size turned landscape.
        if let custom = owlCustomDefaultSize {
            page.size = custom
        } else if owlDefaultLandscape, page.size.width < page.size.height {
            page.size = CGSize(width: page.size.height, height: page.size.width)
        }
        // An explicitly set page default wins over matching the page before it.
        let explicitDefault = manifest.defaults.extra["owlDefaultSet"]?.boolValue == true
        if explicitDefault {
            for key in Self.owlStyleKeys { page.extra[key] = manifest.defaults.extra[key] }
        }
        if !explicitDefault, let index, manifest.pages.indices.contains(index), !manifest.pages[index].isBoard,
           manifest.pages[index].template != nil || manifest.pages[index].notebookPaper != nil {
            let anchor = manifest.pages[index]
            page.size = anchor.size
            page.paperColor = anchor.paperColor
            page.background = anchor.background
            page.paperID = anchor.paperID
        }
        if let template {
            page.background = .template(template)
            if page.paperID != nil {
                page.paperID = nil
                page.paperColor = manifest.defaults.paperColor
            }
        }
        return page
    }

    /// A page for the end of the notebook, like the last page that has paper; the notebook's own paper when none has.
    func newPageAtEnd() -> NotebookPage {
        newPage(after: manifest.pages.lastIndex { !$0.isBoard && ($0.template != nil || $0.notebookPaper != nil) })
    }

    /// Template and colour together, as one undo step.
    func setPaper(template: PaperTemplate, color: PaperColor, forPage pageID: UUID) {
        guard let index = index(of: pageID) else { return }
        let page = manifest.pages[index]
        guard page.template != nil || page.notebookPaper != nil, page.template != template || page.paperColor != color else { return }
        updatePage(pageID, actionName: String(localized: "Change Paper")) {
            $0.background = .template(template)
            $0.paperColor = color
            $0.paperID = nil
        }
    }

    /// The user's own paper on a page, which keeps its width, as one undo step.
    func setPaper(_ paper: NotebookPaper, forPage pageID: UUID) {
        guard let index = index(of: pageID) else { return }
        let page = manifest.pages[index]
        guard !page.isBoard, page.template != nil || page.notebookPaper != nil, page.paperID != paper.id || page.background != paper.background else { return }
        let size = CGSize(width: page.size.width, height: (page.size.width * paper.size.height / max(paper.size.width, 1)).rounded())
        updatePage(pageID, actionName: String(localized: "Change Paper")) {
            $0.background = paper.background
            $0.paperColor = .white
            $0.size = size
            $0.paperID = paper.id
        }
    }

    /// A turn of the paper is not a request to transform the drawing.
    /// Never load or rewrite the ink file for this operation.
    func orientTemplate(landscape: Bool, forPage id: UUID) {
        guard !isReadOnly, let index = index(of: id) else { return }
        let page = manifest.pages[index]
        guard !page.isBoard, page.template != nil, page.notebookPaper == nil,
              page.size.width != page.size.height,
              landscape != (page.size.width > page.size.height) else { return }
        updatePage(id, actionName: "切换纸张方向") { current in
            current.size = CGSize(width: page.size.height, height: page.size.width)
        }
    }

    /// Resizes a template page to `size` exactly. A page on the user's own paper keeps that
    /// paper's proportions: `size` sets its width and the height follows, so a PDF or picture
    /// background is never stretched. Whiteboards and imported PDF/photo pages are left alone.
    /// One undo step; the canvas relayouts from the new size (its slot key carries the size).
    /// B02: changing the paper scales the content with it, at the equal
    /// ratio the preview promised (`OwlResizePreview`): objects, type and
    /// ink all move by the same factor from the paper's top-left, as one
    /// undo step. Ink not yet in memory is loaded first, so no page is
    /// left with old-coordinate strokes on new-size paper.
    func setPageSize(_ size: CGSize, forPage pageID: UUID) {
        guard !isReadOnly, let index = index(of: pageID), size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1 else { return }
        let page = manifest.pages[index]
        guard !page.isBoard, page.template != nil || page.notebookPaper != nil else { return }
        let target = page.notebookPaper == nil ? size
            : CGSize(width: size.width, height: (size.width * page.size.height / max(page.size.width, 1)).rounded())
        guard target != page.size else { return }
        if loadedInk(pageID) == nil, page.inkHash != nil {
            Task { [weak self] in
                guard let self else { return }
                _ = await self.ink(pageID)
                guard !self.isReadOnly, let current = self.index(of: pageID),
                      self.manifest.pages[current].size == page.size,
                      self.manifest.pages[current].paperID == page.paperID else { return }
                self.applyPageSize(target, forPage: pageID)
            }
            return
        }
        applyPageSize(target, forPage: pageID)
    }

    private func applyPageSize(_ target: CGSize, forPage pageID: UUID) {
        guard let index = index(of: pageID) else { return }
        let page = manifest.pages[index]
        guard target != page.size, page.size.width > 0, page.size.height > 0 else { return }
        let scale = min(target.width / page.size.width, target.height / page.size.height)
        undoManager.beginUndoGrouping()
        updatePage(pageID, actionName: String(localized: "页面设置")) { page in
            page.size = target
            if scale != 1 {
                page.items = page.items.map { item in
                    var item = item
                    item.center = CGPoint(x: item.center.x * scale, y: item.center.y * scale)
                    item.size = CGSize(width: item.size.width * scale, height: item.size.height * scale)
                    if case .text(var box) = item.content {
                        box.fontSize = min(max(box.fontSize * scale, TextBox.fontSizes.lowerBound),
                                           TextBox.fontSizes.upperBound)
                        item.content = .text(box)
                        item.minimumTextHeight = item.minimumTextHeight.map { $0 * scale }
                    }
                    return item
                }
            }
        }
        if scale != 1, let ink = loadedInk(pageID), !ink.strokes.isEmpty {
            let change = CGAffineTransform(scaleX: scale, y: scale)
            let scaled = PKDrawing(strokes: ink.strokes.map { stroke in
                var stroke = stroke
                stroke.transform = stroke.transform.concatenating(change)
                return stroke
            })
            registerInkUndo(pageID, restoring: ink, then: scaled)
            replaceInk(pageID, with: scaled)
        }
        undoManager.setActionName(String(localized: "页面设置"))
        undoManager.endUndoGrouping()
    }

    /// 页边移动只做平移。笔画创建时间、随机种子及图层归属保持不变。
    func applyExtent(_ target: OwlPageExtent, on original: NotebookPage) -> Bool {
        let id = original.id
        guard !isReadOnly, !isSetAside, let i = index(of: id) else { return false }
        // 冷加载和自动保存会更新校验值，只有页面内容或设置变更才使这次请求过期。
        var expected = original
        expected.inkHash = pages[i].inkHash
        guard pages[i] == expected,
              target.base == original.extent.base, target.base.width > 0, target.base.height > 0,
              (0...100).contains(target.horizontal), (0...100).contains(target.vertical),
              target.bounded.width <= Whiteboard.side, target.bounded.height <= Whiteboard.side,
              !damagedPages.contains(id), let drawing = loadedInk(id) else { return false }
        let old = original.extent
        guard target != old else { return true }
        let dx = target.origin.x - old.origin.x
        let dy = target.origin.y - old.origin.y
        let shift = CGAffineTransform(translationX: dx, y: dy)
        let moves = dx != 0 || dy != 0
        if target.board, let content = Whiteboard.contentBounds(of: original, ink: drawing),
           !CGRect(origin: .zero, size: target.size).contains(content.offsetBy(dx: dx, dy: dy)) { return false }
        var page = expected
        page.extent = target
        if moves && original.hasItems {
            page.items = original.items.map { item in
                var copy = item
                copy.center = item.center.applying(shift)
                return copy
            }
        }
        let changesInk = moves && !drawing.strokes.isEmpty
        let before = ExtentSnapshot(page: expected, ink: changesInk ? drawing : nil)
        let after = ExtentSnapshot(page: page, ink: changesInk ? drawing.transformed(using: shift) : nil)
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        installExtent(after, restoring: before)
        return true
    }

    private struct ExtentSnapshot {
        let page: NotebookPage
        let ink: PKDrawing?
    }

    /// 一次登记同时还原纸张、对象和笔迹。通知画布前两份数据均已就位。
    private func installExtent(_ next: ExtentSnapshot, restoring previous: ExtentSnapshot) {
        let id = next.page.id
        guard !isReadOnly, !isSetAside, let i = index(of: id) else { return }
        var page = next.page
        page.inkHash = manifest.pages[i].inkHash
        if let drawing = next.ink { setInk(id, PKDrawing(strokes: drawing.strokes)) }
        manifest.pages[i] = page
        undoManager.registerUndo(withTarget: self) { document in
            document.installExtent(previous, restoring: next)
        }
        undoManager.setActionName("调整页面留白")
        structureChanged()
        if next.ink != nil {
            inkObserver?.document(self, didReplaceInkOf: id)
            inkChanged()
        }
    }

    // MARK: Layer content

    /// Moves the given strokes (by key, per page) to a layer, as one undo step. This is how
    /// lasso-caught ink is put on a layer; objects move through `updateItems`.
    func setInkLayer(keysByPage: [UUID: [String]], to layerID: UUID, actionName: String) {
        guard !isReadOnly, !keysByPage.isEmpty else { return }
        let before = manifest.pages
        var changed = false
        for (pageID, keys) in keysByPage {
            guard let index = index(of: pageID) else { continue }
            var map = OwlLayers.inkLayerMap(of: manifest.pages[index])
            for key in keys where map[key] != layerID.uuidString {
                map[key] = layerID.uuidString
                changed = true
            }
            manifest.pages[index].extra["owlInkLayers"] =
                map.isEmpty ? nil : .object(map.mapValues(JSONValue.string))
        }
        guard changed else { manifest.pages = before; return }
        structureChanged()
        NotificationCenter.default.post(name: .owlLayersDidChange, object: id)
        registerPagesRestore(before, actionName: actionName)
    }

    func writableLayer(on pageID: UUID) -> OwlLayer? {
        guard !isReadOnly, !isSetAside, let i = index(of: pageID),
              let active = OwlLayers.current(on: pages[i], notebook: id),
              OwlLayerLogic.isWritable(active) else { return nil }
        return active
    }

    /// Layer definitions, page memberships and removed ink form one undo
    /// unit. No await between the final validation and installing the edit.
    private func applyLayerChange(shared: [OwlLayer]?, pages replacement: [NotebookPage],
                                  ink changes: [UUID: PKDrawing] = [:], previousInk: [UUID: PKDrawing] = [:],
                                  action: String) {
        guard !isReadOnly, !isSetAside else { return }
        let previous = manifest.pages
        let oldShared = shared == nil ? nil : OwlLayers.layers(notebook: id)
        guard previous != replacement || shared != oldShared || !changes.isEmpty else { return }
        let hashes = Dictionary(previous.map { ($0.id, $0.inkHash) }, uniquingKeysWith: { first, _ in first })
        var next = replacement
        for i in next.indices {
            if let hash = hashes[next[i].id] { next[i].inkHash = hash }
        }
        manifest.pages = next
        if let shared {
            manifest.extra["owlLayers"] = OwlLayers.manifestValue(shared)
            OwlLayers.adopt(shared, notebook: id)
        }
        for (pageID, drawing) in changes { replaceInk(pageID, with: drawing) }
        structureChanged()
        NotificationCenter.default.post(name: .owlLayersDidChange, object: id)
        undoManager.registerUndo(withTarget: self) { document in
            document.applyLayerChange(shared: oldShared, pages: previous, ink: previousInk,
                                      previousInk: changes, action: action)
        }
        undoManager.setActionName(action)
    }

    func editLayerDefinitions(_ list: [OwlLayer], localPage: UUID?) {
        guard !list.isEmpty, Set(list.map(\.id)).count == list.count else { return }
        var next = pages
        if let localPage {
            guard let i = index(of: localPage), OwlLayers.pageLayers(of: next[i]) != nil,
                  let value = OwlLayers.manifestValue(list) else { return }
            next[i].extra["owlPageLayers"] = value
        } else {
            // Promoting a shared layer must not publish private content
            // from independent pages which still use its old identifier.
            let old = OwlLayers.layers(notebook: id)
            let ordinary = Set(old.filter { !$0.isMaster }.map(\.id))
            let promoted = Set(list.filter { $0.isMaster && ordinary.contains($0.id) }.map(\.id))
            if !promoted.isEmpty {
                for i in next.indices {
                    guard var local = OwlLayers.pageLayers(of: next[i]) else { continue }
                    var tags = OwlLayers.inkLayerMap(of: next[i])
                    var items = next[i].items
                    var changed = false
                    for k in local.indices where !local[k].isMaster && promoted.contains(local[k].id) {
                        let prior = local[k].id
                        let replacement = UUID()
                        for j in items.indices where items[j].raw["layer"]?.uuidValue == prior {
                            items[j].raw["layer"] = .string(replacement.uuidString)
                        }
                        for (key, value) in tags where UUID(uuidString: value) == prior {
                            tags[key] = replacement.uuidString
                        }
                        local[k].id = replacement
                        changed = true
                    }
                    if changed {
                        guard let value = OwlLayers.manifestValue(local) else { return }
                        next[i].extra["owlPageLayers"] = value
                        if !tags.isEmpty { next[i].extra["owlInkLayers"] = .object(tags.mapValues(JSONValue.string)) }
                        next[i].items = items
                    }
                }
            }
        }
        applyLayerChange(shared: localPage == nil ? list : nil, pages: next, action: "修改图层")
    }

    func setIndependentLayers(_ independent: Bool, pageID: UUID) {
        guard !isReadOnly, !isSetAside, let i = index(of: pageID) else { return }
        let page = pages[i], local = OwlLayers.pageLayers(of: page)
        guard independent == (local == nil) else { return }
        var next = pages
        var shared = OwlLayers.layers(notebook: id)
        let list = OwlLayers.definitions(for: page, notebook: id)
        let current = OwlLayers.currentID(notebook: id, layers: list, page: page)
        if independent {
            guard let value = OwlLayers.manifestValue(list) else { return }
            next[i].extra["owlPageLayers"] = value
        } else {
            // Never silently reassign local-only objects or strokes to the
            // base layer. Their definitions join the shared list by ID.
            let known = Set(shared.map(\.id))
            shared += list.filter { !known.contains($0.id) }
            next[i].extra["owlPageLayers"] = nil
        }
        applyLayerChange(shared: independent ? nil : shared, pages: next,
                         action: independent ? "启用页面独立层" : "恢复共用图层")
        if independent {
            OwlLayers.setCurrent(current, notebook: id, page: next[i])
        }
    }

    func removeLayer(_ layer: OwlLayer, localPage: UUID?, keepContent: Bool) async -> Bool {
        guard !isReadOnly, !isSetAside else { return false }
        let old = pages
        let shared = OwlLayers.layers(notebook: id)
        let definitions: [OwlLayer]
        if let localPage {
            guard let i = index(of: localPage), !layer.isMaster, OwlLayers.pageLayers(of: old[i]) != nil else { return false }
            definitions = OwlLayers.definitions(for: old[i], notebook: id)
        } else { definitions = shared }
        guard definitions.contains(layer) else { return false }
        var remaining = definitions.filter { $0.id != layer.id }
        guard let first = remaining.firstIndex(where: { !$0.isMaster }) else { return false }
        let destination = remaining[first]
        if first > 0 { remaining.remove(at: first); remaining.insert(destination, at: 0) }
        let affected = old.indices.filter { i in
            OwlLayerLogic.affectedByRemoval(layer: layer, localPage: localPage, pageID: old[i].id,
                                           independent: OwlLayers.pageLayers(of: old[i]) != nil)
        }
        var next = old
        var modified = [UUID: PKDrawing](), originals = [UUID: PKDrawing]()
        if !keepContent {
            for i in affected {
                guard !Task.isCancelled, index(of: old[i].id) != nil else { return false }
                _ = await ink(old[i].id)
            }
        }
        guard !isReadOnly, !isSetAside, !Task.isCancelled, pages == old,
              OwlLayers.layers(notebook: id) == shared else { return false }
        for i in affected {
            let page = old[i]
            let raw = OwlLayers.definitions(for: page, notebook: id)
            var kept = raw.filter { $0.id != layer.id }
            if let first = kept.firstIndex(where: { !$0.isMaster }), first > 0 {
                let ordinary = kept.remove(at: first)
                kept.insert(ordinary, at: 0)
            }
            let target = kept.first ?? destination
            if OwlLayers.pageLayers(of: page) != nil {
                guard kept.contains(where: { !$0.isMaster }), let value = OwlLayers.manifestValue(kept) else { return false }
                next[i].extra["owlPageLayers"] = value
            }
            func belongs(_ tag: String?) -> Bool {
                OwlLayerLogic.resolve(tagged: tag, in: raw)?.id == layer.id
            }
            let items = page.items.compactMap { item -> PageItem? in
                guard belongs(item.raw["layer"]?.stringValue) else { return item }
                guard keepContent else { return nil }
                var moved = item
                moved.raw["layer"] = .string(target.id.uuidString)
                moved.raw["masterCopy"] = nil
                return moved
            }
            if items != page.items { next[i].items = OwlConnectorLayout.reconciled(items) }
            let map = OwlLayers.inkLayerMap(of: page)
            var tags = map
            if keepContent {
                for (key, value) in map where belongs(value) { tags[key] = target.id.uuidString }
            } else {
                guard let drawing = loadedInk(page.id), !damagedPages.contains(page.id) else { return false }
                let strokes = drawing.strokes.filter { !belongs(map[OwlLayers.strokeKey($0)]) }
                if strokes.count != drawing.strokes.count {
                    originals[page.id] = drawing
                    modified[page.id] = PKDrawing(strokes: strokes)
                }
                tags = map.filter { !belongs($0.value) }
            }
            if tags != map {
                next[i].extra["owlInkLayers"] = tags.isEmpty ? nil : .object(tags.mapValues(JSONValue.string))
            }
        }
        applyLayerChange(shared: localPage == nil ? remaining : nil, pages: next,
                         ink: modified, previousInk: originals, action: "删除图层")
        return true
    }

    private func registerPagesRestore(_ before: [NotebookPage], actionName: String) {
        undoManager.registerUndo(withTarget: self) { document in
            guard !document.isReadOnly else { return }
            let current = document.manifest.pages
            document.manifest.pages = before
            // Ink itself didn't change in a layer move: keep each page's current hash,
            // as registerPageRestore does, so undo doesn't roll it back.
            for index in document.manifest.pages.indices {
                if let now = current.first(where: { $0.id == document.manifest.pages[index].id }) {
                    document.manifest.pages[index].inkHash = now.inkHash
                }
            }
            document.structureChanged()
            NotificationCenter.default.post(name: .owlLayersDidChange, object: document.id)
            document.registerPagesRestore(current, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    /// Copy groups, video labels and connectors as a unit. Never let a
    /// new page or layer share the original's group or endpoint IDs.
    static func layerCopies(of items: [PageItem], layerID: UUID, master: Bool = false) -> [PageItem] {
        let pairs = OwlVideoItemPairs(items)
        var ids: [UUID: UUID] = [:], groups: [UUID: UUID] = [:]
        for item in items {
            guard ids[item.id] == nil else { return [] }
            ids[item.id] = UUID()
            if let group = item.owlGroupID, groups[group] == nil { groups[group] = UUID() }
        }
        return items.map { original in
            var copy = pairs.retargeted(original, copyIDs: ids)
            copy.owlGroupID = original.owlGroupID.flatMap { groups[$0] }
            copy.raw["layer"] = .string(layerID.uuidString)
            copy.raw["masterCopy"] = master ? .bool(true) : nil
            return OwlConnectorLayout.retargeted(copy, copyIDs: ids, offset: .zero)
        }
    }

    /// Only add/remove this one definition on redo/undo. Do not restore
    /// an old snapshot over unrelated layer renames or visibility changes.
    private func setDuplicateLayer(_ layer: OwlLayer, present: Bool) {
        var layers = OwlLayers.layers(notebook: id)
        if present {
            guard !layers.contains(where: { $0.id == layer.id }) else { return }
            layers.append(layer)
        } else {
            guard layers.count > 1, layers.contains(where: { $0.id == layer.id }) else { return }
            layers.removeAll { $0.id == layer.id }
        }
        OwlLayers.save(layers, notebook: id)
        undoManager.registerUndo(withTarget: self) { document in
            document.setDuplicateLayer(layer, present: !present)
        }
    }

    func duplicateLayer(_ copy: OwlLayer, on pageID: UUID, source: [PageItem], strokes: [PKStroke]) -> Bool {
        guard !isReadOnly, let index = index(of: pageID),
              !source.isEmpty || !strokes.isEmpty else { return false }
        let page = manifest.pages[index]
        let independent = OwlLayers.pageLayers(of: page) != nil
        let items = Self.layerCopies(of: source, layerID: copy.id)
        guard items.count == source.count else { return false }
        var ink: [UUID: PKDrawing] = [:]
        var newKeys: [String] = []
        if !strokes.isEmpty {
            guard let existing = loadedInk(pageID) else { return false }
            let copies = InkLasso.independentCopies(strokes, avoiding: existing.strokes)
            newKeys = copies.map(OwlLayers.strokeKey)
            ink[pageID] = PKDrawing(strokes: existing.strokes + copies)
        }
        let action = String(localized: "复制当前图层")
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping(); undoManager.setActionName(action) }
        guard updateLasso(ink: ink, items: items.isEmpty ? [:] : [pageID: page.items + items],
                          actionName: action) else { return false }
        if independent {
            editLayerDefinitions(OwlLayers.definitions(for: page, notebook: id) + [copy], localPage: page.id)
        } else {
            setDuplicateLayer(copy, present: true)
        }
        if !newKeys.isEmpty { setInkLayer(keysByPage: [pageID: newKeys], to: copy.id, actionName: action) }
        return true
    }

    /// Ordinary layers share their definition, never their content. Copy
    /// only the requested page. A master snapshot becomes a page object.
    func copyLayerItems(_ layer: OwlLayer, from sourcePage: UUID, to pageIDs: [UUID]) -> Int {
        guard !isReadOnly, !isSetAside, let i = index(of: sourcePage), layer.visible, !layer.locked else { return 0 }
        let page = pages[i]
        let raw = OwlLayers.definitions(for: page, notebook: id)
        guard raw.contains(layer), !layer.isMaster || layer.showsOn(pageID: sourcePage) else { return 0 }
        let source = layer.isMaster
            ? OwlLayers.masterItems(in: pages, notebook: id).filter { $0.raw["layer"]?.uuidValue == layer.id }
            : page.items.filter { OwlLayerLogic.resolve(tagged: $0.raw["layer"]?.stringValue, in: raw)?.id == layer.id }
        let targets = Set(pageIDs)
        guard !source.isEmpty, !targets.isEmpty else { return 0 }
        var next = pages
        for pageID in targets {
            guard let index = index(of: pageID) else { return 0 }
            let layers = OwlLayers.layers(forPage: pages[index], notebook: id)
            let destination = layer.isMaster ? layers.first(where: { !$0.isMaster })
                : layers.first(where: { $0.id == layer.id && !$0.isMaster })
            guard let destination, destination.visible, !destination.locked else { return 0 }
            let copies = Self.layerCopies(of: source, layerID: destination.id)
            guard copies.count == source.count else { return 0 }
            next[index].items += copies
        }
        applyLayerChange(shared: nil, pages: next, action: "复制图层到选定页")
        return source.count
    }

    /// The notebook's copy of the user's paper, made the first time a page uses it.
    func keepCopy(of paper: CustomPaper) async throws -> NotebookPaper {
        let kept = ([manifest.defaults.paper] + manifest.pages.map(\.notebookPaper)).lazy.compactMap { $0 }.first { $0.id == paper.id }
        if let kept, let file = kept.background.assetFile, FileManager.default.fileExists(atPath: package.assetURL(file).path(percentEncoded: false)) {
            return NotebookPaper(id: paper.id, background: kept.background, size: paper.size)
        }
        let file = try await package.importAsset(from: paper.url, ext: paper.url.pathExtension)
        return NotebookPaper(id: paper.id, background: paper.background(file: file), size: paper.size)
    }

    /// Changes that share a `run`, with no other step between them, are one undo step: a knob slid along, a button held.
    func updatePage(_ pageID: UUID, actionName: String, run: UUID? = nil, _ change: (inout NotebookPage) -> Void) {
        guard !isReadOnly, let index = index(of: pageID) else { return }
        let before = manifest.pages[index]
        change(&manifest.pages[index])
        structureChanged()
        if let run, let last = lastRun, last.id == run, last.page == pageID, last.step == undoManager.registrations { return }
        registerPageRestore(before, actionName: actionName)
        lastRun = run.map { ($0, pageID, undoManager.registrations) }
    }

    /// The ink's hash stays as the last save left it: the ink has undo steps of its own.
    private func registerPageRestore(_ page: NotebookPage, actionName: String) {
        undoManager.registerUndo(withTarget: self) { document in
            guard !document.isReadOnly else { return }
            guard let index = document.index(of: page.id) else {
                document.registerPageRestore(page, actionName: actionName)
                return
            }
            let current = document.manifest.pages[index]
            document.manifest.pages[index] = page
            document.manifest.pages[index].inkHash = current.inkHash
            document.structureChanged()
            document.registerPageRestore(current, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    // MARK: Notebook

    func rename(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isReadOnly, !trimmed.isEmpty, trimmed != manifest.title else { return }
        manifest.title = trimmed
        structureChanged()
    }

    func updateCover(_ cover: CoverSpec) {
        guard !isReadOnly, cover != manifest.cover else { return }
        manifest.cover = cover
        structureChanged()
    }

    /// Records the open in the manifest, so the library's Last Opened order survives the next index.
    func noteOpened() {
        guard !fileReadOnly else { return }
        manifest.library.lastOpenedAt = .now
        manifestVersion += 1
        scheduleSave(after: .seconds(5), coalesce: true)
    }

    func noteCurrentPage(_ index: Int) {
        guard !fileReadOnly, manifest.library.currentPage != index else { return }
        manifest.library.currentPage = index
        manifest.library.lastOpenedAt = .now
        manifestVersion += 1
        scheduleSave(after: .seconds(5), coalesce: true)
    }

    func addRecording(_ recording: RecordingEntry) {
        guard !isReadOnly else { return }
        manifest.recordings.append(recording)
        structureChanged()
    }

    /// Names a recording's audio in the manifest as it starts, saved at once, so quitting before Stop doesn't lose it.
    func beginRecording(_ recording: RecordingEntry) {
        guard !isReadOnly else { return }
        var recording = recording
        recording.device = package.root.deviceID
        manifest.unfinishedRecordings.append(recording)
        manifest.modifiedAt = .now
        manifestVersion += 1
        scheduleSave(after: .zero)
    }

    func checkpointRecordingPart(_ part: RecordingEntry) {
        guard !fileReadOnly, !isSetAside,
              let index = manifest.unfinishedRecordings.firstIndex(where: { $0.id == part.id }) else { return }
        var copy = part
        copy.device = package.root.deviceID
        manifest.unfinishedRecordings[index] = copy
        manifestVersion += 1
        scheduleSave(after: .zero)
    }

    /// Finish an already accepted recording even if read-only was toggled
    /// after Stop. Keep every part named until the whole batch is ready.
    func finishRecording(_ recording: RecordingEntry, parts: [RecordingEntry],
                         merge: @escaping @MainActor ([String], NotebookPackage) async -> String?) {
        guard !fileReadOnly, !isSetAside, !parts.isEmpty,
              parts.first?.id == recording.id else { return }
        let ids = Set(parts.map(\.id))
        guard ids.count == parts.count,
              ids.isSubset(of: Set(manifest.unfinishedRecordings.map(\.id))) else { return }
        perform { [self] in
            var candidates = [recording]
            if parts.count > 1 {
                if let file = await merge(parts.map(\.file), package) {
                    candidates[0].file = file
                } else {
                    candidates = parts.enumerated().map { index, part in
                        var copy = part
                        copy.extra["owlPartOf"] = .string(recording.id.uuidString)
                        copy.title = "\(recording.name) · 第 \(index + 1) 段"
                        return copy
                    }
                }
            }
            var completed: [RecordingEntry] = []
            for candidate in candidates {
                if let item = await package.finishRecording(candidate, keepingUnreadable: true) {
                    completed.append(item)
                }
            }
            guard !isSetAside else { return }
            manifest.unfinishedRecordings.removeAll { ids.contains($0.id) }
            manifest.recordings.append(contentsOf: completed)
            if completed.count < candidates.count {
                noteRecordingStopped("有录音片段缺少数据。已保留能找到的 \(completed.count) 段，请在录音列表核对。")
            } else if candidates.count > 1 {
                noteRecordingStopped("未能合成完整录音，已分成 \(completed.count) 段保留。请在录音列表逐段回听。")
            }
            structureChanged()
        }
    }

    func noteRecordingStopped(_ message: String) {
        note(.recordingStopped, message, replacing: [.recordingStopped])
    }

    /// One undo step. Its audio and transcript stay in the package until the editor closes, so undo has them to bring back.
    func removeRecording(_ id: UUID) {
        guard !isReadOnly, let index = manifest.recordings.firstIndex(where: { $0.id == id }) else { return }
        let recording = manifest.recordings.remove(at: index)
        structureChanged()
        recorder?.recordingRemoved(recording)
        undoManager.registerUndo(withTarget: self) { $0.restoreRecording(recording, at: index) }
        undoManager.setActionName(String(localized: "Delete Recording"))
    }

    private func restoreRecording(_ recording: RecordingEntry, at index: Int) {
        guard !isReadOnly, !manifest.recordings.contains(where: { $0.id == recording.id }) else { return }
        manifest.recordings.insert(recording, at: min(index, manifest.recordings.count))
        structureChanged()
        recorder?.recordingRestored(recording)
        undoManager.registerUndo(withTarget: self) { $0.removeRecording(recording.id) }
        undoManager.setActionName(String(localized: "Delete Recording"))
    }

    /// One undo step. Nothing, or only spaces, takes the name off.
    func renameRecording(_ id: UUID, to title: String?) {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed?.isEmpty == false ? trimmed : nil
        guard !isReadOnly, let index = manifest.recordings.firstIndex(where: { $0.id == id }), manifest.recordings[index].title != title else { return }
        let before = manifest.recordings[index].title
        manifest.recordings[index].title = title
        structureChanged()
        undoManager.registerUndo(withTarget: self) { $0.renameRecording(id, to: before) }
        undoManager.setActionName(String(localized: "Rename Recording"))
    }

    func setTranscript(_ file: String?, forRecording id: UUID) {
        guard !isReadOnly, let index = manifest.recordings.firstIndex(where: { $0.id == id }) else { return }
        manifest.recordings[index].transcriptFile = file
        structureChanged()
    }

    /// Favourite, lock, tag, trash and folder changes made from the library while this notebook is open. They are
    /// stamped, not dated: see `LibraryState.changedAt`.
    func updateLibraryState(_ change: (inout LibraryState) -> Void) {
        // Filing (folder/tags/favourite/read-only mirror) is filtered by
        // callers for user read-only; trash/restore stay allowed.
        guard !fileReadOnly else { return }
        let before = manifest.library
        change(&manifest.library)
        manifest.library.stamp(changesSince: before, at: .now)
        manifestVersion += 1
        scheduleSave()
        if manifest.library.isLocked != before.isLocked { recorder?.noteLockChanged() }
    }

    /// A change the library would write to a closed notebook's manifest, made here instead: a tag renamed everywhere,
    /// or a change that found the notebook opening.
    func applyLibraryChange(_ change: (inout NotebookManifest) -> Void) {
        guard !fileReadOnly else { return }
        var changed = manifest
        change(&changed)
        guard changed != manifest else { return }
        let wasLocked = manifest.library.isLocked
        manifest = changed
        manifestVersion += 1
        scheduleSave()
        onStructureChange?()
        if manifest.library.isLocked != wasLocked { recorder?.noteLockChanged() }
    }

    func dismissNotice(_ notice: DocumentNotice) {
        notices.removeAll { $0.id == notice.id }
    }

    func dismissNotices(_ kind: DocumentNotice.Kind) {
        notices.removeAll { $0.kind == kind }
    }

    /// A finger dragged on a page and drew nothing, because only the Pencil draws.
    func noteOnlyPencilDraws() {
        noteOnce(.onlyPencilDraws, String(localized: "Only Apple Pencil draws right now."))
    }

    /// A finger drew on an iPhone's page, where one finger writes and two scroll.
    func noteTwoFingersScroll() {
        noteOnce(.twoFingersScroll, String(localized: "One finger writes. Scroll and zoom with two fingers."))
    }

    /// Another device wrote in the notebook since, and so did this one: Keep Both, or closing it, keeps both.
    func noteNewerVersion() {
        noteOnce(.newerVersion, String(localized: "This notebook was changed on another device too. Keep Both keeps the older version as a conflicted copy, as closing it would."))
    }

    /// Keep Both kept the other version as a notebook of its own.
    func noteKeptCopy(_ message: String) {
        note(.keptCopy, message, replacing: [.newerVersion, .keptCopy])
    }

    /// Adds a notice of this kind unless one is showing already.
    private func noteOnce(_ kind: DocumentNotice.Kind, _ message: @autoclosure () -> String) {
        guard !notices.contains(where: { $0.kind == kind }) else { return }
        notices.append(DocumentNotice(kind: kind, message: message()))
    }

    /// Adds a notice in place of any of the `replacing` kinds.
    private func note(_ kind: DocumentNotice.Kind, _ message: String, replacing kinds: [DocumentNotice.Kind]) {
        notices.removeAll { kinds.contains($0.kind) }
        notices.append(DocumentNotice(kind: kind, message: message))
    }

    /// Nothing is unsaved, under way or being recorded, so a newer version can take its place.
    var canBeSetAside: Bool { !hasUnsavedChanges && pendingWork.isEmpty && activeSave == nil && recorder?.isRecording != true }

    func setAside() {
        isSetAside = true
        pendingSave?.cancel()
    }

    private func structureChanged() {
        manifestVersion += 1
        manifest.modifiedAt = .now
        scheduleSave()
        onStructureChange?()
    }

    // MARK: Work in flight

    /// Runs work that will add to the document, such as an import, so closing waits for it to land.
    func perform(_ work: @escaping @MainActor () async -> Void) {
        let token = UUID()
        pendingWork[token] = Task {
            await work()
            self.pendingWork[token] = nil
        }
    }

    func finishPendingWork() async {
        while let task = pendingWork.values.first { await task.value }
    }

    // MARK: Saving

    /// Debounced: each edit pushes the save back by `delay`, but never past `maxSaveLatency` after the first
    /// unsaved edit. With `coalesce`, an earlier pending save is never postponed.
    func scheduleSave(after delay: Duration? = nil, coalesce: Bool = false) {
        // Saving is not editing: edits made before read-only was switched
        // on, the read-only mirror and reading position still land.
        guard !fileReadOnly, !isSetAside else { return }
        if case .failed = saveState { return }
        #if DEBUG
        if SaveInterruption.holdsSaves { return }
        #endif
        let now = ContinuousClock.now
        let since = pendingSince ?? now
        var deadline = min(now + (delay ?? saveDelay), since + maxSaveLatency)
        if coalesce, let pendingDeadline { deadline = min(deadline, pendingDeadline) }
        pendingSince = since
        pendingDeadline = deadline
        pendingSave?.cancel()
        if saveState == .saved { saveState = .pending }
        pendingSave = Task { [self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else { return }
            pendingDeadline = nil
            pendingSince = nil
            await save()
        }
    }

    /// Writes dirty pages, then the manifest. Only one save runs at a time; a failed save keeps everything
    /// dirty and retries with backoff. Returns true when everything is on disk.
    @discardableResult
    func save() async -> Bool {
        if let activeSave {
            _ = await activeSave.value
            if !hasUnsavedChanges { return true }
        }
        guard !fileReadOnly, !isSetAside, hasUnsavedChanges else {
            if !fileReadOnly { saveState = .saved }
            return true
        }
        let task = Task { await performSave() }
        activeSave = task
        let result = await task.value
        activeSave = nil
        return result
    }

    struct PendingSave {
        let snapshot: SaveSnapshot
        let versions: [UUID: Int]
        let manifestVersion: Int
        let inkModifiedAt: Date?
    }

    /// The main-thread part of a save: value snapshots of the manifest and the dirty pages' ink.
    func makePendingSave() -> PendingSave {
        var versions: [UUID: Int] = [:]
        var dirtyInk: [UUID: PKDrawing] = [:]
        for (pageID, ink) in inks where ink.isDirty && index(of: pageID) != nil {
            dirtyInk[pageID] = ink.drawing
            versions[pageID] = ink.version
        }
        var snapshot = manifest
        if let inkModifiedAt { snapshot.modifiedAt = max(snapshot.modifiedAt, inkModifiedAt) }
        return PendingSave(snapshot: SaveSnapshot(manifest: snapshot, ink: dirtyInk), versions: versions,
                           manifestVersion: manifestVersion, inkModifiedAt: inkModifiedAt)
    }

    private func performSave() async -> Bool {
        pendingSave?.cancel()
        pendingDeadline = nil
        pendingSince = nil
        let interval = signposter.beginInterval("Save")
        saveState = .saving
        let pending = makePendingSave()
        signposter.emitEvent("Save snapshot taken")
        #if DEBUG
        SaveInterruption.saveStarting(inkPages: pending.snapshot.ink.count)
        #endif
        // 保存旁路操作日志 (J): a durable note of the save attempt beside
        // the package, trimmed once the snapshot lands. Best effort only —
        // the log never blocks or fails the save itself.
        let operationLog = OwlOperationLog(fileURL: package.url.appending(path: "owl-oplog.log"))
        let logEntry = try? operationLog.append(
            kind: "save",
            payload: "manifest=\(pending.manifestVersion) pages=\(pending.snapshot.manifest.pages.count) ink=\(pending.snapshot.ink.count)")
        do {
            let receipt = try await package.write(pending.snapshot)
            if let logEntry { try? operationLog.trim(throughSeq: logEntry.seq) }
            takeLaterFiling(receipt.manifest.library)
            for (pageID, version) in pending.versions {
                inks[pageID]?.savedVersion = version
                if inks[pageID]?.version == version, let hash = receipt.inkHashes[pageID], let index = index(of: pageID) {
                    manifest.pages[index].inkHash = hash
                }
            }
            if let written = pending.inkModifiedAt {
                if manifest.modifiedAt < written { manifest.modifiedAt = written }
                if inkModifiedAt == written { inkModifiedAt = nil }
                let inked = pending.versions.keys.filter { (receipt.inkHashes[$0] ?? nil) != nil }
                if !inked.isEmpty { onInkSaved?(inked, written) }
            }
            if let heaviest = receipt.inkBytes.values.max(), heaviest > heaviestEditedPage {
                heaviestEditedPage = heaviest
                undoManager.levelsOfUndo = UndoBudget.levels(forPageBytes: heaviest)
            }
            if manifestVersion == pending.manifestVersion { savedManifestVersion = pending.manifestVersion }
            failures = 0
            saveState = hasUnsavedChanges ? .pending : .saved
            if notices.contains(where: { $0.kind == .saveFailed }) { notices.removeAll { $0.kind == .saveFailed } }
            signposter.endInterval("Save", interval)
            let signature = IndexSignature(receipt.manifest)
            if signature != indexedSignature {
                indexedSignature = signature
                onSaved?(receipt.manifest)
            }
            if hasUnsavedChanges { scheduleSave() }
            #if DEBUG
            SaveInterruption.saved(self)
            #endif
            onWritten?()
            return !hasUnsavedChanges
        } catch {
            failures += 1
            let wait = min(retryBase * (1 << min(failures - 1, 6)), .seconds(60))
            saveState = .failed(error.localizedDescription, retryIn: wait)
            noteOnce(.saveFailed, String(localized: "Couldn't save your latest changes. OwlLuna will keep trying; nothing has been lost."))
            signposter.endInterval("Save", interval)
            pendingSave = Task { [self] in
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled else { return }
                if case .failed = saveState { saveState = .pending }
                await save()
            }
            return false
        }
    }

    /// Filing the save kept from the file, changed there after this document read it, is the document's too.
    private func takeLaterFiling(_ written: LibraryState) {
        let wasLocked = manifest.library.isLocked
        manifest.library.takeLaterChanges(from: written)
        if manifest.library.isLocked != wasLocked { recorder?.noteLockChanged() }
    }

    /// Saves everything now, retrying a few times. Used when the app moves to the background and on close.
    @discardableResult
    func flush(attempts: Int = 3) async -> Bool {
        for _ in 0..<attempts {
            if case .failed = saveState { saveState = .pending }
            if await save() { return true }
        }
        return !hasUnsavedChanges
    }

    /// Removes files of pages that are gone for good. Call after a successful flush when the editor closes.
    func collectGarbage() async {
        guard !hasUnsavedChanges, !isReadOnly, !isSetAside else { return }
        await package.collectGarbage(keeping: manifest)
    }
}

// MARK: - Page style defaults (ZoomNotes Page Settings)

extension NotebookDocument {
    /// Set as page default: new pages take this page's template, colour and size.
    /// A custom size rides in the defaults' extra keys, older builds keep it.
    static let owlStyleKeys = ["owlTexture", "owlLineSpacing", "owlLineWidth", "owlLineColour",
                               "owlMargin", "owlMarginColour", "owlMarginRadius", "owlSurroundColour"]

    func setPageDefault(from page: NotebookPage) {
        guard !isReadOnly, let template = page.template else { return }
        manifest.defaults.templateRaw = template.rawValue
        manifest.defaults.paperColorRaw = page.paperColorRaw
        manifest.defaults.paper = nil
        manifest.defaults.extra["owlDefaultSet"] = .bool(true)
        for key in Self.owlStyleKeys { manifest.defaults.extra[key] = page.extra[key] }
        if let match = PageSize.matching(page.size) {
            manifest.defaults.pageSizeRaw = match.size.rawValue
            manifest.defaults.extra["owlCustomSize"] = nil
            manifest.defaults.extra["owlLandscape"] = match.landscape ? .bool(true) : nil
        } else {
            manifest.defaults.extra["owlCustomSize"] = .array([
                .number(Double(page.size.width)), .number(Double(page.size.height)),
            ])
            manifest.defaults.extra["owlLandscape"] = nil
        }
        structureChanged()
    }

    /// The custom default size, when the reader set one.
    var owlCustomDefaultSize: CGSize? {
        guard let values = manifest.defaults.extra["owlCustomSize"]?.arrayValue?
            .compactMap(\.doubleValue), values.count == 2,
              values.allSatisfy({ $0.isFinite && $0 >= 100 }) else { return nil }
        return CGSize(width: values[0], height: values[1])
    }

    var owlDefaultLandscape: Bool {
        manifest.defaults.extra["owlLandscape"]?.boolValue == true
    }

    /// One page-style setting on a page (texture, line spacing, margins…),
    /// stored in the page's extra keys as one undo step.
    func setPageStyleValue(_ value: JSONValue?, key: String, forPage pageID: UUID) {
        updatePage(pageID, actionName: String(localized: "页面样式")) { page in
            page.extra[key] = value
        }
    }

    func pageStyleValue(key: String, forPage pageID: UUID) -> JSONValue? {
        pages.first { $0.id == pageID }?.extra[key]
    }
}
