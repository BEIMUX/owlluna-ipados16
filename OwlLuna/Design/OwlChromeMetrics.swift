import Foundation

/// Measured in points. Shrink the card body before either of its controls.
enum OwlChromeMetrics {
    static let hit: CGFloat = 44
    enum Card {
        case narrow, grid

        func width(_ requested: CGFloat, available: CGFloat) -> CGFloat {
            let range: ClosedRange<CGFloat> = self == .grid ? 340...440 : 280...330
            return min(max(0, available), max(range.lowerBound, min(range.upperBound, requested)))
        }
    }

    static func panelHeight(_ requested: CGFloat, floor: CGFloat, bottom: CGFloat) -> CGFloat {
        min(max(hit, requested), max(0, bottom - floor))
    }

    /// Reserve the complete iPad command groups before admitting a centred title.
    struct Header {
        let usable: CGFloat
        init(width: CGFloat, editing: Bool, large: Bool, board: Bool) {
            usable = width - (editing ? 76 : 0) - (large ? 54 : 0) - (board ? 144 : 0)
        }
        var showsTitle: Bool { usable >= 900 }
        var full: Bool { usable >= 704 }
        var regularLeading: Bool { usable >= 516 }
        var history: Bool { usable >= 338 }
    }
}
