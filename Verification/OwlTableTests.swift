import Foundation

@main
struct OwlTableTests {
    static func main() {
        var table = OwlTable(rows: 2, cols: 2, cells: ["a", "b", "c"])
        precondition(table.cells == ["a", "b", "c", ""])
        table.setCell(row: 1, col: 1, "d")
        precondition(table.cell(row: 1, col: 1) == "d")
        precondition(table.cell(row: 9, col: 0) == "")

        // Growing keeps what fits; shrinking drops only what no longer fits.
        let grown = table.resized(rows: 3, cols: 3)
        precondition(grown.cell(row: 0, col: 1) == "b" && grown.cell(row: 1, col: 1) == "d")
        precondition(grown.cells.count == 9)
        let shrunk = grown.resized(rows: 1, cols: 1)
        precondition(shrunk.cells == ["a"])

        table.insertRow(at: 1)
        precondition(table.rows == 3 && table.cell(row: 2, col: 0) == "c")
        table.insertColumn(at: 0)
        precondition(table.cols == 3 && table.cell(row: 0, col: 1) == "a")
        table.deleteColumn(at: 0)
        table.deleteRow(at: 1)
        precondition(table.cells == ["a", "b", "c", "d"])

        // Bounds hold at the edges.
        var big = OwlTable(rows: 99, cols: 99)
        precondition(big.rows == OwlTable.rowRange.upperBound)
        precondition(big.cols == OwlTable.columnRange.upperBound)
        big.insertRow(at: 0)
        precondition(big.rows == OwlTable.rowRange.upperBound)
        var single = OwlTable(rows: 1, cols: 1, cells: [" x "])
        single.deleteRow(at: 0)
        single.deleteColumn(at: 0)
        precondition(single.rows == 1 && single.cols == 1)
        precondition(single.typedText == "x")
        print("Table logic passed.")
    }
}
