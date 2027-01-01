import XCTest
import SwiftUI
import UIKit
import PDFKit
import PencilKit
import UniformTypeIdentifiers
@testable import OwlLuna

final class OwlFileImportTests: XCTestCase {
    @MainActor
    func testZ5ShapeAndSymbolRoundTrip() throws {
        var spec = OwlShapeSpec()
        spec.cornerRadius = 20
        spec.profile.corners = [0: 0, 2: 32]
        spec.schedule = OwlShapeSchedule(reminders: true, calendarID: "sample", tag: "#物理")
        let size = CGSize(width: 200, height: 140)
        let path = spec.outline(in: size)
        XCTAssertTrue(path.contains(CGPoint(x: 1, y: 1)))
        XCTAssertFalse(path.contains(CGPoint(x: 199, y: 139)))
        spec.profile.form = .trapezoid
        let point = CGPoint(x: 200, y: 180)
        let host = PageItem(content: .shape(spec), center: point, size: size, rotation: 0.35)
        let restored = try XCTUnwrap(PageItem(json: host.json))
        XCTAssertEqual(restored.shape, spec)
        let bounds = CGRect(x: 12, y: 18, width: 40, height: 20)
        let fit = try XCTUnwrap(OwlSymbolLayout.fittedBox(restored, at: point, bounds: bounds))
        XCTAssertNil(OwlSymbolLayout.fittedBox(restored, at: .zero, bounds: bounds))
        XCTAssertEqual(fit.width / fit.height, 2, accuracy: 0.001)
        XCTAssertEqual(fit.midX, point.x, accuracy: 0.001)
        XCTAssertGreaterThan(fit.width, bounds.width)
        let model = try XCTUnwrap(OwlSymbolLayout(bounds: bounds, visible: fit, point: point, fit: fit))
        let child = PageItem(content: .shape(spec), center: CGPoint(x: 32, y: 28), size: bounds.size)
        let stamp = model.place(child, group: nil)
        XCTAssertEqual(stamp.size.width, fit.width, accuracy: 0.001)
        let corner = try XCTUnwrap(stamp.shape?.profile.corners[2])
        XCTAssertEqual(corner, Double(model.scale) * 32, accuracy: 0.001)
    }

    @MainActor
    private func newSession() async throws -> (URL, EditorSession) {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let package = NotebookPackage(root: StorageRoot(url: folder), id: UUID())
        let size = CGSize(width: 500, height: 600)
        let a = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        let b = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        let manifest = NotebookManifest(id: package.id, title: "文件回读", defaults: defaults, pages: [a, b])
        try await package.create(manifest)
        let document = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        let session = EditorSession(document: document, initialPageID: b.id)
        document.undoManager.groupsByEvent = false
        return (folder, session)
    }

    @MainActor
    func testZ4WebKitReaderReturnsCSVPages() async throws {
        let (folder, _) = try await newSession()
        let file = folder.appendingPathComponent("layout.csv")
        try Data("Name,Count\nOwlBridge,63\n".utf8).write(to: file)
        let converted = try await OwlDocumentImport.convert(file, title: "分页测试", progress: nil)
        let pdf = try XCTUnwrap(PDFDocument(data: converted.pdf))
        XCTAssertEqual(pdf.pageCount, 1)
        XCTAssertEqual(converted.titles.count, pdf.pageCount)
        XCTAssertTrue(pdf.string?.contains("OwlBridge") == true)
    }

    @MainActor
    func testZ4ImageDecodeAndPDFOptions() async throws {
        let previous = UserDefaults.standard.object(forKey: "owlImageLongSide")
        defer { UserDefaults.standard.set(previous, forKey: "owlImageLongSide") }
        UserDefaults.standard.set(512, forKey: "owlImageLongSide")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bytes = UIGraphicsImageRenderer(size: CGSize(width: 2048, height: 512), format: format)
            .pngData { context in
                UIColor.blue.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 2048, height: 512))
            }
        let decoded = try PhotoImport.decoded(bytes)
        XCTAssertEqual(decoded.size, CGSize(width: 512, height: 128))

        let (_, session) = try await newSession()
        let document = session.document
        var page = document.pages[0]
        page.tags = ["ZFour"]
        page.items = [PageItem(content: .text(TextBox(string: "PrivateText")), center: CGPoint(x: 140, y: 80),
                               size: CGSize(width: 220, height: 50))]
        _ = await document.ink(page.id)
        _ = seedExtentStroke(document, pageID: page.id)
        var input = NotebookExporter.Input(document: document, pages: [page])
        var options = NotebookExporter.Options()
        options.tagMarkers = true
        options.searchable = false
        let normal = try await NotebookExporter.export(input, options: options) { _ in }
        defer { ExportFolder.discard([normal]) }
        let marked = try XCTUnwrap(PDFDocument(url: normal))
        XCTAssertEqual(marked.pageCount, 1)
        XCTAssertTrue(marked.string?.contains("ZFour") == true)
        options.inkOnly = true
        let only = try await NotebookExporter.export(input, options: options) { _ in }
        defer { ExportFolder.discard([only]) }
        let plain = try XCTUnwrap(PDFDocument(url: only))
        XCTAssertEqual(plain.pageCount, 1)
        XCTAssertFalse(plain.string?.contains("ZFour") == true)
        XCTAssertFalse(plain.string?.contains("PrivateText") == true)

        page.extra["owlGridBoard"] = .bool(true)
        var objects = page.items
        objects[0].center.x = 740
        page.items = objects
        input.pages = [page]
        options.inkOnly = false
        options.splitBoards = true
        let tiled = try await NotebookExporter.export(input, options: options) { _ in }
        defer { ExportFolder.discard([tiled]) }
        let grid = try XCTUnwrap(PDFDocument(url: tiled))
        XCTAssertEqual(grid.pageCount, 2)
        XCTAssertEqual(grid.page(at: 0)?.bounds(for: .mediaBox).size, page.size)
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertTrue(document.pages[0].items.isEmpty)
    }

    @MainActor
    private func insert(_ url: URL, into page: UUID, using session: EditorSession) async throws {
        let undo = session.document.undoManager
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        try await session.insertPageFile(url, kind: .classify(url), pageID: page,
                                         password: { _ in nil }, progress: { _ in })
    }

    @MainActor
    func testFileRoundTripAndRecovery() async throws {
        XCTAssertEqual(OwlCatalogueCommandID.importPDF.toolExtra, ToolExtra.importPDF)
        XCTAssertEqual(OwlCatalogueCommandID.importImage.toolExtra, ToolExtra.importImage)
        XCTAssertEqual(OwlCatalogueCommandID.picture.toolExtra, ToolExtra.picture)
        let (folder, session) = try await newSession()
        let document = session.document, fm = FileManager.default
        let a = document.pages[0], b = document.pages[1], size = a.sheetSize
        let package = document.package, undo = document.undoManager

        let pdf = folder.appending(path: "lecture.PDF")
        let bounds = CGRect(origin: .zero, size: size)
        let source = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for number in 1...2 {
                context.beginPage(withBounds: CGRect(x: 0, y: 0, width: number == 1 ? 500 : 360, height: 600),
                                  pageInfo: [:])
                ("Lesson \(number)" as NSString).draw(at: CGPoint(x: 30, y: 30),
                                                      withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
        }
        try Data("broken".utf8).write(to: pdf)
        func assets() throws -> Set<String> {
            guard fm.fileExists(atPath: package.assetsDirectory.path) else { return [] }
            return Set(try fm.contentsOfDirectory(atPath: package.assetsDirectory.path))
        }
        let before = try assets()
        do {
            try await insert(pdf, into: a.id, using: session)
            XCTFail("Corrupt PDF was accepted")
        } catch ImportError.invalidPDF {}
        XCTAssertEqual(try assets(), before)
        XCTAssertEqual(document.pages.map(\.id), [a.id, b.id])
        try source.write(to: pdf)
        let reversed = try PDFImport.pages(at: pdf, file: "lecture.pdf", selectedPages: [1, 0])
        XCTAssertEqual(reversed.map { $0.sheetSize.width }, [360, 500])
        let first = try PDFImport.pages(at: pdf, file: "lecture.pdf", selectedPages: [0])
        XCTAssertEqual(first.count, 1)
        do {
            try await insert(pdf, into: UUID(), using: session)
            XCTFail("Missing page redirected to a different page")
        } catch is OwlDocumentError {}
        XCTAssertEqual(try assets(), before)
        try await insert(pdf, into: a.id, using: session)
        let order = document.pages.map(\.id)
        guard order.count == 4 else { return XCTFail("Expected A, PDF 1, PDF 2, B. Got \(order.count) pages") }
        XCTAssertEqual(order.first, a.id)
        XCTAssertEqual(order.last, b.id)
        undo.undo()
        XCTAssertEqual(document.pages.map(\.id), [a.id, b.id])
        undo.redo()
        XCTAssertEqual(document.pages.map(\.id), order)

        let image = folder.appending(path: "image.png")
        try UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.blue.setFill()
            context.fill(bounds)
        }.write(to: image)
        try await insert(image, into: a.id, using: session)
        let picture = try XCTUnwrap(document.pages.first?.items.first?.assetFile)
        XCTAssertTrue(document.pages[3].items.isEmpty)
        undo.undo()
        XCTAssertTrue(document.pages[0].items.isEmpty)
        undo.redo()
        let saved = await document.flush()
        XCTAssertTrue(saved)
        let reopened = try await package.readManifest()
        let pages = reopened.manifest.pages
        guard pages.map(\.id) == order else { return XCTFail("Page order changed on disk") }
        XCTAssertEqual(pages[0].items.first?.assetFile, picture)
        XCTAssertNotNil(UIImage(contentsOfFile: package.assetURL(picture).path(percentEncoded: false)))
        for index in 0..<2 {
            guard case .pdf(let file, let page) = pages[index + 1].background else {
                return XCTFail("PDF background missing after reopening")
            }
            XCTAssertEqual(page, index)
            XCTAssertEqual(try Data(contentsOf: package.assetURL(file)), source)
        }
        XCTAssertEqual(try Data(contentsOf: pdf), source)
        let input = NotebookExporter.Input(title: "lecture", pages: pages, inMemoryInk: [:], package: package)
        var options = NotebookExporter.Options()
        options.searchable = false
        let output = try await NotebookExporter.export(input, options: options) { _ in }
        defer { ExportFolder.discard([output]) }
        let exported = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(exported.pageCount, 4)
    }

    @MainActor
    func testPickedFilesReachShelfAndOpenNotebook() async throws {
        let (root, session) = try await newSession()
        let store = LibraryStore(root: StorageRoot(url: root), context: ModelContainer().mainContext)
        let page = session.document.pages[0].id
        let box = root.appending(path: "attachments")
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        let pdf = box.appending(path: "第一页.pdf")
        let size = CGSize(width: 350, height: 480)
        try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { ctx in
            ctx.beginPage()
            ("测试底图" as NSString).draw(at: .zero, withAttributes: nil)
        }.write(to: pdf)
        let archive = root.appending(path: "课堂.goodnotes")
        try RecordingExport.zip(box, to: archive)
        let image = root.appending(path: "图片.png")
        try UIGraphicsImageRenderer(size: size).pngData { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }.write(to: image)
        let bundle = Bundle(for: Self.self)
        let word = try XCTUnwrap(bundle.url(forResource: "lecture", withExtension: "docx")
            ?? bundle.url(forResource: "lecture", withExtension: "docx", subdirectory: "DocumentFixtures"))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: AnyView(Color.white))
        window.rootViewController = host
        let previous = scene.windows.first { $0.isKeyWindow }
        window.makeKeyAndVisible()
        var pickers: [UIDocumentPickerViewController] = []
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
            withExtendedLifetime(pickers) {}
        }
        for file in [pdf, word, image, archive] {
            let original = try Data(contentsOf: file)
            for shelf in [true, false] {
                let count = session.document.pages.count
                var outcome: Task<UUID?, Error>?
                var calls = 0
                let receive: @MainActor (URL?) -> Void = { url in
                    calls += 1
                    outcome = Task { @MainActor in
                        let picked = try XCTUnwrap(url)
                        if shelf {
                            return try await store.importShelfFile(picked, folder: nil, password: nil, progress: nil)
                        }
                        try await self.insert(picked, into: page, using: session)
                        return nil
                    }
                }
                var state = OwlFilePresentation()
                if shelf {
                    host.rootView = AnyView(Color.white.owlFilePicker(isPresented: .constant(true),
                        allowedContentTypes: NotebookFile.importContentTypes + OwlGoodNotesImport.types,
                        allowsMultipleSelection: true) { result in receive(try? result.get().first) })
                } else {
                    state.open(.pageFile(page, .all))
                    let request = try XCTUnwrap(state.request)
                    host.rootView = AnyView(OwlEditorDocumentPicker(request: request,
                        submit: { state.submit($0) }, appeared: { state.appeared($0) },
                        finish: { id, url in
                            XCTAssertEqual(state.take(id), .pageFile(page, .all))
                            receive(url)
                        }))
                }
                for _ in 0..<300 {
                    if let picker = host.presentedViewController as? UIDocumentPickerViewController,
                       !picker.isBeingPresented, picker.transitionCoordinator == nil { break }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                let picker = try XCTUnwrap(host.presentedViewController as? UIDocumentPickerViewController)
                pickers.append(picker)
                XCTAssertEqual(picker.allowsMultipleSelection, shelf)
                // 撤掉触发视图，模拟菜单消失和 SwiftUI 重建，再经系统委托注入外部文件。
                host.rootView = AnyView(Color.white)
                try await Task.sleep(nanoseconds: 2_000_000_000)
                let delegate = try XCTUnwrap(picker.delegate)
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    picker.dismiss(animated: true) { done.resume() }
                }
                delegate.documentPicker?(picker, didPickDocumentsAt: [file])
                delegate.documentPickerWasCancelled?(picker)
                XCTAssertEqual(calls, 1)
                let operation = try XCTUnwrap(outcome)
                let created = try await operation.value
                if shelf {
                    let id = try XCTUnwrap(created)
                    XCTAssertNotNil(store.record(id))
                    let saved = try await NotebookPackage(root: store.root, id: id).readManifest()
                    XCTAssertFalse(saved.manifest.pages.isEmpty)
                    if file == archive {
                        guard case .pdf = saved.manifest.pages.first?.background else { return XCTFail("缺少底图") }
                    }
                } else {
                    let saved = await session.document.flush()
                    XCTAssertTrue(saved)
                    let reopened = try await session.document.package.readManifest()
                    if file == image {
                        XCTAssertNotNil(reopened.manifest.pages[0].items.first?.assetFile)
                    } else {
                        XCTAssertGreaterThan(reopened.manifest.pages.count, count)
                        guard case .pdf = reopened.manifest.pages[1].background else { return XCTFail("插入的页面没有底图") }
                    }
                }
                XCTAssertEqual(try Data(contentsOf: file), original)
            }
        }
    }

    /// 独立于导航栏与辅助功能查询，核实系统控制器确实进入所属窗口。
    /// 程序化取消和重复委托回调单独测试，用户点击取消另由界面测试覆盖。
    @MainActor
    func testWordPickerWindowAndReopen() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: AnyView(Color.white))
        window.rootViewController = host
        let previous = scene.windows.first { $0.isKeyWindow }
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }
        var state = OwlFilePresentation()
        var appeared: [UUID] = []
        var cancelled: [UUID] = []
        // 测试主动关闭时系统文件服务可能仍在回传首帧工具栏坐标。
        // 让两个真实控制器都活到窗口测试结束，避免在远端回调中拆除宿主。
        var pickers: [UIDocumentPickerViewController] = []
        defer { withExtendedLifetime(pickers) {} }
        for _ in 0..<2 {
            let target = OwlFileTarget.pageFile(UUID(), .word)
            state.open(target)
            let request = try XCTUnwrap(state.request)
            host.rootView = AnyView(OwlEditorDocumentPicker(request: request, submit: { state.submit($0) }, appeared: { id in
                appeared.append(id)
                state.appeared(id)
            }, finish: { id, url in
                XCTAssertNil(url)
                XCTAssertEqual(state.take(id), target)
                cancelled.append(id)
            }).id(request.id).frame(width: 0, height: 0))
            for _ in 0..<600 {
                if appeared.last == request.id { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            let picker = try XCTUnwrap(host.presentedViewController as? UIDocumentPickerViewController)
            XCTAssertFalse(pickers.contains { $0 === picker })
            pickers.append(picker)
            XCTAssertTrue(picker.viewIfLoaded?.window === window)
            XCTAssertNil(state.pendingID)
            XCTAssertNil(state.submittedID)
            XCTAssertEqual(appeared.last, request.id)
            let delegate = try XCTUnwrap(picker.delegate)
            // present 完成只代表 UIKit 进入窗口。等远端文件服务渲染后再模拟取消。
            try await Task.sleep(nanoseconds: 2_000_000_000)
            XCTAssertTrue(host.presentedViewController === picker)
            XCTAssertNil(picker.transitionCoordinator)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                picker.dismiss(animated: true) { done.resume() }
            }
            delegate.documentPickerWasCancelled?(picker)
            delegate.documentPickerWasCancelled?(picker)
            XCTAssertNil(host.presentedViewController)
            XCTAssertNil(state.request)
            XCTAssertEqual(cancelled, appeared)
        }
        XCTAssertEqual(Set(cancelled).count, 2)
    }

    @MainActor
    func testWordRoundTrip() async throws {
        let (_, session) = try await newSession()
        let document = session.document, package = document.package
        let a = document.pages[0], b = document.pages[1]
        let types = OwlDocumentImport.wordTypes
        for ext in ["doc", "docx"] {
            XCTAssertTrue(types.contains { $0.preferredFilenameExtension == ext })
        }
        XCTAssertEqual(OwlCatalogueCommandID.importWord.toolExtra, ToolExtra.importWord)
        let bundle = Bundle(for: Self.self)
        let word = try XCTUnwrap(bundle.url(forResource: "lecture", withExtension: "docx")
            ?? bundle.url(forResource: "lecture", withExtension: "docx", subdirectory: "DocumentFixtures"))
        try await insert(word, into: a.id, using: session)
        let didSave = await document.flush()
        XCTAssertTrue(didSave)
        let result = try await package.readManifest()
        let inserted = result.manifest.pages
        guard inserted.count > 2 else { return XCTFail("Word 没有插入页面") }
        XCTAssertEqual(inserted[0].id, a.id)
        XCTAssertEqual(inserted.last?.id, b.id)
        let sourceFile = try XCTUnwrap(inserted[1].extra["owlSourceDocument"]?.stringValue)
        XCTAssertEqual(try Data(contentsOf: package.assetURL(sourceFile)), try Data(contentsOf: word))
        guard case .pdf(let asset, _) = inserted[1].background else { return XCTFail("Missing Word pages") }
        let pdf = try XCTUnwrap(PDFDocument(url: package.assetURL(asset)))
        XCTAssertEqual(inserted.count, pdf.pageCount + 2)
        for (index, page) in inserted.dropFirst().dropLast().enumerated() {
            guard case .pdf(let name, let storedIndex) = page.background else { return XCTFail("缺少正文页") }
            XCTAssertEqual(name, asset)
            XCTAssertEqual(storedIndex, index)
        }
        let content = try XCTUnwrap(pdf.string)
        XCTAssertTrue(content.contains("test 109"))
    }

    @MainActor
    func testPageExtentAndInkRoundTrip() async throws {
        NSLog("OWL_EXTENT=setup")
        let (_, session) = try await newSession()
        let document = session.document
        let pageID = document.pages[0].id
        NSLog("OWL_EXTENT=load")
        _ = await document.ink(pageID)
        let key = seedExtentStroke(document, pageID: pageID)
        let target = OwlPageExtent(base: document.pages[0].size, horizontal: 20, vertical: 10, wide: true)
        NSLog("OWL_EXTENT=apply")
        let applied = document.applyExtent(target, on: document.pages[0])
        NSLog("OWL_EXTENT=applied")
        XCTAssertTrue(applied)
        XCTAssertEqual(document.undoManager.groupingLevel, 0)
        try checkExtentUndo(document, pageID: pageID, key: key)
        NSLog("OWL_EXTENT=flush")
        let saved = await document.flush()
        XCTAssertTrue(saved)
        NSLog("OWL_EXTENT=manifest")
        let disk = try await document.package.readManifest()
        XCTAssertEqual(disk.manifest.pages[0].extent, target)
        NSLog("OWL_EXTENT=ink")
        let result = await document.package.readInk(pageID)
        guard case .ink(let drawing, _) = result else { return XCTFail("未能重新读取调整留白后的笔迹") }
        let stored = try XCTUnwrap(drawing.strokes.first)
        XCTAssertEqual(OwlLayers.strokeKey(stored), key)
        XCTAssertEqual(stored.transform.tx, 100, accuracy: 0.01)
        XCTAssertEqual(stored.transform.ty, 60, accuracy: 0.01)
        NSLog("OWL_EXTENT=done")
    }

    @MainActor
    private func seedExtentStroke(_ document: NotebookDocument, pageID: UUID) -> String {
        NSLog("OWL_EXTENT=seed")
        let points = (0..<10).map { i in
            PKStrokePoint(location: CGPoint(x: 20 + i, y: 55), timeOffset: Double(i) / 60,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black),
                              path: PKStrokePath(controlPoints: points, creationDate: Date()))
        document.replaceInk(pageID, with: PKDrawing(strokes: [stroke]))
        return OwlLayers.strokeKey(stroke)
    }

    @MainActor
    private func checkExtentUndo(_ document: NotebookDocument, pageID: UUID, key: String) throws {
        NSLog("OWL_EXTENT=check")
        let originalSize = CGSize(width: 500, height: 600)
        XCTAssertEqual(document.pages[0].size, CGSize(width: 1200, height: 720))
        XCTAssertEqual(document.pages[1].size, originalSize)
        let moved = try XCTUnwrap(document.loadedInk(pageID)?.strokes.first)
        XCTAssertEqual(OwlLayers.strokeKey(moved), key)
        XCTAssertEqual(moved.transform.tx, 100)
        XCTAssertEqual(moved.transform.ty, 60)
        NSLog("OWL_EXTENT=undo")
        document.undoManager.undo()
        XCTAssertEqual(document.pages[0].size, originalSize)
        XCTAssertFalse(document.undoManager.canUndo)
        XCTAssertTrue(document.undoManager.canRedo)
        XCTAssertEqual(document.loadedInk(pageID)?.strokes.first?.transform, .identity)
        NSLog("OWL_EXTENT=redo")
        document.undoManager.redo()
        XCTAssertEqual(document.pages[0].size, CGSize(width: 1200, height: 720))
        XCTAssertEqual(document.loadedInk(pageID)?.strokes.first?.transform.tx, 100)
        XCTAssertEqual(document.loadedInk(pageID)?.strokes.first?.transform.ty, 60)
    }

    @MainActor
    func testExtentWithUpdatedInkHashAndText() async throws {
        let (_, session) = try await newSession()
        let document = session.document
        let id = document.pages[0].id
        let neighbour = document.pages[1]
        _ = await document.ink(id)
        let key = seedExtentStroke(document, pageID: id)
        let center = CGPoint(x: 110, y: 80)
        document.undoManager.beginUndoGrouping()
        document.updatePage(id, actionName: "添加文本") { page in
            page.items = [PageItem(content: .text(TextBox(string: "批注")), center: center,
                                   size: CGSize(width: 100, height: 40))]
        }
        document.undoManager.endUndoGrouping()
        let original = document.pages[0]
        let saved = await document.flush()
        XCTAssertTrue(saved)
        XCTAssertNotEqual(document.pages[0].inkHash, original.inkHash)
        var board = original.extent
        board.board = true
        var stale = original
        stale.items = []
        XCTAssertFalse(document.applyExtent(board, on: stale))
        XCTAssertTrue(document.applyExtent(board, on: original))
        let shifted = CGPoint(x: center.x + board.origin.x, y: center.y + board.origin.y)
        XCTAssertEqual(document.pages[0].items.first?.center, shifted)
        let moved = try XCTUnwrap(document.loadedInk(id)?.strokes.first)
        XCTAssertEqual(OwlLayers.strokeKey(moved), key)
        XCTAssertEqual(moved.transform.tx, board.origin.x)
        XCTAssertEqual(moved.transform.ty, board.origin.y)
        document.undoManager.undo()
        XCTAssertEqual(document.pages[0].items.first?.center, center)
        XCTAssertEqual(document.loadedInk(id)?.strokes.first?.transform, .identity)
        document.undoManager.redo()
        XCTAssertTrue(document.applyExtent(original.extent, on: document.pages[0]))
        XCTAssertEqual(document.pages[0].items.first?.center, center)
        XCTAssertEqual(document.loadedInk(id)?.strokes.first?.transform, .identity)
        XCTAssertEqual(document.pages[1], neighbour)
    }

    @MainActor
    func testImagePalettePersistenceAndOrder() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 32)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 32, y: 0, width: 32, height: 32))
        }
        let colours = OwlEyedropper.dominantColours(of: image)
        XCTAssertGreaterThanOrEqual(colours.count, 2)
        let store = OwlPenPalettes(defaults: defaults)
        try store.save(id: nil, name: "主色", list: colours.map(OwlPenPaletteSelection.hex).joined(separator: " "))
        let first = store.selection.selected
        store.remember(0xFF0000FF)
        try store.save(id: nil, name: "备用", list: "#002244")
        XCTAssertTrue(store.reorder(store.selection.selected.uuidString, onto: first))
        let restored = OwlPenPalettes(defaults: defaults)
        XCTAssertEqual(restored.selection.custom.last?.swatches, colours)
        XCTAssertEqual(restored.recent, [0xFF0000FF])
    }

    @MainActor
    func testVideoHeadingRoundTrip() async throws {
        let (_, session) = try await newSession()
        let document = session.document, undo = document.undoManager
        undo.beginUndoGrouping()
        let added = session.insertVideoHeading("第三讲 · 实验", on: document.pages[0], drop: CGPoint(x: 18, y: 80))
        undo.endUndoGrouping()
        XCTAssertTrue(added)
        let heading = try XCTUnwrap(OwlHeadingIndex.headings(in: document.pages[0].items).first)
        XCTAssertEqual(heading.title, "第三讲 · 实验")
        XCTAssertEqual(session.owlDirectoryEntries(sources: ["heading"]).first?.headingItem, heading.itemID)
        undo.undo()
        XCTAssertTrue(OwlHeadingIndex.headings(in: document.pages[0].items).isEmpty)
        undo.redo()
        let saved = await document.flush()
        XCTAssertTrue(saved)
        let disk = try await document.package.readManifest()
        XCTAssertEqual(OwlHeadingIndex.headings(in: disk.manifest.pages[0].items).first, heading)
    }

    @MainActor
    func testShotTimeLabelRoundTrip() async throws {
        let (_, session) = try await newSession()
        let document = session.document, undo = document.undoManager
        let a = document.pages[0]
        let shotLink = PageLink.owlVideo(UUID(), label: "P02 01:13.000")
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 180)
        let imageForShot = UIGraphicsImageRenderer(bounds: bounds).image { context in
            UIColor.blue.setFill()
            context.fill(bounds)
        }
        undo.beginUndoGrouping()
        let placed = try await session.addVideoMark(picture: imageForShot, link: shotLink, pageID: a.id)
        undo.endUndoGrouping()
        XCTAssertTrue(placed)
        let saved = await document.flush()
        XCTAssertTrue(saved)
        let disk = try await document.package.readManifest()
        let stored = disk.manifest.pages[0].items
        let chip = try XCTUnwrap(stored.first { $0.link == shotLink })
        let shot = try XCTUnwrap(stored.first { $0.id == chip.owlVideoShotID })
        XCTAssertEqual(chip.center.y - chip.size.height / 2 - shot.center.y - shot.size.height / 2, 2, accuracy: 0.01)
        XCTAssertEqual(chip.size.height, PageLinkArt.compactSize(for: shotLink.label).height)
        let name = try XCTUnwrap(shot.assetFile)
        let data = try Data(contentsOf: document.package.assetURL(name))
        let restored = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(restored.size.width / restored.size.height, 16.0 / 9.0, accuracy: 0.01)
        XCTAssertEqual(chip.link?.owlVideoID, shotLink.owlVideoID)
    }
}
