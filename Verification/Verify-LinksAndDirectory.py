"""Compile shipping E07/E08 OwlSessionLinkStack & OwlRelationGraph and verify
session isolation, deleted-page skipping, subdocument/penetration-window edges,
cycle termination, backlinks, cross-notebook caps, and UI switch wiring."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

root = Path(__file__).resolve().parents[1]
app = root / "OwlLuna"

# Contract checks on E07/E08 production wiring
page_stack = (app / "Canvas/PageStack.swift").read_text()
assert 'owlLinkBrowseTap' in page_stack and 'owlLinkPenFollow' in page_stack, \
    "E07 browse/pen link-follow toggles must be wired in PageStack.swift"
insert_e = (app / "Editor/OwlInsertE.swift").read_text()
assert "OwlLinkStack" not in insert_e, "Global cross-window OwlLinkStack must be replaced by session stack"
assert "if let child = item.subpageID" in insert_e and "if let windowTarget = item.shape?.windowPageID" in insert_e
assert "beginUndoGrouping()" in insert_e and "OwlRelationGraph.build(" in insert_e
shape_e = (app / "Editor/OwlShapeE.swift").read_text()
assert "OwlLayerLogic.isHidden" in shape_e, "pagePreviewLines must filter hidden layers"

harness = r'''
import Foundation

@main
struct LinkGraphTests {
    static func main() {
        // 1. Session-isolated link stacks with deleted-page skipping & deduplication
        let p1 = UUID(), p2 = UUID(), p3 = UUID(), deleted = UUID()
        var s1 = OwlSessionLinkStack(), s2 = OwlSessionLinkStack()
        s1.push(p1)
        s1.push(p1) // consecutive duplicate ignored
        s1.push(deleted)
        s1.push(p2)
        s2.push(p3)
        precondition(s1.depth == 3 && s2.depth == 1, "Sessions must isolate link stacks")
        let alive: Set<UUID> = [p1, p2, p3]
        precondition(s1.popValid(existing: alive) == p2)
        precondition(s1.popValid(existing: alive) == p1, "Deleted intermediate page must be skipped cleanly")
        precondition(s1.popValid(existing: alive) == nil && s1.isEmpty)
        precondition(s2.popValid(existing: alive) == p3)

        // Z1. Forward only retraces a successful back step. A fresh jump clears it.
        s1.push(p1)
        s1.push(p2)
        precondition(s1.popValid(existing: alive, current: p3) == p2)
        precondition(s1.popValid(existing: alive, current: p2) == p1)
        precondition(s1.popForwardValid(existing: [p1, p3], current: p1) == p3)
        precondition(!s1.canForward && s1.depth == 1)
        precondition(s1.popValid(existing: alive, current: p3) == p1)
        s1.push(p1)
        precondition(!s1.canForward && !s2.canForward)

        // 2. Relation graph: page links + subdocument edges + penetration windows + backlinks + cycles + caps
        let a = UUID(), b = UUID(), sub = UUID(), win = UUID(), backSrc = UUID()
        let pages: [OwlRelationGraph.PageSummary] = [
            .init(id: a, title: "甲页", preview: "主笔记", outgoingPages: [b, sub, win], crossNotebookNames: ["另一本"]),
            .init(id: b, title: "乙页", preview: "次页", outgoingPages: [a], crossNotebookNames: []), // cycle back to a
            .init(id: sub, title: "子文档", preview: "子内容", outgoingPages: [], crossNotebookNames: []),
            .init(id: win, title: "穿透目标", preview: "窗口页", outgoingPages: [], crossNotebookNames: []),
            .init(id: backSrc, title: "引用甲页", preview: "反向", outgoingPages: [a], crossNotebookNames: []),
        ]
        let full = OwlRelationGraph.build(startID: a, pages: pages, depth: 2,
                                          includeBacklinks: true, includeCross: true, limit: 20)
        precondition(!full.truncated)
        let ids = Set(full.nodes.map(\.id))
        precondition(ids.contains(a) && ids.contains(b) && ids.contains(sub) && ids.contains(win) && ids.contains(backSrc),
                     "Subpage, penetration window, cycle and backlink nodes must all appear")
        precondition(full.nodes.first { $0.id == backSrc }?.isBacklink == true)
        precondition(full.nodes.first { $0.id == b }?.isBacklink == false, "Mutual forward+backlink edge should not be tagged backlink-only")
        precondition(full.nodes.contains { $0.isCrossNotebook && $0.title == "另一本" })

        // 3. No backlinks + node cap truncation
        let capped = OwlRelationGraph.build(startID: a, pages: pages, depth: 2,
                                            includeBacklinks: false, includeCross: false, limit: 3)
        precondition(capped.nodes.count == 3 && capped.truncated)
        precondition(!capped.nodes.contains { $0.id == backSrc })

        print("PASS: E07/E08 session link stack, deleted-page skip, relation network (links/subdocs/windows/backlinks/cycles/caps) and switch wiring")
    }
}
'''

with TemporaryDirectory() as tmp:
    work = Path(tmp)
    tests = work / "tests.swift"
    tests.write_text(harness)
    binary = work / "link_graph"
    subprocess.run([
        "swiftc", "-parse-as-library",
        str(app / "Editor/OwlLinkGraph.swift"),
        str(tests),
        "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True)
