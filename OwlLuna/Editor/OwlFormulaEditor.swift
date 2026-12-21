import SwiftUI

/// 公式编辑器 (D07): a slot tree edited structure by structure —
/// 分数/根式/指数/下标/求和/积分/极限/对数/二项式/括号/方括号/行列式/
/// 矩阵/符号 — with slot-by-slot navigation, next-empty-slot, backspace
/// that clears a slot before dismantling its structure, empty slots
/// shown as faint frames in the editor but never in the finished
/// formula, a linearised form for search, an accessibility reading,
/// and reopening an existing $...$ to edit it slot by slot.
indirect enum OwlFormulaNode: Equatable {
    case slot(String)
    case text(String)
    case frac(OwlFormulaNode, OwlFormulaNode)
    case sqrt(OwlFormulaNode)
    case sup(OwlFormulaNode, OwlFormulaNode)
    case sub(OwlFormulaNode, OwlFormulaNode)
    case sum(OwlFormulaNode, OwlFormulaNode, OwlFormulaNode)   // lower, upper, body
    case integral(OwlFormulaNode, OwlFormulaNode, OwlFormulaNode)
    case limit(OwlFormulaNode, OwlFormulaNode)                 // variable→value, body
    case log(OwlFormulaNode, OwlFormulaNode)                   // base, body
    case binom(OwlFormulaNode, OwlFormulaNode)
    case bracket(String, String, OwlFormulaNode)
    case matrix([[OwlFormulaNode]])

    /// The finished formula: empty slots contribute nothing, so no
    /// placeholder frame reaches the page or the export (D07).
    var linearised: String {
        switch self {
        case .slot(let value), .text(let value): return value
        case .frac(let top, let bottom):
            return "\\frac{\(top.linearised)}{\(bottom.linearised)}"
        case .sqrt(let body): return "\\sqrt{\(body.linearised)}"
        case .sup(let base, let exponent):
            return "\(base.linearised)^{\(exponent.linearised)}"
        case .sub(let base, let index):
            return "\(base.linearised)_{\(index.linearised)}"
        case .sum(let lower, let upper, let body):
            return "\\sum_{\(lower.linearised)}^{\(upper.linearised)} \(body.linearised)"
        case .integral(let lower, let upper, let body):
            return "\\int_{\(lower.linearised)}^{\(upper.linearised)} \(body.linearised)"
        case .limit(let variable, let body):
            return "\\lim_{\(variable.linearised)} \(body.linearised)"
        case .log(let base, let body):
            return base.linearised.isEmpty ? "\\log \(body.linearised)"
                : "\\log_{\(base.linearised)} \(body.linearised)"
        case .binom(let top, let bottom):
            return "\\binom{\(top.linearised)}{\(bottom.linearised)}"
        case .bracket(let open, let close, let body):
            return "\(open)\(body.linearised)\(close)"
        case .matrix(let rows):
            let body = rows.map { $0.map(\.linearised).joined(separator: " & ") }
                .joined(separator: " \\\\ ")
            return "\\begin{pmatrix} \(body) \\end{pmatrix}"
        }
    }

    /// 无障碍朗读名： how the formula reads aloud.
    var spokenName: String {
        switch self {
        case .slot(let value), .text(let value): return value.isEmpty ? "空槽" : value
        case .frac(let top, let bottom): return "\(top.spokenName) 分之 \(bottom.spokenName)"
        case .sqrt(let body): return "根号 \(body.spokenName)"
        case .sup(let base, let exponent): return "\(base.spokenName) 的 \(exponent.spokenName) 次方"
        case .sub(let base, let index): return "\(base.spokenName) 下标 \(index.spokenName)"
        case .sum(let lower, let upper, let body):
            return "求和，下限 \(lower.spokenName)，上限 \(upper.spokenName)，\(body.spokenName)"
        case .integral(let lower, let upper, let body):
            return "积分，下限 \(lower.spokenName)，上限 \(upper.spokenName)，\(body.spokenName)"
        case .limit(let variable, let body): return "极限，\(variable.spokenName)，\(body.spokenName)"
        case .log(let base, let body):
            return base.linearised.isEmpty ? "对数 \(body.spokenName)"
                : "以 \(base.spokenName) 为底的对数 \(body.spokenName)"
        case .binom(let top, let bottom): return "\(top.spokenName) 选 \(bottom.spokenName)"
        case .bracket(_, _, let body): return body.spokenName
        case .matrix(let rows):
            return "矩阵，" + rows.map { $0.map(\.spokenName).joined(separator: "，") }
                .joined(separator: "；")
        }
    }

    /// Every slot path in reading order; a path is child indices.
    var slotPaths: [[Int]] {
        switch self {
        case .slot: return [[]]
        case .text: return []
        case .frac(let a, let b), .sup(let a, let b), .sub(let a, let b),
             .limit(let a, let b), .log(let a, let b), .binom(let a, let b):
            return a.slotPaths.map { [0] + $0 } + b.slotPaths.map { [1] + $0 }
        case .sqrt(let body), .bracket(_, _, let body):
            return body.slotPaths.map { [0] + $0 }
        case .sum(let a, let b, let c), .integral(let a, let b, let c):
            return a.slotPaths.map { [0] + $0 } + b.slotPaths.map { [1] + $0 }
                + c.slotPaths.map { [2] + $0 }
        case .matrix(let rows):
            return rows.enumerated().flatMap { row, cells in
                cells.enumerated().flatMap { column, cell in
                    cell.slotPaths.map { [row, column] + $0 }
                }
            }
        }
    }

    func slot(at path: [Int]) -> String? {
        guard let head = path.first else {
            if case .slot(let value) = self { return value }
            return nil
        }
        let rest = Array(path.dropFirst())
        switch self {
        case .frac(let a, let b), .sup(let a, let b), .sub(let a, let b),
             .limit(let a, let b), .log(let a, let b), .binom(let a, let b):
            return (head == 0 ? a : b).slot(at: rest)
        case .sqrt(let body), .bracket(_, _, let body):
            return body.slot(at: rest)
        case .sum(let a, let b, let c), .integral(let a, let b, let c):
            return [a, b, c][min(max(head, 0), 2)].slot(at: rest)
        case .matrix(let rows):
            guard rows.indices.contains(head), let column = rest.first,
                  rows[head].indices.contains(column) else { return nil }
            return rows[head][column].slot(at: Array(rest.dropFirst()))
        case .slot, .text:
            return nil
        }
    }

    mutating func setSlot(at path: [Int], to value: String) {
        guard let head = path.first else {
            if case .slot = self { self = .slot(value) }
            return
        }
        let rest = Array(path.dropFirst())
        switch self {
        case .frac(var a, var b):
            if head == 0 { a.setSlot(at: rest, to: value) } else { b.setSlot(at: rest, to: value) }
            self = .frac(a, b)
        case .sup(var a, var b):
            if head == 0 { a.setSlot(at: rest, to: value) } else { b.setSlot(at: rest, to: value) }
            self = .sup(a, b)
        case .sub(var a, var b):
            if head == 0 { a.setSlot(at: rest, to: value) } else { b.setSlot(at: rest, to: value) }
            self = .sub(a, b)
        case .limit(var a, var b):
            if head == 0 { a.setSlot(at: rest, to: value) } else { b.setSlot(at: rest, to: value) }
            self = .limit(a, b)
        case .log(var a, var b):
            if head == 0 { a.setSlot(at: rest, to: value) } else { b.setSlot(at: rest, to: value) }
            self = .log(a, b)
        case .binom(var a, var b):
            if head == 0 { a.setSlot(at: rest, to: value) } else { b.setSlot(at: rest, to: value) }
            self = .binom(a, b)
        case .sqrt(var body):
            body.setSlot(at: rest, to: value); self = .sqrt(body)
        case .bracket(let open, let close, var body):
            body.setSlot(at: rest, to: value); self = .bracket(open, close, body)
        case .sum(var a, var b, var c):
            if head == 0 { a.setSlot(at: rest, to: value) }
            else if head == 1 { b.setSlot(at: rest, to: value) }
            else { c.setSlot(at: rest, to: value) }
            self = .sum(a, b, c)
        case .integral(var a, var b, var c):
            if head == 0 { a.setSlot(at: rest, to: value) }
            else if head == 1 { b.setSlot(at: rest, to: value) }
            else { c.setSlot(at: rest, to: value) }
            self = .integral(a, b, c)
        case .matrix(var rows):
            if rows.indices.contains(head), let column = rest.first,
               rows[head].indices.contains(column) {
                rows[head][column].setSlot(at: Array(rest.dropFirst()), to: value)
                self = .matrix(rows)
            }
        case .slot, .text:
            break
        }
    }

    /// 退格拆结构： backspace first clears the current slot; on an
    /// already-empty slot it dismantles the enclosing structure back to
    /// its first child. Returns the node after the backspace.
    func backspaced(at path: [Int]) -> OwlFormulaNode {
        if let value = slot(at: path), !value.isEmpty {
            var copy = self
            copy.setSlot(at: path, to: String(value.dropLast()))
            return copy
        }
        // Empty slot: unwrap one level around it.
        guard let head = path.first else { return .slot("") }
        switch self {
        case .frac(let a, let b), .sup(let a, let b), .sub(let a, let b),
             .limit(let a, let b), .log(let a, let b), .binom(let a, let b):
            let kept = head == 0 ? a : b
            return kept.slot(at: Array(path.dropFirst())) != nil || path.count == 1 ? kept : self
        case .sqrt(let body), .bracket(_, _, let body):
            return body
        case .sum(let a, let b, let c), .integral(let a, let b, let c):
            return [a, b, c][min(max(head, 0), 2)]
        case .matrix, .slot, .text:
            return self
        }
    }

    /// Parses an existing linearised formula back into slots for
    /// reopening (D07 重开逐槽编辑）. Handles the structures this editor
    /// writes; anything else lands in one slot verbatim.
    static func parse(_ source: String) -> OwlFormulaNode {
        var parser = OwlFormulaParser(source)
        return parser.parseAll()
    }
}

private struct OwlFormulaParser {
    private var rest: Substring
    init(_ source: String) {
        rest = Substring(source.trimmingCharacters(in: .whitespaces))
    }

    mutating func parseAll() -> OwlFormulaNode {
        let node = parseTerm()
        let tail = rest.trimmingCharacters(in: .whitespaces)
        if tail.isEmpty { return node }
        // Trailing plain text joins as its own slot content.
        if case .slot(let value) = node { return .slot(value + tail) }
        return .slot(node.linearised + tail)
    }

    private mutating func group() -> OwlFormulaNode {
        skipSpaces()
        guard rest.first == "{" else { return .slot("") }
        rest = rest.dropFirst()
        let node = parseTerm()
        skipSpaces()
        if rest.first == "}" { rest = rest.dropFirst() }
        return node
    }

    private mutating func skipSpaces() {
        while rest.first == " " { rest = rest.dropFirst() }
    }

    mutating func parseTerm() -> OwlFormulaNode {
        skipSpaces()
        for (command, make) in [
            ("\\frac", { (a: OwlFormulaNode, b: OwlFormulaNode) in OwlFormulaNode.frac(a, b) }),
            ("\\binom", { OwlFormulaNode.binom($0, $1) }),
        ] where rest.hasPrefix(command) {
            rest = rest.dropFirst(command.count)
            let a = group(), b = group()
            return postfix(make(a, b))
        }
        if rest.hasPrefix("\\sqrt") {
            rest = rest.dropFirst(5)
            return postfix(.sqrt(group()))
        }
        if rest.hasPrefix("\\sum") || rest.hasPrefix("\\int") {
            let isSum = rest.hasPrefix("\\sum")
            rest = rest.dropFirst(isSum ? 4 : 4)
            var lower: OwlFormulaNode = .slot(""), upper: OwlFormulaNode = .slot("")
            if rest.first == "_" { rest = rest.dropFirst(); lower = group() }
            if rest.first == "^" { rest = rest.dropFirst(); upper = group() }
            let body = parseTerm()
            return isSum ? .sum(lower, upper, body) : .integral(lower, upper, body)
        }
        if rest.hasPrefix("\\lim") {
            rest = rest.dropFirst(4)
            var variable: OwlFormulaNode = .slot("")
            if rest.first == "_" { rest = rest.dropFirst(); variable = group() }
            return .limit(variable, parseTerm())
        }
        if rest.hasPrefix("\\log") {
            rest = rest.dropFirst(4)
            var base: OwlFormulaNode = .slot("")
            if rest.first == "_" { rest = rest.dropFirst(); base = group() }
            return .log(base, parseTerm())
        }
        if rest.hasPrefix("\\begin{pmatrix}") {
            rest = rest.dropFirst("\\begin{pmatrix}".count)
            let end = rest.range(of: "\\end{pmatrix}")?.lowerBound ?? rest.endIndex
            let body = String(rest[..<end])
            rest = rest[end...].dropFirst("\\end{pmatrix}".count)
            let rows = body.components(separatedBy: "\\\\").map { row in
                row.components(separatedBy: "&").map {
                    OwlFormulaNode.slot($0.trimmingCharacters(in: .whitespaces))
                }
            }
            return .matrix(rows)
        }
        // Plain run up to a structure marker or group end.
        var value = ""
        while let character = rest.first, !"{}^_\\".contains(character) {
            value.append(character)
            rest = rest.dropFirst()
        }
        return postfix(.slot(value.trimmingCharacters(in: .whitespaces)))
    }

    private mutating func postfix(_ base: OwlFormulaNode) -> OwlFormulaNode {
        skipSpaces()
        if rest.first == "^" {
            rest = rest.dropFirst()
            return .sup(base, group())
        }
        if rest.first == "_" {
            rest = rest.dropFirst()
            return .sub(base, group())
        }
        return base
    }
}

/// The editor panel: structure buttons, slot fields in reading order,
/// next-empty-slot, backspace, and the finished linearised preview.
struct OwlFormulaEditor: View {
    @State private var root: OwlFormulaNode
    @State private var current: Int = 0
    var finish: (String) -> Void
    var cancel: () -> Void

    init(existing: String? = nil, finish: @escaping (String) -> Void,
         cancel: @escaping () -> Void) {
        _root = State(initialValue: existing.map(OwlFormulaNode.parse) ?? .slot(""))
        self.finish = finish
        self.cancel = cancel
    }

    private var paths: [[Int]] { root.slotPaths }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack {
                Text("公式").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                Spacer()
                Button("取消", role: .cancel) { cancel() }
                    .frame(minHeight: 36)
                Button("插入") { finish("$" + root.linearised + "$") }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 36)
                    .accessibilityIdentifier("editor.formula.insert")
            }
            structureButtons
            slotFields
            HStack(spacing: Space.x2) {
                Button { move(-1) } label: { Label("上一槽", systemImage: "chevron.left") }
                Button { move(1) } label: { Label("下一槽", systemImage: "chevron.right") }
                Button { nextEmpty() } label: { Label("下一空槽", systemImage: "square.dashed") }
                    .accessibilityIdentifier("editor.formula.nextEmpty")
                Button { backspace() } label: { Label("退格", systemImage: "delete.left") }
                    .accessibilityIdentifier("editor.formula.backspace")
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .buttonStyle(.plain)
            .foregroundStyle(Color.ink)
            symbolRow
            Text(root.linearised.isEmpty ? "（空公式）" : root.linearised)
                .font(.footnote.monospaced())
                .foregroundStyle(Color.textSecondary)
                .accessibilityLabel(Text(root.spokenName))
                .accessibilityIdentifier("editor.formula.preview")
        }
        .padding(Space.x3)
        .frame(width: 380)
        .background(Color.board)
    }

    private var structureButtons: some View {
        let structures: [(String, String, OwlFormulaNode)] = [
            ("分数", "divide", .frac(.slot(""), .slot(""))),
            ("根式", "x.squareroot", .sqrt(.slot(""))),
            ("指数", "textformat.superscript", .sup(.slot(""), .slot(""))),
            ("下标", "textformat.subscript", .sub(.slot(""), .slot(""))),
            ("求和", "sum", .sum(.slot(""), .slot(""), .slot(""))),
            ("积分", "function", .integral(.slot(""), .slot(""), .slot(""))),
            ("极限", "arrow.right.to.line", .limit(.slot("x \\to 0"), .slot(""))),
            ("对数", "log", .log(.slot(""), .slot(""))),
            ("二项式", "parentheses", .binom(.slot(""), .slot(""))),
            ("括号", "parentheses", .bracket("(", ")", .slot(""))),
            ("方括号", "brackets", .bracket("[", "]", .slot(""))),
            ("行列式", "tablecells", .bracket("|", "|", .slot(""))),
            ("矩阵", "grid", .matrix([[.slot(""), .slot("")], [.slot(""), .slot("")]])),
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: Space.x2)],
                         alignment: .leading, spacing: Space.x2) {
            ForEach(structures, id: \.0) { name, symbol, node in
                Button {
                    // The current slot becomes the structure's first slot
                    // when it already holds something.
                    if let path = paths.indices.contains(current) ? paths[current] : nil,
                       let value = root.slot(at: path), !value.isEmpty {
                        var seeded = node
                        if let first = seeded.slotPaths.first {
                            seeded.setSlot(at: first, to: value)
                        }
                        root = seeded
                    } else {
                        root = node
                    }
                    current = 0
                    nextEmpty()
                } label: {
                    Label(name, systemImage: symbol)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(Color.well, in: RoundedRectangle.plate)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.ink)
                .font(.subheadline)
                .accessibilityIdentifier("editor.formula.structure.\(name)")
            }
        }
    }

    private var slotFields: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            ForEach(Array(paths.enumerated()), id: \.offset) { index, path in
                HStack(spacing: Space.x2) {
                    Text("槽 \(index + 1)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(index == current ? Color.accentColor : Color.textSecondary)
                        .frame(width: 44, alignment: .leading)
                    TextField("空槽", text: Binding(
                        get: { root.slot(at: path) ?? "" },
                        set: { root.setSlot(at: path, to: $0) }
                    ))
                    .font(.subheadline.monospaced())
                    .frame(height: 36)
                    .padding(.horizontal, Space.x1)
                    .background(Color.well, in: RoundedRectangle.plate)
                    .overlay {
                        // Empty slots: faint frame here, nothing in the
                        // finished formula.
                        if (root.slot(at: path) ?? "").isEmpty {
                            RoundedRectangle.plate
                                .strokeBorder(Color.hairline, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        } else if index == current {
                            RoundedRectangle.plate.strokeBorder(Color.accentColor, lineWidth: 1.5)
                        }
                    }
                    .onTapGesture { current = index }
                    .accessibilityIdentifier("editor.formula.slot.\(index)")
                }
            }
        }
    }

    private var symbolRow: some View {
        let symbols = ["\\alpha", "\\beta", "\\pi", "\\theta", "\\infty", "\\leq",
                       "\\geq", "\\neq", "\\times", "\\cdot", "\\pm", "\\Delta"]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.x1) {
                ForEach(symbols, id: \.self) { symbol in
                    Button {
                        guard paths.indices.contains(current) else { return }
                        let path = paths[current]
                        root.setSlot(at: path, to: (root.slot(at: path) ?? "") + symbol)
                    } label: {
                        Text(symbol.replacingOccurrences(of: "\\", with: ""))
                            .font(.caption.monospaced())
                            .frame(minWidth: 44, minHeight: 32)
                            .background(Color.well, in: RoundedRectangle.plate)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.ink)
                    .accessibilityLabel(Text("符号 \(symbol)"))
                }
            }
        }
    }

    private func move(_ step: Int) {
        guard !paths.isEmpty else { return }
        current = min(max(current + step, 0), paths.count - 1)
    }

    private func nextEmpty() {
        guard !paths.isEmpty else { return }
        let order = Array(paths.indices.dropFirst(current)) + Array(paths.indices.prefix(current + 1))
        if let found = order.first(where: { (root.slot(at: paths[$0]) ?? "").isEmpty }) {
            current = found
        }
    }

    private func backspace() {
        guard paths.indices.contains(current) else { return }
        root = root.backspaced(at: paths[current])
        current = min(current, max(root.slotPaths.count - 1, 0))
    }
}
