import Foundation

@main
struct OwlEditorSelectionTests {
    static func main() {
        let a = UUID(), b = UUID(), x = UUID(), y = UUID(), z = UUID()
        let ax = ItemSelection(pageID: a, itemID: x)
        var pick = OwlEditorSelection()
        precondition(pick.focus == nil && !pick.hasLasso)
        pick = pick.focusing(ax)
        precondition(pick.focus == ax && pick.multiIDs.isEmpty)
        pick = .items(on: a, ids: [x, y], preferred: x)
        precondition(pick.focus == ax && pick.multiIDs == [x, y])
        pick = pick.focusing(ItemSelection(pageID: a, itemID: y))
        precondition(pick.multiIDs.count == 2)
        let other = pick.focusing(ItemSelection(pageID: b, itemID: y))
        precondition(other.multiIDs.isEmpty && other.focus?.pageID == b)
        precondition(pick.focusing(nil).focus == nil)
        let mixed = pick.loop(strokes: [a: [1, 5], b: []], objects: [b: [x, y]])
        precondition(mixed.focus == nil && mixed.multiIDs.isEmpty && mixed.pages == [a, b])
        precondition(mixed.strokeCount == 2 && mixed.objectCount == 2)
        let swapped = mixed.loop(strokes: [a: [0, 3]], objects: [a: [y, z], b: []])
        precondition(swapped != mixed && swapped.pages == [a] && swapped.objects[b] == nil)
        precondition(swapped.loop(strokes: [b: [4]], objects: nil).objects == [a: [y, z]])
        precondition(swapped.focusing(nil) == swapped)
        precondition(swapped.loop(strokes: [:], objects: [:]) == OwlEditorSelection())
        let filtered = OwlEditorSelection.items(on: a, ids: [y, z], preferred: x)
        precondition(filtered.focus.map { filtered.multiIDs.contains($0.itemID) } == true)
        precondition(filtered.loop(strokes: [:], objects: [:]) == filtered)
        precondition(filtered.focusing(ax).multiIDs.isEmpty)
        precondition(OwlEditorSelection.items(on: a, ids: [], preferred: x).focus == nil)
        let one = OwlEditorSelection.items(on: a, ids: [z], preferred: y)
        precondition(one.multiIDs.isEmpty && one.focus?.itemID == z)
        for i in 0..<10000 {
            pick = pick.loop(strokes: [a: [i]], objects: [a: [x]])
            precondition(pick.hasLasso && pick.focus == nil && pick.strokes[a] == [i])
            pick = pick.focusing(ax)
            precondition(pick.focus == ax && !pick.hasLasso && pick.pages.isEmpty)
        }
        print("PASS: selection identity, mixed pages, focus, filtering, restoration and 10000 transitions")
    }
}
