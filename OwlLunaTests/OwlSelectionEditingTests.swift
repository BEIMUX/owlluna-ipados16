import XCTest
import PencilKit
import PDFKit
import AVFoundation
@testable import OwlLuna

final class OwlSelectionEditingTests: XCTestCase {
    @MainActor
    func testZoomWindowContinuationAndMargins() throws {
        let settings = ZoomWindow.Settings(leftMargin: 20, rightMargin: 400, topMargin: 10, bottomMargin: 20)
        var window = ZoomWindow(pageID: UUID(), pageSize: CGSize(width: 800, height: 1000),
                                center: .zero, size: CGSize(width: 200, height: 60),
                                lineHeight: 28, settings: settings)
        let stroke = CGRect(x: 184, y: 26, width: 6, height: 2)
        let start = try XCTUnwrap(window.continuation(after: stroke))
        XCTAssertEqual(start.band.minX, 20)
        XCTAssertFalse(window.advanceForNextStroke(startingAt: CGPoint(x: 190, y: 26), after: stroke))
        XCTAssertTrue(window.advanceForNextStroke(startingAt: CGPoint(x: 22, y: 26), after: stroke))
        XCTAssertEqual(window.rect.minX, stroke.maxX)
        window.move(to: CGPoint(x: 600, y: 10))
        XCTAssertEqual(window.rect.maxX, 400)
        XCTAssertTrue(window.newLine())
        XCTAssertEqual(window.rect.origin, CGPoint(x: 20, y: 38))
        window.move(to: CGPoint(x: 600, y: 1000))
        let last = window
        XCTAssertFalse(window.newLine())
        XCTAssertEqual(window, last)
    }

    @MainActor
    func testHeaderReservesBothControlGroups() {
        XCTAssertEqual(BarRoom.title(pane: 1024, trailing: 270, leading: 460), 204)
        XCTAssertEqual(BarRoom.title(pane: 390, trailing: 206, leading: 50), 44)
        XCTAssertNil(BarRoom.title(pane: 389, trailing: 206, leading: 50))
        XCTAssertNil(BarRoom.title(pane: 390, trailing: 206, leading: 50, lights: 40))
    }

    @MainActor
    func testLayerCopiesKeepTheRightVideoAndSeparateTheGroup() async throws {
        let bookmark = UUID(), group = UUID(), layer = UUID()
        var image = PageItem(content: .image(file: "shot.png"), center: .zero, size: CGSize(width: 300, height: 200))
        var label = PageItem(content: .link(.owlVideo(bookmark, label: "01:30")), center: .zero, size: CGSize(width: 90, height: 44))
        label.source = OwlVideoItemPairs.markSource
        image.source = OwlVideoItemPairs.markSource
        image.owlGroupID = group
        label.owlGroupID = group
        label.owlVideoShotID = image.id
        let result = NotebookDocument.layerCopies(of: [image, label], layerID: layer)
        XCTAssertEqual(result.count, 2)
        let copy = try XCTUnwrap(result.first), chip = try XCTUnwrap(result.last)
        XCTAssertNotEqual(copy.id, image.id)
        XCTAssertNotEqual(chip.id, label.id)
        XCTAssertEqual(copy.owlGroupID, chip.owlGroupID)
        XCTAssertNotNil(copy.owlGroupID)
        XCTAssertNotEqual(copy.owlGroupID, group)
        XCTAssertEqual(copy.raw["layer"]?.uuidValue, layer)
        XCTAssertEqual(chip.owlVideoShotID, copy.id)
        XCTAssertEqual(chip.link?.owlVideoID, bookmark)
        let single = try XCTUnwrap(NotebookDocument.layerCopies(of: [label], layerID: layer).first)
        XCTAssertNil(single.owlVideoShotID)
        XCTAssertTrue(NotebookDocument.layerCopies(of: [image, image], layerID: layer).isEmpty)
    }

    @MainActor
    func testNonDestructiveImageAttributesRoundTrip() async throws {
        var image = PageItem(content: .image(file: "photo.png"), center: .zero, size: CGSize(width: 100, height: 100))
        image.raw["owlOpacity"] = .number(0.4)
        XCTAssertEqual(image.owlOpacity, 1, "old pictures already include the baked opacity")
        image.owlOpacity = 0.7
        image.owlReflect(horizontal: true)
        let data = try image.json.serialized(pretty: false)
        var restored = try XCTUnwrap(PageItem(json: JSONValue.parse(data)))
        XCTAssertEqual(restored.owlOpacity, 0.7)
        XCTAssertEqual(restored.owlImageScale, CGSize(width: -1, height: 1))
        restored.owlOpacity = 1
        restored.owlReflect(horizontal: true)
        XCTAssertEqual(restored.owlImageScale, CGSize(width: 1, height: 1))
        XCTAssertEqual(restored.owlOpacity, 1)
        XCTAssertEqual(restored.assetFile, "photo.png")
    }

    @MainActor
    func testClonedStrokeRetainsGeometryButHasIndependentLayerKey() async throws {
        let points = [10, 20, 30].map { x in
            PKStrokePoint(location: CGPoint(x: CGFloat(x), y: 20), timeOffset: Double(x) / 100,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: path)
        let copies = InkLasso.independentCopies([stroke, stroke], avoiding: [stroke])
        let persisted = PKDrawing(strokes: [stroke] + copies).dataRepresentation()
        let drawing = try PKDrawing(data: persisted)
        XCTAssertEqual(Set(drawing.strokes.map(OwlLayers.strokeKey)).count, 3)
        for copy in copies {
            XCTAssertEqual(copy.randomSeed, stroke.randomSeed)
            XCTAssertEqual(copy.path.count, stroke.path.count)
            XCTAssertEqual(copy.renderBounds, stroke.renderBounds)
        }
    }

    @MainActor
    func testSubdocumentPreviewAndDeleteUndo() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: root.url) }
        let package = NotebookPackage(root: root, id: UUID())
        func blank() -> NotebookPage {
            NotebookPage(background: .template(.blank), paperColor: .white, size: CGSize(width: 600, height: 800))
        }
        var a = blank(), b = blank(), b2 = blank(), c = blank()
        b.owlParentID = a.id
        b2.owlParentID = a.id
        b2.owlSubDocID = b.id
        c.owlParentID = b.id
        func entry(_ page: NotebookPage, follow: Bool = false) -> PageItem {
            var item = PageItem(content: .subpage(page.id), center: CGPoint(x: 90, y: 120), size: OwlSubpageArt.defaultSize)
            item.subpageTitle = "同名"
            item.raw["owlSubFollow"] = .bool(follow)
            return item
        }
        func note(_ text: String) -> PageItem {
            PageItem(content: .text(TextBox(string: text)), center: CGPoint(x: 100, y: 80), size: CGSize(width: 120, height: 44))
        }
        let first = entry(b), following = entry(b, follow: true), second = entry(b2)
        a.items = [first, following, second]
        b.items = [note("一"), entry(c)]
        b2.items = [note("二")]
        c.items = [note("批注")]
        let originals = [a, b, c, b2]
        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        let manifest = NotebookManifest(id: package.id, title: "子文档", defaults: defaults, pages: originals)
        try await package.create(manifest)
        let doc = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        let session = EditorSession(document: doc, initialPageID: a.id)
        let other = EditorSession(document: doc, initialPageID: a.id)
        let undo = doc.undoManager
        undo.groupsByEvent = false
        session.enterSubpage(b.id, from: a.id, entryID: first.id)
        session.step(1)
        XCTAssertEqual(session.shownPage?.id, b2.id)
        XCTAssertTrue(other.owlSubReturns.isEmpty)
        session.leaveSubpage()
        XCTAssertEqual(session.shownPage?.id, a.id)
        let titles = LinkTitles(editorPages: doc.pages, session: session)
        XCTAssertEqual(titles.previews[first.id]?.lines, ["一"])
        XCTAssertEqual(titles.previews[following.id]?.lines, ["二"])
        XCTAssertEqual(titles.previews[second.id]?.number, 2)
        XCTAssertEqual(LinkTitles(editorPages: doc.pages, session: other).previews[following.id]?.lines, ["一"])
        XCTAssertTrue(session.owlDeletePages([b.id]))
        XCTAssertEqual(doc.pages[0].items.compactMap(\.subpageID), [b2.id, b2.id, b2.id])
        XCTAssertEqual(doc.pages[1].owlParentID, b2.id)
        XCTAssertFalse(session.owlDeletePages([b2.id]))
        undo.undo()
        XCTAssertEqual(doc.pages, originals)
        undo.redo()
        XCTAssertEqual(doc.pages[1].items, c.items)
        undo.undo()
        session.selection = ItemSelection(pageID: a.id, itemID: first.id)
        undo.beginUndoGrouping()
        session.owlRemoveSubpageEntry()
        undo.endUndoGrouping()
        XCTAssertEqual(doc.pages.count, 4)
        XCTAssertEqual(doc.pages[0].items.count, 2)
        undo.undo()
        XCTAssertEqual(doc.pages, originals)
        session.selection = ItemSelection(pageID: a.id, itemID: second.id)
        session.owlDeleteSubDocument()
        XCTAssertEqual(doc.pages.map(\.id), [a.id, c.id])
        XCTAssertTrue(doc.pages[0].items.isEmpty)
        XCTAssertEqual(doc.pages[1].owlParentID, a.id)
        undo.undo()
        XCTAssertEqual(doc.pages, originals)
        let saved = await doc.flush()
        XCTAssertTrue(saved)
        let reloaded = try await package.readManifest()
        XCTAssertEqual(reloaded.manifest.pages[2].items, c.items)
    }

    @MainActor
    func testSubdocumentTransferAndPDFCopyRoundTrip() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: root.url) }
        let package = NotebookPackage(root: root, id: UUID())
        var p1 = NotebookPage(background: .template(.blank), paperColor: .white, size: CGSize(width: 600, height: 800))
        var pdf1 = NotebookPage(background: .pdf(file: "course.pdf", index: 0), paperColor: .white, size: CGSize(width: 600, height: 800))
        let pdf2 = NotebookPage(background: .pdf(file: "course.pdf", index: 0), paperColor: .white, size: CGSize(width: 600, height: 800))
        let group = UUID()
        var g1 = PageItem(content: .text(TextBox(string: "甲")), center: CGPoint(x: 90, y: 90), size: CGSize(width: 80, height: 36))
        g1.owlGroupID = group
        var g2 = PageItem(content: .text(TextBox(string: "乙")), center: CGPoint(x: 190, y: 90), size: CGSize(width: 80, height: 36))
        g2.owlGroupID = group
        let keep = PageItem(content: .text(TextBox(string: "留存")), center: CGPoint(x: 90, y: 200), size: CGSize(width: 80, height: 36))
        p1.items = [g1, g2, keep]

        let origNoteID = UUID()
        pdf1.extra["owlPDFNotes"] = .array([.object([
            "id": .string(origNoteID.uuidString),
            "rect": .string("10,20,30,40"),
            "custom": .string("keep")
        ])])
        let innerLink = PageItem(content: .link(PageLink(target: pdf2.id, label: "页2")),
                                 center: CGPoint(x: 120, y: 120), size: CGSize(width: 90, height: 32))
        let outerLink = PageItem(content: .link(PageLink(target: p1.id, label: "外部")),
                                 center: CGPoint(x: 120, y: 180), size: CGSize(width: 90, height: 32))
        pdf1.items = [innerLink, outerLink]

        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        let manifest = NotebookManifest(id: package.id, title: "迁移复制", defaults: defaults, pages: [p1, pdf1, pdf2])
        try await package.create(manifest)
        let doc = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        let session = EditorSession(document: doc, initialPageID: p1.id)
        let undo = doc.undoManager
        undo.groupsByEvent = false

        _ = await doc.ink(p1.id)
        let points = [10, 20, 30].map { x in
            PKStrokePoint(location: CGPoint(x: CGFloat(x), y: 40), timeOffset: Double(x) / 100,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        undo.beginUndoGrouping()
        XCTAssertTrue(doc.updateInk([p1.id: PKDrawing(strokes: [stroke, stroke])], actionName: "写两笔"))
        undo.endUndoGrouping()

        // Move one of two same-key strokes plus g1 (must pull g2 along), then undo and redo.
        XCTAssertTrue(session.owlMoveSubpageContents(objects: [p1.id: [g1.id]], strokes: [p1.id: [0]]))
        XCTAssertEqual(doc.pages.count, 4)
        let childID = doc.pages[1].id
        XCTAssertEqual(doc.loadedInk(p1.id)?.strokes.count, 1)
        XCTAssertEqual(doc.loadedInk(childID)?.strokes.count, 1)
        XCTAssertEqual(Set(doc.pages[1].items.map(\.id)), [g1.id, g2.id])
        undo.undo()
        XCTAssertEqual(doc.pages.count, 3)
        XCTAssertEqual(doc.loadedInk(p1.id)?.strokes.count, 2)
        undo.redo()
        XCTAssertEqual(doc.pages.count, 4)

        // Convert root PDF pages into a subdocument and verify link remap + note ID refresh + reload.
        session.go(to: 2, animated: false)
        session.owlSubDocFromPDF(allPages: true)
        await doc.finishPendingWork()
        XCTAssertEqual(doc.pages.count, 6)
        let copied1 = doc.pages[3], copied2 = doc.pages[4]
        XCTAssertTrue(copied1.items.contains { $0.link?.target == copied2.id })
        XCTAssertTrue(copied1.items.contains { $0.link?.target == p1.id })
        let note = copied1.extra["owlPDFNotes"]?.arrayValue?.first?.objectValue
        XCTAssertNotNil(note?["id"]?.uuidValue)
        XCTAssertNotEqual(note?["id"]?.uuidValue, origNoteID)
        XCTAssertEqual(note?["custom"]?.stringValue, "keep")
        let saved = await doc.flush()
        XCTAssertTrue(saved)
        let reloaded = try await package.readManifest()
        XCTAssertEqual(reloaded.manifest.pages.count, 6)
        undo.undo()
        XCTAssertEqual(doc.pages.count, 4)
    }

    @MainActor
    func testExportSubdocumentPreviewExpandAndInkPreservation() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: root.url) }
        let package = NotebookPackage(root: root, id: UUID())
        let size = CGSize(width: 600, height: 800)
        var a = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        let a2 = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        var b1 = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        b1.owlParentID = a.id
        b1.owlSubDocID = b1.id
        b1.owlSubTitle = "子页"
        let hiddenBase = OwlLayer(name: "隐藏底", visible: false)
        let visibleTop = OwlLayer(name: "可见层", visible: true)
        b1.extra["owlPageLayers"] = try XCTUnwrap(OwlLayers.manifestValue([hiddenBase, visibleTop]))
        let entry = PageItem(content: .subpage(b1.id), center: CGPoint(x: 120, y: 120), size: OwlSubpageArt.defaultSize)
        a.items = [entry]
        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        let manifest = NotebookManifest(id: package.id, title: "展开导出", defaults: defaults, pages: [a, a2, b1])
        try await package.create(manifest)
        let doc = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        _ = await doc.ink(b1.id)
        let pts = [10, 20].map { x in
            PKStrokePoint(location: CGPoint(x: CGFloat(x), y: 50), timeOffset: Double(x) / 100,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: pts, creationDate: Date()))
        XCTAssertTrue(doc.updateInk([b1.id: PKDrawing(strokes: [stroke])], actionName: "子页笔迹"))

        let input = NotebookExporter.Input(document: doc).narrowed(to: 0...0)
        // Default: preview-only, must not broaden selection
        let defaultOptions = OwlExportOptions()
        XCTAssertFalse(defaultOptions.expandSubdocuments)
        let previewOut = defaultOptions.applied(to: input)
        XCTAssertEqual(previewOut.pages.map(\.id), [a.id])
        XCTAssertEqual(defaultOptions.subdocumentPlan(for: input).unexpandedPageCount, 1)

        // Expanded: pulls in b1 with unsaved in-memory ink preserved and return link on visibleTop layer
        var expandOptions = OwlExportOptions()
        expandOptions.expandSubdocuments = true
        let expandedOut = expandOptions.applied(to: input)
        XCTAssertEqual(expandedOut.pages.map(\.id), [a.id, b1.id])
        XCTAssertEqual(expandedOut.inMemoryInk[b1.id]?.strokes.count, 1)
        let back = try XCTUnwrap(expandedOut.pages[1].items.first { $0.link?.target == a.id && $0.link?.label == "返回父页" })
        XCTAssertEqual(back.raw["layer"]?.uuidValue, visibleTop.id)
    }

    @MainActor
    func testIndependentLayerUndoAndMasterVisibility() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: root.url) }
        let package = NotebookPackage(root: root, id: UUID())
        var pages = (0..<4).map { _ in
            NotebookPage(background: .template(.blank), paperColor: .white, size: CGSize(width: 600, height: 800))
        }
        let base = OwlLayer(name: "基础"), notes = OwlLayer(name: "笔记")
        let master = OwlLayer(name: "页眉", isMaster: true, excludedPageIDs: [pages[2].id])
        let shared = [base, notes, master]
        let layerID = notes.id.uuidString
        for i in pages.indices {
            var text = PageItem(content: .text(TextBox(string: "第\(i + 1)页")),
                                center: CGPoint(x: 70, y: 100), size: CGSize(width: 80, height: 42))
            text.raw["layer"] = .string(layerID)
            pages[i].items = [text]
        }
        var header = PageItem(content: .text(TextBox(string: "页眉")),
                              center: CGPoint(x: 200, y: 40), size: CGSize(width: 120, height: 40))
        header.raw["layer"] = .string(master.id.uuidString)
        pages[2].items += [header]
        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        var manifest = NotebookManifest(id: package.id, title: "独立层", defaults: defaults, pages: pages)
        manifest.extra["owlLayers"] = try XCTUnwrap(OwlLayers.manifestValue(shared))
        try await package.create(manifest)
        let doc = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        let undo = doc.undoManager
        undo.groupsByEvent = false
        let id = pages[1].id
        _ = await doc.ink(id)
        OwlLayers.setCurrent(notes.id, notebook: doc.id)
        let points = [10, 20, 30].map { x in
            PKStrokePoint(location: CGPoint(x: CGFloat(x), y: 110), timeOffset: Double(x) / 100,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        undo.beginUndoGrouping()
        XCTAssertTrue(doc.updateInk([id: PKDrawing(strokes: [stroke])], actionName: "写字"))
        doc.setIndependentLayers(true, pageID: id)
        undo.endUndoGrouping()
        let original = try XCTUnwrap(doc.loadedInk(id))
        let key = OwlLayers.strokeKey(stroke)
        XCTAssertEqual(OwlLayers.inkLayerMap(of: doc.pages[1])[key], layerID)
        var local = shared
        local[1].visible = false
        undo.beginUndoGrouping()
        doc.editLayerDefinitions(local, localPage: id)
        undo.endUndoGrouping()
        XCTAssertNil(doc.writableLayer(on: id))
        XCTAssertEqual(doc.writableLayer(on: pages[0].id)?.id, notes.id)
        XCTAssertTrue(OwlLayers.exportInk(original, page: doc.pages[1], notebook: doc.id).strokes.isEmpty)
        let output = doc.pages.map { OwlLayers.exportPage($0, allPages: doc.pages, notebook: doc.id) }
        XCTAssertEqual(output.map { $0.items.contains { $0.id == header.id } }, [true, true, false, true])
        XCTAssertEqual(output.map { $0.items.count }, [2, 1, 1, 2])
        undo.undo()
        XCTAssertEqual(doc.writableLayer(on: id)?.id, notes.id)
        undo.beginUndoGrouping()
        let deleted = await doc.removeLayer(notes, localPage: id, keepContent: false)
        undo.endUndoGrouping()
        XCTAssertTrue(deleted)
        XCTAssertEqual(doc.loadedInk(id)?.strokes.count, 0)
        XCTAssertTrue(doc.pages[1].items.isEmpty)
        XCTAssertEqual(doc.pages[0].items, pages[0].items)
        undo.undo()
        XCTAssertEqual(doc.loadedInk(id)?.strokes.count, 1)
        XCTAssertEqual(OwlLayers.inkLayerMap(of: doc.pages[1])[key], layerID)
        XCTAssertEqual(OwlLayers.pageLayers(of: doc.pages[1]), shared)
        XCTAssertEqual(doc.pages[1].items, pages[1].items)
        undo.redo()
        XCTAssertTrue(doc.pages[1].items.isEmpty)
        undo.undo()
        let saved = await doc.flush()
        XCTAssertTrue(saved)
        let reopened = try await package.readManifest()
        XCTAssertEqual(OwlLayers.pageLayers(of: reopened.manifest.pages[1]), shared)
        XCTAssertEqual(OwlLayers.inkLayerMap(of: reopened.manifest.pages[1])[key], layerID)
    }

    @MainActor
    func testProtectedLayerRetainsEntireScreenshotAndGroup() async {
        let base = OwlLayer(name: "base"), hidden = OwlLayer(name: "hidden", visible: false)
        let master = OwlLayer(name: "master", isMaster: true)
        let layers = [base, hidden, master]
        var shot = PageItem(content: .image(file: "shot.png"), center: .zero, size: CGSize(width: 100, height: 100))
        shot.source = OwlVideoItemPairs.markSource
        var label = PageItem(content: .link(.owlVideo(UUID(), label: "00:20")), center: .zero, size: CGSize(width: 80, height: 40))
        label.source = OwlVideoItemPairs.markSource
        label.owlVideoShotID = shot.id
        label.owlGroupID = UUID()
        var grouped = PageItem(content: .image(file: "photo.png"), center: .zero, size: shot.size)
        grouped.owlGroupID = label.owlGroupID
        grouped.raw["layer"] = .string(hidden.id.uuidString)
        let free = PageItem(content: .image(file: "editable.png"), center: .zero, size: shot.size)
        for layer in [hidden, master] {
            grouped.raw["layer"] = .string(layer.id.uuidString)
            XCTAssertEqual(PageItem.owlPageEditIDs([shot, label, grouped, free], layers: layers), [free.id])
        }
        grouped.raw["layer"] = nil
        grouped.owlLocked = true
        XCTAssertEqual(PageItem.owlPageEditIDs([shot, label, grouped, free], layers: layers), [free.id])
        grouped.owlLocked = false
        XCTAssertEqual(PageItem.owlPageEditIDs([shot, label, grouped], layers: layers), [shot.id, label.id, grouped.id])
    }

    @MainActor
    func testMediaScopeAndSharedPayload() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let package = NotebookPackage(root: root, id: UUID())
        try FileManager.default.createDirectory(at: package.assetsDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root.url) }
        let shared = Data("recording-fixture".utf8)
        let unreferenced = Data("library-only-fixture".utf8)
        try shared.write(to: package.assetsDirectory.appending(path: "a.m4a"))
        try unreferenced.write(to: package.assetsDirectory.appending(path: "b.m4a"))
        let recordings = ["a.m4a", "a.m4a", "b.m4a"].map {
            RecordingEntry(id: UUID(), file: $0, createdAt: Date(), duration: 1)
        }
        var page = NotebookPage(background: .template(.blank), paperColor: .white, size: CGSize(width: 350, height: 240))
        page.items = recordings.prefix(2).enumerated().map { index, recording in
            PageItem(content: .link(.owlRecording(id: recording.id, label: "录音")),
                     center: CGPoint(x: 100, y: 60 + CGFloat(index) * 55), size: CGSize(width: 100, height: 40))
        }
        let original = NotebookExporter.Input(title: "sample", pages: [page], inMemoryInk: [page.id: PKDrawing()],
                                             package: package, recordings: recordings)
        var filters = OwlExportOptions()
        var options = NotebookExporter.Options()
        options.area = .everything
        let visible = filters.applied(to: original)
        XCTAssertEqual(NotebookHTML.estimate(visible, area: .everything).mediaBytes, shared.count)
        let file = try await NotebookHTML.export(visible, options: options) { _ in }
        defer { ExportFolder.discard([file]) }
        let html = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(html.components(separatedBy: shared.base64EncodedString()).count, 2)
        XCTAssertTrue(html.contains("data-ref=\"audio-"))
        XCTAssertFalse(html.contains(unreferenced.base64EncodedString()))
        XCTAssertFalse(html.contains(recordings[2].id.uuidString))
        filters.shareEntireMediaLibrary = true
        let entire = filters.applied(to: original)
        XCTAssertEqual(NotebookHTML.estimate(entire, area: .everything).mediaBytes, shared.count + unreferenced.count)
        XCTAssertEqual(NotebookHTML.estimate(entire, area: .pageOnly).mediaBytes, shared.count)
        let small = try await NotebookHTML.export(entire, options: options, choice: .excludeMedia) { _ in }
        defer { ExportFolder.discard([small]) }
        let text = try String(contentsOf: small, encoding: .utf8)
        XCTAssertFalse(text.contains("<template id="))
        XCTAssertFalse(text.contains(shared.base64EncodedString()))
        filters.includeMedia = false
        var photo = PageItem(content: .image(file: "screen.png"), center: CGPoint(x: 120, y: 120),
                             size: CGSize(width: 100, height: 80))
        photo.raw["owlTimeAnchors"] = .array([])
        var poster = PageItem(content: .image(file: "poster.png"), center: CGPoint(x: 100, y: 100),
                              size: CGSize(width: 40, height: 40))
        poster.localVideoFile = "movie.mp4"
        var sample = original
        sample.pages[0].items += [photo, poster]
        let redacted = filters.applied(to: sample)
        XCTAssertEqual(redacted.pages[0].items.map(\.id), [photo.id])
        XCTAssertNil(redacted.pages[0].items.first?.raw["owlTimeAnchors"])
        XCTAssertTrue(redacted.recordings.isEmpty)
        XCTAssertEqual(NotebookHTML.estimate(redacted, area: .everything).mediaBytes, 0)
        XCTAssertEqual(sample.pages[0].items.count, 4)
    }

    @MainActor
    func testVisibleVideoTimesInExport() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let package = NotebookPackage(root: root, id: UUID())
        let visible = OwlLayer(name: "lesson"), hidden = OwlLayer(name: "hidden", visible: false)
        var page = NotebookPage(background: .template(.blank), paperColor: .white, size: CGSize(width: 350, height: 240))
        page.extra["owlPageLayers"] = try XCTUnwrap(OwlLayers.manifestValue([visible, hidden]))
        let yt = OwlVideoSource(id: UUID(), title: "lesson <one>",
            location: .youtube(videoID: "AAAAAAAAAAA", playlistID: "PL1234567890", initialIndex: 1))
        let card = OwlVideoSource(id: UUID(), title: "web",
            location: .direct(url: try XCTUnwrap(URL(string: "https://example.org/course#lesson"))), isWebCard: true)
        let point: JSONValue = .object(["source": .string(yt.id.uuidString), "ms": .number(201800),
            "episode": .number(3), "videoID": .string("BBBBBBBBBBB")])
        var item = PageItem(content: .text(TextBox(string: "lesson")), center: CGPoint(x: 100, y: 80),
                            size: CGSize(width: 100, height: 40))
        item.raw["layer"] = .string(visible.id.uuidString)
        item.raw["owlTimeAnchors"] = .array([point, .object(["source": .string(card.id.uuidString),
                                                       "ms": .number(7654), "origin": .string("manual")])])
        func link(_ name: String, x: CGFloat, layer: OwlLayer) throws -> PageItem {
            let url = try XCTUnwrap(URL(string: "https://example.org/" + name))
            var result = PageItem(content: .link(PageLink(.web(url), label: name)), center: CGPoint(x: x, y: 175),
                                  size: CGSize(width: 110, height: 36))
            result.raw["layer"] = .string(layer.id.uuidString)
            return result
        }
        page.items = [item, try link("hidden-private", x: 110, layer: hidden),
                      try link("outside-private", x: 1200, layer: visible),
                      try link("shown-public", x: 230, layer: visible)]
        let input = NotebookExporter.Input(title: "sample", pages: [page], inMemoryInk: [page.id: PKDrawing()],
            package: package, videos: OwlVideoLibrary(sources: [yt, card]))
        let output = try await NotebookHTML.export(input, options: NotebookExporter.Options()) { _ in }
        defer { ExportFolder.discard([output]) }
        let html = try String(contentsOf: output, encoding: .utf8)
        XCTAssertTrue(html.contains("href=\"#times-0-0\""))
        XCTAssertTrue(html.contains("v=BBBBBBBBBBB"))
        XCTAssertTrue(html.contains("t=201s"))
        XCTAssertTrue(html.contains("lesson &lt;one&gt;"))
        XCTAssertTrue(html.contains("href=\"https://example.org/course#lesson\""))
        XCTAssertFalse(html.contains("data-direct="))
        XCTAssertFalse(html.contains("hidden-private"))
        XCTAssertFalse(html.contains("outside-private"))
        XCTAssertTrue(html.contains("shown-public"))
        let prefix = try XCTUnwrap(html.range(of: "id=\"owl-data\">"))
        let body = html[prefix.upperBound...]
        let suffix = try XCTUnwrap(body.range(of: "</script>"))
        let object = try JSONValue.parse(Data(body[..<suffix.lowerBound].utf8))
        let links = try XCTUnwrap(object["links"]?.arrayValue)
        XCTAssertEqual(links.count, 3)
        XCTAssertEqual(links.compactMap { $0["milliseconds"]?.intValue }, [201800, 7654])
        XCTAssertEqual(links.compactMap { $0["videoID"]?.stringValue }, ["BBBBBBBBBBB"])

        var options = OwlExportOptions()
        options.includeLinks = false
        let removed = options.applied(to: input)
        XCTAssertTrue(ExportLinks(removed).timeTargets(for: item, pageID: page.id).isEmpty)
        XCTAssertNil(ExportLinks(removed).hotspotLink(for: page.items[3]))
        XCTAssertEqual(OwlNotebookVideo.anchors(of: item).count, 2)
        var everything = NotebookExporter.Options()
        everything.area = .everything
        let redacted = try await NotebookHTML.export(removed, options: everything) { _ in }
        defer { ExportFolder.discard([redacted]) }
        let privateHTML = try String(contentsOf: redacted, encoding: .utf8)
        XCTAssertFalse(privateHTML.contains("BBBBBBBBBBB"))
        XCTAssertFalse(privateHTML.contains("AAAAAAAAAAA"))
        XCTAssertFalse(privateHTML.contains("example.org/"))

        var one = input
        item.raw["owlTimeAnchors"] = .array([point])
        page.items = [item]
        one.pages = [page]
        var pdfOptions = NotebookExporter.Options()
        pdfOptions.searchable = false
        let pdf = try await NotebookExporter.export(one, options: pdfOptions) { _ in }
        defer { ExportFolder.discard([pdf]) }
        let document = try XCTUnwrap(PDFDocument(url: pdf))
        let first = try XCTUnwrap(document.page(at: 0))
        let urls = first.annotations.compactMap { ($0.action as? PDFActionURL)?.url ?? $0.url }
        XCTAssertEqual(urls.count, 1)
        XCTAssertTrue(urls.first?.absoluteString.contains("v=BBBBBBBBBBB") == true)
        XCTAssertTrue(urls.first?.absoluteString.contains("t=201s") == true)
    }

    @MainActor
    func testEditorFilePlacementAndScreenshotPair() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = NotebookPackage(root: StorageRoot(url: folder), id: UUID())
        let size = CGSize(width: 500, height: 600)
        let first = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        let other = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        let manifest = NotebookManifest(id: package.id, title: "插入文件", defaults: defaults, pages: [first, other])
        try await package.create(manifest)
        let document = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        let session = EditorSession(document: document, initialPageID: other.id)
        let pdf = folder.appending(path: "test.PDF")
        let bounds = CGRect(origin: .zero, size: size)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: pdf) { context in
            context.beginPage()
            context.beginPage()
        }
        try await session.insertPageFile(pdf, kind: .classify(pdf), pageID: first.id,
                                         password: { _ in nil }, progress: { _ in })
        XCTAssertEqual(document.pages.count, 4)
        XCTAssertEqual(document.pages.last?.id, other.id)
        if case .pdf(_, let index) = document.pages[2].background { XCTAssertEqual(index, 1) }
        else { XCTFail("Missing second PDF page") }
        let picture = UIGraphicsImageRenderer(size: size).image { renderer in
            UIColor.blue.setFill()
            renderer.fill(bounds)
        }
        let image = folder.appending(path: "test.png")
        try XCTUnwrap(picture.pngData()).write(to: image)
        try await session.insertPageFile(image, kind: .classify(image), pageID: first.id,
                                         password: { _ in nil }, progress: { _ in })
        XCTAssertEqual(document.pages[0].items.count, 1)
        let link = PageLink.owlVideo(UUID(), label: "01:13")
        let placed = try await session.addVideoMark(picture: picture, link: link, pageID: first.id)
        XCTAssertTrue(placed)
        let items = document.pages[0].items
        XCTAssertEqual(items.count, 3)
        let shotID = try XCTUnwrap(items.last?.owlVideoShotID)
        let shot = try XCTUnwrap(items.first { $0.id == shotID })
        let name = try XCTUnwrap(shot.assetFile)
        XCTAssertNotNil(UIImage(contentsOfFile: package.assetURL(name).path(percentEncoded: false)))
        do {
            try await session.insertPageFile(pdf, kind: .pdf, pageID: UUID(), password: { _ in nil }, progress: { _ in })
            XCTFail("Removed target should not redirect to the current page")
        } catch is OwlDocumentError {}
        XCTAssertEqual(document.pages.count, 4)
    }

    @MainActor
    func testVideoPanelCopiesAndSingleAnchorUndo() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let package = NotebookPackage(root: root, id: UUID())
        let layer = OwlLayer(name: "练习")
        var first = NotebookPage(background: .template(.blank), paperColor: .white, size: CGSize(width: 500, height: 600))
        var next = NotebookPage(background: .template(.blank), paperColor: .white, size: first.size)
        first.extra["owlPageLayers"] = try XCTUnwrap(OwlLayers.manifestValue([layer]))
        next.extra["owlPageLayers"] = first.extra["owlPageLayers"]
        let source = try OwlVideoSource.fromLink("https://youtu.be/BBBBBBBBBBB")
        let mark = OwlVideoBookmark(sourceID: source.id, milliseconds: 201800, pageID: first.id)
        var shot = PageItem(content: .image(file: "lesson.png"), center: CGPoint(x: 180, y: 170),
                            size: CGSize(width: 240, height: 160))
        shot.source = OwlVideoItemPairs.markSource
        var chip = PageItem(content: .link(.owlVideo(mark.id, label: mark.chipLabel)),
                            center: CGPoint(x: 130, y: 118), size: CGSize(width: 96, height: 44))
        chip.source = OwlVideoItemPairs.markSource
        chip.owlVideoShotID = shot.id
        first.items = [shot, chip]
        let copies = NotebookDocument.layerCopies(of: first.items, layerID: layer.id)
        let copy = try XCTUnwrap(copies.last)
        var note = PageItem(content: .text(TextBox(string: "和弦")), center: CGPoint(x: 140, y: 350),
                            size: CGSize(width: 120, height: 40))
        let a: JSONValue = .object(["source": .string(source.id.uuidString), "ms": .number(1000)])
        let b: JSONValue = .object(["source": .string(source.id.uuidString), "ms": .number(2000)])
        note.raw["owlTimeAnchors"] = .array([a, b])
        next.items = copies + [note]
        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        var manifest = NotebookManifest(id: package.id, title: "练习", defaults: defaults, pages: [first, next])
        let library = OwlVideoLibrary(sources: [source], bookmarks: [mark])
        manifest.extra[NotebookManifest.owlVideoKey] = try JSONValue.parse(JSONEncoder().encode(library))
        let document = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        let controller = OwlNotebookVideo()
        let panel = controller.panelIndex(document: document)
        XCTAssertEqual(panel.rows.count, 4)
        let row = try XCTUnwrap(panel.rows.first { $0.id.item == copy.id })
        let bound = try XCTUnwrap(panel.rows.first { $0.id.item == note.id && $0.id.anchorSlot == 0 })
        XCTAssertEqual(row.id.page, next.id)
        XCTAssertEqual(row.chip?.id, mark.id)
        let undo = document.undoManager
        undo.groupsByEvent = false
        defer { OwlUserReadOnly.set(false, for: package.id) }
        OwlUserReadOnly.set(true, for: package.id)
        XCTAssertFalse(controller.removeTime(row, document: document))
        OwlUserReadOnly.set(false, for: package.id)
        undo.beginUndoGrouping()
        XCTAssertTrue(controller.removeTime(row, document: document))
        undo.endUndoGrouping()
        XCTAssertFalse(controller.removeTime(row, document: document))
        XCTAssertEqual(document.pages[0].items.map(\.id), [shot.id, chip.id])
        XCTAssertEqual(document.pages[1].items.map(\.id), [copies[0].id, note.id])
        XCTAssertEqual(document.manifest.owlVideoLibrary?.bookmarks, [mark])
        undo.undo()
        XCTAssertEqual(controller.panelIndex(document: document).rows, panel.rows)
        undo.redo()
        XCTAssertEqual(controller.panelIndex(document: document).rows.count, 3)
        undo.beginUndoGrouping()
        XCTAssertTrue(controller.removeTime(bound, document: document))
        undo.endUndoGrouping()
        XCTAssertFalse(controller.removeTime(bound, document: document))
        let retained = try XCTUnwrap(document.pages[1].items.last)
        XCTAssertEqual(retained.id, note.id)
        XCTAssertEqual(retained.raw["owlTimeAnchors"], .array([b]))
        undo.undo()
        undo.undo()
        XCTAssertEqual(controller.panelIndex(document: document).rows, panel.rows)
    }

    @MainActor
    func testManualPlaylistLessonSurvivesExport() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let package = NotebookPackage(root: root, id: UUID())
        var page = NotebookPage(background: .template(.blank), paperColor: .white, size: CGSize(width: 350, height: 240))
        let list = try OwlVideoSource.fromLink("https://www.youtube.com/playlist?list=PL1234567890&index=3")
        let id = try XCTUnwrap(list.manualYouTubeLesson("https://youtu.be/BBBBBBBBBBB?t=55"))
        let clock = OwlVideoClockID(load: UUID(), navigation: UUID(), seek: 1, episode: 3, videoID: "AAAAAAAAAAA")
        let lesson = clock.markLesson(manualVideoID: id)
        XCTAssertNil(lesson.episode)
        let confirmed = try XCTUnwrap(lesson.videoID)
        var item = PageItem(content: .text(TextBox(string: "练习")), center: CGPoint(x: 100, y: 80),
                            size: CGSize(width: 100, height: 40))
        item.raw["owlTimeAnchors"] = .array([.object(["source": .string(list.id.uuidString),
            "ms": .number(201800), "origin": .string("manual"), "videoID": .string(confirmed)])])
        page.items = [item]
        let input = NotebookExporter.Input(title: "lesson", pages: [page], inMemoryInk: [page.id: PKDrawing()],
            package: package, videos: OwlVideoLibrary(sources: [list]))
        var options = NotebookExporter.Options()
        options.searchable = false
        let pdf = try await NotebookExporter.export(input, options: options) { _ in }
        defer { ExportFolder.discard([pdf]) }
        let first = try XCTUnwrap(PDFDocument(url: pdf)?.page(at: 0))
        let urls = first.annotations.compactMap { ($0.action as? PDFActionURL)?.url ?? $0.url }
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(urls.first?.path, "/watch")
        XCTAssertEqual(urls.first?.query, "v=BBBBBBBBBBB&list=PL1234567890&t=201s")
        let output = try await NotebookHTML.export(input, options: options) { _ in }
        defer { ExportFolder.discard([output]) }
        let html = try String(contentsOf: output, encoding: .utf8)
        XCTAssertTrue(html.contains("v=BBBBBBBBBBB"))
        XCTAssertTrue(html.contains("t=201s"))
        XCTAssertFalse(html.contains("AAAAAAAAAAA"))
    }

    @MainActor
    func testClipKeepsInkPairsAndIndependentCopies() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: root.url) }
        let package = NotebookPackage(root: root, id: UUID())
        var page = NotebookPage(background: .template(.blank), paperColor: .white, size: CGSize(width: 600, height: 800))
        let layer = OwlLayer(name: "剪辑")
        page.extra["owlPageLayers"] = try XCTUnwrap(OwlLayers.manifestValue([layer]))
        let source = try OwlVideoSource.fromLink("https://youtu.be/BBBBBBBBBBB")
        let mark = OwlVideoBookmark(sourceID: source.id, milliseconds: 73420, pageID: page.id)
        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        var manifest = NotebookManifest(id: package.id, title: "剪辑", defaults: defaults, pages: [page])
        let videos = OwlVideoLibrary(sources: [source], bookmarks: [mark])
        manifest.extra[NotebookManifest.owlVideoKey] = try JSONValue.parse(JSONEncoder().encode(videos))
        try await package.create(manifest)
        let document = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        let session = EditorSession(document: document)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 40)).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        }
        let file = try await package.writeAsset(image, ext: "png")
        var shot = PageItem(content: .image(file: file), center: CGPoint(x: 90, y: 100), size: CGSize(width: 120, height: 80))
        var chip = PageItem(content: .link(.owlVideo(mark.id, label: mark.chipLabel)),
                            center: CGPoint(x: 90, y: 48), size: CGSize(width: 110, height: 44))
        shot.source = OwlVideoItemPairs.markSource
        chip.source = shot.source
        shot.owlGroupID = UUID()
        chip.owlGroupID = shot.owlGroupID
        chip.owlVideoShotID = shot.id
        let text = PageItem(content: .text(TextBox(string: "第一行\n第二行")),
                            center: CGPoint(x: 100, y: 200), size: CGSize(width: 150, height: 60))
        let points = [20, 30, 40].map { x in
            PKStrokePoint(location: CGPoint(x: CGFloat(x), y: 250), timeOffset: Double(x) / 100,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        let clip = try OwlClip.snapshot(items: [shot, chip, text], ink: PKDrawing(strokes: [stroke]),
                                        notebook: document.id, folder: package.assetsDirectory)
        XCTAssertEqual(clip.resources?[file], image)
        XCTAssertNotNil(clip.thumbnailPNG)
        let undo = document.undoManager
        undo.groupsByEvent = false
        for x in [170, 420] {
            let target = OwlClipDrop(pageID: page.id, point: CGPoint(x: CGFloat(x), y: 320))
            undo.beginUndoGrouping()
            let partial = try await session.owlPlaceClip(clip, at: target)
            undo.endUndoGrouping()
            XCTAssertFalse(partial)
        }
        let items = document.pages[0].items
        XCTAssertEqual(items.count, 6)
        guard items.count == 6 else { return }
        XCTAssertEqual(Set(items.map(\.id)).count, 6)
        XCTAssertEqual(items[0].assetFile, file)
        XCTAssertEqual(items[3].assetFile, file)
        XCTAssertEqual(items[1].owlVideoShotID, items[0].id)
        XCTAssertEqual(items[4].owlVideoShotID, items[3].id)
        XCTAssertEqual(items[4].link?.owlVideoID, mark.id)
        XCTAssertEqual(items[4].owlGroupID, items[3].owlGroupID)
        XCTAssertNotEqual(items[0].owlGroupID, items[3].owlGroupID)
        XCTAssertEqual(items[3].center.x - items[0].center.x, 250, accuracy: 0.01)
        XCTAssertEqual(document.loadedInk(page.id)?.strokes.count, 2)
        undo.undo()
        XCTAssertEqual(document.pages[0].items.count, 3)
        XCTAssertEqual(document.loadedInk(page.id)?.strokes.count, 1)
        undo.redo()
        XCTAssertEqual(document.pages[0].items.count, 6)
        XCTAssertEqual(document.loadedInk(page.id)?.strokes.count, 2)
        var invalid = clip
        invalid.itemJSON.append("not-json")
        XCTAssertThrowsError(try invalid.decodeSelection())
        var repeated = clip
        repeated.itemJSON.append(clip.itemJSON[0])
        XCTAssertThrowsError(try repeated.decodeSelection())
    }

    @MainActor
    func testSymbolThreeIndependentArrowsAndMixedUndo() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: root.url) }
        let package = NotebookPackage(root: root, id: UUID())
        var page = NotebookPage(background: .template(.blank), paperColor: .white, size: CGSize(width: 600, height: 800))
        let layer = OwlLayer(name: "符号")
        page.extra["owlPageLayers"] = try XCTUnwrap(OwlLayers.manifestValue([layer]))
        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        let manifest = NotebookManifest(id: package.id, title: "符号", defaults: defaults, pages: [page])
        try await package.create(manifest)
        let document = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        let session = EditorSession(document: document)
        let a = PageItem(content: .shape(OwlShapeSpec()), center: CGPoint(x: 30, y: 20), size: CGSize(width: 40, height: 30))
        let b = PageItem(content: .shape(OwlShapeSpec()), center: CGPoint(x: 130, y: 20), size: a.size)
        var arrow = OwlConnectorSpec()
        arrow.sourceID = a.id
        arrow.targetID = b.id
        arrow.waypoints = [CGPoint(x: 0.5, y: 20)]
        let line = PageItem(content: .connector(arrow), center: CGPoint(x: 80, y: 20), size: CGSize(width: 60, height: 40))
        let source = OwlConnectorLayout.reconciled([a, b, line])
        let pack = try OwlSymbolPack.snapshot(items: source, ink: nil, notebook: document.id, folder: package.assetsDirectory)
        let archive = OwlSymbolArchive(directory: root.url.appendingPathComponent("Symbols"), defaults: try XCTUnwrap(
            UserDefaults(suiteName: UUID().uuidString)))
        try archive.edit { $0.insert(pack, at: 0) }
        let clip = try pack.selection(includeMovie: false)
        let undo = document.undoManager
        undo.groupsByEvent = false
        for x in [100, 300, 500] {
            undo.beginUndoGrouping()
            let drop = OwlClipDrop(pageID: page.id, point: CGPoint(x: CGFloat(x), y: 180))
            let partial = try await session.owlPlaceClip(clip, at: drop, asSymbol: true)
            undo.endUndoGrouping()
            XCTAssertFalse(partial)
        }
        let placed = document.pages[0].items
        XCTAssertEqual(placed.count, 9)
        guard placed.count == 9 else { return }
        XCTAssertEqual(Set(placed.map(\.id)).count, 9)
        XCTAssertEqual(Set(placed.compactMap(\.owlGroupID)).count, 3)
        for i in [0, 3, 6] {
            XCTAssertEqual(placed[i].owlGroupID, placed[i + 1].owlGroupID)
            XCTAssertEqual(placed[i].owlGroupID, placed[i + 2].owlGroupID)
            XCTAssertEqual(placed[i + 2].connector?.sourceID, placed[i].id)
            XCTAssertEqual(placed[i + 2].connector?.targetID, placed[i + 1].id)
        }
        undo.beginUndoGrouping()
        document.updateItems(onPage: page.id, actionName: "移动中间一组") { items in
            for index in 3...5 { items[index].center.y += 65 }
        }
        undo.endUndoGrouping()
        let moved = document.pages[0].items
        XCTAssertEqual(moved[2].connector, placed[2].connector)
        XCTAssertEqual(moved[8].connector, placed[8].connector)
        XCTAssertEqual(try XCTUnwrap(moved[5].connector).freeStart.y,
                       try XCTUnwrap(placed[5].connector).freeStart.y + 65, accuracy: 0.01)
        let points = [920, 940, 960].map { x in
            PKStrokePoint(location: CGPoint(x: CGFloat(x), y: 150), timeOffset: Double(x) / 100,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        let mixed = try OwlSymbolPack.snapshot(items: source, ink: PKDrawing(strokes: [stroke]),
                                               notebook: document.id, folder: package.assetsDirectory)
        let target = OwlClipDrop(pageID: page.id, point: CGPoint(x: 300, y: 500))
        undo.beginUndoGrouping()
        _ = try await session.owlPlaceClip(mixed.selection(includeMovie: false), at: target, asSymbol: true)
        undo.endUndoGrouping()
        let withInk = document.pages[0].items
        XCTAssertEqual(withInk.count, 12)
        guard withInk.count == 12 else { return }
        XCTAssertLessThan(withInk[9].size.width, a.size.width)
        XCTAssertGreaterThan(try XCTUnwrap(document.loadedInk(page.id)).bounds.minX, withInk[10].center.x + 200)
        undo.undo()
        XCTAssertEqual(document.pages[0].items, moved)
        XCTAssertEqual(document.loadedInk(page.id)?.strokes.count, 0)
        _ = try archive.update(pack.id, .remove)
        XCTAssertTrue(try archive.read().isEmpty)
        let saved = await document.flush()
        XCTAssertTrue(saved)
        let load = try await package.readManifest()
        let reopened = NotebookDocument(package: package, load: load)
        let editor = EditorSession(document: reopened)
        let restored = reopened.pages[0].items
        XCTAssertEqual(restored.map(\.id), moved.map(\.id))
        XCTAssertEqual(restored.map(\.connector), moved.map(\.connector))
        for i in [0, 3, 6] {
            editor.owlReselect(pageID: page.id, ids: Set(moved[i...(i + 2)].map(\.id)))
            editor.owlUngroupTargets()
            XCTAssertEqual(reopened.pages[0].items.compactMap(\.owlGroupID).count, 6 - i)
        }
    }

    @MainActor
    func testSymbolMovieRequiresConsentAndSafeAssetNames() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        let movie = Data("simulated file payload".utf8)
        try image.write(to: folder.appending(path: "cover.png"))
        try movie.write(to: folder.appending(path: "clip.mov"))
        var item = PageItem(content: .image(file: "cover.png"), center: CGPoint(x: 60, y: 60),
                            size: CGSize(width: 80, height: 60))
        item.localVideoFile = "clip.mov"
        let pack = try OwlSymbolPack.snapshot(items: [item], ink: nil, notebook: UUID(), folder: folder)
        XCTAssertEqual(Set(pack.assets.keys), ["cover.png"])
        let full = try pack.embeddingMovies(in: folder)
        XCTAssertEqual(try full.selection(includeMovie: true).resources?["clip.mov"], movie)
        let poster = try full.selection(includeMovie: false)
        XCTAssertEqual(poster.resources?["cover.png"], image)
        XCTAssertNil(poster.resources?["clip.mov"])
        var damaged = full
        damaged.assets["cover.png"] = "%%%"
        XCTAssertThrowsError(try damaged.selection(includeMovie: true))
        damaged = full
        damaged.assets["../unrelated"] = "AA=="
        XCTAssertNil(try damaged.selection(includeMovie: true).resources?["../unrelated"])
        item.localVideoFile = "../clip.mov"
        damaged.itemJSONs = [String(decoding: try item.json.serialized(pretty: false), as: UTF8.self)]
        XCTAssertThrowsError(try damaged.selection(includeMovie: true))
    }

    @MainActor
    func testMixedReplacementUndoAndRedo() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let package = NotebookPackage(root: root, id: UUID())
        var page = NotebookPage(background: .template(.blank), paperColor: .white, size: CGSize(width: 350, height: 240))
        let original = PageItem(content: .text(TextBox(string: "original")), center: CGPoint(x: 120, y: 120),
                                size: CGSize(width: 70, height: 40))
        let replacement = PageItem(content: .text(TextBox(string: "copy")), center: original.center, size: original.size)
        page.items = [original]
        let layer = OwlLayer(name: "base"), locked = OwlLayer(name: "locked", locked: true)
        let layers = [layer, locked]
        page.extra["owlPageLayers"] = try XCTUnwrap(OwlLayers.manifestValue(layers))
        let points = [10, 20, 30].map { x in
            PKStrokePoint(location: CGPoint(x: CGFloat(x), y: 20), timeOffset: Double(x) / 100,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: path)
        let copies = InkLasso.independentCopies([stroke, stroke], avoiding: [stroke])
        let first = PKDrawing(strokes: [stroke, copies[0]])
        let key = InkLasso.key(copies[0])
        let tags = [key: locked.id.uuidString]
        page.extra["owlInkLayers"] = .object([key: .string(locked.id.uuidString)])
        XCTAssertNil(InkLasso.replacementParts(first, selected: [0, 1], tags: tags, layers: layers))
        XCTAssertNil(InkLasso.replacementParts(first, selected: [0, 2], tags: tags, layers: layers))
        let parts = try XCTUnwrap(InkLasso.replacementParts(first, selected: [0], tags: tags, layers: layers))
        XCTAssertEqual(parts.kept.map(InkLasso.key), [key])
        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        let manifest = NotebookManifest(id: package.id, title: "Test", defaults: defaults, pages: [page])
        let document = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        document.replaceInk(page.id, with: first)
        let undo = document.undoManager
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        let next = PKDrawing(strokes: parts.kept + [copies[1]])
        let changed = document.updateLasso(ink: [page.id: next], items: [page.id: [replacement]], actionName: "粘贴替换")
        undo.endUndoGrouping()
        XCTAssertTrue(changed)
        defer { OwlUserReadOnly.set(false, for: document.id) }
        XCTAssertTrue(undo.canUndo)
        OwlUserReadOnly.set(true, for: document.id)
        XCTAssertFalse(undo.canUndo)
        undo.undo()
        document.replaceInk(page.id, with: PKDrawing())
        OwlUserReadOnly.set(false, for: document.id)
        XCTAssertTrue(undo.canUndo)
        XCTAssertEqual(document.pages.first?.items.first?.id, replacement.id)
        XCTAssertEqual(document.loadedInk(page.id)?.strokes.map(InkLasso.key), next.strokes.map(InkLasso.key))
        undo.undo()
        XCTAssertEqual(document.pages.first?.items.first?.id, original.id)
        XCTAssertEqual(document.loadedInk(page.id)?.strokes.map(InkLasso.key), first.strokes.map(InkLasso.key))
        XCTAssertFalse(undo.canUndo)
        XCTAssertTrue(undo.canRedo)
        OwlUserReadOnly.set(true, for: document.id)
        XCTAssertFalse(undo.canRedo)
        undo.redo()
        XCTAssertEqual(document.pages.first?.items.first?.id, original.id)
        OwlUserReadOnly.set(false, for: document.id)
        XCTAssertTrue(undo.canRedo)
        undo.redo()
        XCTAssertEqual(document.pages.first?.items.first?.id, replacement.id)
        XCTAssertEqual(document.loadedInk(page.id)?.strokes.map(InkLasso.key), next.strokes.map(InkLasso.key))
    }

    @MainActor
    func testInterruptedRecordingRetainsPartsWhenMergeFails() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: root.url) }
        let package = NotebookPackage(root: root, id: UUID())
        try FileManager.default.createDirectory(at: package.assetsDirectory, withIntermediateDirectories: true)
        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        let manifest = NotebookManifest(id: package.id, title: "Test", defaults: defaults, pages: [defaults.newPage()])
        let document = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        var parts: [RecordingEntry] = []
        func makeAudio(_ file: String) throws {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410))
            buffer.frameLength = 4410
            let channel = try XCTUnwrap(buffer.floatChannelData)[0]
            for i in 0..<4410 { channel[i] = sin(Float(i) * 0.1) * 0.25 }
            let audio = try AVAudioFile(forWriting: package.assetURL(file), settings: format.settings)
            try audio.write(from: buffer)
        }
        for index in 0..<3 {
            var part = RecordingEntry(id: UUID(), file: "\(index).caf", createdAt: .now, duration: 0)
            try makeAudio(part.file)
            document.beginRecording(part)
            part.duration = 0.1
            part.marksMs = [Int64(index + 1)]
            document.checkpointRecordingPart(part)
            parts.append(part)
        }
        XCTAssertEqual(document.manifest.unfinishedRecordings.map(\.file), parts.map(\.file))
        XCTAssertEqual(document.manifest.unfinishedRecordings.last?.marksMs, [3])
        let expected = parts.map(\.file)
        document.finishRecording(parts[0], parts: parts) { files, _ in
            XCTAssertEqual(files, expected)
            await Task.yield()
            return nil
        }
        await document.finishPendingWork()
        XCTAssertTrue(document.manifest.unfinishedRecordings.isEmpty)
        let saved = document.manifest.recordings
        XCTAssertEqual(saved.map(\.id), parts.map(\.id))
        XCTAssertEqual(saved.map(\.file), expected)
        XCTAssertEqual(saved.map(\.marksMs), parts.map(\.marksMs))
        var note = PageItem(content: .text(TextBox(string: "voice")), center: .zero,
                            size: CGSize(width: 80, height: 44))
        note.raw["owlRecAnchors"] = .array([
            .object(["recording": .string(parts[0].id.uuidString), "ms": .number(220),
                     "part": .string(parts[2].id.uuidString), "partMs": .number(20)]),
            .object(["recording": .string(parts[0].id.uuidString), "ms": .number(1e30)])
        ])
        XCTAssertEqual(NotebookRecorder.anchors(of: note, recordings: saved),
                       [.init(recordingID: parts[2].id, milliseconds: 20)])
        XCTAssertEqual(NotebookRecorder.anchors(of: note, recordings: [parts[0]]),
                       [.init(recordingID: parts[0].id, milliseconds: 220)])
        XCTAssertTrue(NotebookRecorder.anchors(of: note, recordings: [saved[0]]).isEmpty)
        for item in saved {
            XCTAssertEqual(item.duration, 0.1, accuracy: 0.01)
            XCTAssertTrue(FileManager.default.fileExists(atPath: package.assetURL(item.file).path))
        }
        _ = await document.flush()
    }

    @MainActor
    func testExpandedPaperExportAndSparseRefresh() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let package = NotebookPackage(root: root, id: UUID())
        let size = CGSize(width: 350, height: 240)
        var page = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        let url = try XCTUnwrap(URL(string: "https://example.org/lesson-outside"))
        let item = PageItem(content: .link(PageLink(.web(url), label: "outside")),
                            center: CGPoint(x: -50, y: 90), size: CGSize(width: 60, height: 40))
        page.items = [item]
        let input = NotebookExporter.Input(title: "demo", pages: [page], inMemoryInk: [page.id: PKDrawing()],
                                           package: package)
        let enlarged = Whiteboard.exportPage(page, ink: PKDrawing(), includingSurroundings: true)
        XCTAssertEqual(enlarged.inkRect, CGRect(x: -80, y: 0, width: 430, height: 240))
        XCTAssertEqual(enlarged.items.first?.center, CGPoint(x: 30, y: 90))
        XCTAssertEqual(page.items.first?.center, item.center)
        XCTAssertEqual(Whiteboard.exportPage(page, ink: PKDrawing(), includingSurroundings: false).size, size)
        var options = NotebookExporter.Options()
        options.area = .everything
        options.searchable = false
        let html = try await NotebookHTML.export(input, options: options) { _ in }
        defer { ExportFolder.discard([html]) }
        XCTAssertTrue(try String(contentsOf: html, encoding: .utf8).contains(url.absoluteString))
        let pdf = try await NotebookExporter.export(input, options: options) { _ in }
        defer { ExportFolder.discard([pdf]) }
        let document = try XCTUnwrap(PDFDocument(url: pdf))
        let output = try XCTUnwrap(document.page(at: 0))
        XCTAssertEqual(output.bounds(for: .mediaBox).size, enlarged.size)
        let link = try XCTUnwrap(output.annotations.first { $0.type == "Link" })
        XCTAssertEqual(link.bounds.midX, 30, accuracy: 1)
        let b = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        let c = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        var fresh = input
        fresh.pages = [page, b, c]
        let selection = fresh.narrowed(toIndices: [0, 2])
        fresh.pages = [c, b, page]
        XCTAssertEqual(fresh.matchingPages(of: selection)?.pages.map(\.id), [page.id, c.id])
        fresh.pages = [page, b]
        XCTAssertNil(fresh.matchingPages(of: selection))
    }

    @MainActor
    func testPDFSelectionOrderAndRepeatedBackground() async throws {
        let root = StorageRoot(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let package = NotebookPackage(root: root, id: UUID())
        let size = CGSize(width: 600, height: 800)
        func blank() -> NotebookPage {
            NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        }
        let first = blank(), second = blank()
        var third = blank()
        let item = PageItem(content: .link(PageLink(target: first.id, label: "返回")),
                            center: CGPoint(x: 90, y: 110), size: CGSize(width: 80, height: 20))
        third.items = [item]
        let input = NotebookExporter.Input(title: "order", pages: [first, second, third], inMemoryInk: [:], package: package)
        let job = ExportJob(inputs: [input], format: .pdf, choosing: true)
        job.selectedIndices.insert(2)
        job.selectedIndices.insert(0)
        XCTAssertEqual(job.preview.order, [1, 3])
        job.useTapOrder = true
        XCTAssertEqual(job.preview.order, [3, 1])
        job.close()
        let arranged = input.narrowed(toIndices: [2, 0, 2])
        XCTAssertEqual(arranged.pages.map(\.id), [third.id, first.id])
        XCTAssertEqual(ExportLinks(input.narrowed(toIndices: [2])).outsideLinkCount, 1)
        var options = NotebookExporter.Options()
        options.searchable = false
        let url = try await NotebookExporter.export(arranged, options: options) { _ in }
        defer { ExportFolder.discard([url]) }
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(pdf.pageCount, 2)
        let source = try XCTUnwrap(pdf.page(at: 0))
        let jump = try XCTUnwrap(source.annotations.first { $0.type == "Link" })
        let dest = try XCTUnwrap((jump.destination ?? (jump.action as? PDFActionGoTo)?.destination)?.page)
        XCTAssertEqual(pdf.index(for: dest), 1)
        XCTAssertEqual(jump.bounds.minY, 680, accuracy: 0.5)
        let file = "repeated.pdf"
        var pages = [0,1,1].map { NotebookPage(background: .pdf(file: file, index: $0), paperColor: .white, size: size) }
        PDFImport.addLinks(to: &pages, from: url, file: file)
        OwlPDFLinkSupplement.supplement(pages: &pages, pdfURL: url, file: file)
        let unresolved = pages[0].items.compactMap { $0.link }
        XCTAssertEqual(unresolved.count, 1)
        XCTAssertEqual(unresolved.first?.repeatedSourcePage, 2)
        XCTAssertNil(unresolved.first?.target)
    }
}
