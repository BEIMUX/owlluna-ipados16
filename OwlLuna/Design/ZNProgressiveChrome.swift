import SwiftUI
import PencilKit

/// ZoomNotes 录屏真图渐进披露体系（图 10、12、13、15、19–22）：
/// 1. 全局/面板统一的「基本 | 一切」分级显示开关（`znDisclosureAllMode`）；
/// 2. 弹窗统一底栏 `ZNPanelFooter`（左 `切换` · 中 `基本 | 一切` · 右 `锁定 / 已锁定`）；
/// 3. 参数行前置 `?` 即时中文说明气泡 `ZNHelpRow`；
/// 4. 真纸纹底实时笔触预览与手指/触控笔直接滑动试画条 `ZNLiveStrokePreviewStrip`。
enum ZNDisclosureKeys {
    static let allMode = "znDisclosureAllMode"
    static let penScaleWithZoom = "znPenScaleWithZoom"
    static let penAutoConnectShapes = "znPenAutoConnectShapes"
    static let penAutoStraightLine = "znPenAutoStraightLine"
    static let penAutoArrowLine = "znPenAutoArrowLine"
    static let penCapturePressure = "znPenCapturePressure"
    static let highlighterToBack = "znHighlighterToBack"
}

/// 紧凑「基本 | 一切」双档胶囊切换器。
struct ZNDisclosureModePicker: View {
    @AppStorage(ZNDisclosureKeys.allMode) private var showAll = true

    var body: some View {
        HStack(spacing: 2) {
            modeButton(title: "基本", isAll: false)
            modeButton(title: "一切", isAll: true)
        }
        .padding(2)
        .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.hairline, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("zn.disclosure.picker")
    }

    private func modeButton(title: String, isAll: Bool) -> some View {
        let selected = showAll == isAll
        return Button {
            withAnimation(Motion.quick) { showAll = isAll }
        } label: {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.ink : Color.textSecondary)
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                .background(
                    selected ? Color.paper : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.hairline, lineWidth: 0.8)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(isAll ? "zn.disclosure.all" : "zn.disclosure.basic")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 录屏真图统一弹窗底栏：`切换 | 基本 / 一切 | 锁定`。
struct ZNPanelFooter: View {
    var switchTitle: String = "切换"
    var onSwitch: (() -> Void)? = nil
    var trailingTitle: String? = nil
    var trailingSymbol: String? = nil
    var onTrailing: (() -> Void)? = nil
    var explicitPin: Binding<Bool>? = nil

    @Environment(\.panelPin) private var envPin

    private var activePin: Binding<Bool>? { explicitPin ?? envPin }

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(Color.hairline)
            HStack(spacing: Space.x2) {
                if let onSwitch {
                    Button(action: onSwitch) {
                        Text(switchTitle)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, Space.x2)
                            .frame(minWidth: 48, minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("zn.panel.footer.switch")
                } else {
                    Color.clear.frame(width: 48, height: 1)
                }

                Spacer(minLength: 4)
                ZNDisclosureModePicker()
                Spacer(minLength: 4)

                if let trailingTitle, let onTrailing {
                    Button(action: onTrailing) {
                        HStack(spacing: 4) {
                            if let trailingSymbol {
                                Image(systemName: trailingSymbol)
                                    .font(.caption.weight(.semibold))
                            }
                            Text(trailingTitle)
                                .font(.footnote.weight(.semibold))
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, Space.x2)
                        .frame(minWidth: 56, minHeight: 38)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("zn.panel.footer.trailing")
                } else if let pin = activePin {
                    Button {
                        pin.wrappedValue.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: pin.wrappedValue ? "lock.fill" : "lock.open")
                                .font(.caption.weight(.semibold))
                            Text(pin.wrappedValue ? "已锁定" : "锁定")
                                .font(.footnote.weight(.semibold))
                        }
                        .foregroundStyle(pin.wrappedValue ? Color.accentColor : Color.ink)
                        .padding(.horizontal, Space.x2)
                        .frame(minWidth: 56, minHeight: 38)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("panel.pin")
                } else {
                    HStack(spacing: 4) {
                        Text("拖动")
                            .font(.caption2)
                            .foregroundStyle(Color.textSecondary)
                        Image(systemName: "line.3.horizontal")
                            .font(.caption2)
                            .foregroundStyle(Color.textSecondary)
                    }
                    .padding(.horizontal, Space.x2)
                    .frame(minWidth: 56, minHeight: 38)
                    .contentShape(Rectangle())
                    .modifier(PanelDragSurface())
                }
            }
            .padding(.horizontal, Space.x2)
            .padding(.vertical, 3)
            .background(Color.well.opacity(0.48))
        }
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
        .background(Color.board)
    }
}

/// 参数行左侧带 `?` 即时中文说明按钮（点击原位展开或弹出清晰中文提示，不打断调节）。
struct ZNHelpRow<Content: View>: View {
    let help: String
    @ViewBuilder var content: () -> Content
    @State private var showingHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                Button {
                    withAnimation(Motion.quick) { showingHelp.toggle() }
                } label: {
                    Image(systemName: showingHelp ? "questionmark.circle.fill" : "questionmark.circle")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(showingHelp ? Color.accentColor : Color.textSecondary)
                        .frame(width: 26, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("查看参数说明"))

                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if showingHelp {
                Text(help)
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.well.opacity(0.75), in: RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(Color.hairline, lineWidth: 0.8)
                    }
                    .padding(.leading, 28)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

/// 对照录屏真图 10 的真纸纹底实时笔触预览与手指/Apple Pencil 滑动试划条（`<- 拖动试划 ->`）。
struct ZNLiveStrokePreviewStrip: View {
    let kind: PKInkingTool.InkType
    let width: Double
    let inkColor: Color
    let paperColor: Color
    let opacity: Double
    var compact: Bool = false

    @State private var strokes: [[CGPoint]] = []
    @State private var activePoints: [CGPoint] = []

    var body: some View {
        let stripHeight: CGFloat = compact ? 28 : 66
        ZStack(alignment: .bottom) {
            // 真纸纹与基准横线底板
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                context.fill(Path(rect), with: .color(paperColor))

                // 细腻纤维纸纹噪点线条
                var grain = Path()
                let stepY: CGFloat = compact ? 7 : 9
                var y: CGFloat = 4
                var row = 0
                while y < size.height {
                    let offset = CGFloat((row * 17) % 11)
                    var x = offset
                    while x < size.width - 8 {
                        grain.move(to: CGPoint(x: x, y: y))
                        grain.addLine(to: CGPoint(x: min(x + 9, size.width - 2), y: y + ((row % 2 == 0) ? 0.4 : -0.4)))
                        x += 19
                    }
                    y += stepY
                    row += 1
                }
                context.stroke(grain, with: .color(Color.ink.opacity(0.045)), lineWidth: 0.7)

                // 中央纸张书写参考线
                if !compact {
                    var rule = Path()
                    let baselineY = size.height * 0.56
                    rule.move(to: CGPoint(x: 16, y: baselineY))
                    rule.addLine(to: CGPoint(x: size.width - 16, y: baselineY))
                    context.stroke(rule, with: .color(Color.ink.opacity(0.14)), lineWidth: 0.8)
                }

                // 笔触渲染参数
                let displayLineWidth = max(0.8, min(CGFloat(width), compact ? 18 : 34))
                let effectiveOpacity = kind == .marker ? min(opacity, 0.58) : opacity
                let cap: CGLineCap = kind == .marker ? .square : .round

                if strokes.isEmpty && activePoints.isEmpty {
                    // 默认自然压感 S 曲线实时预览
                    var sample = Path()
                    let midY = size.height * (compact ? 0.5 : 0.48)
                    let leftX: CGFloat = compact ? 10 : 24
                    let rightX: CGFloat = size.width - (compact ? 10 : 24)
                    let span = max(20, rightX - leftX)
                    let amp: CGFloat = compact ? 3.5 : 8.5
                    sample.move(to: CGPoint(x: leftX, y: midY + amp * 0.35))
                    sample.addCurve(
                        to: CGPoint(x: rightX, y: midY - amp * 0.25),
                        control1: CGPoint(x: leftX + span * 0.33, y: midY - amp),
                        control2: CGPoint(x: leftX + span * 0.67, y: midY + amp)
                    )
                    context.stroke(
                        sample,
                        with: .color(inkColor.opacity(effectiveOpacity)),
                        style: StrokeStyle(lineWidth: displayLineWidth, lineCap: cap, lineJoin: .round)
                    )
                } else {
                    for pts in strokes + (activePoints.isEmpty ? [] : [activePoints]) {
                        guard let first = pts.first else { continue }
                        var path = Path()
                        path.move(to: first)
                        if pts.count == 1 {
                            path.addLine(to: CGPoint(x: first.x + 0.5, y: first.y))
                        } else {
                            for idx in 1..<pts.count {
                                let prev = pts[idx - 1]
                                let curr = pts[idx]
                                let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                                path.addQuadCurve(to: mid, control: prev)
                            }
                            if let last = pts.last {
                                path.addLine(to: last)
                            }
                        }
                        context.stroke(
                            path,
                            with: .color(inkColor.opacity(effectiveOpacity)),
                            style: StrokeStyle(lineWidth: displayLineWidth, lineCap: cap, lineJoin: .round)
                        )
                    }
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard !compact else { return }
                        let clamped = CGPoint(
                            x: max(4, value.location.x),
                            y: min(max(4, value.location.y), stripHeight - 4)
                        )
                        activePoints.append(clamped)
                    }
                    .onEnded { _ in
                        guard !compact else { return }
                        if !activePoints.isEmpty {
                            strokes.append(activePoints)
                            if strokes.count > 6 { strokes.removeFirst(strokes.count - 6) }
                            activePoints.removeAll(keepingCapacity: true)
                        }
                    },
                including: compact ? .none : .all
            )

            if !compact {
                HStack {
                    Spacer()
                    Text("<- 拖动试划 ->")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.textSecondary.opacity(0.85))
                    Spacer()
                }
                .padding(.bottom, 3)
                .allowsHitTesting(false)

                if !strokes.isEmpty {
                    HStack {
                        Spacer()
                        Button {
                            strokes.removeAll()
                        } label: {
                            Text("重画")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.board.opacity(0.88), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(4)
                    }
                }
            }
        }
        .frame(height: stripHeight)
        .clipShape(RoundedRectangle(cornerRadius: compact ? 6 : 8))
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 6 : 8)
                .strokeBorder(Color.hairline, lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("实时笔触纸纹试划条"))
        .accessibilityIdentifier(compact ? "zn.pen.preview.compact" : "zn.pen.preview.strip")
    }
}
