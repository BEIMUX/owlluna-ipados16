import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main
struct OwlViewHistoryTests {
    static func main() throws {
        let pageA = UUID(), pageB = UUID()
        func place(_ page: UUID, _ x: CGFloat, zoom: CGFloat = 1) -> EditorPlace {
            EditorPlace(pageID: page, point: CGPoint(x: x, y: 100), share: CGPoint(x: 0.5, y: 0.5), zoom: zoom)
        }

        var history = OwlViewHistory()
        precondition(!history.canBack && !history.canForward)
        history.record(place(pageA, 0))
        history.record(place(pageA, 4)) // near-duplicate settle: dropped
        precondition(history.places.count == 1)
        history.record(place(pageA, 300, zoom: 2))
        history.record(place(pageB, 0))
        precondition(history.places.count == 3 && history.canBack && !history.canForward)
        precondition(history.back()?.pageID == pageA)
        precondition(history.back()?.point.x == 0)
        precondition(history.back() == nil)
        precondition(history.forward()?.zoom == 2)
        // Recording after stepping back drops the forward branch.
        history.record(place(pageB, 500))
        precondition(!history.canForward && history.places.count == 3)
        precondition(history.current?.point.x == 500)

        var original = place(pageA, 300, zoom: 2)
        original.isAtPageTop = true
        original.boards[pageB] = EditorPlace.Board(middle: .zero, zoom: 4.5)
        let offPaper = CGPoint(x: -140, y: 720)
        let focused = original.focusingVideoNote(page: pageB, center: offPaper, board: true)!
        precondition(focused.pageID == pageB && focused.point == offPaper && focused.isBoardOpen)
        precondition(focused.stackZoom == 2 && focused.zoom == 4.5 && !focused.isAtPageTop)
        precondition(focused.boards[pageB]?.middle == offPaper && original.boards[pageB]?.middle == .zero)
        let backToPaper = focused.focusingVideoNote(page: pageA, center: .zero, board: false)!
        precondition(!backToPaper.isBoardOpen && backToPaper.zoom == 2)
        precondition(backToPaper.share == CGPoint(x: 0.5, y: 0.5))
        precondition(original.focusingVideoNote(page: pageB, center: CGPoint(x: CGFloat.nan, y: 0), board: true) == nil)
        var jumps = OwlViewHistory()
        jumps.record(original)
        jumps.record(focused)
        precondition(jumps.back() == original && jumps.forward() == focused)

        // Bookmarks persist page, point and zoom.
        let bookmark = OwlViewBookmark(name: "重点", place: place(pageB, 42, zoom: 1.5))
        let notebook = UUID()
        let defaults = UserDefaults(suiteName: "owlViewHistoryTests")!
        defaults.removePersistentDomain(forName: "owlViewHistoryTests")
        OwlViewBookmarks.save([bookmark], notebook: notebook, defaults: defaults)
        let loaded = OwlViewBookmarks.all(notebook: notebook, defaults: defaults)
        precondition(loaded == [bookmark])
        precondition(OwlViewBookmarks.all(notebook: UUID(), defaults: defaults).isEmpty)
        defaults.removePersistentDomain(forName: "owlViewHistoryTests")
        var a = OwlViewBookmark(name: "A", place: place(pageA, 10))
        a.holdSeconds = 2
        let b = OwlViewBookmark(name: "B", place: place(pageB, 10, zoom: 2.5))
        var lock = OwlViewBookmark(name: "Locked", place: place(pageB, 300))
        lock.timelineStart = 9
        lock.holdSeconds = 3
        lock.timelineLocked = true
        var list = [a, b, lock]
        let preview = OwlBookmarkPlayback.ordered(list, hold: 7)
        precondition(preview.map { $0.timelineStart } == [0, 2, 9])
        let play = OwlBookmarkPlayback(bookmarks: preview, holdSeconds: 7)
        precondition(play.stay(for: 0) == 2 && play.stay(for: 1) == 7 && play.stay(for: 2) == 3)
        precondition(OwlBookmarkPlayback.edit(&list, id: b.id, hold: 7, duration: 8) != nil)
        precondition(OwlBookmarkPlayback.edit(&list, id: b.id, hold: 7, start: 5) != nil)
        precondition(OwlBookmarkPlayback.edit(&list, id: lock.id, hold: 7, start: 0) != nil)
        precondition(OwlBookmarkPlayback.edit(&list, id: b.id, hold: 7, start: .infinity) != nil)
        precondition(OwlBookmarkPlayback.edit(&list, id: a.id, hold: 7, duration: 3) != nil)
        precondition(OwlBookmarkPlayback.conflict(before: list, after: list, hold: 7, newHold: 8) != nil)
        precondition(OwlBookmarkPlayback.conflict(before: list, after: list, hold: 7, newHold: 6) == nil)
        precondition(list == [a, b, lock])
        precondition(OwlBookmarkPlayback.edit(&list, id: b.id, hold: 7, start: 12) == nil)
        precondition(list.map { $0.id } == [a.id, lock.id, b.id])
        precondition(list[2].place.zoom == 2.5 && list[1] == lock)
        print("View history, bookmark order, zoom and locked durations passed.")
    }
}
