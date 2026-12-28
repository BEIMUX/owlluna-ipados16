/// Only one native presentation can own the menu at a time.
/// A follow-up starts from SwiftUI's dismissal callback, not a timer.
struct OwlMenuFlow<Sheet, Grab> {
    var sheet: Sheet?
    var grab: Grab?
    private var pending: Sheet?

    init() {}

    var idle: Bool { sheet == nil && grab == nil && pending == nil }

    mutating func present(_ item: Sheet) {
        guard idle else { return }
        sheet = item
    }

    mutating func capture(_ item: Grab) {
        guard idle else { return }
        grab = item
    }

    mutating func follow(with next: Sheet) {
        guard sheet != nil || grab != nil else { return }
        pending = next
        sheet = nil
        grab = nil
    }

    mutating func didDismiss(active: Bool) {
        guard let next = pending else { return }
        pending = nil
        if active { present(next) }
    }
}
