import XCTest
import PencilKit
@testable import OwlLuna

final class OwlSelectionEditingTests: XCTestCase {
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
}
