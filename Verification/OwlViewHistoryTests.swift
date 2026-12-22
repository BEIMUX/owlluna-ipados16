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
        print("View history and view bookmarks passed.")
    }
}
