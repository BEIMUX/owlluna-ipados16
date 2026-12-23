"""Compile the shipping copy/remap block with Foundation-only stand-ins for rendering types."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

root = Path(__file__).resolve().parents[1] / "OwlLuna"
edit = (root / "Editor/OwlEditMenu.swift").read_text()
shape = (root / "Models/OwlShapeConnector.swift").read_text()
begin = edit.index("        var groupMap:", edit.index("func owlPasteItems("))
mapping = edit[begin:edit.index("        if incomingInk != nil ||", begin)]
begin = shape.index("    static func retargeted(")
connector = shape[begin:shape.index("\n    }", begin)+6]
harness = r'''
import Foundation
enum JSONValue {
    case string(String)
    var uuidValue: UUID? { if case .string(let s) = self { return UUID(uuidString:s) }; return nil }
}
struct Connection {
    var freeStart: CGPoint, freeEnd: CGPoint
    var sourceID: UUID?, targetID: UUID?
    var sourceBroken = false, targetBroken = false
}
struct Chart { var sourceTableID: UUID?; var sourceCellIDs: [String] }
struct PageItem {
    enum Content { case image, connector(Connection) }
    var id = UUID()
    var raw = [String:JSONValue]()
    var center = CGPoint(x: 35, y: 45)
    var owlLocked = true
    var owlGroupID: UUID?
    var owlCellBinding: (tableID:UUID, row:Int, col:Int, dx:Double, dy:Double)?
    var owlChart: Chart?
    var content: Content = .image
    var connector: Connection? { if case .connector(let c) = content { return c }; return nil }
}
enum OwlConnectorLayout {
''' + connector + r'''
}
func paste(_ pasted: [PageItem], active: UUID, shift: CGSize) -> [PageItem] {
''' + mapping + r'''
    return copies
}
let group = UUID(), layer = UUID()
let shot = PageItem(owlGroupID: group)
var chip = PageItem(owlGroupID: group)
chip.raw["owlVideoShotID"] = .string(shot.id.uuidString)
let table = PageItem()
let child = PageItem(owlCellBinding:(table.id, 2, 3, 0.4, 0.7))
let chart = PageItem(owlChart: Chart(sourceTableID:table.id, sourceCellIDs:["cell"]))
let arrow = PageItem(content:.connector(Connection(freeStart: .zero, freeEnd:CGPoint(x:3, y:8), sourceID:shot.id, targetID:table.id)))
let source = [shot,chip,table,child,chart,arrow]
let first = paste(source, active:layer, shift:CGSize(width:10, height:20))
let second = paste(source, active:layer, shift:.zero)
precondition(Set((source + first + second).map(\.id)).count == 18)
for copy in [first, second] {
    precondition(copy.allSatisfy { !$0.owlLocked && $0.raw["layer"]?.uuidValue == layer })
    precondition(copy[0].owlGroupID != nil && copy[0].owlGroupID == copy[1].owlGroupID)
    precondition(copy[1].raw["owlVideoShotID"]?.uuidValue == copy[0].id)
    precondition(copy[3].owlCellBinding?.tableID == copy[2].id && copy[3].owlCellBinding?.dy == 0.7)
    precondition(copy[4].owlChart?.sourceTableID == copy[2].id && copy[4].owlChart?.sourceCellIDs == ["cell"])
    precondition(copy[5].connector?.sourceID == copy[0].id && copy[5].connector?.targetID == copy[2].id)
}
precondition(first[0].owlGroupID != second[0].owlGroupID && second[0].owlGroupID != group)
precondition(first[0].center == CGPoint(x:45,y:65) && first[5].connector?.freeEnd == CGPoint(x:13,y:28))
let solo = paste([chip,child,chart,arrow], active:layer, shift:.zero)
precondition(solo[0].raw["owlVideoShotID"] == nil && solo[1].owlCellBinding == nil)
precondition(solo[2].owlChart?.sourceTableID == nil && solo[2].owlChart?.sourceCellIDs.isEmpty == true)
precondition(solo[3].connector?.sourceID == nil && solo[3].connector?.targetID == nil)
print("PASS: two independent clip copies, layers, groups, shot IDs, cell bindings, chart data, arrows and detached endpoints")
'''
with TemporaryDirectory() as work:
    script = Path(work) / 'main.swift'
    script.write_text(harness)
    subprocess.run(['swift', str(script)], check=True)
