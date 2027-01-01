import Foundation
@preconcurrency import EventKit

/// Only the query is serialized. Never store calendar text in a document or thumbnail.
enum OwlScheduleReader {
    static func allowed(_ reminders: Bool) -> Bool {
        OwlEventPermissions.state(for: reminders ? .reminder : .event) == .allowed
    }

    static func enable(_ query: OwlShapeSchedule) {
        UserDefaults.standard.set(true, forKey: "owlSchedule." + query.id.uuidString)
    }

    static func lines(_ query: OwlShapeSchedule) async -> [String] {
        await CalendarSource.shared.lines(query)
    }
}

private actor CalendarSource {
    static let shared = CalendarSource()
    private let store = EKEventStore()

    func lines(_ query: OwlShapeSchedule) async -> [String] {
        guard UserDefaults.standard.bool(forKey: "owlSchedule." + query.id.uuidString),
              OwlScheduleReader.allowed(query.reminders) else { return ["请在形状面板中关联日程"] }
        let interval = query.interval(now: .now)
        var sources: [EKCalendar]?
        if let id = query.calendarID {
            let kind: EKEntityType = query.reminders ? .reminder : .event
            guard let source = store.calendars(for: kind).first(where: { $0.calendarIdentifier == id })
            else { return ["来源不可用，请重新选择"] }
            sources = [source]
        }
        var entries: [(Date, String, Bool)] = []
        if query.reminders {
            let predicate = store.predicateForIncompleteReminders(withDueDateStarting: interval.start,
                ending: interval.end, calendars: sources)
            entries = await withCheckedContinuation { continuation in
                store.fetchReminders(matching: predicate) { reminders in
                    let matches = (reminders ?? []).compactMap { reminder -> (Date, String, Bool)? in
                        guard let parts = reminder.dueDateComponents,
                              let date = (parts.calendar ?? Calendar.current).date(from: parts),
                              date >= interval.start, date < interval.end,
                              query.includes(reminder.title ?? "", reminder.notes) else { return nil }
                        return (date, reminder.title ?? "未命名提醒", parts.hour == nil)
                    }
                    continuation.resume(returning: matches)
                }
            }
        } else {
            let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: sources)
            for event in store.events(matching: predicate) where query.includes(event.title ?? "", event.notes) {
                entries.append((event.startDate, event.title ?? "未命名事件", event.isAllDay))
            }
        }
        guard OwlScheduleReader.allowed(query.reminders) else { return ["请允许读取日程"] }
        guard !entries.isEmpty else { return [query.reminders ? "没有待办提醒" : "暂无日程"] }
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        let day = DateFormatter()
        day.dateFormat = "M月d日 "
        return entries.sorted { $0.0 < $1.0 }.prefix(32).map { entry in
            let date = query.upcoming ? day.string(from: entry.0) : ""
            let hour = entry.2 ? "全天" : time.string(from: entry.0)
            return date + hour + "  " + entry.1
        }
    }
}
