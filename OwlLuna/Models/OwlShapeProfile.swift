import Foundation

struct OwlShapeProfile: Hashable, Codable, Sendable {
    enum Form: String, CaseIterable, Codable, Sendable {
        case regular, parallel, trapezoid
        var title: String {
            switch self {
            case .regular: "矩形"
            case .parallel: "平行四边形"
            case .trapezoid: "梯形"
            }
        }
    }
    var form = Form.regular
    var slant: Double = 0.2
    var corners: [Int: Double] = [:]

    func radius(_ index: Int, base: CGFloat) -> CGFloat {
        min(400, max(0, corners[index].map { CGFloat($0) } ?? base))
    }

    func vertices(_ size: CGSize) -> [CGPoint] {
        let w = size.width, h = size.height
        let offset = form == .regular ? 0 : CGFloat(min(0.45, abs(slant))) * w
        let upperLeft = slant > 0 ? offset : 0
        let lowerLeft = slant < 0 ? offset : 0
        let upperRight = form == .parallel ? lowerLeft : upperLeft
        let lowerRight = form == .parallel ? upperLeft : lowerLeft
        return [CGPoint(x: upperLeft, y: 0), CGPoint(x: w - upperRight, y: 0),
                CGPoint(x: w - lowerRight, y: h), CGPoint(x: lowerLeft, y: h)]
    }
}

struct OwlShapeSchedule: Codable, Hashable, Sendable {
    var id = UUID()
    var reminders = false
    var calendarID: String?
    var tag = ""
    var day: Date?
    var upcoming = false

    func interval(now: Date, calendar: Calendar = .current) -> DateInterval {
        let start = calendar.startOfDay(for: upcoming ? now : day ?? now)
        let end = calendar.date(byAdding: .day, value: upcoming ? 30 : 1, to: start) ?? start
        return DateInterval(start: start, end: end)
    }

    func includes(_ title: String, _ notes: String?) -> Bool {
        let filter = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        return filter.isEmpty || title.localizedCaseInsensitiveContains(filter)
            || notes?.localizedCaseInsensitiveContains(filter) == true
    }
}
