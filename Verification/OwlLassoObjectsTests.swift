import Foundation
import CoreGraphics

// Platform-independent doubles. The implementation under test is compiled from OwlLuna/Canvas/LassoObjects.swift;
// editor/undo/preview and real PencilKit drawings are covered by the device acceptance steps.
struct PageItem: Equatable {
    enum Content: Equatable { case image, text, recording, videoChip, unknown }
    struct Link: Equatable { var owlVideoID: UUID }
    var source: String?
    var link: Link?
    var owlVideoShotID: UUID?
    var hasOwlVideoShotMetadata: Bool { owlVideoShotID != nil || raw["owlVideoShotID"] != nil }
    var assetFile: String? { content == .image ? assetReference : nil }
    var raw: [String: String] = [:]
    var id = UUID()
    var content = Content.image
    var center: CGPoint
    var size = CGSize(width: 30, height: 18)
    var rotation: CGFloat = 0
    var assetReference = "existing"
    var isPDFLink = false
    var isOverInk = false
    var hidden = false
    var locked = false
}
struct NotebookPage { var locked = false }
enum OwlLayers {
    static func isHidden(_ item: PageItem, notebook: UUID, page: NotebookPage) -> Bool { item.hidden }
    static func isLocked(_ item: PageItem, notebook: UUID, page: NotebookPage) -> Bool { page.locked || item.locked }
}
struct InkBox {
    var center: CGPoint
    var size: CGSize
    var turn: CGFloat
    func point(_ unit: CGPoint) -> CGPoint {
        let x = (unit.x - 0.5) * size.width, y = (unit.y - 0.5) * size.height
        return CGPoint(x: center.x + x * cos(turn) - y * sin(turn), y: center.y + x * sin(turn) + y * cos(turn))
    }
    var bounds: CGRect {
        let w = abs(size.width * cos(turn)) + abs(size.height * sin(turn))
        let h = abs(size.width * sin(turn)) + abs(size.height * cos(turn))
        return CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
    }
}
enum InkLasso {
    static func contains(_ polygon: [CGPoint], _ point: CGPoint) -> Bool {
        let path = CGMutablePath()
        path.addLines(between: polygon)
        path.closeSubpath()
        return path.contains(point, using: .evenOdd)
    }
    static func page(at point: CGPoint, frames: [UUID: CGRect]) -> UUID? {
        frames.first { $0.value.contains(point) }?.key
    }
}

@main struct OwlLassoObjectsTests {
    static func main() {
        let first = UUID(), next = UUID()
        let page = CGRect(x: 0, y: 0, width: 100, height: 100)
        let frames = [first: page, next: page.offsetBy(dx: 0, dy: 120)]
        let photo = PageItem(center: CGPoint(x: 40, y: 30), rotation: .pi / 3)
        let audio = PageItem(content: .recording, center: CGPoint(x: 65, y: 35), assetReference: "recording")
        let text = PageItem(content: .text, center: CGPoint(x: 80, y: 80))
        var hidden = photo
        hidden.hidden = true
        var locked = photo
        locked.locked = true
        precondition(!LassoObjects.isSelectable(photo, notebook: UUID(), page: NotebookPage(locked: true)))
        precondition(LassoObjects.isSelectable(photo, notebook: UUID(), page: NotebookPage()) && LassoObjects.isSelectable(audio, notebook: UUID(), page: NotebookPage()) && LassoObjects.isSelectable(text, notebook: UUID(), page: NotebookPage()))
        precondition(!LassoObjects.isSelectable(hidden, notebook: UUID(), page: NotebookPage()))
        precondition(!LassoObjects.isSelectable(locked, notebook: UUID(), page: NotebookPage()))
        let small = CGRect(x: 37, y: 27, width: 6, height: 6)
        let big = CGRect(x: 15, y: 9, width: 53, height: 45)
        func polygon(_ rect: CGRect) -> [CGPoint] {
            [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
             CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        }
        precondition(LassoObjects.catches(photo, in: polygon(big), bounds: big, page: page))
        precondition(!LassoObjects.catches(photo, in: polygon(small), bounds: small, page: page))
        let grazing = OwlLassoRegion(polygon(small))
        precondition(LassoObjects.catches(photo, in: grazing, rule: .touching, page: page))
        precondition(!LassoObjects.catches(photo, in: grazing, rule: .enclosed, page: page))
        precondition(LassoObjects.catches(photo, in: OwlLassoRegion(polygon(big)), rule: .enclosed, page: page))
        let concave = OwlLassoRegion([
            CGPoint(x: 14, y: 8), CGPoint(x: 69, y: 8), CGPoint(x: 69, y: 53),
            CGPoint(x: 45, y: 53), CGPoint(x: 45, y: 24), CGPoint(x: 35, y: 24),
            CGPoint(x: 35, y: 53), CGPoint(x: 14, y: 53)
        ])
        precondition(LassoObjects.catches(photo, in: concave, rule: .touching, page: page))
        precondition(!LassoObjects.catches(photo, in: concave, rule: .enclosed, page: page))
        let reverseDrag = OwlLassoShape.rectangle.outline(from: CGPoint(x: 12, y: 14), to: CGPoint(x: 2, y: 4))
        precondition(OwlLassoRegion(reverseDrag).bounds == CGRect(x: 2, y: 4, width: 10, height: 10))
        let force = [0, 0.01, 0.3, 1, 2, 3.2, 4].map { OwlPressureProfile.width(base: 12, force: $0, limit: 4) }
        precondition(force == force.sorted() && force[0] < force[3] && force[3] < force[4])
        precondition(force[0] == 0.1 && force[1] == 0.1 && abs(force[5] - 12) < 1e-8 && force[6] == 12)
        precondition(OwlPressureProfile.width(base: 240, force: 0, limit: 4) == 0.1)
        precondition(OwlPressureProfile.width(base: 240, force: 4, limit: 4) == 240)
        precondition(OwlPressureProfile.width(base: 24, force: 9, limit: 4) == 24)
        precondition(OwlPressureProfile.width(base: 12, force: 0, limit: 0) == 12)
        precondition(OwlPressureProfile.width(base: 12, force: .nan, limit: 4) == 12)
        precondition(LassoObjects.bounds(of: [first: [photo], next: [audio]], frames: frames)!.maxY > 150)
        let pages = [first: [photo, audio, text], next: []]
        let selected = [first: [photo, audio]]
        let moved = LassoObjects.changed(selected, by: CGSize(width: -5, height: 120), copying: false, pages: pages, frames: frames)!
        precondition(moved.items[first] == [text])
        precondition(moved.items[next]!.map(\.id) == [photo.id, audio.id])
        precondition(moved.items[next]!.map(\.center) == [CGPoint(x: 35, y: 30), CGPoint(x: 60, y: 35)])
        precondition(moved.items[next]!.map(\.assetReference) == ["existing", "recording"])
        precondition(moved.selection[next] == Set([photo.id, audio.id]))
        let duplicate = LassoObjects.changed(selected, by: CGSize(width: 3, height: 0), copying: true, pages: pages, frames: frames)!
        precondition(Array(duplicate.items[first]!.prefix(3)) == pages[first]!)
        precondition(duplicate.items[first]![3].id != photo.id && duplicate.items[first]![3].assetReference == photo.assetReference)
        precondition(LassoObjects.changed(selected, by: CGSize(width: 0, height: 75), copying: false, pages: pages, frames: frames) == nil)
        let workspaces = frames.mapValues { $0.insetBy(dx: -300, dy: 0) }
        let offSheet = LassoObjects.changed([first: [photo]], by: CGSize(width: -150, height: 0), copying: false,
                                            pages: pages, frames: frames, workspaces: workspaces)!
        precondition(offSheet.items[first]?.first?.center == CGPoint(x: -110, y: 30))
        precondition(offSheet.items[first]?.first?.assetReference == photo.assetReference)
        precondition(LassoObjects.bounds(of: [first: [offSheet.items[first]!.first!]], frames: frames, workspaces: workspaces)!.maxX < 0)
        let bookmark = UUID()
        var chip = PageItem(source: "owlVideoMark", link: .init(owlVideoID: bookmark), content: .videoChip,
                            center: CGPoint(x: 40, y: 12), size: CGSize(width: 40, height: 20))
        let shot = PageItem(source: "owlVideoMark", center: CGPoint(x: 50, y: 42), size: CGSize(width: 60, height: 36),
                            assetReference: "screen-image")
        let legacy = [chip, shot]
        let inferred = OwlVideoItemPairs(legacy)
        precondition(inferred.screenshot(forChip: chip.id) == shot.id)
        precondition(legacy[0].owlVideoShotID == nil) // looking must not write a migration
        precondition(OwlVideoItemPairs([shot, chip]).screenshot(forChip: chip.id) == nil)
        var other = chip
        other.id = UUID()
        precondition(OwlVideoItemPairs([other, chip, shot]).screenshot(forChip: chip.id) == nil)
        other.raw["owlVideoShotID"] = "future format"
        precondition(OwlVideoItemPairs([other, shot]).screenshot(forChip: other.id) == nil)

        chip.owlVideoShotID = shot.id
        let items = [shot, text, chip] // explicit binding doesn't need order or adjacency
        let explicit = OwlVideoItemPairs(items)
        precondition(explicit.expanded([shot.id]) == Set([chip.id, shot.id]))
        precondition(explicit.expanded([chip.id]) == Set([chip.id, shot.id]))
        precondition(explicit.expanded([text.id]) == [text.id])

        var changedShot = shot
        changedShot.center.x += 17
        changedShot.center.y -= 2
        changedShot.size.width = 40
        changedShot.size.height = 30
        var arranged = items
        OwlVideoItemPairs.apply(explicit.arranging(changedShot, in: items), to: &arranged)
        precondition(arranged[2].center == CGPoint(x: 67, y: 67)) // two points below the screenshot
        changedShot.rotation = .pi / 2
        let rotated = OwlVideoItemPairs.labelCenter(shot: changedShot, label: chip.size)
        precondition(abs(rotated.x - 72) < 0.001 && abs(rotated.y - 72) < 0.001)
        let remembered = OwlVideoItemPairs.fittedScreenshotSize(
            natural: CGSize(width: 1600, height: 900),
            sheet: CGSize(width: 800, height: 1000),
            rememberedWidth: 320
        )
        precondition(remembered == CGSize(width: 320, height: 180)) // #6 remembered width keeps aspect ratio
        precondition(arranged[2].size == chip.size)
        precondition(arranged[2].link?.owlVideoID == bookmark && arranged[0].assetFile == "screen-image")
        var group = items
        group[0] = changedShot
        group[2].rotation = .pi / 2
        group[2].size.width *= 3
        explicit.reconcileGeometry(&group, before: items, selected: [shot.id, chip.id])
        precondition(group[2].center == rotated && group[2].rotation == 0 && group[2].size == chip.size)
        var nudged = items
        nudged[2].center.x += 1
        explicit.reconcileGeometry(&nudged, before: items, selected: [chip.id])
        precondition(nudged[0].center.x == shot.center.x + 1)
        precondition(explicit.arranging(shot, in: items).isEmpty) // no-op doesn't update stored data

        let mixed = [first: [chip, shot, audio], next: []]
        let includesPhoto = [first: [shot, audio]]
        let relocated = LassoObjects.changed(includesPhoto, by: CGSize(width: 0, height: 112), copying: false, pages: mixed, frames: frames)!
        precondition(relocated.items[first]!.isEmpty && relocated.selection[next] == Set([chip.id, shot.id, audio.id]))
        let arrived = relocated.items[next]!
        precondition(arrived[0].owlVideoShotID == arrived[1].id)
        precondition(arrived[0].center.y == 4 && arrived[1].center.y == 34)
        precondition(arrived[0].link?.owlVideoID == bookmark && arrived[1].assetFile == "screen-image")
        // The chip alone would still be on the old sheet; the photo decides
        // the pair's destination and its signed paper-relative coordinates.
        let straddling = LassoObjects.changed([first: [shot]], by: CGSize(width: 0, height: 81), copying: false, pages: mixed, frames: frames)!
        precondition(straddling.items[next]!.map { $0.center.y } == [-27, 3])
        precondition(straddling.items[first] == [audio])

        let duplicated = LassoObjects.changed([first: [chip]], by: CGSize(width: 0, height: 16), copying: true, pages: mixed, frames: frames)!
        let newPair = Array(duplicated.items[first]!.suffix(2))
        precondition(newPair[0].id != chip.id && newPair[1].id != shot.id && newPair[0].owlVideoShotID == newPair[1].id)
        precondition(newPair[0].link?.owlVideoID == bookmark && newPair[1].assetFile == "screen-image")
        precondition(duplicated.items[first]!.first!.owlVideoShotID == shot.id)
        precondition(OwlVideoItemPairs([chip]).expanded([chip.id]) == [chip.id]) // missing picture doesn't disable seeking
        print("OwlLuna lasso placement, paired video items, hit tests and pressure-width checks passed")
    }
}
