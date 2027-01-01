#!/usr/bin/env python3
"""Z4：用应用中的 Swift 实现检查存档迁移、树、工作台、导出过滤与文件保留。"""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

root = Path(__file__).resolve().parent.parent

def src(path):
    return (root / "OwlLuna" / path).read_text()

ws = src("Settings/OwlWorkspaces.swift")
backup = src("Services/LibraryBackup.swift")
model = src("Library/FolderTree.swift")
sidebar = src("Library/LibrarySidebar.swift")
rows = sidebar[sidebar.index("    private struct FolderEntry"):sidebar.index("    private func folderCell")]
model += """
struct FolderRecord { let id: UUID }
struct Sidebar {
    let folders: [FolderRecord]
    let collapsed: Set<UUID>
    var filterText: String
    var counts: [UUID: Int]
    func folderTags(_ tree: FolderTree) -> [UUID: [String]] { [:] }
""" + rows.replace("counts.byFolder", "counts") + """
    func summary(_ tree: FolderTree) -> [Int] { entries(in: tree).map { $0.count } }
}
"""
assert ".moveDisabled(!filterText.isEmpty)\n            }\n            .onMove" in sidebar
model += "\n" + ws[ws.index("    enum Value:"):ws.index("    private struct Stored:")]
model = model.replace("OwlTrayStyle.single.rawValue", '"single"')
model += """
struct Manager {
    var profiles: [Profile]
    var currentID: UUID
    mutating func switchTo(_ id: UUID) { currentID = id }
    func persist() {}
"""
model += ws[ws.index("    func bind("):ws.index("    func setCount(")].replace("    func ", "    mutating func ")
model += "}\n"
model += backup[backup.index("struct OwlBackupPDFSettings"):backup.index("    func export(_ source:")] + "}\n"
model += backup[backup.index("enum OwlBackupHistory"):backup.index("struct OwlAutoBackupConfig:")]
model += r"""
let parent = UUID(), child = UUID(), leaf = UUID()
let tree = FolderTree([.init(id: parent, parent: nil, name: "课程", sortIndex: 0),
                       .init(id: child, parent: parent, name: "第一章", sortIndex: 1),
                       .init(id: leaf, parent: child, name: "笔记", sortIndex: 2)])
precondition(tree.matchingRows("笔记", collapsed: [parent]).map(\.id) == [parent, child, leaf])
precondition(tree.matchingRows(" ", collapsed: [parent]).map(\.id) == [parent])
precondition(tree.matchingRows("无匹配", collapsed: []).isEmpty)
precondition(!tree.canMove(parent, into: leaf))
var list = Sidebar(folders: tree.ordered.map { FolderRecord(id: $0) }, collapsed: [parent],
                   filterText: "", counts: [parent: 1, child: 2, leaf: 4])
precondition(list.summary(tree) == [7])
list.filterText = "笔记"
precondition(list.summary(tree) == [7, 6, 4])
let a = Profile(name: "绘图"), b = Profile(name: "上课")
var m = Manager(profiles: [a, b], currentID: b.id)
m.bind(a.id, folder: parent)
m.activate(folder: leaf, tree: tree)
precondition(m.currentID == a.id)
m.bind(b.id, folder: child)
m.activate(folder: leaf, tree: tree)
precondition(m.currentID == b.id)
m.bind(a.id, folder: child)
precondition(m.profiles[1].folderID == nil)
m.show("quick.3", in: a.id, enabled: false)
precondition(!m.profiles[0].shows("quick.3") && m.profiles[1].shows("quick.3"))
let restored = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(m.profiles[0]))
precondition(restored == m.profiles[0] && restored.folderID == child)
let legacy = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(a))
precondition(legacy.shows("pages") && legacy.hidden == nil && legacy.folderID == nil)
precondition(Preset.allCases.count == 4)
var settings = OwlBackupPDFSettings()
settings.exceptions = " Draft ， 答案,\nDRAFT"
precondition(settings.excludedNames == ["draft", "答案"])
let defaults = UserDefaults(suiteName: UUID().uuidString)!
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
@MainActor func save(_ name: String, _ id: UUID) throws -> URL {
    let url = folder.appendingPathComponent(name)
    try Data([1]).write(to: url)
    OwlBackupHistory.record(url, notebook: id, keep: 1, defaults: defaults)
    return url
}
let unrelated = folder.appendingPathComponent("课程.pdf")
try Data([7]).write(to: unrelated)
let old = try save("\(a.id) 1.pdf", a.id)
let other = try save("\(b.id) 1.pdf", b.id)
let project = try save("\(a.id) 1.owllunabackup", a.id)
let latest = try save("\(a.id) 2.pdf", a.id)
precondition(!FileManager.default.fileExists(atPath: old.path))
for url in [unrelated, other, project, latest] { precondition(FileManager.default.fileExists(atPath: url.path)) }
print("通过：工作台切换、旧配置、文件夹树、图层排除、备份隔离与保留")
"""
with TemporaryDirectory() as folder:
    source = Path(folder) / "main.swift"
    source.write_text(model)
    exe = Path(folder) / "test"
    subprocess.run(["swiftc", "-swift-version", "6", str(source), "-o", str(exe)], check=True)
    subprocess.run([str(exe), folder], check=True)

for title in ["顶栏", "调色栏", "全屏栏", "页面栏", "文本栏", "底栏"]:
    assert f'.init(id: "{title}"' in ws
for file in ["EditorView", "ToolTray", "ZNLeftEdgePagesBar", "TypeStrip", "ZNPencilQuickPanel", "OwlFavorites"]:
    assert ".current.shows(" in src("Editor/" + file + ".swift")
reader = src("Library/OwlDocumentImport.swift")
assert "try await web.callAsyncJavaScript(" not in reader
assert "web.callAsyncJavaScript(script, arguments: args, in: nil, in: .page) { result in" in reader
assert "OwlBackupHistory.record" in src("Library/LibraryStore.swift")
assert "kCGImageSourceThumbnailMaxPixelSize" in src("Services/PhotoImport.swift")
assert "if !options.inkOnly" in src("Services/NotebookExporter.swift")
assert "testExtentWithUpdatedInkHashAndText" in (root / "OwlLunaTests/OwlFileImportTests.swift").read_text()
