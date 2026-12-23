"""Compile the shipping E06 external export planner (`OwlSubdocumentExportPlan`)
and verify default preview-only behavior, partial selection preservation,
whole-notebook depth-first reordering, subdocument-ID deduplication, cycle
protection, depth/page caps with omitted listing, and entry/return targets."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

root = Path(__file__).resolve().parents[1]
app = root / "OwlLuna"

# Verify default expandSubdocuments == false in shipping ExportJob.swift
export_job_src = (app / "Services/ExportJob.swift").read_text()
assert "var expandSubdocuments = false" in export_job_src, "expandSubdocuments must default to false (preview-only)"
assert "inMemoryInk = input.inMemoryInk.filter" in export_job_src, "inMemoryInk must trim AFTER subdocument expansion"
exporter_src = (app / "Services/NotebookExporter.swift").read_text()
assert "for page in document.pages { if let ink = document.loadedInk(page.id)" in exporter_src, \
    "NotebookExporter.Input must retain loaded in-memory ink across all pages for expansion"

harness = r'''
import Foundation

@main
struct ExportSubdocumentTests {
    static func main() {
        let a = UUID(), a2 = UUID()
        let b1 = UUID(), b2 = UUID(), bGroup = UUID()
        let c1 = UUID(), cGroup = UUID()
        let d1 = UUID(), dGroup = UUID()

        let all: [OwlSubdocumentExportPlan.PageNode] = [
            .init(id: a, parentID: nil, subDocID: nil, title: "甲页", referencedSubpages: [b1]),
            .init(id: a2, parentID: nil, subDocID: nil, title: "第二根页", referencedSubpages: [b1]),
            .init(id: b1, parentID: a, subDocID: bGroup, title: "乙子文档", referencedSubpages: []),
            .init(id: b2, parentID: a, subDocID: bGroup, title: "乙子文档", referencedSubpages: [c1]),
            .init(id: c1, parentID: b2, subDocID: cGroup, title: "丙嵌套", referencedSubpages: []),
            // Orphan parentID-only child (no explicit preview item on a2) to test temporary entry link generation
            .init(id: d1, parentID: a2, subDocID: dGroup, title: "无入口子文档", referencedSubpages: []),
        ]

        // 1. Default preview-only (expand == false) on partial selection [a]:
        //    MUST NOT broaden pageIDs, and MUST report 1 unexpanded subdoc (2 pages) directly referenced by a.
        let previewPartial = OwlSubdocumentExportPlan.plan(
            selected: [a], all: all, includeSubpages: true, expand: false)
        precondition(previewPartial.pageIDs == [a], "Default preview-only must not broaden partial selection")
        precondition(previewPartial.returnTargetByPage.isEmpty && previewPartial.entryTargetsByParent.isEmpty)
        precondition(previewPartial.unexpandedSubdocCount == 1 && previewPartial.unexpandedPageCount == 2)

        // 2. includeSubpages == false strips child pages completely
        let noSub = OwlSubdocumentExportPlan.plan(
            selected: [a, b1, a2, c1], all: all, includeSubpages: false, expand: true)
        precondition(noSub.pageIDs == [a, a2] && noSub.unexpandedSubdocCount == 0 && noSub.omitted.isEmpty)

        // 3. Partial selection [a] with expand == true: depth-first [a, b1, b2, c1]
        let expandedPartial = OwlSubdocumentExportPlan.plan(
            selected: [a], all: all, includeSubpages: true, expand: true)
        precondition(expandedPartial.pageIDs == [a, b1, b2, c1], "Expected DFS order [a, b1, b2, c1], got \(expandedPartial.pageIDs)")
        precondition(expandedPartial.returnTargetByPage[b1] == a && expandedPartial.returnTargetByPage[b2] == a)
        precondition(expandedPartial.returnTargetByPage[c1] == b2)
        // a already had a direct preview pointing at b1, b2 already had c1 -> no duplicate synthetic entry links needed
        precondition(expandedPartial.entryTargetsByParent.isEmpty)
        precondition(expandedPartial.omitted.isEmpty)

        // 4. Whole-notebook selection [a, a2, b1, b2, c1, d1] with expand == true:
        //    MUST reorder b1, b2, c1 right after a (with return links!), deduplicate shared bGroup on a2,
        //    and expand d1 after a2 with a synthetic entry link because a2 had no preview item for d1!
        let expandedWhole = OwlSubdocumentExportPlan.plan(
            selected: [a, a2, b1, b2, c1, d1], all: all, includeSubpages: true, expand: true)
        precondition(expandedWhole.pageIDs == [a, b1, b2, c1, a2, d1],
                     "Whole-notebook expand must place children depth-first after parent and dedupe shared subdoc")
        precondition(expandedWhole.returnTargetByPage[b1] == a && expandedWhole.returnTargetByPage[c1] == b2)
        precondition(expandedWhole.returnTargetByPage[d1] == a2)
        precondition(expandedWhole.entryTargetsByParent[a2] == [d1], "Missing preview on parent must generate entry link")

        // 5. Depth cap: maxDepth == 1 allows bGroup (depth 1) and omits cGroup (depth 2) with explicit reason
        let depthCapped = OwlSubdocumentExportPlan.plan(
            selected: [a], all: all, includeSubpages: true, expand: true, maxDepth: 1, maxExpandedPages: 100)
        precondition(depthCapped.pageIDs == [a, b1, b2])
        precondition(depthCapped.omitted.count == 1 && depthCapped.omitted[0].subDocID == cGroup)
        precondition(depthCapped.omitted[0].reason == .depthLimit && depthCapped.omitted[0].pageCount == 1)

        // 6. Page cap: maxExpandedPages == 2 allows bGroup (2 pages) and omits cGroup (would be 3rd extra page)
        let pageCapped = OwlSubdocumentExportPlan.plan(
            selected: [a], all: all, includeSubpages: true, expand: true, maxDepth: 8, maxExpandedPages: 2)
        precondition(pageCapped.pageIDs == [a, b1, b2])
        precondition(pageCapped.omitted.count == 1 && pageCapped.omitted[0].subDocID == cGroup)
        precondition(pageCapped.omitted[0].reason == .pageLimit)

        // 7. Cycle protection: mutual subpage references terminate cleanly without duplication
        let x = UUID(), y = UUID(), xGroup = UUID(), yGroup = UUID()
        let cyclic: [OwlSubdocumentExportPlan.PageNode] = [
            .init(id: x, parentID: nil, subDocID: xGroup, title: "环X", referencedSubpages: [y]),
            .init(id: y, parentID: x, subDocID: yGroup, title: "环Y", referencedSubpages: [x]),
        ]
        let cycleResult = OwlSubdocumentExportPlan.plan(
            selected: [x], all: cyclic, includeSubpages: true, expand: true)
        precondition(cycleResult.pageIDs == [x, y] && cycleResult.returnTargetByPage[y] == x)

        print("PASS: E06 external export planner (preview-only default, DFS whole-notebook reorder, subdoc dedup, depth/page caps, cycle guard, synthetic links)")
    }
}
'''

with TemporaryDirectory() as tmp:
    work = Path(tmp)
    tests = work / "tests.swift"
    tests.write_text(harness)
    binary = work / "export_subdoc"
    subprocess.run([
        "swiftc", "-parse-as-library",
        str(app / "Services/OwlSubdocumentExport.swift"),
        str(tests),
        "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True)
