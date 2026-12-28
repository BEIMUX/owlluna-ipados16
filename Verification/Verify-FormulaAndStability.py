#!/usr/bin/env python3
"""Portable verification for Build 47: D07 formula node/reopen/nesting/backspace & daily stability."""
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

// 1. Reopen $...$ and $$...$$ strips delimiters and restores slot structure
do {
    let frac = OwlFormulaNode.parse("$\\frac{a+1}{b-2}$")
    expect(frac == .frac(.slot("a+1"), .slot("b-2")), "Inline $...$ frac parse failed: \(frac)")
    expect(frac.slotPaths.count == 2, "Frac must expose 2 slots")

    let displaySqrt = OwlFormulaNode.parse("$$\\sqrt{x+y}$$")
    expect(displaySqrt == .sqrt(.slot("x+y")), "Display $$...$$ sqrt parse failed: \(displaySqrt)")
}

// 2. Brackets, square brackets, determinant and chained sub/sup round-trip
do {
    let paren = OwlFormulaNode.parse("$(x+1)$")
    expect(paren == .bracket("(", ")", .slot("x+1")), "Paren parse failed: \(paren)")
    let sq = OwlFormulaNode.parse("$[a,b]$")
    expect(sq == .bracket("[", "]", .slot("a,b")), "Square bracket parse failed: \(sq)")
    let det = OwlFormulaNode.parse("$|M|$")
    expect(det == .bracket("|", "|", .slot("M")), "Determinant parse failed: \(det)")

    let chained = OwlFormulaNode.parse("$x_{i}^{2}$")
    expect(chained == .sup(.sub(.slot("x"), .slot("i")), .slot("2")), "Chained sub/sup failed: \(chained)")
    expect(chained.linearised == "x_{i}^{2}", "Chained linearised mismatch: \(chained.linearised)")
}

// 3. Matrix round-trip including nested cell formulas
do {
    let mat = OwlFormulaNode.parse("$\\begin{pmatrix} \\frac{1}{2} & 0 \\\\ 0 & 1 \\end{pmatrix}$")
    expect(mat.slotPaths.count == 5, "2x2 matrix with nested frac should have 5 slots, got \(mat.slotPaths.count)")
    expect(mat.linearised == "\\begin{pmatrix} \\frac{1}{2} & 0 \\\\ 0 & 1 \\end{pmatrix}",
           "Matrix linearised mismatch: \(mat.linearised)")
}

// 4. Nested structure insertion via replacingSlot preserves outer tree and seeds existing text
do {
    let frac: OwlFormulaNode = .frac(.slot("a"), .slot("b"))
    let nested = frac.replacingSlot(at: [1], with: .sqrt(.slot("")))
    expect(nested == .frac(.slot("a"), .sqrt(.slot("b"))), "Nested sqrt in denominator failed: \(nested)")
    expect(nested.linearised == "\\frac{a}{\\sqrt{b}}", "Nested linearised mismatch: \(nested.linearised)")
}

// 5. Backspace: clears char -> dismantles nested inner structure -> preserves non-empty sibling -> dismantles matrix
do {
    // 5a. Clear last char
    let f1: OwlFormulaNode = .frac(.slot("a"), .slot("x"))
    let f2 = f1.backspaced(at: [1])
    expect(f2 == .frac(.slot("a"), .slot("")), "First backspace should clear slot char: \(f2)")

    // 5b. Empty denominator unwraps frac while keeping numerator "a"
    let f3 = f2.backspaced(at: [1])
    expect(f3 == .slot("a"), "Dismantling frac from empty denominator must keep numerator 'a', got \(f3)")

    // 5c. Nested empty sqrt unwraps only the sqrt, preserving outer frac
    let nested: OwlFormulaNode = .frac(.slot("a"), .sqrt(.slot("")))
    let unwrappedInner = nested.backspaced(at: [1, 0])
    expect(unwrappedInner == .frac(.slot("a"), .slot("")), "Should unwrap only inner sqrt: \(unwrappedInner)")

    // 5d. Matrix dismantling: multiple non-empty cells stay intact; single surviving cell unwraps; all empty unwraps to empty slot
    let matMulti: OwlFormulaNode = .matrix([[.slot("1"), .slot("")], [.slot("2"), .slot("")]])
    expect(matMulti.backspaced(at: [0, 1]) == matMulti, "Matrix with 2 non-empty cells should not be destroyed")

    let matOne: OwlFormulaNode = .matrix([[.slot("7"), .slot("")], [.slot(""), .slot("")]])
    expect(matOne.backspaced(at: [0, 1]) == .slot("7"), "Matrix with 1 surviving cell should unwrap to that cell")

    let matEmpty: OwlFormulaNode = .matrix([[.slot(""), .slot("")], [.slot(""), .slot("")]])
    expect(matEmpty.backspaced(at: [0, 0]) == .slot(""), "Empty matrix should unwrap to empty slot")
}

// 6. Circular nextEmptySlotIndex never gets stuck on current empty slot when another empty slot exists
do {
    let sumNode: OwlFormulaNode = .sum(.slot(""), .slot("n"), .slot(""))
    expect(sumNode.nextEmptySlotIndex(from: 0) == 2, "From empty slot 0 must advance to empty slot 2")
    expect(sumNode.nextEmptySlotIndex(from: 2) == 0, "From empty slot 2 must wrap around to empty slot 0")

    let singleEmpty: OwlFormulaNode = .frac(.slot("a"), .slot(""))
    expect(singleEmpty.nextEmptySlotIndex(from: 1) == 1, "Sole empty slot should stay on itself")

    let full: OwlFormulaNode = .frac(.slot("a"), .slot("b"))
    expect(full.nextEmptySlotIndex(from: 0) == nil, "Fully filled formula has no empty slot")
}

print("PASS: OwlFormulaNode tests (6 cases)")
"""


def check_swift_logic() -> None:
    src = (ROOT / "OwlLuna/Editor/OwlFormulaNode.swift").read_text()
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        (tmp_dir / "OwlFormulaNode.swift").write_text(src)
        (tmp_dir / "main.swift").write_text(SWIFT_TESTS)
        exe = tmp_dir / "formula_tests"
        subprocess.run(
            ["swiftc", str(tmp_dir / "OwlFormulaNode.swift"), str(tmp_dir / "main.swift"), "-o", str(exe)],
            check=True,
        )
        subprocess.run([str(exe)], check=True)


def check_source_invariants() -> None:
    shelf = (ROOT / "OwlLuna/Editor/OwlSymbolShelf.swift").read_text()
    assert "press.numberOfTouchesRequired = 1" in shelf, "Missing UILongPressGestureRecognizer fix in OwlSymbolShelf.swift"
    assert "press.maximumNumberOfTouches" not in shelf, "Forbidden maximumNumberOfTouches still in OwlSymbolShelf.swift"

    editor = (ROOT / "OwlLuna/Editor/OwlFormulaEditor.swift").read_text()
    assert "root.replacingSlot(at: targetPath, with: node)" in editor
    assert "root.nextEmptySlotIndex(from:" in editor

    strip = (ROOT / "OwlLuna/Editor/TypeStrip.swift").read_text()
    assert "ns.replacingCharacters(in: run.range, with: formula)" in strip

    edit_menu = "\n".join((ROOT / f"OwlLuna/Editor/{name}.swift").read_text()
                          for name in ("OwlEditMenu", "OwlEditPageActions", "OwlEditMenuPanel", "OwlEditorWiringHost"))
    panel = (ROOT / "OwlLuna/Editor/OwlEditMenuPanel.swift").read_text()
    assert "asyncAfter" not in panel and panel.count(".sheet(item:") == 1
    assert "flow.follow(with: .share(image))" in panel and "flow.follow(with: .clips)" in panel
    for needle in [
        "guard !document.isReadOnly, !document.isSetAside,",
        "选中的文字框包含已锁定或受保护图层项，未合并",
        ".fullScreenCover(item: $flow.grab, onDismiss: dismissed)",
        "flow.didDismiss(active: !session.document.isSetAside",
        "loading?.cancel()",
        "guard !session.document.isSetAside else { return }",
    ]:
        assert needle in edit_menu, f"Missing Build 47 stability invariant in OwlEditMenu.swift: {needle}"

    print("PASS: Build 47 formula, symbol shelf and edit menu source invariants")


if __name__ == "__main__":
    check_swift_logic()
    check_source_invariants()
