import SwiftUI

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
                    if paths.indices.contains(current) {
                        let targetPath = paths[current]
                        root = root.replacingSlot(at: targetPath, with: node)
                        let newPaths = root.slotPaths
                        if let firstInserted = newPaths.firstIndex(where: { $0.starts(with: targetPath) }) {
                            current = firstInserted
                        } else {
                            current = min(current, max(newPaths.count - 1, 0))
                        }
                    } else {
                        root = node
                        current = 0
                    }
                    if let empty = root.nextEmptySlotIndex(from: current - 1) {
                        current = empty
                    }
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
        if let found = root.nextEmptySlotIndex(from: current) {
            current = found
        }
    }

    private func backspace() {
        guard paths.indices.contains(current) else { return }
        root = root.backspaced(at: paths[current])
        current = min(current, max(root.slotPaths.count - 1, 0))
    }
}
