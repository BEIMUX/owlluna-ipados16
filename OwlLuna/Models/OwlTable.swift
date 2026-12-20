import Foundation
import CoreGraphics

/// A table placed on a page (ZoomNotes Tables): a grid of typed cells that moves, turns and
/// resizes as one object. The first row can be a header row. Cells are kept row by row,
/// always exactly `rows * cols` of them, so resizing never loses what still fits.
struct OwlTable: Sendable, Hashable {
    static let rowRange = 1...20
    static let columnRange = 1...10

    var rows: Int
    var cols: Int
    var cells: [String]
    var headerRow = true

    init(rows: Int = 3, cols: Int = 3, cells: [String] = [], headerRow: Bool = true) {
        self.rows = min(max(rows, Self.rowRange.lowerBound), Self.rowRange.upperBound)
        self.cols = min(max(cols, Self.columnRange.lowerBound), Self.columnRange.upperBound)
        self.headerRow = headerRow
        var filled = Array(cells.prefix(self.rows * self.cols))
        while filled.count < self.rows * self.cols { filled.append("") }
        self.cells = filled
    }

    func cell(row: Int, col: Int) -> String {
        guard (0..<rows).contains(row), (0..<cols).contains(col) else { return "" }
        return cells[row * cols + col]
    }

    mutating func setCell(row: Int, col: Int, _ text: String) {
        guard (0..<rows).contains(row), (0..<cols).contains(col) else { return }
        cells[row * cols + col] = text
    }

    /// The same table at another size: cells that still fit keep their place.
    func resized(rows newRows: Int, cols newCols: Int) -> OwlTable {
        var table = OwlTable(rows: newRows, cols: newCols, headerRow: headerRow)
        for row in 0..<min(rows, table.rows) {
            for col in 0..<min(cols, table.cols) {
                table.setCell(row: row, col: col, cell(row: row, col: col))
            }
        }
        return table
    }

    mutating func insertRow(at row: Int) {
        guard rows < Self.rowRange.upperBound else { return }
        let at = min(max(row, 0), rows)
        cells.insert(contentsOf: Array(repeating: "", count: cols), at: at * cols)
        rows += 1
    }

    mutating func deleteRow(at row: Int) {
        guard rows > Self.rowRange.lowerBound, (0..<rows).contains(row) else { return }
        cells.removeSubrange(row * cols..<(row + 1) * cols)
        rows -= 1
    }

    mutating func insertColumn(at col: Int) {
        guard cols < Self.columnRange.upperBound else { return }
        let at = min(max(col, 0), cols)
        for row in (0..<rows).reversed() { cells.insert("", at: row * cols + at) }
        cols += 1
    }

    mutating func deleteColumn(at col: Int) {
        guard cols > Self.columnRange.lowerBound, (0..<cols).contains(col) else { return }
        for row in (0..<rows).reversed() { cells.remove(at: row * cols + col) }
        cols -= 1
    }

    /// Every cell's words, for search.
    var typedText: String {
        cells.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

