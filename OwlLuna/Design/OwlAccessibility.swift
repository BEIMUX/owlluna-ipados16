import SwiftUI

/// J02 无障碍：焦点顺序、中文名/已选/禁用原因、滑条增减与直接输入、
/// 拖动辅助排序、Esc 退临时层（草稿保留）、大字先换行再折叠、
/// 减少动态效果 80 ms 淡入。保持现 UI 风格，只补可用性层。

// MARK: 焦点顺序

/// 焦点顺序：返回、显隐、标签、工具、画布、当前面板（J02）。
enum OwlFocusZone: Int, Sendable, CaseIterable {
    case back, visibility, tabs, tools, canvas, panel
    /// accessibilitySortPriority 越大越先读。
    var sortPriority: Double { Double(100 - rawValue * 10) }
}

extension View {
    func owlFocusZone(_ zone: OwlFocusZone) -> some View {
        accessibilitySortPriority(zone.sortPriority)
    }

    /// 按钮中文名 + 已选状态 + 禁用原因（J02）：禁用时把原因读出来，
    /// 不是只变灰。命令类按钮的中文名从 OwlCommandRouter 注册表取。
    func owlCommandLabel(_ title: String, isSelected: Bool = false,
                         disabledReason: String? = nil) -> some View {
        accessibilityLabel(Text(title))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
            .accessibilityHint(Text(disabledReason ?? ""))
            .disabled(disabledReason != nil)
    }
}

// MARK: 滑条：增减 + 直接输入

/// 滑条支持增减及直接输入（J02）：点数值可键入，超界给出范围；
/// 辅助功能增减步进与拖动同一粒度；松手才提交（J04 属性粒度）。
struct OwlAccessibleSlider: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double = 1
    var unit: String = ""
    var format: (Double) -> String = { String(format: "%.0f", $0) }
    /// 松手/确认输入时回调一次（一条撤销）。
    var onCommit: ((Double) -> Void)?

    @State private var scrub = OwlPropertyScrub<Double>()
    @State private var editingText: String?
    @State private var rangeHint: String?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Slider(value: Binding(
                get: { value },
                set: { newValue in
                    if !scrub.isScrubbing { scrub.begin(value) }
                    scrub.update(newValue)
                    value = newValue
                }
            ), in: range, step: step) { editing in
                if !editing, let commit = scrub.end() { onCommit?(commit.to) }
            }
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(format(value) + unit))
            .accessibilityAdjustableAction { direction in
                let delta = direction == .increment ? step : -step
                let next = min(max(value + delta, range.lowerBound), range.upperBound)
                if next != value {
                    value = next
                    onCommit?(next)
                }
            }
            if let editingText {
                TextField(title, text: Binding(
                    get: { editingText },
                    set: { self.editingText = $0 }
                ))
                .keyboardType(.decimalPad)
                .focused($fieldFocused)
                .frame(width: 72)
                .onSubmit { commitText() }
                .accessibilityLabel(Text("\(title)数值"))
            } else {
                Button(format(value) + unit) {
                    editingText = format(value)
                    rangeHint = nil
                    fieldFocused = true
                }
                .accessibilityLabel(Text("\(title)，当前 \(format(value))\(unit)，点按直接输入"))
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let rangeHint {
                Text(rangeHint).font(.caption).foregroundStyle(.red)
                    .offset(y: 18)
            }
        }
    }

    private func commitText() {
        guard let text = editingText else { return }
        editingText = nil
        guard let parsed = Double(text.replacingOccurrences(of: ",", with: ".")) else {
            rangeHint = "请输入数字"
            return
        }
        guard range.contains(parsed) else {
            rangeHint = "范围 \(format(range.lowerBound))–\(format(range.upperBound))\(unit)"
            return
        }
        rangeHint = nil
        if parsed != value {
            value = parsed
            onCommit?(parsed)
        }
    }
}

// MARK: 拖动辅助排序

extension View {
    /// 拖动排序另提供辅助排序操作（J02）：VoiceOver/键盘用户用
    /// 「上移/下移」完成同样的重排，图层/书签/符号/常用功能共用。
    func owlReorderActions(name: String, canMoveUp: Bool, canMoveDown: Bool,
                           move: @escaping (Int) -> Void) -> some View {
        accessibilityActions {
            if canMoveUp {
                Button("上移\(name)") { move(-1) }
            }
            if canMoveDown {
                Button("下移\(name)") { move(1) }
            }
        }
    }
}

// MARK: Esc 退临时层

/// 外接键盘 Esc 退临时层，编辑草稿保留（J02）：层栈后进先出，
/// 每层可带草稿保存回调，Esc 先存草稿再退层，一次只退一层。
@MainActor
final class OwlEscapeStack {
    struct Layer {
        var id: String
        var saveDraft: (() -> Void)?
        var close: () -> Void
    }

    private(set) var layers: [Layer] = []
    var depth: Int { layers.count }

    func push(id: String, saveDraft: (() -> Void)? = nil, close: @escaping () -> Void) {
        layers.removeAll { $0.id == id }
        layers.append(Layer(id: id, saveDraft: saveDraft, close: close))
    }

    func remove(id: String) { layers.removeAll { $0.id == id } }

    /// Esc：退最上层并返回其 id；无层可退返回 nil（交给系统）。
    @discardableResult
    func escape() -> String? {
        guard let top = layers.popLast() else { return nil }
        top.saveDraft?()
        top.close()
        return top.id
    }
}

extension View {
    /// 把 Esc 接到层栈（iPadOS 16.6 无 onKeyPress，用隐藏按钮的
    /// keyboardShortcut）：有层退一层，无层按钮禁用、Esc 交给系统。
    func owlEscapeKey(_ stack: OwlEscapeStack) -> some View {
        background {
            Button("") { stack.escape() }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(stack.depth == 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

// MARK: 大字换行与减少动态

/// 大字模式先换行再折叠次要内容（J02）：辅助字号下横排自动转竖排，
/// 次要内容由调用方在 `isAccessibilitySize` 时折叠，不截断主内容。
struct OwlAdaptiveRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: spacing) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: spacing) { content() }
        }
    }
}

/// 动画时长（J02）：弹出 160 ms、退出 120 ms、停靠归位 180 ms、
/// 标签切换 120 ms；减少动态效果时用 80 ms 淡入，书写路径不加动画。
enum OwlMotionSpec {
    static let presentMs = 160
    static let dismissMs = 120
    static let dockSettleMs = 180
    static let tabSwitchMs = 120
    static let reduceMotionFadeMs = 80

    static func animation(presenting: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion {
            return .easeInOut(duration: Double(reduceMotionFadeMs) / 1000)
        }
        return .easeOut(duration: Double(presenting ? presentMs : dismissMs) / 1000)
    }
}
