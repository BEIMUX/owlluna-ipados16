import Foundation
import EventKit
import UserNotifications

extension Notification.Name {
    /// A local-notification tap asking to open an event's page and panel.
    /// Object is the notebook ID; userInfo carries page/event UUIDs.
    static let owlOpenEvent = Notification.Name("OwlOpenEvent")
}

/// One event or reminder made from a page (spec G04). The local copy is the
/// source of truth for the page link; the system calendar/reminder entry,
/// when the reader asked for one, is mirrored by identifier, and a local
/// notification fires at the reminder time either way.
struct OwlLocalEvent: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable {
        case event, reminder
        var title: String { self == .event ? "事件" : "提醒事项" }
    }

    var id = UUID()
    var notebookID: UUID
    var pageID: UUID
    /// The object the event was made from, or the chip placed on the page.
    var itemID: UUID?
    var kind: Kind = .event
    var title: String
    var start: Date
    var end: Date
    var isAllDay = false
    /// Minutes before `start` to notify; nil is no notification.
    var reminderMinutes: Int? = 15
    var note = ""
    var isCompleted = false
    /// System calendar/reminder identifiers, when mirrored there.
    var systemID: String?
    var createdAt = Date.now

    var backlink: String {
        "OwlLuna 回链：owlluna://event/\(notebookID.uuidString)/\(pageID.uuidString)/\(id.uuidString)"
    }
}

/// Events for one notebook, kept with its other sidecar state.
enum OwlEventStore {
    private static func key(_ notebook: UUID) -> String { "owlEvents.\(notebook.uuidString)" }

    static func all(notebook: UUID, defaults: UserDefaults = .standard) -> [OwlLocalEvent] {
        guard let data = defaults.data(forKey: key(notebook)),
              let saved = try? JSONDecoder().decode([OwlLocalEvent].self, from: data) else { return [] }
        return saved.sorted { $0.start < $1.start }
    }

    static func save(_ events: [OwlLocalEvent], notebook: UUID, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(events) {
            defaults.set(data, forKey: key(notebook))
        }
    }

    static func upsert(_ event: OwlLocalEvent, defaults: UserDefaults = .standard) {
        var events = all(notebook: event.notebookID, defaults: defaults)
        if let index = events.firstIndex(where: { $0.id == event.id }) {
            events[index] = event
        } else {
            events.append(event)
        }
        save(events, notebook: event.notebookID, defaults: defaults)
    }

    static func remove(_ id: UUID, notebook: UUID, defaults: UserDefaults = .standard) {
        save(all(notebook: notebook, defaults: defaults).filter { $0.id != id },
             notebook: notebook, defaults: defaults)
    }

    /// The event a notification tap is waiting to open, for when its
    /// notebook was not on screen yet.
    static var pendingOpen: (notebook: UUID, page: UUID, event: UUID)? {
        get {
            guard let raw = UserDefaults.standard.stringArray(forKey: "owlPendingEventOpen"),
                  raw.count == 3,
                  let notebook = UUID(uuidString: raw[0]),
                  let page = UUID(uuidString: raw[1]),
                  let event = UUID(uuidString: raw[2]) else { return nil }
            return (notebook, page, event)
        }
        set {
            UserDefaults.standard.set(newValue.map { [$0.notebook.uuidString, $0.page.uuidString, $0.event.uuidString] },
                                      forKey: "owlPendingEventOpen")
        }
    }
}

/// Mirroring to the system calendar / reminders, and local notifications.
/// Every path is best-effort: permission refused or a write failing leaves
/// the local event standing, and the caller says so instead of crashing.
enum OwlEventSync {
    /// Ask for the one permission the kind needs, separately (spec G04).
    static func requestAccess(for kind: OwlLocalEvent.Kind) async -> Bool {
        let store = EKEventStore()
        do {
            if #available(iOS 17, *) {
                return kind == .event
                    ? try await store.requestFullAccessToEvents()
                    : try await store.requestFullAccessToReminders()
            }
            return try await store.requestAccess(to: kind == .event ? .event : .reminder)
        } catch {
            return false
        }
    }

    /// Write (or rewrite) the system entry; returns its identifier, or nil
    /// when permission or the write failed. The backlink is appended to the
    /// note, never replacing what the reader wrote.
    static func mirror(_ event: OwlLocalEvent) async -> String? {
        guard await requestAccess(for: event.kind) else { return nil }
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
                if entry.calendar == nil { entry.calendar = store.defaultCalendarForNewEvents }
                entry.alarms = event.reminderMinutes.map { [EKAlarm(relativeOffset: -Double($0) * 60)] }
                try store.save(entry, span: .thisEvent)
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
                if entry.calendar == nil { entry.calendar = store.defaultCalendarForNewReminders() }
                entry.alarms = event.reminderMinutes.map { [EKAlarm(relativeOffset: -Double($0) * 60)] }
                try store.save(entry, commit: true)
                return entry.calendarItemIdentifier
            }
        } catch {
            return nil
        }
    }

    /// Whether the mirrored system entry still exists. Unknown (no
    /// permission to look) counts as existing, so nothing is marked broken
    /// just because access was switched off.
    static func systemEntryExists(_ event: OwlLocalEvent) async -> Bool {
        guard let systemID = event.systemID else { return true }
        guard await requestAccess(for: event.kind) else { return true }
        let store = EKEventStore()
        switch event.kind {
        case .event: return store.event(withIdentifier: systemID) != nil
        case .reminder: return store.calendarItem(withIdentifier: systemID) != nil
        }
    }

    /// Schedule (or reschedule) the local notification. Returns a plain
    /// explanation when it could not be scheduled, nil when it was — or
    /// when no reminder was asked for.
    static func scheduleNotification(for event: OwlLocalEvent) async -> String? {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [event.id.uuidString])
        guard let minutes = event.reminderMinutes, !event.isCompleted else { return nil }
        let fire = event.start.addingTimeInterval(-Double(minutes) * 60)
        guard fire > Date.now else { return "提醒时间已过，没有排通知。" }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        guard granted else { return "通知权限未开启，事件已保存但不会弹提醒；可在系统设置里开启。" }
        let content = UNMutableNotificationContent()
        content.title = event.title
        content.body = event.kind == .event
            ? "\(event.start.formatted(date: .abbreviated, time: .shortened)) 开始，点按回到笔记页。"
            : "点按回到笔记页。"
        content.sound = .default
        content.userInfo = ["notebook": event.notebookID.uuidString,
                            "page": event.pageID.uuidString,
                            "event": event.id.uuidString]
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let request = UNNotificationRequest(identifier: event.id.uuidString, content: content,
                                            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
        do {
            try await center.add(request)
            return nil
        } catch {
            return "通知没排上：\(error.localizedDescription)"
        }
    }

    static func cancelNotification(for id: UUID) {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [id.uuidString])
    }
}

/// Routes a notification tap back to its page: posts `.owlOpenEvent` for an
/// editor already showing that notebook, and leaves a pending record for
/// one opened afterwards.
final class OwlNotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = OwlNotificationRouter()

    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let notebook = (info["notebook"] as? String).flatMap(UUID.init(uuidString:)),
           let page = (info["page"] as? String).flatMap(UUID.init(uuidString:)),
           let event = (info["event"] as? String).flatMap(UUID.init(uuidString:)) {
            OwlEventStore.pendingOpen = (notebook, page, event)
            NotificationCenter.default.post(name: .owlOpenEvent, object: notebook,
                                            userInfo: ["page": page, "event": event])
        }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
