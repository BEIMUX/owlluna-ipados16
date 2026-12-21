import Foundation

// Page-manager multi-select logic (B05): tick, range, invert, batch-move landing.
// Run: swiftc OwlLuna/Editor/PageSelection.swift Verification/OwlPageSelectionTests.swift -o /tmp/owl-page-selection-tests && /tmp/owl-page-selection-tests
@main struct OwlPageSelectionTests {
    static func main() {
        let pages = (0..<6).map { _ in UUID() }

        // Hold one page, then hold a later one: the whole run ticks.
        var selection = PageSelection()
        selection.toggle(pages[1])
        selection.extend(to: pages[4], in: pages)
        precondition(selection.ordered(in: pages) == Array(pages[1...4]))

        // Invert ticks exactly the rest, and inverting again comes back.
        selection.invert(in: pages)
        precondition(selection.ordered(in: pages) == [pages[0], pages[5]])
        selection.invert(in: pages)
        precondition(selection.ordered(in: pages) == Array(pages[1...4]))

        // Select all, then invert, leaves nothing ticked.
        selection.selectAll(pages)
        selection.invert(in: pages)
        precondition(selection.isEmpty)

        // A deleted page leaves the selection; the rest keep their order.
        selection.selectAll(pages)
        selection.keep(only: Array(pages.dropFirst()))
        precondition(selection.ordered(in: pages) == Array(pages.dropFirst()))

        // Batch move: the ticked pages land together, in their own order, in the named gap.
        let moved = PageOrder.moving([pages[1], pages[3]], toSlot: 6, in: pages)
        precondition(moved == [pages[0], pages[2], pages[4], pages[5], pages[1], pages[3]])
        let toFront = PageOrder.moving([pages[2], pages[3]], toSlot: 0, in: pages)
        precondition(toFront == [pages[2], pages[3], pages[0], pages[1], pages[4], pages[5]])
        // Before page 3 is slot 2; after page 3 is slot 3.
        precondition(PageOrder.moving([pages[5]], toSlot: 2, in: pages)
                     == [pages[0], pages[1], pages[5], pages[2], pages[3], pages[4]])
        precondition(PageOrder.moving([pages[0]], toSlot: 3, in: pages)
                     == [pages[1], pages[2], pages[0], pages[3], pages[4], pages[5]])

        print("OwlPageSelectionTests passed")
    }
}
