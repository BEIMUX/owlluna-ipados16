import Foundation

@main
enum OwlChromeMetricsTests {
    static func main() {
        typealias Metrics = OwlChromeMetrics
        precondition(Metrics.hit >= 44)
        for width: CGFloat in [0, 44, 64, 112] {
            for rail in [true, false] {
                for favorites in [true, false] {
                    let c = Metrics.BottomControls(trayWidth: width, hasRail: rail, favoritesVisible: favorites)
                    precondition(c.railX >= width)
                    precondition(c.favoritesX >= (rail ? c.railX + 36 : width) + 8)
                    precondition(c.paperX >= c.favoritesX + (favorites ? 52 : 0))
                    precondition(c.paperX + 88 <= 320)
                }
            }
        }
        for width in stride(from: 0, through: 1500, by: 1) {
            let available = CGFloat(width)
            for kind in [Metrics.Card.narrow, .grid] {
                let ideal: CGFloat = kind == .grid ? 408 : 320
                let actual = kind.width(ideal, available: available)
                precondition(actual == min(available, ideal))
            }
            let height = Metrics.panelHeight(720, floor: 158, bottom: available)
            precondition(height == min(720, max(0, available - 158)))
            let plan = Metrics.Header(width: available, editing: false, large: false, board: false)
            if plan.showsTitle { precondition(plan.full) }
            if plan.full { precondition(plan.regularLeading) }
            if plan.regularLeading { precondition(plan.history) }
        }
        precondition(Metrics.Card.grid.width(500, available: 700) == 440)
        precondition(Metrics.Card.narrow.width(175, available: 700) == 280)
        for width: CGFloat in [744, 768, 810, 820, 834] {
            let portrait = Metrics.Header(width: width, editing: false, large: false, board: false)
            precondition(portrait.full && !portrait.showsTitle)
            let editing = Metrics.Header(width: width, editing: true, large: true, board: false)
            precondition(editing.regularLeading && !editing.showsTitle)
        }
        print("OwlChromeMetrics: PASS")
    }
}
