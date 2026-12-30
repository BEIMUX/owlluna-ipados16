"""Build 60 源码契约及真实笔工具构造逻辑。UIKit 行为另由 iOS 测试验证。"""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1] / "OwlLuna"
files = {p.stem: p.read_text() for p in root.rglob("*.swift")}
stack, tool, views = (files[n] for n in ["PageStack", "ToolPreset", "PageStackViews"])
assert "layerAllowsSelection(selection)" in stack and "LassoObjects.isSelectable(item, notebook: document.id, page: owner)" in stack
assert "OwlLayers.isLocked(item, notebook: notebook, page: page)" in files["LassoObjects"]
assert "moveOffLockedLayer" in files["OwlExtras"]
assert not any("SettingsKey.pencilDoubleTap" in line and ".temporaryEraser" in line
               for src in files.values() for line in src.splitlines())
assert "owlEraserMigration60" in tool and "eraser.returnToPen = false" in tool
assert "candidate.normalized(using: .winding)" in files["PressureEraser"]
assert "canErase(on: canvas)" in stack and "defer { self.toolbox.finishEraserRub()" not in stack
assert "canvas.erasedDuringRub else" in stack
for token in ["fineLanded", "FineInkTrail", "canvas.hold(", "withHeld(", "LineSmoothing.reshaped(", "func reshaped(for"]:
    assert token not in stack + tool + views + files["FineInk"], token
for name, source in files.items():
    assert not re.search(r"PKInkingTool\([^)]*color:\s*(?:UIColor)?\.clear", source), name
    assert not re.search(r"^\s*\.(alert|confirmationDialog)\(", source, re.M), name
    assert "notice: true" not in source
assert "OwlOutsideTouch" in files["EditorView"] and "if !pinned" in files["PanelPresenter"]
editor = files["EditorView"]
for name in ["railX", "favoritesX", "paperX"]:
    assert ".padding(.leading, bottomControls." + name + ")" in editor
for source, control, presented in [
    ("ToolsCard", "editor.tools.card", "showingPanel"),
    ("EditorView", "editor.layers", "showingLayers"),
    ("EditorView", "editor.pencilQuick", "showingPencilQuick"),
    ("EditorView", "editor.toolSettings", "showingToolSettings"),
]:
    assert files[source].index(f'.accessibilityIdentifier("{control}")') < files[source].index(
        "PanelPresenter(isPresented: $" + presented + ")")
for source, control in [("PenOptions", "editor.tools.pen.options"), ("OwlInsertTools", "editor.symbols.panel"),
                        ("ZNPencilQuickPanel", "editor.pencil.quickPanel"), ("ZNPickFunctionTreeView", "editor.pickFunction.tree")]:
    assert f'.accessibilityElement(children: .contain)\n        .accessibilityIdentifier("{control}")' in files[source]
assert "if let close { close(then: action) }" in editor
panel_source = files["PanelPresenter"]
stage = panel_source[panel_source.index("private struct PanelStage"):]
assert r".environment(\.panelClose, PanelClose(close: close))" in stage
assert panel_source.count(r".environment(\.panelClose,") == 1
layers_panel = files["OwlExtras"].split("struct OwlLayersPanel:", 1)[1].split("\n}", 1)[0]
assert r"@Environment(\.dismiss)" not in layers_panel
assert "panelClose(then: show)" in layers_panel and "isPresented = false" in layers_panel
for flag in ("showingLayers", "showingLayerSheet"):
    assert "OwlLayersPanel(session: session, isPresented: $" + flag + ")" in editor
gallery = (root.parent / "OwlLunaUITests/OwlVisualAuditTests.swift").read_text()
assert "-owlFavoritesBarShown" not in gallery and "editor.layers.mini.unpin" in gallery
assert "session.onTouchDown =" in files["EditorView"] and "favorites.wrappedValue = false" in files["EditorView"]
assert "OwlOutsideTouch" in files["OwlEditorWiringHost"] and "session?.owlLongPressMenu = nil" in files["EditorView"]
assert "let enabled = enabled && canvas.isLoaded &&" in stack
assert "canvas === zoomCanvas ? canvas.zoomScale : bakedScale" in stack
zoom_window = stack[stack.index("private func showZoomWindow()"):stack.index("private func showZoomPaper(")]
assert zoom_window.index("canvas.place(") < zoom_window.index("syncTool(canvas)")
assert "needsTool && !canvas.isInUse" in zoom_window
notice = files["Notices"]
for token in ["OwlSystemAlertPresenter", "UIAlertController(title:", "preferredStyle: .alert", "alert.addTextField", "transitionCoordinator", "candidate === top", "top.viewIfLoaded?.window === window"]:
    assert token in notice
assert "FirstFieldFocus" not in notice and "PanelPresenter" not in notice
assert "NoticeStage" not in files["PanelPresenter"]
assert "OwlSystemAlertPresenter" in notice and "notice(title" in files["OwlClampedSurfaces"]

# Compile the production factory, including its canvas entry point, against a recording tool.
factory = tool[tool.index("    static let leastWidth"):tool.index("    /// This pen with its width")]
factory += tool[tool.index("    func tool(zoom: CGFloat) -> PKInkingTool?"):tool.index("    var widthName:")]
model = """
import Foundation
struct Color {
    let alpha: CGFloat
    var cgColor: Color { self }
    func withAlphaComponent(_ value: CGFloat) -> Color { Color(alpha: value) }
}
struct PKInkingTool {
    enum InkType {
        case pen, pencil, marker, monoline
        var validWidthRange: ClosedRange<CGFloat> { (self == .pen ? 0.1 : 2)...80 }
    }
    let ink: InkType, color: Color, width: CGFloat
    init(_ ink: InkType, color: Color, width: CGFloat) { self.ink = ink; self.color = color; self.width = width }
}
struct ToolPreset {
    let inkType: PKInkingTool.InkType?, width: Double, uiColor: Color
""" + factory + """
}
UserDefaults.standard.set(false, forKey: "znPenScaleWithZoom")
UserDefaults.standard.set(true, forKey: "znPenCapturePressure")
for kind: PKInkingTool.InkType in [.pen,.pencil,.marker] {
    for alpha: CGFloat in [0,0.2,1] {
        for width: Double in [0,0.25,1,5,20] {
            let pen = ToolPreset(inkType: kind, width: width, uiColor: Color(alpha: alpha))
            let tool = pen.canvasTool!
            precondition(tool.color.alpha == (alpha == 0 ? 1 : alpha))
            precondition(tool.width == (width == 0 ? 0.15 : width))
            if width == 0.25 && kind == .pencil { precondition(tool.ink == .pen) }
        }
    }
}
UserDefaults.standard.set(true, forKey: "znPenScaleWithZoom")
let zoomed = ToolPreset(inkType: .pen, width: 2, uiColor: Color(alpha: 1))
precondition(zoomed.tool(zoom: 4)?.width == 0.5)
precondition(zoomed.tool(zoom: 0)?.width == 2)
"""
# 在 Linux 上也检查主线程回调类型，以及系统兜底按钮没有业务动作的分支。
start = notice.index("    private func complete(")
model += """
struct Part { let perform: @MainActor () -> Void }
final class Flag { var wrappedValue = true }
struct Request { let actions: [Part]; let flag: Flag }
final class Marker { var request: Request? }
struct Alert { var presentingViewController: Int?; var isBeingDismissed: Bool }
@MainActor final class Presenter {
    var active: Marker?
    var alert: Alert?
    var finishing = false
    var completions = 0
    func finished() { completions += 1; finishing = false; active = nil }
""" + notice[start:notice.index("\n}", start)] + "\n}\n"
# 用原始触摸过滤函数检查四侧空白、卡内、遮挡与退出时的处理。
panel = files["PanelPresenter"]
beg = panel.index("        func gestureRecognizer(", panel.index("struct OwlOutsideTouch"))
end = panel.index("\n    }", beg)
model += """
class UIResponder { var next: UIResponder? }
final class UIViewController: UIResponder {
    var presentedViewController: UIViewController?
    var isBeingDismissed = false
}
struct UIGestureRecognizer {}
struct UITouch {
    let point: CGPoint
    func location(in view: Observer) -> CGPoint { point }
}
final class Observer: UIResponder {
    var window: Int? = 1
    let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
    var dismiss: (() -> Void)?
""" + panel[beg:end] + """
}
Task { @MainActor in
    let host = UIViewController()
    let card = Observer()
    card.next = host
    var count = 0
    card.dismiss = { count += 1 }
    func touch(_ x: CGFloat, _ y: CGFloat) {
        let input = UITouch(point: CGPoint(x: x, y: y))
        precondition(!card.gestureRecognizer(UIGestureRecognizer(), shouldReceive: input))
    }
    touch(40, 60)
    host.presentedViewController = UIViewController()
    touch(-1, 50)
    host.presentedViewController = nil
    host.isBeingDismissed = true
    touch(101, 50)
    host.isBeingDismissed = false
    touch(50, -1)
    card.window = nil
    touch(50, 101)
    try! await Task.sleep(nanoseconds: 30_000_000)
    precondition(count == 0)
    card.window = 1
    touch(-1, 50); touch(101, 50); touch(50, -1); touch(50, 101)
    try! await Task.sleep(nanoseconds: 30_000_000)
    precondition(count == 4)
    for index in [0, -1] {
        let marker = Marker()
        let flag = Flag()
        var calls = 0
        marker.request = Request(actions: [Part { precondition(flag.wrappedValue); calls += 1 }], flag: flag)
        let presenter = Presenter()
        presenter.active = marker
        presenter.alert = Alert(presentingViewController: 1, isBeingDismissed: true)
        presenter.complete(marker, at: index)
        presenter.complete(marker, at: index)
        try! await Task.sleep(nanoseconds: 80_000_000)
        precondition(calls == 0 && flag.wrappedValue && presenter.completions == 0)
        presenter.alert = nil
        for _ in 0..<100 where presenter.completions == 0 {
            try! await Task.sleep(nanoseconds: 10_000_000)
        }
        precondition(calls == (index == 0 ? 1 : 0) && !flag.wrappedValue && presenter.completions == 1)
    }
    exit(0)
}
dispatchMain()
"""
model = model.replace("private func complete(", "func complete(")
with tempfile.TemporaryDirectory() as tmp:
    src = Path(tmp) / "main.swift"
    src.write_text(model)
    subprocess.run(["swiftc", str(src), "-o", tmp + "/tools"], check=True)
    subprocess.run([tmp + "/tools"], check=True, timeout=10)
print("PASS: Build 60 五项源码契约，45 组原生工具参数、卡片外触摸、弹窗退场与去重（模型）")
