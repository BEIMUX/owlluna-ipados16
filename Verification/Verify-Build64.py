"""Z5 直接编译生产代码，覆盖日期、独立圆角、符号层级与缩放。"""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
import re

root = Path(__file__).resolve().parents[1]
def read(name):
    return (root / name).read_text()

for file in (root / "OwlLuna").rglob("*.swift"):
    assert not re.search(r"@ViewBuilder\s+@ViewBuilder\b", file.read_text()), file
menus = read("OwlLuna/Editor/OwlInsertTools.swift")
for name in ("folderActions", "savedStrip"):
    assert re.search(r"@ViewBuilder\s+private func " + name + r"\(", menus), name

sets = read("OwlLuna/Editor/OwlFavorites.swift")
sets = sets[sets.index("enum OwlSymbolSets {"):sets.index("    /// Overwrite a saved symbol")] + "}\n"
layout = read("OwlLuna/Editor/OwlSymbolArchive.swift")
code = read("OwlLuna/Models/OwlShapeProfile.swift") + "\n" + sets + layout[layout.index("struct OwlSymbolLayout"):]
# 验证编译器会拒绝重复注解，语法解析本身不会报错。
menu = menus[menus.index("    @ViewBuilder\n    private func folderActions"):menus.index("    /// One set strip:")]
code += """
protocol View {}
struct Item: View {}
@resultBuilder enum ViewBuilder {
    static func buildBlock(_ elements: any View...) -> Item { Item() }
    static func buildOptional(_ element: Item?) -> Item { Item() }
}
func Button(_ title: String, action: () -> Void) -> Item { Item() }
func Menu(_ title: String, @ViewBuilder content: () -> Item) -> Item { content() }
func ForEach(_ list: [OwlSymbolSets.Set_], @ViewBuilder content: (OwlSymbolSets.Set_) -> Item) -> Item { Item() }
class MenuHarness {
    var sets: [OwlSymbolSets.Set_] = []
    var newSetParent: UUID?
    var setNameDraft = ""
    var creatingSet = false
""" + menu + "}\n"
code += r"""
var profile = OwlShapeProfile()
let size = CGSize(width: 100, height: 60)
precondition(profile.vertices(size)[1].x == 100)
profile.form = .parallel
precondition(profile.vertices(size).map(\.x) == [20,100,80,0])
profile.form = .trapezoid
precondition(profile.vertices(size).map(\.x) == [20,80,100,0])
profile.slant = -0.7
precondition(profile.vertices(size).map(\.x) == [0,100,55,45])
profile.corners = [0:0, 1:18, 3:900]
let restored = try JSONDecoder().decode(OwlShapeProfile.self, from: JSONEncoder().encode(profile))
precondition((0...3).map { restored.radius($0, base: 12) } == [0,18,12,400])
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "America/New_York")!
let date = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!
var schedule = OwlShapeSchedule(tag: "#Math", day: date)
precondition(schedule.interval(now: .now, calendar: calendar).duration == 23*3600)
precondition(schedule.includes("课程", "#math") && !schedule.includes("语文", nil))
schedule.upcoming = true
let range = schedule.interval(now: date, calendar: calendar)
precondition(calendar.dateComponents([.day], from: range.start, to: range.end).day == 30)
let key = "Z5-Test-" + UUID().uuidString
let db = UserDefaults(suiteName: key)!
defer { db.removePersistentDomain(forName: key) }
typealias F = OwlSymbolSets
let root = F.create(name: "课程", defaults: db)
let a = F.create(name: "物理", parentID: root.id, defaults: db)
let b = F.create(name: "力学", parentID: a.id, defaults: db)
F.reparent(root.id, to: b.id, defaults: db)
precondition(F.title(b.id, in: F.sets(defaults: db)) == "课程 › 物理 › 力学")
let symbol = UUID()
F.assign(symbolID: symbol, to: b.id, defaults: db)
F.remove(a.id, defaults: db)
precondition(F.title(b.id, in: F.sets(defaults: db)) == "课程 › 力学")
precondition(F.setID(of: symbol, defaults: db) == b.id)
F.reparent(b.id, to: nil, defaults: db)
precondition(F.title(b.id, in: F.sets(defaults: db)) == "力学")
var broken = [root, b]
broken[0].parentID = b.id
broken[1].parentID = root.id
db.set(try JSONEncoder().encode(broken), forKey: "owlSymbolSets")
precondition(F.sets(defaults: db).filter { $0.parentID == nil }.count == 1)
let box = CGRect(x: 40, y: 20, width: 60, height: 30)
let fit = CGRect(x: 100, y: 90, width: 120, height: 120)
let layout = OwlSymbolLayout(bounds: box, visible: fit, point: .zero, fit: fit)!
precondition(layout.scale == 2 && layout.map(CGPoint(x:70,y:35)) == CGPoint(x:160,y:150))
precondition(OwlSymbolLayout(bounds: fit, visible: box, point: .zero, autoScale: false)?.scale == 1)
print("PASS Z5 形状、日程、三级符号文件夹与缩放")
"""
with TemporaryDirectory() as tmp:
    file = Path(tmp) / "main.swift"
    file.write_text(code)
    subprocess.run(["swiftc", "-swift-version", "6", str(file), "-o", tmp + "/verify"], check=True)
    subprocess.run([tmp + "/verify"], check=True)
# Linux 没有 EventKit。用隔离数据替身执行真实读取器，确保来源失效不回退到全部日历。
reader = read("OwlLuna/Services/OwlScheduleReader.swift").replace("@preconcurrency import EventKit", "")
stubs = """
import Foundation
enum EKEntityType { case event, reminder }
enum OwlEventPermissions {
    enum State { case allowed, refused }
    static func state(for kind: EKEntityType) -> State { .allowed }
}
class EKCalendar { let calendarIdentifier = "active" }
struct Entry {
    var title: String?
    var notes: String?
    var startDate: Date = .now
    var isAllDay = false
    var dueDateComponents: DateComponents?
}
final class EKEventStore {
    func calendars(for type: EKEntityType) -> [EKCalendar] { [EKCalendar()] }
    func predicateForIncompleteReminders(withDueDateStarting: Date, ending: Date, calendars: [EKCalendar]?) -> Int { 0 }
    func predicateForEvents(withStart: Date, end: Date, calendars: [EKCalendar]?) -> Int { 1 }
    func fetchReminders(matching: Int, completion: @Sendable ([Entry]?) -> Void) {
        let day = Calendar.current.dateComponents([.year, .month, .day], from: Date.now)
        completion([Entry(title: "交作业", notes: "#物理", dueDateComponents: day),
                    Entry(title: "无日期", notes: "#物理")])
    }
    func events(matching: Int) -> [Entry] { [Entry(title: "力学", notes: "#物理"), Entry(title: "语文")] }
}
@main struct Run {
    static func main() async {
        var filter = OwlShapeSchedule(calendarID: "active", tag: "#物理")
        let disabled = await OwlScheduleReader.lines(filter)
        precondition(disabled == ["请在形状面板中关联日程"])
        OwlScheduleReader.enable(filter)
        let events = await OwlScheduleReader.lines(filter)
        precondition(events.count == 1 && events[0].contains("力学"))
        filter.reminders = true
        let reminders = await OwlScheduleReader.lines(filter)
        precondition(reminders.count == 1 && reminders[0].contains("交作业"))
        filter.calendarID = "gone"
        let missing = await OwlScheduleReader.lines(filter)
        precondition(missing == ["来源不可用，请重新选择"])
        UserDefaults.standard.removeObject(forKey: "owlSchedule." + filter.id.uuidString)
    }
}
"""
with TemporaryDirectory() as tmp:
    file = Path(tmp) / "sources.swift"
    file.write_text(read("OwlLuna/Models/OwlShapeProfile.swift") + "\n" + reader + "\n" + stubs)
    subprocess.run(["swiftc", "-swift-version", "6", "-parse-as-library", str(file), "-o", tmp + "/verify"], check=True)
    subprocess.run([tmp + "/verify"], check=True)
print("PASS 日程读取器的来源失效、标签与提醒日期过滤（模拟数据）")
ledger = read("OwlLuna-Codex-Handoff-ZH.md").split("## 2026-12-23 Build 47 真机实测")[1].split("## 最新排期")[0]
assert set(map(int, re.findall(r"^\| (\d+) \|", ledger, re.M))) == set(range(1,31))
assert all("W57-" + str(i) in read("Docs/ZoomNotesParity/Feedback.md") for i in range(1,5))
assert "scheduleLines" not in read("OwlLuna/Models/PageItem.swift")
assert "scheduleLines" not in read("OwlLuna/Canvas/PageItemRenderer.swift")
print("PASS 30 项台账与 W57 记录完整，日程正文不随图形归档")
