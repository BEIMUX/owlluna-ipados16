"""Exercise actual routing, ordering and PDF geometry without UIKit or private notebooks."""
from pathlib import Path
import tempfile
import subprocess

root = Path(__file__).resolve().parents[1]
links = (root / "OwlLuna/Services/ExportLinks.swift").read_text()
marks = (root / "OwlLuna/Canvas/PDFMarks.swift").read_text()
test = """
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
struct PageLink {
    enum Destination { case web(URL) }
    let destination: Destination
    var label: String
    init(_ destination: Destination, label: String) {
        self.destination = destination
        self.label = label
    }
}
""" + marks[marks.index("extension PageLink {"):marks.index("    static let owlMissingHost")] + """
}
enum ExportLinks {
""" + links[links.index("    static func pdfRect"):links.index("    /// Every link annotation")] + """
}

let page1 = UUID(), page3 = UUID(), other = UUID()
var targets = OwlPDFPageMap()
targets.add(page1, sheet: 0)
targets.add(page3, sheet: 2)
precondition(targets.resolve(1, from: 2, pageID: page3) == .missing)
precondition(targets.resolve(0, from: 2, pageID: page3) == .page(page1))
targets.add(other, sheet: 0)
precondition(targets.resolve(0, from: 2, pageID: page3) == .ambiguous)
precondition(targets.resolve(0, from: 0, pageID: other) == .page(other))
precondition(targets.resolve(0, from: 0, pageID: page1) == .page(page1))
let pending = PageLink.repeatedPage(1, label: "目录")
precondition(pending.repeatedSourcePage == 1 && pending.label.contains("目录"))
var order = OwlExportPageOrder()
order.update([2])
order.update([0,2])
precondition(order.indices(inTapOrder: false) == [0,2])
precondition(order.indices(inTapOrder: true) == [2,0])
order.update([0])
order.update([0,2])
precondition(order.indices(inTapOrder: true) == [0,2])
order.update([])
order.update([4,1,0])
precondition(order.indices(inTapOrder: true) == [0,1,4])

let crop = CGRect(x: 10, y: -20, width: 600, height: 800)
let link = CGRect(x: 60, y: 80, width: 80, height: 20)
for (angle, rect) in [(0, CGRect(x: 50, y: 680, width: 80, height: 20)),
                      (90, CGRect(x: 680, y: 470, width: 20, height: 80)),
                      (180, CGRect(x: 470, y: 100, width: 80, height: 20)),
                      (270, CGRect(x: 100, y: 50, width: 20, height: 80))] {
    for spin in [-360,0,360] {
        for factor: CGFloat in [0.5,1,3] {
            let expected = CGRect(x: rect.minX * factor, y: rect.minY * factor,
                                  width: rect.width * factor, height: rect.height * factor)
            precondition(ExportLinks.pdfRect(link, crop: crop, rotationDegrees: angle + spin, scale: factor) == expected)
        }
    }
}
precondition(ExportLinks.pdfRect(link, crop: crop, scale: .infinity) == nil)
precondition(ExportLinks.pdfRect(link, crop: crop, rotationDegrees: 45) == nil)
precondition(ExportLinks.pdfRect(link.offsetBy(dx: 680, dy: 0), crop: crop) == nil)
precondition(ExportLinks.pdfRect(link.offsetBy(dx: -60, dy: 0), crop: crop) ==
             CGRect(x: 0, y: 680, width: 70, height: 20))
precondition(ExportLinks.pdfDestinationPoint(viewport: link, targetPageSize: crop.size) == CGPoint(x: 60, y: 720))
print("PDF navigation passed (page identity, selection order, duplicate sheets, cropped and rotated hotspots).")
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(test)
    binary = Path(tmp) / "navigation"
    subprocess.run(["swiftc", str(root / "OwlLuna/Editor/PageSelection.swift"), str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
