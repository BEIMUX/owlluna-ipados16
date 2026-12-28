import Foundation

@main
struct OwlFilePresentationTests {
    static func main() {
        var state = OwlFilePresentation()
        let a = UUID(), b = UUID()
        state.open(.pageFile(a, .pdf))
        let original = state.request!.id
        state.open(.pageFile(b, .image))
        precondition(state.request?.target == .pageFile(a, .pdf))
        precondition(state.expire(original))
        state.open(.pageFile(b, .image))
        let second = state.request!.id
        state.appeared(original)
        precondition(state.pendingID == second)
        precondition(state.take(original) == nil)
        state.appeared(second)
        precondition(!state.expire(second))
        precondition(state.take(second) == .pageFile(b, .image))
        precondition(state.take(second) == nil)
        for _ in 0..<200 {
            state.open(.pageVideo(a))
            let cancel = state.request!.id
            state.appeared(cancel)
            state.cancel(cancel)
            state.open(.libraryVideo)
            state.cancel(cancel)
            precondition(state.take(state.request!.id) == .libraryVideo)
        }
        print("PASS: typed file requests, late callbacks, presentation timeout, cancel and reopen")
    }
}
