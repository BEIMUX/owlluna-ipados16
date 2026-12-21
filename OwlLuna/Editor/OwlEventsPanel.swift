import SwiftUI
import EventKit

extension PageItem {
    /// The event this page object stands for (its chip, or the object it
    /// was made from).
    var owlEventID: UUID? {
        get { raw["owlEventID"]?.uuidValue }
        set { raw["owlEventID"] = newValue.map { .string($0.uuidString) } }
    }
}

extension EditorSession {
    /// Place the event's chip on its page and bind it both ways: the chip
    /// carries the event ID, the event carries the chip's ID.
    func addEventChip(for event: OwlLocalEvent) -> UUID? {
        guard let index = document.index(of: event.pageID), !document.isReadOnly else { return nil }
        let when = event.isAllDay
            ? event.start.formatted(date: .abbreviated, time: .omitted) + " 全天"
            : event.start.formatted(date: .abbreviated, time: .shortened)
        var box = TextBox(string: "\(event.kind == .event ? "事件" : "提醒")：\(event.title)\n\(when)")
        box.fontSize = 13
        let width: CGFloat = 230
        addItem(.text(box), size: CGSize(width: width, height: box.height(width: width)),
                onPage: index, actionName: "添加事件标记") { item in
            item.owlEventID = event.id
        }
        return selection?.itemID
    }

    /// Back to the page (and object) an event belongs to.
    func revealEvent(_ event: OwlLocalEvent) {
        guard let index = document.index(of: event.pageID) else {
            owlEditNotice = "这个事件的页面已被删除"
            return
        }
        go(to: index)
        if let itemID = event.itemID,
           document.pages[index].items.contains(where: { $0.id == itemID }) {
            canvas?.select(ItemSelection(pageID: event.pageID, itemID: itemID))
        }
    }
}

/// Events and reminders made from this notebook (spec G04): create, edit,
/// complete, a day timeline where overlaps stand side by side, and the way
/// back to each event's page. Opened from the Add menu ("事件/提醒…") or
/// the arrange bar on a selected object ("建事件"), anchored under the top
/// rows like the other panels.
struct OwlEventsPanel: View {
    @ObservedObject var session: EditorSession
    var close: (() -> Void)? = nil
    /// Seed from the selected object when opened on one.
    var seedTitle: String = ""
    var seedItemID: UUID?
    /// Open straight on this event (notification tap / chip).
    var focusEventID: UUID?

    @State private var events: [OwlLocalEvent] = []
    @State private var editing: OwlLocalEvent?
    @State private var isNew = false
    @State private var day = Date.now
    @State private var status: String?
    @State private var brokenSystemIDs: Set<UUID> = []
    @State private var saving = false
    // G04 Agenda wiring: repeat/calendar/list extras, edit scope,
    // folded-overlap expansion, permission state.
    @State private var extras = OwlEventExtras()
    @State private var scope: OwlRepeat.Scope = .thisOnly
    @State private var foldedExpanded = false
    @State private var permissionNote: String?

    private var notebook: UUID { session.document.id }
    private var dayEvents: [OwlLocalEvent] {
        events.filter { Calendar.current.isDate($0.start, inSameDayAs: day) }
    }

    var body: some View {
        PanelChrome(fill: Color.board, done: { close?() }) {
            Text("事件与提醒")
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x4) {
                    if let editing {
                        form(editing)
                    } else {
                        listSection
                    }
                    if let status {
                        Text(status).font(.footnote).foregroundStyle(Color.textSecondary)
                            .accessibilityIdentifier("editor.events.status")
                    }
                }
                .padding(Space.x4)
                .frame(width: 500, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 660)
        }
        .onAppear { load() }
        .accessibilityIdentifier("editor.events.panel")
    }

    // MARK: List + timeline

    private var listSection: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(spacing: Space.x2) {
                Button {
                    beginNew(kind: .event)
                } label: { Label("新建事件", systemImage: "calendar.badge.plus") }
                    .buttonStyle(.owlLuna(.primary, compact: true))
                    .accessibilityIdentifier("editor.events.new")
                Button {
                    beginNew(kind: .reminder)
                } label: { Label("新建提醒", systemImage: "bell.badge") }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .accessibilityIdentifier("editor.events.newReminder")
                Spacer()
                DatePicker("", selection: $day, displayedComponents: .date)
                    .labelsHidden()
                    .accessibilityLabel(Text("查看哪一天"))
            }
            timeline
            if events.isEmpty {
                Text("还没有事件。新建一个，它会放在当前页上成为标记，到时弹通知；点通知或标记都能回到这一页。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            } else {
                ForEach(events) { event in
                    row(event)
                }
            }
            Text("删这里的引用不会删系统日历里的事件；系统里删掉的事件会在这里标为已失效。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
    }

    /// The day laid out by the clock (G04): all-day pinned on top,
    /// overlaps in columns, excess folded into “另有 N 项”.
    @ViewBuilder
    private var timeline: some View {
        let layout = OwlAgendaLayout.layout(events: events, day: day, maxColumns: 3)
        let byID = Dictionary(events.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("\(day.formatted(date: .abbreviated, time: .omitted)) 时间轴")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            if !layout.allDay.isEmpty {
                HStack(spacing: Space.x2) {
                    Text("全天").font(.caption).foregroundStyle(Color.textSecondary)
                    ForEach(layout.allDay) { event in
                        Button(event.title) { beginEdit(event) }
                            .buttonStyle(.owlLuna(.secondary, compact: true))
                    }
                }
            }
            if layout.lanes.isEmpty && layout.folded.isEmpty {
                Text("这一天没有带时间的事件。").font(.footnote).foregroundStyle(Color.textSecondary)
            } else if !layout.lanes.isEmpty {
                let timed = layout.lanes.compactMap { byID[$0.eventID] }
                let range = Self.hourRange(for: timed)
                GeometryReader { geometry in
                    ZStack(alignment: .topLeading) {
                        ForEach(range, id: \.self) { hour in
                            HStack(spacing: Space.x2) {
                                Text(String(format: "%02d:00", hour))
                                    .font(.caption2.monospacedDigit()).foregroundStyle(Color.textSecondary)
                                    .frame(width: 42, alignment: .trailing)
                                Rectangle().fill(Color.hairline).frame(height: 1)
                            }
                            .offset(y: CGFloat(hour - (range.first ?? 0)) * 44)
                        }
                        ForEach(layout.lanes, id: \.eventID) { lane in
                            if let event = byID[lane.eventID] {
                                let laneWidth = (geometry.size.width - 50) / CGFloat(max(lane.columns, 1))
                                let top = lane.topMinutes - Double(range.first ?? 0) * 60
                                let length = max(lane.lengthMinutes, 30)
                                Button {
                                    beginEdit(event)
                                } label: {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(event.title).font(.caption.weight(.semibold)).lineLimit(1)
                                        Text("\(event.start.formatted(date: .omitted, time: .shortened))–\(event.end.formatted(date: .omitted, time: .shortened))")
                                            .font(.caption2.monospacedDigit()).lineLimit(1)
                                    }
                                    .foregroundStyle(Color.ink)
                                    .padding(.horizontal, 6).padding(.vertical, 3)
                                    .frame(width: laneWidth - 4, height: CGFloat(length) / 60 * 44 - 2, alignment: .topLeading)
                                    .background(Color.accentColor.opacity(event.isCompleted ? 0.12 : 0.28),
                                                in: RoundedRectangle(cornerRadius: 6))
                                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(0.6)) }
                                }
                                .buttonStyle(.plain)
                                .offset(x: 50 + CGFloat(lane.column) * laneWidth, y: CGFloat(top) / 60 * 44)
                                .accessibilityIdentifier("editor.events.timeline.\(event.id.uuidString)")
                            }
                        }
                    }
                    .frame(height: CGFloat(range.count) * 44, alignment: .topLeading)
                }
                .frame(height: CGFloat(Self.hourRange(for: timed).count) * 44)
            }
            if let foldedTitle = OwlAgendaLayout.foldedTitle(layout.folded) {
                Button(foldedExpanded ? "收起重叠项" : foldedTitle + "（重叠已折叠，点开看）") {
                    foldedExpanded.toggle()
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                if foldedExpanded {
                    ForEach(layout.folded) { event in
                        Button("\(event.start.formatted(date: .omitted, time: .shortened)) \(event.title)") {
                            beginEdit(event)
                        }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                    }
                }
            }
        }
    }

    private static func minutes(of date: Date) -> CGFloat {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return CGFloat((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    private static func hourRange(for events: [OwlLocalEvent]) -> [Int] {
        let start = events.map { Int(minutes(of: $0.start)) / 60 }.min() ?? 9
        let end = events.map { Int(minutes(of: $0.end)) / 60 }.max() ?? 10
        return Array(max(start, 0)...min(max(end, start), 23))
    }

    /// Greedy interval columns: overlapping events get neighbouring lanes.
    private static func columns(for events: [OwlLocalEvent]) -> [UUID: (Int, Int)] {
        var lanes: [[OwlLocalEvent]] = []
        var assigned: [UUID: Int] = [:]
        for event in events.sorted(by: { $0.start < $1.start }) {
            if let lane = lanes.firstIndex(where: { ($0.last?.end ?? .distantPast) <= event.start }) {
                lanes[lane].append(event)
                assigned[event.id] = lane
            } else {
                assigned[event.id] = lanes.count
                lanes.append([event])
            }
        }
        return assigned.mapValues { ($0, max(lanes.count, 1)) }
    }

    private func row(_ event: OwlLocalEvent) -> some View {
        HStack(spacing: Space.x3) {
            if event.kind == .reminder {
                Button {
                    toggleCompleted(event)
                } label: {
                    Image(systemName: event.isCompleted ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(event.isCompleted ? Color.accentColor : Color.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(event.isCompleted ? "已完成，点按取消" : "标记完成"))
            } else {
                Image(systemName: "calendar").foregroundStyle(Color.accentColor).frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.subheadline.weight(.semibold))
                    .strikethrough(event.isCompleted)
                    .foregroundStyle(Color.ink).lineLimit(1)
                Text(detail(event)).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(2)
                if brokenSystemIDs.contains(event.id) {
                    Text("系统里的\(event.kind.title)已被删除，这条引用已失效。")
                        .font(.caption).foregroundStyle(Color.red)
                }
            }
            Spacer(minLength: 0)
            Button("回到页面") {
                session.revealEvent(event)
                close?()
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
            .accessibilityIdentifier("editor.events.reveal.\(event.id.uuidString)")
            Button("编辑") { beginEdit(event) }
                .buttonStyle(.owlLuna(.secondary, compact: true))
        }
        .frame(minHeight: 48)
    }

    private func detail(_ event: OwlLocalEvent) -> String {
        let page = session.document.index(of: event.pageID).map { "第 \($0 + 1) 页" } ?? "原页已删除"
        let when = event.isAllDay
            ? event.start.formatted(date: .abbreviated, time: .omitted) + " 全天"
            : "\(event.start.formatted(date: .abbreviated, time: .shortened))–\(event.end.formatted(date: .omitted, time: .shortened))"
        let reminder = event.reminderMinutes.map { $0 == 0 ? "准时提醒" : "提前 \($0) 分钟提醒" } ?? "不提醒"
        let mirror = event.systemID == nil ? "仅本机" : "已同步系统\(event.kind == .event ? "日历" : "提醒事项")"
        let saved = OwlEventExtrasStore.get(event.id)
        let repeatText = saved.repeatRule == .none ? "" : " · \(saved.repeatRule.title)重复"
        let placeID = event.kind == .event ? saved.calendarID : saved.listID
        let place = placeID.flatMap { id in
            (event.kind == .event ? OwlEventPermissions.calendars()
                                  : OwlEventPermissions.reminderLists())
                .first { $0.calendarIdentifier == id }?.title
        }.map { " · \($0)" } ?? ""
        return "\(when) · \(page) · \(reminder) · \(mirror)\(repeatText)\(place)"
    }

    // MARK: Form

    private func form(_ draft: OwlLocalEvent) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text(isNew ? "新建\(draft.kind.title)" : "编辑\(draft.kind.title)")
                .font(.headline).foregroundStyle(Color.ink)
            TextField("标题", text: binding(\.title))
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("editor.events.title")
            Picker("类型", selection: binding(\.kind)) {
                ForEach(OwlLocalEvent.Kind.allCases, id: \.rawValue) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            Toggle("全天", isOn: binding(\.isAllDay)).font(.subheadline)
            DatePicker(draft.kind == .reminder ? "截止" : "开始", selection: binding(\.start),
                       displayedComponents: draft.isAllDay ? .date : [.date, .hourAndMinute])
                .font(.subheadline)
            if draft.kind == .event && !draft.isAllDay {
                DatePicker("结束", selection: binding(\.end), displayedComponents: [.date, .hourAndMinute])
                    .font(.subheadline)
            }
            HStack(spacing: Space.x2) {
                Text("提醒").font(.subheadline).foregroundStyle(Color.ink)
                ForEach([nil, 0, 5, 15, 60, 1440] as [Int?], id: \.self) { minutes in
                    Button(minutes.map { $0 == 0 ? "准时" : $0 >= 1440 ? "提前1天" : "提前\($0)分" } ?? "无") {
                        editing?.reminderMinutes = minutes
                    }
                    .buttonStyle(.owlLuna(draft.reminderMinutes == minutes ? .primary : .secondary, compact: true))
                }
            }
            TextField("备注（同步到系统时会附上回链，不覆盖备注）", text: binding(\.note), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)
            Picker("重复", selection: $extras.repeatRule) {
                ForEach(OwlRepeat.allCases, id: \.rawValue) { rule in
                    Text(rule.title).tag(rule)
                }
            }
            .font(.subheadline)
            if draft.kind == .event {
                Picker("写入日历", selection: $extras.calendarID) {
                    Text("默认日历").tag(String?.none)
                    ForEach(OwlEventPermissions.calendars(), id: \.calendarIdentifier) { calendar in
                        Text(calendar.title).tag(String?.some(calendar.calendarIdentifier))
                    }
                }
                .font(.subheadline)
            } else {
                Picker("写入清单", selection: $extras.listID) {
                    Text("默认清单").tag(String?.none)
                    ForEach(OwlEventPermissions.reminderLists(), id: \.calendarIdentifier) { list in
                        Text(list.title).tag(String?.some(list.calendarIdentifier))
                    }
                }
                .font(.subheadline)
            }
            if !isNew && extras.repeatRule != .none {
                Picker("修改范围", selection: $scope) {
                    ForEach(OwlRepeat.Scope.allCases, id: \.rawValue) { value in
                        Text(value.title).tag(value)
                    }
                }
                .pickerStyle(.segmented)
            }
            HStack(spacing: Space.x2) {
                Text(permissionText(for: draft.kind))
                    .font(.footnote).foregroundStyle(Color.textSecondary)
                Button("重新检查权限") {
                    Task { @MainActor in
                        let allowed = await OwlEventPermissions.recheck(for: draft.kind)
                        permissionNote = allowed
                            ? "权限已允许，保存时会写入系统。"
                            : "仍未允许；本地事件与手工日期照常可用，去系统设置里打开后再回来重新检查。"
                    }
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
            }
            if let permissionNote {
                Text(permissionNote).font(.footnote).foregroundStyle(Color.textSecondary)
            }
            Toggle("同时写入系统\(draft.kind == .event ? "日历" : "提醒事项")",
                   isOn: Binding(get: { mirrorToSystem }, set: { mirrorToSystem = $0 }))
                .font(.subheadline)
            Text("保存后在页面上放一个标记（从选中对象新建时绑定那个对象）；到提醒时间弹本地通知，点通知回到这一页。没给日历/提醒/通知权限也能保存，只是那一项不生效。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            HStack(spacing: Space.x2) {
                Button("取消") { editing = nil }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                Button(saving ? "保存中…" : "保存") { save() }
                    .buttonStyle(.owlLuna(.primary, compact: true))
                    .disabled(saving || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("editor.events.save")
                Spacer()
                if !isNew {
                    Button("删除引用", role: .destructive) { delete(draft) }
                        .font(.subheadline)
                        .accessibilityIdentifier("editor.events.delete")
                }
            }
        }
    }

    @State private var mirrorToSystem = true

    private func permissionText(for kind: OwlLocalEvent.Kind) -> String {
        switch OwlEventPermissions.state(for: kind) {
        case .allowed: return "系统\(kind == .event ? "日历" : "提醒事项")权限：已允许"
        case .refused: return "系统\(kind == .event ? "日历" : "提醒事项")权限：已拒绝（本地照常可用）"
        case .notAsked: return "系统\(kind == .event ? "日历" : "提醒事项")权限：保存时询问"
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<OwlLocalEvent, Value>) -> Binding<Value> {
        Binding(get: { editing?[keyPath: keyPath] ?? OwlLocalEvent(
                    notebookID: notebook, pageID: session.shownPage?.id ?? UUID(),
                    title: "", start: .now, end: .now)[keyPath: keyPath] },
                set: { editing?[keyPath: keyPath] = $0 })
    }

    // MARK: Actions

    private func load() {
        events = OwlEventStore.all(notebook: notebook)
        if let focusEventID, let event = events.first(where: { $0.id == focusEventID }) {
            day = event.start
            beginEdit(event)
        }
        Task {
            var broken: Set<UUID> = []
            for event in events where event.systemID != nil {
                if await !OwlEventSync.systemEntryExists(event) { broken.insert(event.id) }
            }
            brokenSystemIDs = broken
        }
    }

    private func beginNew(kind: OwlLocalEvent.Kind) {
        guard let page = session.shownPage else {
            status = "当前没有页面可放事件。"
            return
        }
        let start = Calendar.current.date(byAdding: .hour, value: 1, to: Date.now) ?? Date.now
        editing = OwlLocalEvent(notebookID: notebook, pageID: page.id, itemID: seedItemID,
                                kind: kind,
                                title: seedTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                                start: start, end: start.addingTimeInterval(3600))
        isNew = true
        mirrorToSystem = true
        extras = OwlEventExtras()
        scope = .thisOnly
        permissionNote = nil
        status = nil
    }

    private func beginEdit(_ event: OwlLocalEvent) {
        editing = event
        isNew = false
        mirrorToSystem = event.systemID != nil
        extras = OwlEventExtrasStore.get(event.id)
        scope = .thisOnly
        permissionNote = nil
        status = nil
    }

    private func save() {
        guard var draft = editing, !saving else { return }
        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.kind == .reminder || draft.isAllDay {
            draft.end = draft.start.addingTimeInterval(draft.isAllDay ? 86_400 : 3600)
        }
        if draft.end <= draft.start { draft.end = draft.start.addingTimeInterval(3600) }
        saving = true
        let wasNew = isNew
        let mirror = mirrorToSystem
        let savedExtras = extras
        let savedScope = scope
        OwlEventExtrasStore.set(savedExtras, for: draft.id)
        Task { @MainActor in
            var notes: [String] = []
            if wasNew && draft.itemID == nil {
                draft.itemID = session.addEventChip(for: draft)
            } else if let itemID = draft.itemID {
                // Bind the object it was made from, so its arrange bar can
                // reopen this event.
                session.document.updateItems(onPage: draft.pageID, actionName: "绑定事件") { items in
                    if let index = items.firstIndex(where: { $0.id == itemID }) {
                        items[index].owlEventID = draft.id
                    }
                }
            }
            if mirror {
                if let systemID = await OwlEventPermissions.mirror(draft, extras: savedExtras,
                                                                   scope: savedScope) {
                    draft.systemID = systemID
                } else {
                    notes.append("系统\(draft.kind == .event ? "日历" : "提醒事项")没写上（权限未开或写入失败），本地事件已保存。")
                }
            }
            if let problem = await OwlEventSync.scheduleNotification(for: draft) {
                notes.append(problem)
            }
            OwlEventStore.upsert(draft)
            events = OwlEventStore.all(notebook: notebook)
            day = draft.start
            editing = nil
            isNew = false
            saving = false
            status = notes.isEmpty
                ? "已保存「\(draft.title)」。点页面上的标记或到时通知都能回到这一页。"
                : notes.joined(separator: " ")
            session.canvas?.refreshItemViews()
        }
    }

    private func toggleCompleted(_ event: OwlLocalEvent) {
        var copy = event
        copy.isCompleted.toggle()
        OwlEventStore.upsert(copy)
        events = OwlEventStore.all(notebook: notebook)
        Task { @MainActor in
            if copy.systemID != nil {
                _ = await OwlEventPermissions.mirror(copy, extras: OwlEventExtrasStore.get(copy.id))
            }
            _ = await OwlEventSync.scheduleNotification(for: copy)
        }
    }

    private func delete(_ event: OwlLocalEvent) {
        OwlEventExtrasStore.remove(event.id)
        OwlEventStore.remove(event.id, notebook: notebook)
        OwlEventSync.cancelNotification(for: event.id)
        // The chip goes; the system entry stays (spec G04).
        if let itemID = event.itemID {
            session.document.updateItems(onPage: event.pageID, actionName: "删除事件标记") { items in
                items.removeAll { $0.id == itemID && $0.owlEventID == event.id }
            }
            session.canvas?.refreshItemViews()
        }
        events = OwlEventStore.all(notebook: notebook)
        editing = nil
        status = "引用已删除；系统\(event.kind == .event ? "日历" : "提醒事项")里的条目保留。"
    }
}
