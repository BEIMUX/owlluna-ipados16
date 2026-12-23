import Foundation

@main
struct OwlPresenterTests {
    static func main() {
        var requests = OwlPresenter<UUID>()
        let original = UUID()
        var pages = [original, UUID()]
        precondition(!requests.enqueue(original, busy: true))
        precondition(requests.enqueue(original))
        let first = requests.token!
        precondition(!requests.enqueue(pages[1]))
        var gate = OwlPresentationGate()
        // Simulate a delayed dismissal with a single false ready frame.
        for tick in 0..<28 {
            precondition(gate.sample(ready: tick == 8, elapsed: .milliseconds(tick * 32)) == .wait)
        }
        precondition(gate.sample(ready: true, elapsed: .milliseconds(900)) == .wait)
        precondition(gate.sample(ready: true, elapsed: .milliseconds(932)) == .present)
        precondition(gate.sample(ready: true, elapsed: .seconds(1)) == .wait)
        pages.reverse()
        precondition(requests.take(first) == pages[1])
        precondition(requests.take(first) == nil)

        var pdf = OwlPresenter<OwlPDFPickerMode>()
        precondition(pdf.enqueue(.destination))
        let old = pdf.token!
        precondition(!pdf.pending!.allowsMultiple)
        pdf.cancel()
        precondition(pdf.enqueue(.document))
        let retry = pdf.token!
        precondition(pdf.take(old) == nil)
        precondition(pdf.take(retry)!.allowsMultiple)
        precondition(pdf.enqueue(.pages))
        precondition(!pdf.take(pdf.token!)!.allowsMultiple)

        var blocked = OwlPresentationGate()
        precondition(blocked.sample(ready: false, elapsed: .seconds(2)) == .wait)
        precondition(blocked.sample(ready: false, elapsed: .seconds(4)) == .timedOut)
        precondition(blocked.sample(ready: true, elapsed: .seconds(5)) == .wait)
        print("PASS: presentation retries, duplicate taps, target identity, timeout, PDF modes")
    }
}
