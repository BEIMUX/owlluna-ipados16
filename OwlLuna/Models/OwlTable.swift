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
    /// E03 geometry, kept in step by insert/delete/resize (see OwlTableE).
    var owlRowWeights: [Double] = []
    var owlColWeights: [Double] = []
    var owlCellIDs: [String] = []

    init(rows: Int = 3, cols: Int = 3, cells: [String] = [], headerRow: Bool = true) {
        self.rows = min(max(rows, Self.rowRange.lowerBound), Self.rowRange.upperBound)
        self.cols = min(max(cols, Self.columnRange.lowerBound), Self.columnRange.upperBound)
        self.headerRow = headerRow
        var filled = Array(cells.prefix(self.rows * self.cols))
        while filled.count < self.rows * self.cols { filled.append("") }
        self.cells = filled
        owlCellIDs = (0..<(self.rows * self.cols)).map { _ in UUID().uuidString }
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
                if let id = cellID(row: row, col: col) {
                    table.owlCellIDs[row * table.cols + col] = id
                }
            }
        }
        table.owlRowWeights = Array(rowShares.prefix(table.rows))
        table.owlColWeights = Array(colShares.prefix(table.cols))
        table.syncGeometry()
        return table
    }

    mutating func insertRow(at row: Int) {
        guard rows < Self.rowRange.upperBound else { return }
        let at = min(max(row, 0), rows)
        cells.insert(contentsOf: Array(repeating: "", count: cols), at: at * cols)
        if owlCellIDs.count == rows * cols {
            owlCellIDs.insert(contentsOf: (0..<cols).map { _ in UUID().uuidString }, at: at * cols)
        }
        if owlRowWeights.count == rows { owlRowWeights.insert(1 / Double(rows + 1), at: at) }
        rows += 1
        syncGeometry()
    }

    mutating func deleteRow(at row: Int) {
        guard rows > Self.rowRange.lowerBound, (0..<rows).contains(row) else { return }
        cells.removeSubrange(row * cols..<(row + 1) * cols)
        if owlCellIDs.count == rows * cols {
            owlCellIDs.removeSubrange(row * cols..<(row + 1) * cols)
        }
        if owlRowWeights.count == rows { owlRowWeights.remove(at: row) }
        rows -= 1
        syncGeometry()
    }

    mutating func insertColumn(at col: Int) {
        guard cols < Self.columnRange.upperBound else { return }
        let at = min(max(col, 0), cols)
        for row in (0..<rows).reversed() { cells.insert("", at: row * cols + at) }
        if owlCellIDs.count == rows * cols {
            for row in (0..<rows).reversed() {
                owlCellIDs.insert(UUID().uuidString, at: row * cols + at)
            }
        }
        if owlColWeights.count == cols { owlColWeights.insert(1 / Double(cols + 1), at: at) }
        cols += 1
        syncGeometry()
    }

    mutating func deleteColumn(at col: Int) {
        guard cols > Self.columnRange.lowerBound, (0..<cols).contains(col) else { return }
        for row in (0..<rows).reversed() { cells.remove(at: row * cols + col) }
        if owlCellIDs.count == rows * cols {
            for row in (0..<rows).reversed() { owlCellIDs.remove(at: row * cols + col) }
        }
        if owlColWeights.count == cols { owlColWeights.remove(at: col) }
        cols -= 1
        syncGeometry()
    }

    /// Every cell's words, for search.
    var typedText: String {
        cells.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

