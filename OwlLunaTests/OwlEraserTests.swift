import XCTest
import PencilKit
@testable import OwlLuna

final class OwlEraserTests: XCTestCase {
    @MainActor
    func testTemporaryRubAndManualChoice() async throws {
        let box = Toolbox(defaults: nil)
        let first = try XCTUnwrap(box.pen)
        for _ in 0..<100 {
            XCTAssertTrue(box.toggleTemporaryEraser())
            box.finishEraserRub()
            XCTAssertEqual(box.pen, first)
        }
        XCTAssertTrue(box.toggleTemporaryEraser())
        box.take(.eraser)
        XCTAssertFalse(box.isTemporaryEraser)
        box.finishEraserRub()
        XCTAssertEqual(box.choice, .eraser)
        XCTAssertFalse(box.toggleTemporaryEraser())
        XCTAssertEqual(box.pen, first)

        var options = box.eraser
        options.returnToPen = true
        options.kind = .strokes
        box.setEraser(options)
        box.take(.eraser)
        box.finishEraserRub()
        XCTAssertEqual(box.pen, first)
        XCTAssertTrue(box.toggleTemporaryEraser())
        box.removePen(first.id)
        box.finishEraserRub()
        XCTAssertNotNil(box.pen)
        XCTAssertNotEqual(box.pen?.id, first.id)
    }

    @MainActor
    func testTemporaryEraserRemembersSavedCollectionPenAcrossRestart() async throws {
        let name = "OwlLuna.Eraser.Tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let groups = PenCollections(defaults: defaults)
        groups.create()
        let id = try XCTUnwrap(groups.openID)
        var preset = ToolPreset(ink: .pen, color: 0xC01520FF, width: 2.7)
        preset.opacity = 0.624
        XCTAssertTrue(groups.append(preset, to: id))
        let saved = try XCTUnwrap(groups.current?.pens.first)
        let box = Toolbox(defaults: defaults)
        box.takeExternal(saved)
        box.rememberUsedPen()
        XCTAssertTrue(box.toggleTemporaryEraser())
        XCTAssertEqual(Toolbox(defaults: defaults).pen, saved)
        box.finishEraserRub()
        XCTAssertEqual(box.pen, saved)
        XCTAssertEqual(box.lastUsedPen, saved)
        XCTAssertEqual(PenCollections(defaults: defaults).openID, id)
        XCTAssertTrue(box.toggleTemporaryEraser())
        box.take(.eraser)
        XCTAssertEqual(Toolbox(defaults: defaults).choice, .eraser)
    }
}
