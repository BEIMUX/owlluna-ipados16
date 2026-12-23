import Foundation

/// 公式编辑器 (D07): a slot tree edited structure by structure —
/// 分数/根式/指数/下标/求和/积分/极限/对数/二项式/括号/方括号/行列式/
/// 矩阵/符号 — with slot-by-slot navigation, next-empty-slot, backspace
/// that clears a slot before dismantling its structure, empty slots
/// shown as faint frames in the editor but never in the finished
/// formula, a linearised form for search, an accessibility reading,
/// and reopening an existing $...$ to edit it slot by slot.
indirect enum OwlFormulaNode: Equatable, Sendable {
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

    var isEffectivelyEmpty: Bool {
        linearised.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

    /// Replaces the slot at `path` with a new nested structure (preserving surrounding tree).
    /// When the targeted slot already holds text, it seeds the replacement's first slot.
    func replacingSlot(at path: [Int], with template: OwlFormulaNode) -> OwlFormulaNode {
        var seeded = template
        if let value = slot(at: path), !value.isEmpty, let first = seeded.slotPaths.first {
            seeded.setSlot(at: first, to: value)
        }
        return replacingNode(at: path, with: seeded)
    }

    private func replacingNode(at path: [Int], with replacement: OwlFormulaNode) -> OwlFormulaNode {
        guard let head = path.first else { return replacement }
        let rest = Array(path.dropFirst())
        switch self {
        case .frac(let a, let b):
            return head == 0 ? .frac(a.replacingNode(at: rest, with: replacement), b)
                             : .frac(a, b.replacingNode(at: rest, with: replacement))
        case .sup(let a, let b):
            return head == 0 ? .sup(a.replacingNode(at: rest, with: replacement), b)
                             : .sup(a, b.replacingNode(at: rest, with: replacement))
        case .sub(let a, let b):
            return head == 0 ? .sub(a.replacingNode(at: rest, with: replacement), b)
                             : .sub(a, b.replacingNode(at: rest, with: replacement))
        case .limit(let a, let b):
            return head == 0 ? .limit(a.replacingNode(at: rest, with: replacement), b)
                             : .limit(a, b.replacingNode(at: rest, with: replacement))
        case .log(let a, let b):
            return head == 0 ? .log(a.replacingNode(at: rest, with: replacement), b)
                             : .log(a, b.replacingNode(at: rest, with: replacement))
        case .binom(let a, let b):
            return head == 0 ? .binom(a.replacingNode(at: rest, with: replacement), b)
                             : .binom(a, b.replacingNode(at: rest, with: replacement))
        case .sqrt(let body):
            return .sqrt(body.replacingNode(at: rest, with: replacement))
        case .bracket(let open, let close, let body):
            return .bracket(open, close, body.replacingNode(at: rest, with: replacement))
        case .sum(let a, let b, let c):
            if head == 0 { return .sum(a.replacingNode(at: rest, with: replacement), b, c) }
            if head == 1 { return .sum(a, b.replacingNode(at: rest, with: replacement), c) }
            return .sum(a, b, c.replacingNode(at: rest, with: replacement))
        case .integral(let a, let b, let c):
            if head == 0 { return .integral(a.replacingNode(at: rest, with: replacement), b, c) }
            if head == 1 { return .integral(a, b.replacingNode(at: rest, with: replacement), c) }
            return .integral(a, b, c.replacingNode(at: rest, with: replacement))
        case .matrix(var rows):
            guard rows.indices.contains(head), let column = rest.first,
                  rows[head].indices.contains(column) else { return self }
            rows[head][column] = rows[head][column].replacingNode(at: Array(rest.dropFirst()), with: replacement)
            return .matrix(rows)
        case .slot, .text:
            return replacement
        }
    }

    /// Circular search for the next empty slot strictly after `current`.
    /// Falls back to `current` only if it is the sole empty slot.
    func nextEmptySlotIndex(from current: Int) -> Int? {
        let paths = slotPaths
        guard !paths.isEmpty else { return nil }
        let safeCurrent = min(max(current, 0), paths.count - 1)
        let after = Array(paths.indices.dropFirst(safeCurrent + 1))
        let before = Array(paths.indices.prefix(safeCurrent))
        let order = after + before + [safeCurrent]
        return order.first { (slot(at: paths[$0]) ?? "").isEmpty }
    }

    /// 退格拆结构： backspace first clears the current slot; on an
    /// already-empty slot it recursively dismantles the innermost enclosing
    /// structure while preserving surviving non-empty sibling content.
    func backspaced(at path: [Int]) -> OwlFormulaNode {
        if let value = slot(at: path), !value.isEmpty {
            var copy = self
            copy.setSlot(at: path, to: String(value.dropLast()))
            return copy
        }
        guard let head = path.first else { return .slot("") }
        let rest = Array(path.dropFirst())
        switch self {
        case .frac(let a, let b):
            if !rest.isEmpty {
                return head == 0 ? .frac(a.backspaced(at: rest), b) : .frac(a, b.backspaced(at: rest))
            }
            let sibling = head == 0 ? b : a
            return sibling.isEffectivelyEmpty ? .slot("") : sibling
        case .sup(let a, let b):
            if !rest.isEmpty {
                return head == 0 ? .sup(a.backspaced(at: rest), b) : .sup(a, b.backspaced(at: rest))
            }
            let sibling = head == 0 ? b : a
            return sibling.isEffectivelyEmpty ? .slot("") : sibling
        case .sub(let a, let b):
            if !rest.isEmpty {
                return head == 0 ? .sub(a.backspaced(at: rest), b) : .sub(a, b.backspaced(at: rest))
            }
            let sibling = head == 0 ? b : a
            return sibling.isEffectivelyEmpty ? .slot("") : sibling
        case .limit(let a, let b):
            if !rest.isEmpty {
                return head == 0 ? .limit(a.backspaced(at: rest), b) : .limit(a, b.backspaced(at: rest))
            }
            let sibling = head == 0 ? b : a
            return sibling.isEffectivelyEmpty ? .slot("") : sibling
        case .log(let a, let b):
            if !rest.isEmpty {
                return head == 0 ? .log(a.backspaced(at: rest), b) : .log(a, b.backspaced(at: rest))
            }
            let sibling = head == 0 ? b : a
            return sibling.isEffectivelyEmpty ? .slot("") : sibling
        case .binom(let a, let b):
            if !rest.isEmpty {
                return head == 0 ? .binom(a.backspaced(at: rest), b) : .binom(a, b.backspaced(at: rest))
            }
            let sibling = head == 0 ? b : a
            return sibling.isEffectivelyEmpty ? .slot("") : sibling
        case .sqrt(let body):
            if !rest.isEmpty { return .sqrt(body.backspaced(at: rest)) }
            return body.isEffectivelyEmpty ? .slot("") : body
        case .bracket(let open, let close, let body):
            if !rest.isEmpty { return .bracket(open, close, body.backspaced(at: rest)) }
            return body.isEffectivelyEmpty ? .slot("") : body
        case .sum(let a, let b, let c):
            if !rest.isEmpty {
                if head == 0 { return .sum(a.backspaced(at: rest), b, c) }
                if head == 1 { return .sum(a, b.backspaced(at: rest), c) }
                return .sum(a, b, c.backspaced(at: rest))
            }
            let candidates = [c, a, b].filter { !$0.isEffectivelyEmpty }
            return candidates.first ?? .slot("")
        case .integral(let a, let b, let c):
            if !rest.isEmpty {
                if head == 0 { return .integral(a.backspaced(at: rest), b, c) }
                if head == 1 { return .integral(a, b.backspaced(at: rest), c) }
                return .integral(a, b, c.backspaced(at: rest))
            }
            let candidates = [c, a, b].filter { !$0.isEffectivelyEmpty }
            return candidates.first ?? .slot("")
        case .matrix(var rows):
            guard rows.indices.contains(head), let column = rest.first,
                  rows[head].indices.contains(column) else { return self }
            let deeper = Array(rest.dropFirst())
            if !deeper.isEmpty {
                rows[head][column] = rows[head][column].backspaced(at: deeper)
                return .matrix(rows)
            }
            let nonEmpty = rows.flatMap { $0 }.filter { !$0.isEffectivelyEmpty }
            if nonEmpty.isEmpty { return .slot("") }
            if nonEmpty.count == 1 { return nonEmpty[0] }
            return self
        case .slot, .text:
            return .slot("")
        }
    }

    /// Parses an existing linearised formula (with or without enclosing `$...$` / `$$...$$`)
    /// back into slots for reopening (D07 重开逐槽编辑）.
    static func parse(_ source: String) -> OwlFormulaNode {
        var cleaned = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("$$"), cleaned.hasSuffix("$$"), cleaned.count >= 4 {
            cleaned = String(cleaned.dropFirst(2).dropLast(2))
        } else if cleaned.hasPrefix("$"), cleaned.hasSuffix("$"), cleaned.count >= 2 {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        var parser = OwlFormulaParser(cleaned)
        return parser.parseAll()
    }
}

private struct OwlFormulaParser {
    private var rest: Substring
    init(_ source: String) {
        rest = Substring(source.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    mutating func parseAll() -> OwlFormulaNode {
        let node = parseTerm()
        let tail = rest.trimmingCharacters(in: .whitespaces)
        if tail.isEmpty { return node }
        if case .slot(let value) = node { return .slot(value + tail) }
        return .slot(node.linearised + tail)
    }

    private mutating func group() -> OwlFormulaNode {
        skipSpaces()
        if rest.first == "{" {
            rest = rest.dropFirst()
            let content = readBalanced(open: "{", close: "}")
            var sub = OwlFormulaParser(content)
            return sub.parseAll()
        }
        // Single-character script fallback (e.g. x^2 or a_i)
        if let ch = rest.first, !"{}^_\\".contains(ch) {
            rest = rest.dropFirst()
            return .slot(String(ch))
        }
        return .slot("")
    }

    private mutating func readBalanced(open: Character, close: Character) -> String {
        var depth = 1
        var out = ""
        while let ch = rest.first {
            rest = rest.dropFirst()
            if open == close {
                if ch == close { return out }
                out.append(ch)
            } else {
                if ch == open { depth += 1; out.append(ch) }
                else if ch == close {
                    depth -= 1
                    if depth == 0 { return out }
                    out.append(ch)
                } else {
                    out.append(ch)
                }
            }
        }
        return out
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
            rest = rest.dropFirst(4)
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
                row.components(separatedBy: "&").map { cell -> OwlFormulaNode in
                    let trimmed = cell.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? .slot("") : OwlFormulaNode.parse(trimmed)
                }
            }
            return postfix(.matrix(rows))
        }
        for (openCh, closeCh, openStr, closeStr) in [
            (Character("("), Character(")"), "(", ")"),
            (Character("["), Character("]"), "[", "]"),
            (Character("|"), Character("|"), "|", "|"),
        ] where rest.first == openCh {
            // Only treat as bracket structure if a matching closing delimiter exists.
            let afterOpen = rest.dropFirst()
            if afterOpen.contains(closeCh) {
                rest = afterOpen
                let inner = readBalanced(open: openCh, close: closeCh)
                var sub = OwlFormulaParser(inner)
                return postfix(.bracket(openStr, closeStr, sub.parseAll()))
            }
        }
        var value = ""
        while let character = rest.first, !"{}^_\\".contains(character) {
            value.append(character)
            rest = rest.dropFirst()
        }
        return postfix(.slot(value.trimmingCharacters(in: .whitespaces)))
    }

    private mutating func postfix(_ base: OwlFormulaNode) -> OwlFormulaNode {
        var current = base
        while true {
            skipSpaces()
            if rest.first == "^" {
                rest = rest.dropFirst()
                current = .sup(current, group())
            } else if rest.first == "_" {
                rest = rest.dropFirst()
                current = .sub(current, group())
            } else {
                break
            }
        }
        return current
    }
}
