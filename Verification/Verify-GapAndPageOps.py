#!/usr/bin/env python3
"""Portable verification for Build 46: G02 insert-gap protection and B05/B06 page operations."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent

SWIFT_TESTS = r"""
import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func approx(_ a: CGFloat, _ b: CGFloat, _ tol: CGFloat = 0.001) -> Bool {
    abs(a - b) <= tol
}

// 1. 90-degree clockwise and counter-clockwise page rotation geometry + 360 round-trip
do {
    let size = CGSize(width: 600, height: 800)
    let p = CGPoint(x: 120, y: 260)
    let cw1 = OwlPageRotation.rotatedPoint(p, pageSize: size, clockwise: true)
    expect(approx(cw1.x, 540) && approx(cw1.y, 120), "CW 90° point mismatch: \(cw1)")
    let s1 = OwlPageRotation.rotatedSize(size)
    expect(approx(s1.width, 800) && approx(s1.height, 600), "rotatedSize mismatch")

    // Undo CW with CCW returns exact original point
    let back = OwlPageRotation.rotatedPoint(cw1, pageSize: s1, clockwise: false)
    expect(approx(back.x, p.x) && approx(back.y, p.y), "CCW inverse mismatch: \(back)")

    // Four CW rotations return exact original point and size
    var cur = p
    var curSize = size
    for _ in 0..<4 {
        cur = OwlPageRotation.rotatedPoint(cur, pageSize: curSize, clockwise: true)
        curSize = OwlPageRotation.rotatedSize(curSize)
    }
    expect(approx(cur.x, p.x) && approx(cur.y, p.y), "360° round-trip point mismatch")
    expect(approx(curSize.width, size.width) && approx(curSize.height, size.height), "360° size mismatch")
}

// 2. Atomic unit crossing boundaryY (e.g., video screenshot + timecard or grouped items) stays together
do {
    let shotID = UUID(), chipID = UUID(), freeID = UUID(), unitA = UUID()
    let items: [OwlGapPartition.ItemSpan] = [
        .init(id: chipID, minY: 160, maxY: 190, movable: true, unitKey: unitA),
        .init(id: shotID, minY: 210, maxY: 320, movable: true, unitKey: unitA),
        .init(id: freeID, minY: 240, maxY: 300, movable: true, unitKey: freeID),
    ]
    let out = OwlGapPartition.compute(
        items: items, strokes: [], pageHeight: 800,
        boundaryY: 200, delta: 80, allowOverlap: false)
    expect(Set(out.crossingItemIDs) == Set([chipID, shotID]), "Straddling unit must both be marked crossing")
    expect(out.movedItemIDs == [freeID], "Only free below item should move")
    expect(approx(out.applied, 80), "Expansion delta should apply")
    expect(!out.beyondPaper, "Should stay inside paper")
}

// 3. Atomic unit below boundaryY with one immovable/locked member stays completely unmoved
do {
    let a = UUID(), b = UUID(), unitKey = UUID()
    let items: [OwlGapPartition.ItemSpan] = [
        .init(id: a, minY: 240, maxY: 280, movable: true, unitKey: unitKey),
        .init(id: b, minY: 290, maxY: 330, movable: false, unitKey: unitKey),
    ]
    let out = OwlGapPartition.compute(
        items: items, strokes: [], pageHeight: 800,
        boundaryY: 200, delta: 60, allowOverlap: false)
    expect(out.movedItemIDs.isEmpty, "Unit containing immovable member must not partially move")
    expect(out.crossingItemIDs.isEmpty, "Non-crossing immovable unit must not be flagged as crossing")
}

// 4. Protected/master layer strokes below boundaryY are excluded from moving
do {
    let strokes: [OwlGapPartition.StrokeSpan] = [
        .init(index: 0, minY: 100, maxY: 150, movable: true),   // above boundary
        .init(index: 1, minY: 220, maxY: 260, movable: false),  // below, protected/master
        .init(index: 2, minY: 250, maxY: 310, movable: true),   // below, movable
    ]
    let out = OwlGapPartition.compute(
        items: [], strokes: strokes, pageHeight: 800,
        boundaryY: 200, delta: 100, allowOverlap: false)
    expect(out.movedStrokeIndices == [2], "Only movable below-boundary stroke should move")
}

// 5. Compression collision stops cleanly unless allowOverlap is true
do {
    let topID = UUID(), botID = UUID()
    let items: [OwlGapPartition.ItemSpan] = [
        .init(id: topID, minY: 80, maxY: 160, movable: true, unitKey: topID),
        .init(id: botID, minY: 240, maxY: 300, movable: true, unitKey: botID),
    ]
    let clamped = OwlGapPartition.compute(
        items: items, strokes: [], pageHeight: 800,
        boundaryY: 200, delta: -120, allowOverlap: false)
    expect(clamped.stoppedAtCollision, "Should stop at collision when allowOverlap is false")
    expect(approx(clamped.applied, -80), "Room is 240 - 160 = 80, got \(clamped.applied)")

    let overlap = OwlGapPartition.compute(
        items: items, strokes: [], pageHeight: 800,
        boundaryY: 200, delta: -120, allowOverlap: true)
    expect(!overlap.stoppedAtCollision, "allowOverlap should not clamp")
    expect(approx(overlap.applied, -120), "Full requested negative delta should apply when overlapping")
}

// 6. Beyond-paper detection
do {
    let botID = UUID()
    let items: [OwlGapPartition.ItemSpan] = [
        .init(id: botID, minY: 700, maxY: 760, movable: true, unitKey: botID),
    ]
    let out = OwlGapPartition.compute(
        items: items, strokes: [], pageHeight: 800,
        boundaryY: 200, delta: 60, allowOverlap: false)
    expect(out.beyondPaper, "760 + 60 > 800 must report beyondPaper")
}

print("PASS: OwlGapAndRotationLogic tests (6 cases)")
"""


def check_swift_logic() -> None:
    src = (ROOT / "OwlLuna/Canvas/OwlGapAndRotationLogic.swift").read_text()
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        (tmp_dir / "OwlGapAndRotationLogic.swift").write_text(src)
        (tmp_dir / "main.swift").write_text(SWIFT_TESTS)
        exe = tmp_dir / "gap_rot_tests"
        subprocess.run(
            ["swiftc", str(tmp_dir / "OwlGapAndRotationLogic.swift"), str(tmp_dir / "main.swift"), "-o", str(exe)],
            check=True,
        )
        subprocess.run([str(exe)], check=True)


def check_source_invariants() -> None:
    pdf_text = (ROOT / "OwlLuna/Canvas/PDFText.swift").read_text()
    for needle in [
        "OwlLayers.layers(forPage: page, notebook: notebook)",
        "OwlLayers.inkLayerMap(of: page)",
        "OwlVideoItemPairs(items)",
        "OwlGapPartition.compute(",
        "!document.isSetAside, !document.damagedPages.contains(pageID)",
        "spec.freeStart.y += plan.applied",
    ]:
        assert needle in pdf_text, f"Missing G02 invariant in PDFText.swift: {needle}"

    ab_pages = (ROOT / "OwlLuna/Editor/OwlABPages.swift").read_text()
    for needle in [
        "tree.removal(deleted)",
        "copyPagesToClipboard(ids)",
        "owlDeletePages(ids, actionName:",
        "OwlPageRotation.rotatedPoint(",
        "OwlConnectorLayout.reconciled(mappedItems)",
        "document.updateInk([pageID: PKDrawing(strokes: rotatedStrokes)]",
        "document.loadedInk(pageID)",
        "OwlSubdocumentMove.movingIDs(",
        "document.writableLayer(on: targetID)",
        "OwlVideoItemPairs(sourcePage.items)",
    ]:
        assert needle in ab_pages, f"Missing B05/B06 invariant in OwlABPages.swift: {needle}"

    print("PASS: PDFText.swift and OwlABPages.swift source invariants")


if __name__ == "__main__":
    check_swift_logic()
    check_source_invariants()
