"""Run production width calculations with representative PencilKit lower bounds."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
import zipfile

root = Path(__file__).resolve().parents[1]
path = "OwlLuna/Models/ToolPreset.swift"
source = (root / path).read_text()
with zipfile.ZipFile(root / "owlluna-video16-cn-source.zip") as archive:
    original = archive.read(path).decode()

def kinds(text):
    start = text.index("    static var kinds: [PKInkingTool.InkType]")
    return text[start:text.index("\n    }", start)]

assert kinds(source) == kinds(original), "复核原版可选笔尖与系统版本分支"
start = source.index("    static let leastWidth")
end = source.index("    var landedScale:", start)
harness = """
import Foundation
enum PKInkingTool { struct InkType { let validWidthRange: ClosedRange<CGFloat> } }
struct ToolPreset {
    let width: Double
""" + source[start:end] + """
}
for floor: CGFloat in [0.1, 0.5, 1, 2, 4, 8] {
    let ink = PKInkingTool.InkType(validWidthRange: floor...80)
    for i in 0...8000 {
        let width = Double(i) / 100
        let expected = CGFloat(i == 0 ? 0.15 : width)
        let live = ToolPreset.liveWidth(width, for: ink)
        let scale = ToolPreset.landedScale(width, for: ink)
        precondition(live >= floor && scale > 0 && scale <= 1)
        precondition(abs(live * scale - expected) < 1e-10)
        if expected >= floor { precondition(scale == 1) }
        for zoom: CGFloat in [0.25, 1, 5, 100] {
            precondition(ToolPreset.drawingWidth(width, for: ink, zoom: zoom) == expected)
        }
    }
}
print("PASS: original pen catalogue, 48006 width/floor pairs and zoom invariance (math only)")
"""
with TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(harness)
    binary = Path(tmp) / "widths"
    subprocess.run(["swiftc", str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
