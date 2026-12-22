import Foundation

// The production store is extracted without its SwiftUI/PencilKit views by Verify-PenCollections.sh.
struct ToolPreset: Codable, Identifiable, Hashable {
    var id = UUID()
    var ink: String
    var color: UInt32
    var width: Double
    var inkType: String? { ink == "unsupported" ? nil : ink }
    var opacity = 1.0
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
        let active = restored.openID!
        let emptyID = restored.collections[0].id
        let noncurrent = restored.delete(emptyID)!
        precondition(restored.restore(noncurrent) == "默认")
        precondition(restored.openID == active && restored.collections.first?.id == emptyID)
        precondition(restored.restore(noncurrent) == nil)
        let current = restored.delete(active)!
        precondition(restored.openID == emptyID)
        precondition(restored.restore(current) != nil && restored.openID == active)
        precondition(restored.collections.first?.id == emptyID, "real empty default survives undo")
        restored.delete(active)
        let last = restored.delete(emptyID)!
        precondition(restored.restore(last) == "默认" && restored.collections.count == 1)
        let another = restored.delete(emptyID)!
        let newID = restored.openID!
        precondition(restored.append(pen, to: newID))
        precondition(restored.restore(another) == "默认 (2)")
        precondition(restored.collections.count == 2 && restored.collections.last?.pens.count == 1)
        var exact = pen
        exact.width += 0.0005
        precondition(restored.duplicate(of: exact, in: newID) == nil)
        exact = pen
        exact.opacity = 0.9999
        precondition(restored.duplicate(of: exact, in: newID) == nil)
        let recovered = PenCollections(defaults: defaults)
        precondition(recovered.collections == restored.collections && recovered.openID == restored.openID)
        defaults.set(try JSONEncoder().encode([first, first]), forKey: "owlPenCollections")
        let repair = PenCollections(defaults: defaults)
        precondition(Set(repair.collections.map(\.id)).count == 2)
        precondition(Set(repair.collections.flatMap(\.pens).map(\.id)).count == 2)
        precondition(repair.preset(pen.id) == pen)
        precondition(PenCollections(defaults: defaults).collections == repair.collections)
        print("PASS: collection migration, duplicate IDs, exact widths and opacity, delete/undo, reorder and reload.")
    }
}
