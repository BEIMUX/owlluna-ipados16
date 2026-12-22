import XCTest
import PDFKit
@testable import OwlLuna

final class OwlDocumentImportTests: XCTestCase {
    @MainActor
    private func converted(_ file: String) async throws -> PDFDocument {
        let fixture = Bundle(for: Self.self)
        let stem = (file as NSString).deletingPathExtension, ext = (file as NSString).pathExtension
        let url = try XCTUnwrap(fixture.url(forResource: stem, withExtension: ext)
                                ?? fixture.url(forResource: stem, withExtension: ext, subdirectory: "DocumentFixtures"))
        let before = try Data(contentsOf: url)
        let output = try await OwlDocumentImport.convert(url, title: stem, progress: nil)
        XCTAssertEqual(try Data(contentsOf: url), before)
        let pdf = try XCTUnwrap(PDFDocument(data: output.pdf))
        XCTAssertGreaterThan(pdf.pageCount, 0)
        XCTAssertEqual(output.titles.count, pdf.pageCount)
        return pdf
    }

    @MainActor
    func testPresentationOrderAndLink() async throws {
        let deck = try await converted("course.pptx")
        XCTAssertEqual(deck.pageCount, 3)
        for (index, n) in [3, 1, 2].enumerated() {
            let page = try XCTUnwrap(deck.page(at: index))
            XCTAssertTrue(page.string?.contains("Part \(n)") == true)
            XCTAssertTrue(page.annotations.contains { $0.url?.absoluteString == "https://example.org/\(n)" })
        }
    }

    @MainActor
    func testMarkdownLinksAndBody() async throws {
        let notes = try await converted("notes.md")
        XCTAssertGreaterThan(notes.pageCount, 1)
        let first = try XCTUnwrap(notes.page(at: 0))
        XCTAssertTrue(first.annotations.contains { $0.destination?.page != nil })
        XCTAssertTrue(first.annotations.contains { $0.url?.host == "example.org" })
        XCTAssertTrue(notes.string?.contains("末尾") == true)
    }

    @MainActor
    func testWordParagraphsAndSheetValues() async throws {
        let doc = try await converted("lecture.docx")
        let body = try XCTUnwrap(doc.string)
        XCTAssertGreaterThan(doc.pageCount, 2)
        for i in 0..<110 {
            XCTAssertEqual(body.components(separatedBy: String(format: "test %03d", i)).count, 2)
        }
        let workbook = try await converted("numbers.xlsx")
        let text = try XCTUnwrap(workbook.string)
        XCTAssertFalse(text.contains("SECRET"))
        for value in ["45%", "row79", "复习", "最右列", "=D1*2"] {
            XCTAssertTrue(text.contains(value), value)
        }
        for (file, term) in [("names.csv","hello, owl"), ("schedule.tsv","晚自习")] {
            let pdf = try await converted(file)
            XCTAssertTrue(pdf.string?.contains(term) == true)
        }
    }
}

extension OwlDocumentImportTests {
    @MainActor
    func testCancellingOneFileDoesNotCancelFollowingFiles() async {
        let run = PDFImportRun(noun: .files)
        let files = ["one.pdf", "two.pdf"].map { URL(fileURLWithPath: $0) }
        var completed: [URL] = []
        run.add(files, cancellable: true) { url, _, report in
            if url == files[0] {
                report(0.2)
                run.cancelCurrent()
                run.cancelCurrent()
                try Task.checkCancellation()
            }
            completed.append(url)
            report(1)
        }
        await run.finish()
        XCTAssertEqual(completed, [files[1]])
        XCTAssertEqual(run.done, 2)
        XCTAssertEqual(run.missed.count, 1)
        XCTAssertTrue(run.missed.first?.error is CancellationError)
        XCTAssertEqual(run.fraction, 1)
        XCTAssertFalse(run.canCancel)
        XCTAssertFalse(run.cancelling)
    }

    @MainActor
    func testCancellingPasswordRequestResumesQueue() async {
        let run = PDFImportRun()
        run.add([URL(fileURLWithPath: "locked.pdf")], cancellable: true) { _, password, _ in
            Task { @MainActor in
                XCTAssertNotNil(run.asking)
                run.cancelCurrent()
            }
            let value = await password(false)
            XCTAssertNil(value)
            try Task.checkCancellation()
        }
        await run.finish()
        XCTAssertNil(run.asking)
        XCTAssertTrue(run.isFinished)
        XCTAssertTrue(run.missed.first?.error is CancellationError)
    }
}

extension OwlDocumentImportTests {
    func testIncomingCleanupProtectsOriginalsAndSiblingFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let holding = root.appendingPathComponent("Incoming")
        let copies = holding.appendingPathComponent("drop")
        let originals = root.appendingPathComponent("Incoming-Originals")
        for directory in [copies, originals] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let original = originals.appendingPathComponent("test.pdf")
        let copy = copies.appendingPathComponent("test.pdf")
        let data = Data([1, 2, 3])
        for url in [original, copy] {
            try data.write(to: url)
            IncomingPDFs.discard(url, inboxes: [], holding: holding)
        }
        XCTAssertEqual(try Data(contentsOf: original), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copies.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: holding.path))
    }
}
