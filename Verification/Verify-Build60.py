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
assert "session.onTouchDown =" in files["EditorView"] and "favorites.wrappedValue = false" in files["EditorView"]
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
    func finished() {}
""" + notice[start:notice.index("\n}", start)] + "\n}\n"
with tempfile.TemporaryDirectory() as tmp:
    src = Path(tmp) / "main.swift"
    src.write_text(model)
    subprocess.run(["swiftc", str(src), "-o", tmp + "/tools"], check=True)
    subprocess.run([tmp + "/tools"], check=True)
print("PASS: Build 60 五项源码契约，45 组原生工具参数（模型）")
