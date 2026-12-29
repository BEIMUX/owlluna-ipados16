import XCTest
import UIKit
import PDFKit
@testable import OwlLuna

final class OwlFileImportTests: XCTestCase {
    @MainActor
    func testFileRoundTripAndRecovery() async throws {
        XCTAssertEqual(OwlCatalogueCommandID.importPDF.toolExtra, ToolExtra.importPDF)
        XCTAssertEqual(OwlCatalogueCommandID.importImage.toolExtra, ToolExtra.importImage)
        XCTAssertEqual(OwlCatalogueCommandID.picture.toolExtra, ToolExtra.picture)

        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let package = NotebookPackage(root: StorageRoot(url: folder), id: UUID())
        let size = CGSize(width: 500, height: 600)
        let a = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        let b = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        let defaults = PageDefaults(template: .blank, paperColor: .white, pageSize: .a4)
        let manifest = NotebookManifest(id: package.id, title: "文件回读", defaults: defaults, pages: [a, b])
        try await package.create(manifest)
        let document = NotebookDocument(package: package, load: ManifestLoad(manifest: manifest))
        let session = EditorSession(document: document, initialPageID: b.id)
        let undo = document.undoManager
        undo.groupsByEvent = false
        @MainActor func insert(_ url: URL, into page: UUID) async throws {
            undo.beginUndoGrouping()
            defer { undo.endUndoGrouping() }
            try await session.insertPageFile(url, kind: .classify(url), pageID: page,
                                             password: { _ in nil }, progress: { _ in })
        }

        let pdf = folder.appending(path: "lecture.PDF")
        let bounds = CGRect(origin: .zero, size: size)
        let source = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for number in 1...2 {
                context.beginPage()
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
            try await insert(pdf, into: a.id)
            XCTFail("Corrupt PDF was accepted")
        } catch ImportError.invalidPDF {}
        XCTAssertEqual(try assets(), before)
        XCTAssertEqual(document.pages.map(\.id), [a.id, b.id])
        try source.write(to: pdf)
        do {
            try await insert(pdf, into: UUID())
            XCTFail("Missing page redirected to a different page")
        } catch is OwlDocumentError {}
        XCTAssertEqual(try assets(), before)
        try await insert(pdf, into: a.id)
        let order = document.pages.map(\.id)
        guard order.count == 4 else { return XCTFail("Expected A, PDF 1, PDF 2, B") }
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
        try await insert(image, into: a.id)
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

        XCTAssertEqual(OwlCatalogueCommandID.importWord.toolExtra, ToolExtra.importWord)
        let bundle = Bundle(for: Self.self)
        let word = try XCTUnwrap(bundle.url(forResource: "lecture", withExtension: "docx")
            ?? bundle.url(forResource: "lecture", withExtension: "docx", subdirectory: "DocumentFixtures"))
        try await insert(word, into: a.id)
        let didSave = await document.flush()
        XCTAssertTrue(didSave)
        let result = try await package.readManifest()
        let inserted = result.manifest.pages
        XCTAssertGreaterThan(inserted.count, order.count)
        XCTAssertEqual(inserted[0].id, a.id)
        XCTAssertEqual(inserted.last?.id, b.id)
        let sourceFile = try XCTUnwrap(inserted[1].extra["owlSourceDocument"]?.stringValue)
        XCTAssertEqual(try Data(contentsOf: package.assetURL(sourceFile)), try Data(contentsOf: word))
        guard case .pdf(let asset, _) = inserted[1].background else { return XCTFail("Missing Word pages") }
        let content = try XCTUnwrap(PDFDocument(url: package.assetURL(asset))?.string)
        XCTAssertTrue(content.contains("test 109"))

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
        let shotLink = PageLink.owlVideo(UUID(), label: "P02 01:13.000")
        let imageForShot = try XCTUnwrap(UIImage(contentsOfFile: image.path(percentEncoded: false)))
        undo.beginUndoGrouping()
        let placed = try await session.addVideoMark(picture: imageForShot, link: shotLink, pageID: a.id)
        undo.endUndoGrouping()
        XCTAssertTrue(placed)
        let headingSaved = await document.flush()
        XCTAssertTrue(headingSaved)
        let disk = try await package.readManifest()
        let stored = disk.manifest.pages[0].items
        XCTAssertEqual(OwlHeadingIndex.headings(in: stored).first, heading)
        let chip = try XCTUnwrap(stored.first { $0.link == shotLink })
        let shot = try XCTUnwrap(stored.first { $0.id == chip.owlVideoShotID })
        XCTAssertEqual(chip.center.y - chip.size.height / 2 - shot.center.y - shot.size.height / 2, 2, accuracy: 0.01)
        XCTAssertEqual(chip.size.height, PageLinkArt.compactSize(for: shotLink.label).height)
    }
}
