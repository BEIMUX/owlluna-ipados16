import Foundation

// The production store is extracted without its SwiftUI/PencilKit views by Verify-PenCollections.sh.
struct ToolPreset: Codable, Identifiable, Hashable {
    var id = UUID()
    var ink: String
    var color: UInt32
    var width: Double
    var inkType: String? { ink == "unsupported" ? nil : ink }
    func isSameTool(as other: ToolPreset) -> Bool {
        ink == other.ink && color == other.color && abs(width - other.width) < (min(width, other.width) < 1 ? 0.001 : 0.15)
    }
}

@main
struct OwlPenCollectionsTests {
    @MainActor
    static func main() throws {
        let suite = "OwlPenCollectionsTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let pen = ToolPreset(ink: "pen", color: 0x11223355, width: 0.021)
        let first = PenCollection(name: "第一组", pens: [pen])
        let second = PenCollection(name: "第二组", pens: [pen])
        // Build 14 kept identical pen IDs in different collections (and in the shelf).
        defaults.set(try JSONEncoder().encode([first, second]), forKey: "owlPenCollections")
        let migrated = PenCollections(defaults: defaults)
        precondition(migrated.collections.map(\.id) == [first.id, second.id])
        precondition(migrated.openID == first.id)
        let original = migrated.collections[0].pens[0]
        precondition(original.id != pen.id && migrated.collections[1].pens[0].id != original.id)
        precondition(original.ink == pen.ink && original.color == pen.color && original.width == pen.width)

        migrated.select(second.id)
        migrated.rename(second.id, to: "  英文笔记  ")
        migrated.move(second.id, by: -1)
        migrated.move(second.id, by: -1)
        migrated.move(first.id, by: Int.max)
        precondition(migrated.openID == second.id)
        precondition(migrated.collections.map(\.name) == ["英文笔记", "第一组"])
        precondition(migrated.adjacent(-1) == nil && migrated.adjacent(1) == first.id)
        migrated.reorder(IndexSet(integer: 0), to: 2)
        precondition(migrated.collections.map(\.id) == [first.id, second.id])
        precondition(migrated.openID == second.id)
        precondition(migrated.adjacent(-1) == first.id && migrated.adjacent(1) == nil)
        migrated.reorder(IndexSet(integer: 1), to: 0)
        precondition(migrated.collections.map(\.id) == [second.id, first.id])
        precondition(OwlToolOrder.moving(["隐藏", "显示", "录音"], from: IndexSet(integer: 2), to: 0) == ["录音", "隐藏", "显示"])
        precondition(OwlToolOrder.moving([1, 2, 3, 4], from: IndexSet([0, 2]), to: 4) == [2, 4, 1, 3])
        precondition(OwlToolOrder.moving([1, 2, 3], from: IndexSet(integer: 0), to: 1) == [1, 2, 3])
        precondition(OwlToolOrder.moving([1], from: IndexSet(integer: 1), to: 0) == [1])

        let lastUsed = ToolPreset(ink: "marker", color: 0xBEEF0099, width: 0)
        precondition(migrated.append(lastUsed, to: second.id))
        precondition(!migrated.append(lastUsed, to: UUID()))
        precondition(!migrated.append(ToolPreset(ink: "unsupported", color: 0, width: 1), to: second.id))
        var saved = migrated.current!.pens.last!
        precondition(saved.id != lastUsed.id && saved.ink == lastUsed.ink && saved.color == lastUsed.color && saved.width == 0)
        precondition(migrated.collections[1].pens == [original])
        saved.color = 0xCBEF0099
        migrated.updateSavedPen(saved)
        precondition(migrated.current!.pens.last == saved)
        precondition(migrated.collections[1].pens == [original])

        let restored = PenCollections(defaults: defaults)
        precondition(restored.collections == migrated.collections)
        precondition(restored.openID == second.id)
        restored.removePen(saved.id, from: second.id)
        precondition(restored.current?.pens.count == 1)
        restored.delete(second.id)
        precondition(restored.openID == first.id)
        restored.delete(first.id)
        // C04: deleting the last group leaves an empty default group.
        precondition(restored.collections.count == 1 && restored.current?.name == "默认" && restored.current?.pens.isEmpty == true)
        restored.create()
        precondition(restored.current?.name == "集合 2" && restored.current?.pens.isEmpty == true)
        precondition(PenCollections(defaults: defaults).openID == restored.openID)
        print("Pen collection migration, reorder, rename, exact snapshots, selection and reload passed.")
    }
}
