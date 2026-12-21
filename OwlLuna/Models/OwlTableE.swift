import Foundation
import CoreGraphics

/// E03 table geometry and numbers: per-row heights and per-column widths as
/// weights (so dragging a separator survives the table being resized), a
/// stable ID per cell (so a chart bound to cells can tell "the same cell,
/// new value" from "the cell is gone"), and number reading that reports
/// empty/illegal cells instead of silently dropping them.
extension OwlTable {
    /// Row heights as shares of the table height; empty means even rows.
    /// Stored beside the cells in the item's raw keys (see PageItem).
    var rowWeights: [Double] {
        get { owlRowWeights }
        set { owlRowWeights = newValue }
    }
    var colWeights: [Double] {
        get { owlColWeights }
        set { owlColWeights = newValue }
    }
    /// Stable per-cell IDs, row by row, always `rows * cols` of them.
    var cellIDs: [String] {
        get { owlCellIDs }
        set { owlCellIDs = newValue }
    }

    /// Weights normalised to shares, padded/truncated to `count`.
    static func shares(_ weights: [Double], count: Int) -> [Double] {
        var list = (0..<count).map { index in
            index < weights.count && weights[index].isFinite && weights[index] > 0 ? weights[index] : 1
        }
        let total = list.reduce(0, +)
        guard total > 0 else { return Array(repeating: 1 / Double(max(count, 1)), count: count) }
        for index in list.indices { list[index] /= total }
        return list
    }

    var rowShares: [Double] { Self.shares(rowWeights, count: rows) }
    var colShares: [Double] { Self.shares(colWeights, count: cols) }

    /// Cumulative edges (0...1) of rows/columns, for drawing and hit tests.
    var rowEdges: [Double] { Self.edges(rowShares) }
    var colEdges: [Double] { Self.edges(colShares) }

    static func edges(_ shares: [Double]) -> [Double] {
        var result = [0.0]
        for share in shares { result.append(result[result.count - 1] + share) }
        if let last = result.last, last > 0 {
            result = result.map { $0 / last }
        }
        return result
    }

    /// The cell's rect inside a table box of `size` (origin top-left).
    func cellRect(row: Int, col: Int, in size: CGSize) -> CGRect {
        let r = rowEdges, c = colEdges
        guard r.indices.contains(row + 1), c.indices.contains(col + 1) else { return .zero }
        return CGRect(x: c[col] * size.width, y: r[row] * size.height,
                      width: (c[col + 1] - c[col]) * size.width,
                      height: (r[row + 1] - r[row]) * size.height)
    }

    /// Which cell a normalised point (0...1 across the table) falls in.
    func cellAt(normalised point: CGPoint) -> (row: Int, col: Int) {
        func index(_ edges: [Double], _ value: Double) -> Int {
            for i in 0..<(edges.count - 1) where value < edges[i + 1] { return i }
            return max(edges.count - 2, 0)
        }
        return (index(rowEdges, Double(point.y)), index(colEdges, Double(point.x)))
    }

    /// Drag separator `index` (between row/col index-1 and index) to a
    /// normalised position, keeping both neighbours at least `minimum`.
    mutating func dragRowSeparator(_ index: Int, to fraction: Double, minimum: Double = 0.04) {
        rowWeights = Self.dragged(rowShares, separator: index, to: fraction, minimum: minimum)
    }
    mutating func dragColSeparator(_ index: Int, to fraction: Double, minimum: Double = 0.05) {
        colWeights = Self.dragged(colShares, separator: index, to: fraction, minimum: minimum)
    }

    static func dragged(_ shares: [Double], separator: Int, to fraction: Double,
                        minimum: Double) -> [Double] {
        guard separator >= 1, separator < shares.count else { return shares }
        var edges = edges(shares)
        let low = edges[separator - 1] + minimum
        let high = edges[separator + 1] - minimum
        guard high > low else { return shares }
        edges[separator] = min(max(fraction, low), high)
        return (0..<shares.count).map { edges[$0 + 1] - edges[$0] }
    }

    /// Keep weights and cell IDs in step with a row/column change: inserted
    /// rows/cols get even shares and fresh IDs, deleted ones drop theirs.
    mutating func syncGeometry() {
        if rowWeights.count != rows {
            rowWeights = Self.shares(rowWeights, count: rows)
        }
        if colWeights.count != cols {
            colWeights = Self.shares(colWeights, count: cols)
        }
        if cellIDs.count != rows * cols {
            var ids = Array(cellIDs.prefix(rows * cols))
            while ids.count < rows * cols { ids.append(UUID().uuidString) }
            cellIDs = ids
        }
    }

    func cellID(row: Int, col: Int) -> String? {
        guard (0..<rows).contains(row), (0..<cols).contains(col) else { return nil }
        let ids = cellIDs
        guard ids.count == rows * cols else { return nil }
        return ids[row * cols + col]
    }

    func position(ofCellID id: String) -> (row: Int, col: Int)? {
        guard let index = cellIDs.firstIndex(of: id), cols > 0 else { return nil }
        return (index / cols, index % cols)
    }

    /// Non-empty cells a row/column deletion would take with it (E03 preview).
    func deletionImpact(row: Int) -> [String] {
        (0..<cols).map { cell(row: row, col: $0) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    func deletionImpact(col: Int) -> [String] {
        (0..<rows).map { cell(row: $0, col: col) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

/// Reading numbers out of cells/text the way the spec asks: empty and
/// illegal entries are reported and excluded, never silently read as 0,
/// and a comma decimal separator ("1,5") parses as one number.
enum OwlNumberReading {
    struct Result: Sendable {
        var values: [Double] = []
        var labels: [String] = []
        var emptyCount = 0
        var illegal: [String] = []
        /// Cell IDs the values came from, when read from a table.
        var cellIDs: [String] = []

        var report: String {
            var parts: [String] = []
            if emptyCount > 0 { parts.append("\(emptyCount) 个空格已排除") }
            if !illegal.isEmpty {
                parts.append("\(illegal.count) 个不是数字已排除（\(illegal.prefix(4).joined(separator: "、"))）")
            }
            return parts.joined(separator: "；")
        }
    }

    /// One cell's number, or nil when it is not one. Accepts a leading
    /// label ("一月 12"), %, thousands separators and comma decimals.
    static func parse(_ text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.hasSuffix("%") { cleaned = String(cleaned.dropLast()) }
        // Keep the last number-like run, so "一月 12" reads 12.
        let allowed = CharacterSet(charactersIn: "0123456789.,+-")
        let runs = cleaned.components(separatedBy: allowed.inverted)
            .filter { $0.contains(where: \.isNumber) }
        guard let run = runs.last else { return nil }
        var token = run
        if token.contains(",") {
            if token.contains(".") {
                // 1,234.5 — comma is a thousands separator.
                token = token.replacingOccurrences(of: ",", with: "")
            } else {
                let parts = token.split(separator: ",")
                if parts.count == 2, parts[1].count != 3 || parts[0].count > 1 {
                    token = token.replacingOccurrences(of: ",", with: ".") // 1,5
                } else {
                    token = token.replacingOccurrences(of: ",", with: "") // 1,234
                }
            }
        }
        return Double(token)
    }

    static func isEmpty(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A table's numbers row by row (header row skipped when it is one),
    /// with the label from the cell to the left when there is one.
    static func read(table: OwlTable) -> Result {
        var result = Result()
        let firstRow = table.headerRow && table.rows > 1 ? 1 : 0
        for row in firstRow..<table.rows {
            for col in 0..<table.cols {
                let text = table.cell(row: row, col: col)
                if isEmpty(text) { result.emptyCount += 1; continue }
                guard let value = parse(text) else {
                    // A word in the first column is a label, not an error,
                    // when its row holds a number further right.
                    let rowHasNumber = (0..<table.cols).contains {
                        parse(table.cell(row: row, col: $0)) != nil
                    }
                    if !(col == 0 && rowHasNumber) { result.illegal.append(text) }
                    continue
                }
                result.values.append(value)
                let label = col > 0 ? table.cell(row: row, col: col - 1) : ""
                result.labels.append(parse(label) == nil && !isEmpty(label)
                                     ? label : "第\(result.values.count)项")
                if let id = table.cellID(row: row, col: col) { result.cellIDs.append(id) }
            }
        }
        return result
    }

    /// Numbers in free text, token by token.
    static func read(text: String) -> Result {
        var result = Result()
        for token in text.split(whereSeparator: { $0.isWhitespace || $0 == "、" || $0 == ";" }) {
            let word = String(token)
            if let value = parse(word), word.contains(where: \.isNumber) {
                result.values.append(value)
                result.labels.append("第\(result.values.count)项")
            } else if !word.isEmpty {
                result.illegal.append(word)
            }
        }
        return result
    }

    static func formatted(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int(value)) }
        return String(format: "%.2f", value)
    }
}

/// A chart's saved parameters (E03): kept on the chart object so it can be
/// reopened and restyled, and bound to source cells by stable ID so a
/// changed or deleted source is reported instead of silently redrawn.
struct OwlChartSpec: Sendable, Hashable {
    enum Kind: String, Sendable, CaseIterable {
        case bar, line, pie
        var title: String {
            switch self {
            case .bar: "柱形图"
            case .line: "折线图"
            case .pie: "饼图"
            }
        }
    }

    var kind: Kind = .bar
    var values: [Double] = []
    var labels: [String] = []
    var title = ""
    var axisTitle = ""
    var showLabels = true
    var showValues = true
    var showPercent = true
    /// Palette index into OwlChartArt.palettes.
    var palette = 0
    /// Source table item and the cells the values came from; nil = snapshot.
    var sourceTableID: UUID?
    var sourceCellIDs: [String] = []
    /// Values as they were when the chart was made/last refreshed.
    var snapshot: [Double] = []

    /// Why this chart cannot be drawn, or nil when it can. A pie refuses
    /// negative values and an all-zero set (spec E03), it does not abs them.
    var refusal: String? {
        guard values.count > 1 else { return "作图需要至少两个数字" }
        if kind == .pie {
            if values.contains(where: { $0 < 0 }) {
                return "饼图不能有负数（\(values.filter { $0 < 0 }.map(OwlNumberReading.formatted).joined(separator: "、"))），请改数据或换柱形图"
            }
            if values.allSatisfy({ $0 == 0 }) { return "饼图不能全是 0" }
        }
        return nil
    }

    var percents: [Double] {
        let total = values.reduce(0, +)
        guard total != 0 else { return values.map { _ in 0 } }
        return values.map { $0 / total * 100 }
    }
}

extension PageItem {
    /// The chart parameters on a chart object (an image item), if it is one.
    var owlChart: OwlChartSpec? {
        get {
            guard let object = raw["owlChart"]?.objectValue,
                  let kind = object["kind"]?.stringValue.flatMap(OwlChartSpec.Kind.init(rawValue:))
            else { return nil }
            var spec = OwlChartSpec(kind: kind)
            spec.values = object["values"]?.arrayValue?.compactMap(\.doubleValue) ?? []
            spec.labels = object["labels"]?.arrayValue?.compactMap(\.stringValue) ?? []
            spec.title = object["title"]?.stringValue ?? ""
            spec.axisTitle = object["axis"]?.stringValue ?? ""
            spec.showLabels = object["showLabels"]?.boolValue ?? true
            spec.showValues = object["showValues"]?.boolValue ?? true
            spec.showPercent = object["showPercent"]?.boolValue ?? true
            spec.palette = object["palette"]?.intValue ?? 0
            spec.sourceTableID = object["sourceTable"]?.uuidValue
            spec.sourceCellIDs = object["sourceCells"]?.arrayValue?.compactMap(\.stringValue) ?? []
            spec.snapshot = object["snapshot"]?.arrayValue?.compactMap(\.doubleValue) ?? spec.values
            return spec
        }
        set {
            guard let spec = newValue else { raw["owlChart"] = nil; return }
            raw["owlChart"] = .object([
                "kind": .string(spec.kind.rawValue),
                "values": .array(spec.values.map(JSONValue.number)),
                "labels": .array(spec.labels.map(JSONValue.string)),
                "title": .string(spec.title),
                "axis": .string(spec.axisTitle),
                "showLabels": .bool(spec.showLabels),
                "showValues": .bool(spec.showValues),
                "showPercent": .bool(spec.showPercent),
                "palette": .number(Double(spec.palette)),
                "sourceTable": spec.sourceTableID.map { .string($0.uuidString) } ?? .null,
                "sourceCells": .array(spec.sourceCellIDs.map(JSONValue.string)),
                "snapshot": .array(spec.snapshot.map(JSONValue.number)),
            ])
        }
    }

    /// Set when a bound chart's source cells changed or vanished.
    var owlChartStale: Bool {
        get { raw["owlChartStale"]?.boolValue == true }
        set { raw["owlChartStale"] = newValue ? .bool(true) : nil }
    }

    /// An object bound into a table cell: "tableID|row|col|dx|dy" where
    /// dx/dy are its offset from the cell centre as a share of cell size.
    var owlCellBinding: (tableID: UUID, row: Int, col: Int, dx: Double, dy: Double)? {
        get {
            guard let text = raw["owlCellBind"]?.stringValue else { return nil }
            let parts = text.split(separator: "|")
            guard parts.count == 5, let id = UUID(uuidString: String(parts[0])),
                  let row = Int(parts[1]), let col = Int(parts[2]),
                  let dx = Double(parts[3]), let dy = Double(parts[4]) else { return nil }
            return (id, row, col, dx, dy)
        }
        set {
            raw["owlCellBind"] = newValue.map {
                .string("\($0.tableID.uuidString)|\($0.row)|\($0.col)|\($0.dx)|\($0.dy)")
            }
        }
    }
}
