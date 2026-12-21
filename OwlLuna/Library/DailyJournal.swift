import Foundation
import PencilKit

extension FormatStyle where Self == Date.FormatStyle {
    /// A day written out in full: "Tuesday, 21 October".
    static var dayName: Date.FormatStyle { .dateTime.weekday(.wide).day().month(.wide) }
}

enum DailyJournal {
    /// "yyyy-MM-dd" on the Gregorian calendar, in the calendar's time zone.
    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        ActivityFile.dayKey(for: date, calendar: calendar)
    }

    /// Noon on the key's day, so the date survives daylight-saving changes.
    static func date(fromKey key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)
        let gregorian = ActivityFile.gregorian(calendar.timeZone)
        guard let date = gregorian.date(from: components), gregorian.component(.day, from: date) == parts[2] else { return nil }
        return date
    }

    static func spokenDay(_ key: String) -> String? {
        date(fromKey: key)?.formatted(.dayName)
    }

    static func canvasLabel(page number: Int, day: String?) -> String {
        guard let spoken = day.flatMap(spokenDay) else { return String(localized: "Page \(number), handwriting") }
        return String(localized: "Page \(number), \(spoken), handwriting")
    }

    /// Matches the paper of the last template page.
    static func makeTodayPage(after pages: [NotebookPage], defaults: PageDefaults, key: String, id: UUID = UUID()) -> NotebookPage {
        var page = defaults.newPage()
        page.id = id
        if let anchor = pages.last(where: { $0.template != nil && !$0.isBoard }) {
            page.size = anchor.size
            page.paperColor = anchor.paperColor
            page.background = anchor.background
        }
        page.day = key
        return page
    }

    /// Idempotent. An empty last page from an earlier day is re-dated rather than adding another.
    /// The page that becomes today's is printed with `agenda`, the day's events, if there are any.
    static func dateToday(_ key: String, newPageID: UUID, agenda: [AgendaEvent] = [], in manifest: inout NotebookManifest) {
        guard !manifest.pages.contains(where: { $0.day == key }) else { return }
        if let last = manifest.pages.last, last.template != nil, last.inkHash == nil,
           last.day.map({ $0 < key }) ?? (manifest.pages.count == 1) {
            manifest.pages[manifest.pages.count - 1].day = key
        } else {
            manifest.pages.append(makeTodayPage(after: manifest.pages, defaults: manifest.defaults, key: key, id: newPageID))
        }
        print(agenda, on: &manifest.pages[manifest.pages.count - 1])
        manifest.modifiedAt = .now
    }

    /// Events printed for an earlier day are taken off a page that is re-dated. A page holding anything else is left as it is.
    static func print(_ agenda: [AgendaEvent], on page: inout NotebookPage) {
        let items = page.hasItems ? page.items : []
        guard items.allSatisfy(\.isPrintedAgenda) else { return }
        let printed = Agenda.item(for: agenda, on: page).map { [$0] } ?? []
        if !items.isEmpty || !printed.isEmpty { page.items = printed }
    }

    @MainActor
    static func ensureTodayPage(in document: NotebookDocument, now: Date = .now, calendar: Calendar = .current, agenda: [AgendaEvent] = []) -> UUID? {
        let key = dayKey(for: now, calendar: calendar)
        if let page = document.pages.last(where: { $0.day == key }) { return page.id }
        guard !document.isReadOnly else { return nil }
        var page = makeTodayPage(after: document.pages, defaults: document.manifest.defaults, key: key)
        print(agenda, on: &page)
        document.insertPages([page], at: document.pages.count, actionName: String(localized: "Add Today's Page"))
        return page.id
    }

    #if DEBUG
    /// `-seedJournal`: written pages from a year ago, a month ago and yesterday.
    static func seedForTests(root: StorageRoot) async {
        let defaults = UserDefaults.standard
        if LaunchOptions.arguments.contains("-freshWhiteboardTip") { defaults.removeObject(forKey: SettingsKey.whiteboardTipSeen) }
        guard LaunchOptions.arguments.contains("-seedJournal") else { return }
        let calendar = Calendar.current, now = Date.now
        let days = [(Calendar.Component.year, -1), (.month, -1), (.day, -1)].compactMap { calendar.date(byAdding: $0.0, value: $0.1, to: now) }
        let id = UUID()
        let paper = PageDefaults(template: .dotted, paperColor: .ivory, pageSize: .letter)
        let pages = days.map { day -> NotebookPage in
            var page = paper.newPage()
            page.day = dayKey(for: day, calendar: calendar)
            return page
        }
        var manifest = NotebookManifest(id: id, title: String(localized: "Journal"), createdAt: days[0],
                                        cover: NotebookStarter.journal.spec(for: id), defaults: paper, pages: pages)
        manifest.modifiedAt = days[days.count - 1]
        manifest.library.currentPage = pages.count - 1
        manifest.library.isJournal = true
        let package = NotebookPackage(root: root, id: id)
        do {
            try await package.create(manifest)
            let ink = Dictionary(uniqueKeysWithValues: pages.enumerated().map { ($1.id, handwriting(seed: $0 + 1, lines: 5 - $0)) })
            _ = try await package.write(SaveSnapshot(manifest: manifest, ink: ink))
            defaults.set(id.uuidString, forKey: SettingsKey.dailyJournalID)
        } catch {
            return
        }
    }

    private static func handwriting(seed: Int, lines: Int) -> PKDrawing {
        var state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15
        func random() -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(state >> 40) / CGFloat(1 << 24)
        }
        let ink = PKInk(.pen, color: UIColor(red: 0.12, green: 0.16, blue: 0.3, alpha: 1))
        var strokes: [PKStroke] = []
        for line in 0..<lines {
            let baseline = 128 + CGFloat(line) * 40
            var x: CGFloat = 92
            let end = 520 - random() * (line == lines - 1 ? 260 : 60)
            while x < end {
                let length = 30 + random() * 70
                var points: [PKStrokePoint] = []
                let steps = Int(length / 2.2)
                for step in 0...steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    let loop = sin(t * length / 3.2) * (5 + random() * 2)
                    let point = CGPoint(x: x + t * length + cos(t * length / 3.2) * 2.5, y: baseline - 6 + loop - (random() < 0.08 ? 7 : 0))
                    points.append(PKStrokePoint(location: point, timeOffset: TimeInterval(step) * 0.01, size: CGSize(width: 2.2, height: 2.2),
                                                opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2))
                }
                strokes.append(PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: .now)))
                x += length + 10 + random() * 8
            }
        }
        return PKDrawing(strokes: strokes)
    }
    #endif
}

// MARK: - G03 planner generation, PDF date mapping, navigation

import SwiftUI

/// New-planner settings (spec G03 生成）: a year or a date range, week
/// start, weekend days, and which of month/week/day pages to make.
struct OwlPlannerConfig: Codable, Equatable, Sendable {
    var startDay: String           // yyyy-MM-dd (natural day)
    var endDay: String
    var weekStart: Int = 2         // 1 = Sunday, 2 = Monday (Calendar weekday)
    var weekend: [Int] = [1, 7]
    var monthPages = true
    var weekPages = true
    var dayPages = true
    var timeZoneID: String = TimeZone.current.identifier

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneID) ?? .current
        calendar.firstWeekday = weekStart
        return calendar
    }
    /// Every natural day in range, by calendar day (leap days included,
    /// DST never skips/duplicates a date).
    var days: [Date] {
        let calendar = self.calendar
        guard let start = DailyJournal.date(fromKey: startDay, calendar: calendar),
              let end = DailyJournal.date(fromKey: endDay, calendar: calendar), start <= end else { return [] }
        var out: [Date] = [], day = start
        while day <= end {
            out.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out
    }
    static func year(_ year: Int, weekStart: Int = 2) -> OwlPlannerConfig {
        OwlPlannerConfig(startDay: "\(year)-01-01", endDay: "\(year)-12-31", weekStart: weekStart)
    }
}

extension NotebookPage {
    /// month / week / day for planner pages; nil for ordinary pages.
    var owlPlannerKind: String? {
        get { extra["owlPlannerKind"]?.stringValue }
        set { extra["owlPlannerKind"] = newValue.map(JSONValue.string) }
    }
    /// Time zone the page's natural day was made in, kept apart from the
    /// day itself so travelling never re-dates a page.
    var owlDateTimeZone: String? {
        get { extra["owlDateTZ"]?.stringValue }
        set { extra["owlDateTZ"] = newValue.map(JSONValue.string) }
    }
}

enum OwlPlanner {
    /// Month grid cells for a month page: leading blanks so the 1st lands
    /// under its weekday for the chosen week start, then every day.
    static func monthGrid(year: Int, month: Int, config: OwlPlannerConfig) -> [String?] {
        let calendar = config.calendar
        guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let count = calendar.range(of: .day, in: .month, for: first)?.count else { return [] }
        let weekday = calendar.component(.weekday, from: first)
        let lead = (weekday - config.weekStart + 7) % 7
        var cells: [String?] = Array(repeating: nil, count: lead)
        for day in 1...count {
            cells.append(String(format: "%04d-%02d-%02d", year, month, day))
        }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }

    /// Generate month/week/day pages in order, each stamped with its
    /// natural day + time zone. Cross-month sample is just the first month
    /// boundary in the range (see wizard preview).
    static func pages(config: OwlPlannerConfig, defaults: PageDefaults) -> [NotebookPage] {
        let calendar = config.calendar
        let days = config.days
        guard !days.isEmpty else { return [] }
        var pages: [NotebookPage] = []
        var seenMonths: Set<String> = [], seenWeeks: Set<String> = []
        func stamp(_ page: inout NotebookPage, kind: String, day: Date) {
            page.day = DailyJournal.dayKey(for: day, calendar: calendar)
            page.owlPlannerKind = kind
            page.owlDateTimeZone = config.timeZoneID
            page.bookmark = page.day
        }
        for day in days {
            let parts = calendar.dateComponents([.year, .month, .weekOfYear, .yearForWeekOfYear], from: day)
            if config.monthPages {
                let key = "\(parts.year ?? 0)-\(parts.month ?? 0)"
                if seenMonths.insert(key).inserted {
                    var page = NotebookPage.template(.weekPlanner, color: defaults.paperColor,
                                                     size: defaults.pageSize)
                    stamp(&page, kind: "month", day: day)
                    page.bookmark = "\(parts.year ?? 0) 年 \(parts.month ?? 0) 月"
                    pages.append(page)
                }
            }
            if config.weekPages {
                let key = "\(parts.yearForWeekOfYear ?? 0)-W\(parts.weekOfYear ?? 0)"
                if seenWeeks.insert(key).inserted {
                    var page = NotebookPage.template(.weekPlanner, color: defaults.paperColor,
                                                     size: defaults.pageSize)
                    stamp(&page, kind: "week", day: day)
                    pages.append(page)
                }
            }
            if config.dayPages {
                var page = defaults.newPage()
                stamp(&page, kind: "day", day: day)
                pages.append(page)
            }
        }
        return pages
    }

    /// Date -> page index for month/week/day navigation. Reordering pages
    /// never changes the mapping (it follows each page's stamped day);
    /// duplicate dates keep every candidate and a chosen default.
    static func index(pages: [NotebookPage]) -> [String: [Int]] {
        var map: [String: [Int]] = [:]
        for (i, page) in pages.enumerated() {
            if let day = page.day { map[day, default: []].append(i) }
        }
        return map
    }

    static func target(day: String, kind: String?, pages: [NotebookPage],
                       defaults: [String: UUID] = [:]) -> Int? {
        let candidates = index(pages: pages)[day] ?? []
        if let chosen = defaults[day], let hit = candidates.first(where: { pages[$0].id == chosen }) {
            return hit
        }
        if let kind, let hit = candidates.first(where: { pages[$0].owlPlannerKind == kind }) { return hit }
        // Tap a day: day page first, else week, else month (expand events).
        for wanted in ["day", "week", "month"] {
            if let hit = candidates.first(where: { pages[$0].owlPlannerKind == wanted }) { return hit }
        }
        return candidates.first
    }
}

/// Giving an existing PDF planner dates (spec G03 已有 PDF）: a sample page,
/// the schedule rectangle drawn on it, first day, rows/columns and order.
/// Saved as a config file value; applying it never edits the PDF itself,
/// and a dissimilar layout blocks the batch with the exceptions listed.
struct OwlPDFDateMapping: Codable, Equatable, Sendable {
    var templateWidth: Double
    var templateHeight: Double
    var landscape: Bool
    /// Normalised (0...1) schedule rectangle on the sample page.
    var rect: CGRect
    var firstDay: String
    var rows: Int = 1
    var columns: Int = 1
    var rowMajor: Bool = true
    var incrementDays: Int = 1
    var timeZoneID: String = TimeZone.current.identifier

    /// Dates for a page range, honouring rows×columns per page and order.
    func dates(pageCount: Int) -> [[String]] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneID) ?? .current
        guard let first = DailyJournal.date(fromKey: firstDay, calendar: calendar) else { return [] }
        let perPage = max(rows * columns, 1)
        return (0..<pageCount).map { page in
            (0..<perPage).map { cell in
                let step = rowMajor ? cell : (cell % max(rows, 1)) * max(columns, 1) + cell / max(rows, 1)
                let date = calendar.date(byAdding: .day, value: (page * perPage + step) * incrementDays, to: first) ?? first
                return DailyJournal.dayKey(for: date, calendar: calendar)
            }
        }
    }

    /// Pages whose layout differs from the sample (size/orientation), which
    /// must block a batch apply. Cover/contents pages are excluded by the
    /// caller via `excluding`.
    func exceptions(pages: [NotebookPage], excluding: Set<UUID> = []) -> [Int] {
        pages.enumerated().compactMap { index, page in
            guard !excluding.contains(page.id) else { return nil }
            let sameSize = abs(Double(page.size.width) - templateWidth) < 2
                && abs(Double(page.size.height) - templateHeight) < 2
            let sameWay = (page.size.width > page.size.height) == landscape
            return sameSize && sameWay ? nil : index
        }
    }

    /// Three-page preview (first/middle/last) before batch-applying; a
    /// wrongly chosen cover can be cancelled here with the PDF untouched.
    func preview(pages: [NotebookPage]) -> [(page: Int, dates: [String])] {
        guard !pages.isEmpty else { return [] }
        let all = dates(pageCount: pages.count)
        let picks = Array(Set([0, pages.count / 2, pages.count - 1])).sorted()
        return picks.map { (page: $0, dates: all.indices.contains($0) ? all[$0] : []) }
    }

    /// Apply to copies of the pages: stamp day/kind/rect, leave the PDF
    /// background alone. Returns nil (blocked) when layouts differ.
    func applied(to pages: [NotebookPage], excluding: Set<UUID> = []) -> [NotebookPage]? {
        guard exceptions(pages: pages, excluding: excluding).isEmpty else { return nil }
        let all = dates(pageCount: pages.count)
        return pages.enumerated().map { index, original in
            var page = original
            guard !excluding.contains(page.id), all.indices.contains(index),
                  let first = all[index].first else { return page }
            page.day = first
            page.owlPlannerKind = rows * columns > 1 ? "month" : "day"
            page.owlDateTimeZone = timeZoneID
            page.extra["owlScheduleRect"] = .array([rect.minX, rect.minY, rect.width, rect.height]
                .map { .number(Double($0)) })
            page.extra["owlScheduleDates"] = .array(all[index].map(JSONValue.string))
            return page
        }
    }
}

/// New-planner wizard: year/range, week start, weekend, month/week/day,
/// with first-page and cross-month preview before creating anything.
struct OwlPlannerWizard: View {
    var onCreate: (OwlPlannerConfig) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var year = Calendar.current.component(.year, from: .now)
    @State private var useRange = false
    @State private var start = Date.now
    @State private var end = Date.now.addingTimeInterval(86_400 * 90)
    @State private var weekStart = 2
    @State private var weekendSat = true
    @State private var weekendSun = true
    @State private var monthPages = true
    @State private var weekPages = true
    @State private var dayPages = true

    private var config: OwlPlannerConfig {
        var config = useRange
            ? OwlPlannerConfig(startDay: DailyJournal.dayKey(for: start),
                               endDay: DailyJournal.dayKey(for: end), weekStart: weekStart)
            : OwlPlannerConfig.year(year, weekStart: weekStart)
        config.weekend = [weekendSun ? 1 : nil, weekendSat ? 7 : nil].compactMap { $0 }
        config.monthPages = monthPages; config.weekPages = weekPages; config.dayPages = dayPages
        return config
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("新建手账").font(.headline).foregroundStyle(Color.ink)
            Toggle("按日期区间（关则按整年）", isOn: $useRange).font(.subheadline)
            if useRange {
                DatePicker("开始", selection: $start, displayedComponents: .date)
                DatePicker("结束", selection: $end, displayedComponents: .date)
            } else {
                Stepper("年份 \(year)", value: $year, in: 2000...2100)
            }
            Picker("周起始日", selection: $weekStart) {
                Text("周一").tag(2); Text("周日").tag(1); Text("周六").tag(7)
            }.pickerStyle(.segmented)
            HStack(spacing: Space.x3) {
                Toggle("周六周末", isOn: $weekendSat)
                Toggle("周日周末", isOn: $weekendSun)
            }.font(.subheadline)
            HStack(spacing: Space.x3) {
                Toggle("月页", isOn: $monthPages)
                Toggle("周页", isOn: $weekPages)
                Toggle("日页", isOn: $dayPages)
            }.font(.subheadline)
            preview
            HStack {
                Button("取消") { dismiss() }.buttonStyle(.owlLuna(.secondary, compact: true))
                Spacer()
                Button("生成手账") { onCreate(config); dismiss() }
                    .buttonStyle(.owlLuna(.primary, compact: true))
                    .disabled(config.days.isEmpty || !(monthPages || weekPages || dayPages))
                    .accessibilityIdentifier("planner.create")
            }
        }
        .padding(Space.x4).frame(idealWidth: 520)
        .background(Color.board)
    }

    private var preview: some View {
        let days = config.days
        let crossMonth = days.first { DailyJournal.dayKey(for: $0).suffix(2) == "01" }
        return VStack(alignment: .leading, spacing: 2) {
            Text("预览：共 \(days.count) 天，首页 \(config.startDay)，跨月样例 \(crossMonth.map { DailyJournal.dayKey(for: $0) } ?? "无")，周起始\(weekStart == 1 ? "周日" : weekStart == 7 ? "周六" : "周一")。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            if let first = days.first {
                let parts = config.calendar.dateComponents([.year, .month], from: first)
                let grid = OwlPlanner.monthGrid(year: parts.year ?? year, month: parts.month ?? 1, config: config)
                Text("首月网格 \(grid.count / 7) 行，前置空格 \(grid.prefix { $0 == nil }.count) 格。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
    }
}
