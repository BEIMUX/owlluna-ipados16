import Foundation

@main
struct OwlMenuFlowTests {
    static func main() {
        var flow = OwlMenuFlow<String, Int>()
        for _ in 0..<5000 {
            flow.present("long")
            flow.present("lookup")
            precondition(flow.sheet == "long")
            flow.follow(with: "library")
            precondition(flow.sheet == nil)
            flow.present("conflict")
            precondition(flow.sheet == nil)
            flow.didDismiss(active: true)
            precondition(flow.sheet == "library")
            flow.sheet = nil
            flow.didDismiss(active: true)
            flow.capture(1)
            flow.present("lookup")
            precondition(flow.grab == 1 && flow.sheet == nil)
            flow.follow(with: "share")
            precondition(flow.grab == nil && flow.sheet == nil)
            flow.didDismiss(active: false)
            precondition(flow.sheet == nil)
            flow.capture(2)
            flow.follow(with: "share")
            flow.didDismiss(active: true)
            precondition(flow.sheet == "share")
            flow.sheet = nil
            flow.didDismiss(active: true)
        }
        print("PASS: 5000 menu cycles, competing taps, dismissal handoffs and closed notebook")
    }
}
