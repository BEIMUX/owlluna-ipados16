import Foundation
import EventKit

struct AgendaEvent: Sendable, Equatable {
    var title: String
    var start: Date
    var isAllDay = false
}

enum AgendaError: LocalizedError {
    case notAllowed

    var errorDescription: String? {
        (Device.isMac
            ? String(localized: "OwlLuna isn't allowed to read your calendar. Allow it in System Settings › Privacy & Security › Calendars.")
            : String(localized: "OwlLuna isn't allowed to read your calendar. Allow it in Settings › Privacy & Security › Calendars."))
    }
}

protocol CalendarReading: Sendable {
    /// The events of the day `date` falls on. Throws when the calendar may not be read.
    func events(on date: Date, calendar: Calendar) async throws -> [AgendaEvent]
}

/// Reads the iPad's calendars. The events are read on the device and only ever written onto a page.
struct DeviceCalendar: CalendarReading {
    func events(on date: Date, calendar: Calendar) async throws -> [AgendaEvent] {
        let store = EKEventStore()
        let allowed: Bool
        if #available(iOS 17, *) {
            allowed = try await store.requestFullAccessToEvents()
        } else {
            allowed = try await store.requestAccess(to: .event)
        }
        guard allowed else { throw AgendaError.notAllowed }
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { $0.status != .canceled }
            .map { AgendaEvent(title: $0.title ?? "", start: $0.startDate, isAllDay: $0.isAllDay) }
    }
}

#if DEBUG
/// `-fakeCalendar` stands this in for the iPad's calendars, which a test can't fill or be allowed to read.
struct ScriptedCalendar: CalendarReading {
    func events(on date: Date, calendar: Calendar) async throws -> [AgendaEvent] {
        let day = calendar.startOfDay(for: date)
        return [AgendaEvent(title: "Lab group", start: day.addingTimeInterval(13.5 * 3600)),
                AgendaEvent(title: "Library books due", start: day, isAllDay: true),
                AgendaEvent(title: "Lecture: Cell Biology", start: day.addingTimeInterval(9 * 3600))]
    }
}
#endif

/// Today's events, printed on a page as a text box: all-day events first, then the rest by the clock.
enum Agenda {
    static let limit = 10

    static var calendar: any CalendarReading {
        #if DEBUG
        if LaunchOptions.arguments.contains("-fakeCalendar") { return ScriptedCalendar() }
        #endif
        return DeviceCalendar()
    }

    static func ordered(_ events: [AgendaEvent]) -> [AgendaEvent] {
        events.filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { ($0.isAllDay ? 0 : 1, $0.start, $0.title) < ($1.isAllDay ? 0 : 1, $1.start, $1.title) }
    }

    /// One event to a line, under `heading` if there is one. Past ten, the rest are counted.
    static func text(for events: [AgendaEvent], heading: String? = nil, timeZone: TimeZone = .current) -> String {
        let events = ordered(events)
        var time = Date.FormatStyle(date: .omitted, time: .shortened)
        time.timeZone = timeZone
        var lines = events.prefix(limit).map { event in
            "\(event.isAllDay ? String(localized: "All day") : event.start.formatted(time))  \(event.title.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
        if events.count > limit { lines.append(String(localized: "+ \(events.count - limit) more")) }
        return ((heading.map { [$0] } ?? []) + lines).joined(separator: "\n")
    }

    /// The box for a journal page: small, below the date, against the right-hand margin.
    static func item(for events: [AgendaEvent], on page: NotebookPage) -> PageItem? {
        guard !ordered(events).isEmpty else { return nil }
        var box = TextBox(string: text(for: events))
        box.fontSize = 11
        let unit = page.size.width / 800
        let width = min(max(page.size.width * 0.34, 150), 230)
        let size = CGSize(width: width, height: box.height(width: width))
        let head = page.template.flatMap { PageMasthead.baselines(for: $0, size: page.size) }.map { ($0.date + 26) * unit } ?? 48 * unit
        let right = page.size.width - 96 * unit
        var item = PageItem(content: .text(box), center: CGPoint(x: (right - width / 2).rounded(), y: (head + size.height / 2).rounded()), size: size)
        item.raw["agenda"] = .string(box.string)
        return item
    }

    /// What a new journal page is printed with: today's events when that is switched on and the calendar may be read.
    static func forJournal(now: Date = .now, calendar: Calendar = .current) async -> [AgendaEvent] {
        guard UserDefaults.standard.bool(forKey: SettingsKey.journalAgenda) else { return [] }
        return (try? await self.calendar.events(on: now, calendar: calendar)) ?? []
    }
}

extension PageItem {
    /// The events a journal page was printed with, as opposed to anything placed on it by hand. A mark that holds the
    /// printed words stops counting once they are typed over, even by a build that doesn't know to take it off.
    var isPrintedAgenda: Bool { raw["agenda"].map { $0.stringValue.map { $0 == text?.string } ?? true } ?? false }
}

// MARK: - G04 events: recurrence, calendars, layout, local fallback

/// Repeat rule for an event/reminder (spec G04 新建/重复）.
enum OwlRepeat: String, Codable, CaseIterable, Sendable {
    case none, daily, weekly, monthly, yearly
    var title: String {
        switch self {
        case .none: "不重复"
        case .daily: "每天"
        case .weekly: "每周"
        case .monthly: "每月"
        case .yearly: "每年"
        }
    }
    var frequency: EKRecurrenceFrequency? {
        switch self {
        case .none: nil
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
    }
    /// Which occurrences an edit/delete touches.
    enum Scope: String, CaseIterable, Sendable {
        case thisOnly, future, all
        var title: String {
            switch self {
            case .thisOnly: "仅此一次"
            case .future: "此后全部"
            case .all: "全部"
            }
        }
        var span: EKSpan { self == .thisOnly ? .thisEvent : .futureEvents }
    }
}

/// Extra event fields the local event record does not carry yet, kept in a
/// sidecar keyed by event ID: chosen calendar/list, repeat, and the page
/// selection rectangle it was made from (for the back-link).
struct OwlEventExtras: Codable, Equatable, Sendable {
    var calendarID: String?
    var listID: String?
    var repeatRule: OwlRepeat = .none
    var selectionRect: CGRect?
    var sourceColorHex: String?
}

enum OwlEventExtrasStore {
    private static let key = "owlEventExtras"
    static func all(defaults: UserDefaults = .standard) -> [String: OwlEventExtras] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: OwlEventExtras].self, from: data)) ?? [:]
    }
    static func get(_ id: UUID, defaults: UserDefaults = .standard) -> OwlEventExtras {
        all(defaults: defaults)[id.uuidString] ?? OwlEventExtras()
    }
    static func set(_ extras: OwlEventExtras, for id: UUID, defaults: UserDefaults = .standard) {
        var map = all(defaults: defaults); map[id.uuidString] = extras
        if let data = try? JSONEncoder().encode(map) { defaults.set(data, forKey: key) }
    }
    static func remove(_ id: UUID, defaults: UserDefaults = .standard) {
        var map = all(defaults: defaults); map[id.uuidString] = nil
        if let data = try? JSONEncoder().encode(map) { defaults.set(data, forKey: key) }
    }
}

enum OwlAgendaLayout {
    struct Lane: Equatable, Sendable {
        var eventID: UUID
        var column: Int
        var columns: Int
        var topMinutes: Double
        var lengthMinutes: Double
    }
    /// Linear time mapping with overlap columns; when more than
    /// `maxColumns` overlap, the excess folds into “另有 N 项” instead of
    /// shrinking to unreadable slivers. Cross-day events are clipped to
    /// the day; all-day events are returned separately (pinned on top).
    static func layout(events: [OwlLocalEvent], day: Date, maxColumns: Int = 3,
                       calendar: Calendar = .current)
        -> (allDay: [OwlLocalEvent], lanes: [Lane], folded: [OwlLocalEvent]) {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let todays = events.filter { $0.start < end && $0.end > start }
        let allDay = todays.filter(\.isAllDay).sorted { $0.title < $1.title }
        let timed = todays.filter { !$0.isAllDay }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        var laneEnds: [Date] = []
        var assigned: [(event: OwlLocalEvent, column: Int)] = []
        var folded: [OwlLocalEvent] = []
        for event in timed {
            let clippedStart = max(event.start, start)
            if let lane = laneEnds.firstIndex(where: { $0 <= clippedStart }) {
                laneEnds[lane] = min(event.end, end)
                assigned.append((event, lane))
            } else if laneEnds.count < maxColumns {
                assigned.append((event, laneEnds.count))
                laneEnds.append(min(event.end, end))
            } else {
                folded.append(event)
            }
        }
        let columns = max(laneEnds.count, 1)
        let lanes = assigned.map { pair in
            Lane(eventID: pair.event.id, column: pair.column, columns: columns,
                 topMinutes: max(pair.event.start, start).timeIntervalSince(start) / 60,
                 lengthMinutes: max(min(pair.event.end, end).timeIntervalSince(max(pair.event.start, start)) / 60, 15))
        }
        return (allDay, lanes, folded)
    }
    static func foldedTitle(_ folded: [OwlLocalEvent]) -> String? {
        folded.isEmpty ? nil : "另有 \(folded.count) 项"
    }
}

/// Permission state + recheck (spec G04 授权）: calendar and reminders are
/// asked separately; refusing either still leaves manual dates and local
/// to-dos working, and Settings can re-check after the reader changes it.
enum OwlEventPermissions {
    enum State: Equatable, Sendable { case notAsked, allowed, refused }
    static func state(for kind: OwlLocalEvent.Kind) -> State {
        let status = EKEventStore.authorizationStatus(for: kind == .event ? .event : .reminder)
        if #available(iOS 17, *) {
            if status == .fullAccess { return .allowed }
        } else if status == .authorized { return .allowed }
        if status == .denied || status == .restricted { return .refused }
        return .notAsked
    }
    /// Re-check after returning from Settings; true when now allowed.
    static func recheck(for kind: OwlLocalEvent.Kind) async -> Bool {
        if state(for: kind) == .allowed { return true }
        return await OwlEventSync.requestAccess(for: kind)
    }
    static func calendars() -> [EKCalendar] {
        EKEventStore().calendars(for: .event).sorted { $0.title < $1.title }
    }
    static func reminderLists() -> [EKCalendar] {
        EKEventStore().calendars(for: .reminder).sorted { $0.title < $1.title }
    }
    /// Write with calendar/list choice, repeat rule and edit scope.
    /// Returns the system identifier, or nil when refused/failed — the
    /// local event (manual date / local to-do) stands either way.
    static func mirror(_ event: OwlLocalEvent, extras: OwlEventExtras,
                       scope: OwlRepeat.Scope = .thisOnly) async -> String? {
        guard await OwlEventSync.requestAccess(for: event.kind) else { return nil }
        let store = EKEventStore()
        let notes = [event.note, event.backlink].filter { !$0.isEmpty }.joined(separator: "\n")
        do {
            switch event.kind {
            case .event:
                let entry = event.systemID.flatMap { store.event(withIdentifier: $0) } ?? EKEvent(eventStore: store)
                entry.title = event.title
                entry.startDate = event.start
                entry.endDate = max(event.end, event.start.addingTimeInterval(60))
                entry.isAllDay = event.isAllDay
                entry.notes = notes
                entry.calendar = extras.calendarID.flatMap { store.calendar(withIdentifier: $0) }
                    ?? entry.calendar ?? store.defaultCalendarForNewEvents
                entry.alarms = event.reminderMinutes.map { [EKAlarm(relativeOffset: -Double($0) * 60)] }
                if let frequency = extras.repeatRule.frequency {
                    entry.recurrenceRules = [EKRecurrenceRule(recurrenceWith: frequency, interval: 1, end: nil)]
                } else if scope == .all {
                    entry.recurrenceRules = nil
                }
                try store.save(entry, span: scope.span)
                return entry.eventIdentifier
            case .reminder:
                let entry = (event.systemID.flatMap { store.calendarItem(withIdentifier: $0) } as? EKReminder)
                    ?? EKReminder(eventStore: store)
                entry.title = event.title
                entry.notes = notes
                entry.dueDateComponents = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute], from: event.start)
                entry.isCompleted = event.isCompleted
                entry.completionDate = event.isCompleted ? Date.now : nil
                entry.calendar = extras.listID.flatMap { store.calendar(withIdentifier: $0) }
                    ?? entry.calendar ?? store.defaultCalendarForNewReminders()
                entry.alarms = event.reminderMinutes.map { [EKAlarm(relativeOffset: -Double($0) * 60)] }
                if let frequency = extras.repeatRule.frequency {
                    entry.recurrenceRules = [EKRecurrenceRule(recurrenceWith: frequency, interval: 1, end: nil)]
                }
                try store.save(entry, commit: true)
                return entry.calendarItemIdentifier
            }
        } catch {
            return nil
        }
    }
}
