import Combine
import SwiftUI

/// Window coordinates shared only with the text controls, not the EditorSession chrome.
@MainActor
final class TextToolbarAnchor: ObservableObject {
    struct Position: Equatable {
        let box: CGRect?
        let keyboardTop: CGFloat?
    }

    @Published private(set) var position = Position(box: nil, keyboardTop: nil)

    func move(box: CGRect?, keyboardTop: CGFloat?) {
        let next = Position(box: box?.integral, keyboardTop: keyboardTop?.rounded())
        if position != next { position = next }
    }
}

/// One toolbar, above the text to begin with, which may move without taking
/// focus from the text view. Geometry is shared in window coordinates so
/// docked pen trays and the keyboard can be avoided.
struct AnchoredTextControls: View {
    let session: EditorSession
    let box: TextBox
    let shortcuts: Bool
    let page: CGRect
    let obstacles: [CGRect]
    @ObservedObject var anchor: TextToolbarAnchor
    @Environment(\.panelTopInset) private var dockedFloor
    @State private var dock: TextPlacement.ToolbarDock?
    @State private var dragStart: CGPoint?
    @GestureState private var translation: CGSize = .zero

    var body: some View {
        GeometryReader { pane in
            let global = pane.frame(in: .global)
            let region = page.intersection(global)
            if !region.isNull, !region.isEmpty {
                let keyboardTop = anchor.position.keyboardTop ?? region.maxY
                // The middle area starts under the docked chrome: a
                // top-docked collection tray is not room for the text bar,
                // even though it floats over the page's top edge. The tray
                // obstacles still steer the bar around a floating tray.
                let middleTop = max(region.minY, dockedFloor)
                let viewport = CGRect(x: region.minX - global.minX, y: middleTop - global.minY, width: region.width,
                                      height: max(0, min(region.maxY, keyboardTop) - middleTop))
                let bar = CGSize(width: min(1120, max(1, viewport.width - 16)), height: TypeStrip.height)
                let walk = TextPlacement.toolbarTravel(bar: bar, viewport: viewport)
                let selectedBox = anchor.position.box?.offsetBy(dx: -global.minX, dy: -global.minY)
                let blocked = obstacles.map { $0.offsetBy(dx: -global.minX, dy: -global.minY) }
                let preferred = dock.map { TextPlacement.resting($0, walk: walk) } ??
                    TextPlacement.toolbarOrigin(box: selectedBox?.offsetBy(dx: 0, dy: -7), bar: bar, viewport: viewport)
                let avoid = blocked + (dock == nil ? [selectedBox].compactMap { $0 } : [])
                let resting = TextPlacement.avoiding(avoid, near: preferred, bar: bar, walk: walk)
                let start = dragStart ?? resting
                let free = CGPoint(x: start.x + translation.width, y: start.y + translation.height)
                let origin = TextPlacement.constrained(free, to: walk)
                TypeStrip(session: session, box: box, shortcuts: shortcuts, compact: bar.width < 920,
                          move: move(from: resting, frame: global, viewport: viewport, walk: walk))
                    .frame(width: bar.width, height: bar.height)
                    .position(x: origin.x + bar.width / 2, y: origin.y + bar.height / 2)
            }
        }
        .legacyOnChange(of: translation) { if translation == .zero { dragStart = nil } }
        .dynamicTypeSize(...barTextLimit)
    }

    private func move(from resting: CGPoint, frame: CGRect, viewport: CGRect, walk: CGRect) -> ToolTray.DockGesture {
        OwlBarDock.gesture(drag: $translation) { value in
            let start = dragStart ?? resting
            let origin = CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height)
            // Snap flush to the nearest edge of the viewport (above the
            // keyboard), keeping the along-edge place it was let go at,
            // the same landing as every other bar.
            let bar = CGSize(width: min(1120, max(1, viewport.width - 16)), height: TypeStrip.height)
            let centre = CGPoint(x: origin.x + bar.width / 2 - viewport.minX,
                                 y: origin.y + bar.height / 2 - viewport.minY)
            let snapped = OwlTrayPlacement.snappedCentre(movingCentre: centre, room: viewport.size, bar: bar)
            let landed = CGPoint(x: snapped.x - bar.width / 2 + viewport.minX,
                                 y: snapped.y - bar.height / 2 + viewport.minY)
            dock = TextPlacement.ToolbarDock(along: CGPoint(
                x: walk.width > 0 ? (landed.x - walk.minX) / walk.width : 0.5,
                y: walk.height > 0 ? (landed.y - walk.minY) / walk.height : 0))
            dragStart = nil
        }
    }
}

/// Every option is on show at once, nothing hidden in a sideways scroll:
/// the first row carries the functions (emphasis, size, face, alignment,
/// lists, Done), the second row the colours — text colour, then highlight —
/// as a long run of small swatches. The bar stretches to the page's width
/// (capped on a wide pane) and its items are compact, so the whole set fits
/// a portrait iPad as well as a landscape one; spare width is shared out
/// between the groups and taken up by the size slider.
struct TypeStrip: View {
    @ObservedObject private var workspace = OwlWorkspaces.shared
    @ObservedObject var session: EditorSession
    let box: TextBox
    let shortcuts: Bool
    /// A portrait page: items shrink a step further and faces read "Aa" in
    /// their own face, so still everything shows without scrolling.
    var compact = false
    let move: ToolTray.DockGesture

    private var itemWidth: CGFloat { compact ? 26 : 30 }
    @State private var gate = TrayHoldGate()
    @State private var moreShown = false
    @State private var formulaShown = false
    @State private var snapshot: (box: TextBox, rich: OwlRichText?)?
    @State private var bindAskShown = false
    @Environment(\.colorSchemeContrast) private var contrast

    static let height: CGFloat = 90

    var body: some View {
        VStack(spacing: 2) {
            functions
            Rectangle().fill(plateEdge(contrast)).frame(height: 1).accessibilityHidden(true)
            colours
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
        .board(in: RoundedRectangle.bar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Text Style"))
        .accessibilityIdentifier("editor.type.strip")
        .onAppear {
            // 取消快照 (D05): as editing began.
            if snapshot == nil {
                snapshot = (box, session.selectedItem?.owlRich)
            }
            checkCellBinding()
        }
        .onDisappear {
            // 切本草稿 (D05): keep the draft for return.
            if let item = session.selectedItem {
                OwlTextDraftStore.save(
                    .init(string: box.string,
                          richJSON: item.owlRich?.encoded(),
                          cursorLocation: box.string.count, cursorLength: 0),
                    notebook: session.document.id, item: item.id)
            }
        }
        .notice("绑到这个单元格？", isPresented: $bindAskShown) {
            OwlAction("不绑", role: .cancel) {}
            OwlAction("绑定") { bindToCell() }
            OwlMessage("这个文字框压在表格单元格上。绑定后它会随单元格走。")
        }
    }

    /// Row one: every function, each item small, all directly visible.
    private var functions: some View {
        HStack(spacing: 3) {
            Image(systemName: "circle.grid.2x2.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.textSecondary)
                .frame(width: compact ? 26 : 32, height: 38)
                .contentShape(Rectangle())
                .gesture(move)
                .trayDragFreeze()
                .accessibilityLabel(Text("拖动文字栏"))
                .accessibilityHint(Text("长按拖动，松手吸附到最近一边"))
            emphasis
            divider
            Text(TextBox.pointsLabel(box.fontSize))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.ink)
                .frame(minWidth: compact ? 34 : 38)
                .fixedSize()
                .accessibilityIdentifier("editor.type.size")
            TextSizeStrip(session: session, box: box)
                .frame(minWidth: compact ? 96 : 120, maxWidth: 210)
            ForEach(workspace.current.shows("size") ? TextBox.sizes : [], id: \.points) { preset in
                choice(selected: box.fontSize == preset.points, identifier: "editor.type.preset.\(Int(preset.points))") {
                    session.updateText { $0.fontSize = preset.points }
                } label: {
                    Text(verbatim: "\(Int(preset.points))").font(.footnote.monospacedDigit())
                        .accessibilityLabel(Text(preset.name))
                }
            }
            Spacer(minLength: 2)
            divider
            if workspace.current.shows("faces") { faces }
            Spacer(minLength: 2)
            divider
            if workspace.current.shows("alignment") { alignment }
            divider
            if workspace.current.shows("lists") { lists }
            Button { moreShown = true } label: {
                Label("更多格式", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                    .frame(minWidth: itemWidth, minHeight: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.textSecondary)
            .accessibilityIdentifier("editor.type.more")
            .popover(isPresented: $moreShown, arrowEdge: .bottom) {
                OwlTextMoreFormats(session: session, box: box,
                                   snapshot: snapshot,
                                   openFormula: { moreShown = false; formulaShown = true })
                    .presentationCompactAdaptation(.popover)
            }
            .popover(isPresented: $formulaShown, arrowEdge: .bottom) {
                OwlFormulaEditor(existing: existingFormula, finish: { formula in
                    // D07: at the caret, replacing the selection; when reopening
                    // a formula in an unedited box, replace that formula in place.
                    if session.canvas?.insertTextAtCursor(formula) != true {
                        session.updateText { textBox in
                            let ns = textBox.string as NSString
                            if let run = MathRun.find(in: ns).first(where: { !$0.isEscape }),
                               NSMaxRange(run.range) <= ns.length {
                                textBox.string = ns.replacingCharacters(in: run.range, with: formula)
                            } else {
                                textBox.string += formula
                            }
                        }
                    }
                    formulaShown = false
                }, cancel: { formulaShown = false })
                .presentationCompactAdaptation(.popover)
            }
            // D05: the one Done lives in the top bar (OwlTextTopDone);
            // the strip carries none, so there is never a second one.
        }
        .frame(height: 40)
    }

    private var divider: some View {
        Rectangle().fill(plateEdge(contrast)).frame(width: 1, height: 22).accessibilityHidden(true)
    }

    private func choice<Label: View>(selected: Bool, identifier: String, action: @escaping () -> Void,
                                     @ViewBuilder label: () -> Label) -> some View {
        Button { if !gate.tapSuppressed { action() } } label: {
            label()
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.ink : Color.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 3)
                .frame(minWidth: itemWidth, minHeight: 38)
                .background { if selected { SegmentThumb() } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .trayHold(gate: gate) {}
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private var emphasis: some View {
        HStack(spacing: 0) {
            ForEach(TextEmphasis.allCases.filter { workspace.current.shows($0.rawValue) }) { emphasis in
                choice(selected: box[keyPath: emphasis.path], identifier: "editor.type.\(emphasis.rawValue)") {
                    session.updateText { $0[keyPath: emphasis.path].toggle() }
                } label: {
                    Label(emphasis.title, systemImage: emphasis.rawValue).labelStyle(.iconOnly)
                }
                .keyboardShortcut(shortcuts ? KeyboardShortcut(emphasis.key) : nil)
            }
        }
        .background { Color.clear.well(in: RoundedRectangle.track).padding(.vertical, BarMetrics.inset) }
    }

    private var faces: some View {
        ForEach(TextBox.Face.allCases) { face in
            choice(selected: box.face == face, identifier: "editor.type.face.\(face.rawValue)") {
                session.updateText { $0.face = face }
            } label: {
                FaceName(box: box, face: face, short: compact)
                    .accessibilityLabel(Text(face.displayName))
            }
        }
    }

    private var alignment: some View {
        ForEach(TextBox.Alignment.allCases) { alignment in
            choice(selected: (box.list == nil ? box.alignment : .leading) == alignment, identifier: "editor.type.alignment.\(alignment.rawValue)") {
                session.updateText {
                    $0.alignment = alignment
                    if alignment != .leading { $0.list = nil }
                }
            } label: {
                Label(alignment.displayName, systemImage: alignment.symbol).labelStyle(.iconOnly)
            }
        }
    }

    private var lists: some View {
        ForEach([nil] + TextBox.List.allCases.map(Optional.some), id: \.self) { list in
            choice(selected: box.list == list, identifier: "editor.type.list.\(list?.rawValue ?? "none")") {
                session.updateText {
                    if list != nil || $0.list != nil { $0.alignment = .leading }
                    $0.list = list
                }
            } label: {
                ListIcon(list: list).accessibilityLabel(Text(list?.displayName ?? String(localized: "No List")))
            }
        }
    }

    /// Row two: the colours. Text colour first, then the highlight behind
    /// the words, each a run of small swatches with room for many.
    private var colours: some View {
        let onDark = session.inkIsLight || session.paperIsNight
        let paper = Color(uiColor: session.inkIsLight ? PageRenderer.paperColor(.charcoal) : PageRenderer.paperColor(.white, night: session.paperIsNight))
        return HStack(spacing: 3) {
            colourLabel("字色", symbol: "textformat")
            ForEach(TextBox.Tint.allCases) { tint in
                choice(selected: box.tint == tint, identifier: "editor.type.colour.\(tint.rawValue)") {
                    session.updateText { $0.tint = tint }
                } label: {
                    swatch(Color(uiColor: tint.color(onDark: onDark)), paper: paper).accessibilityLabel(Text(tint.displayName))
                }
            }
            Spacer(minLength: 2)
            divider
            colourLabel("底色", symbol: "highlighter")
            ForEach([nil] + TextBox.Highlight.allCases.map(Optional.some), id: \.self) { highlight in
                choice(selected: box.highlight == highlight, identifier: "editor.type.highlight.\(highlight?.rawValue ?? "none")") {
                    session.updateText { $0.highlight = highlight }
                } label: {
                    swatch(highlight.map { Color(uiColor: $0.color(onDark: onDark)) }, paper: paper)
                        .accessibilityLabel(Text(highlight?.displayName ?? String(localized: "No Highlight")))
                }
            }
        }
        .frame(height: 44)
    }

    private func colourLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).font(.caption2)
            Text(title).font(.caption.weight(.semibold))
        }
        .foregroundStyle(Color.textSecondary)
        .fixedSize()
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .gesture(move)
        .trayDragFreeze()
        .accessibilityHidden(true)
    }

    private func swatch(_ tint: Color?, paper: Color) -> some View {
        ZStack {
            RoundedRectangle.plate.fill(paper).frame(width: 20, height: 20)
                .overlay { RoundedRectangle.plate.strokeBorder(plateEdge(contrast), lineWidth: 1) }
            if let tint {
                RoundedRectangle.thumb.fill(tint).frame(width: 14, height: 14)
            } else {
                Image(systemName: "line.diagonal").font(.caption).foregroundStyle(Color.tomato)
            }
        }
    }
}

private struct FaceName: View {
    let box: TextBox
    let face: TextBox.Face
    var short = false
    @ScaledMetric(relativeTo: .callout) private var size: CGFloat = 14

    var body: some View {
        var sample = box
        sample.face = face
        sample.fontSize = size
        return Text(short ? "Aa" : face.displayName).font(Font(sample.font())).underline(box.isUnderlined)
    }
}


extension TypeStrip {
    /// The formula already in the box, for reopening slot by slot.
    var existingFormula: String? {
        MathRun.find(in: box.string as NSString)
            .first { !$0.isEscape }?.source
    }

    /// 绑单元格询问 (D06): a text box overlapping a table cell asks
    /// before binding; it never binds silently.
    func checkCellBinding() {
        guard let item = session.selectedItem, item.text != nil,
              item.raw["owlBoundCell"] == nil,
              let page = session.document.pages.indices.contains(session.currentPage)
                ? session.document.pages[session.currentPage] : nil else { return }
        let boxRect = CGRect(x: item.center.x - item.size.width / 2,
                             y: item.center.y - item.size.height / 2,
                             width: item.size.width, height: item.size.height)
        let overTable = page.items.contains { other in
            if case .table = other.content {
                let otherRect = CGRect(x: other.center.x - other.size.width / 2,
                                       y: other.center.y - other.size.height / 2,
                                       width: other.size.width, height: other.size.height)
                return boxRect.intersects(otherRect)
            }
            return false
        }
        if overTable { bindAskShown = true }
    }

    func bindToCell() {
        guard var item = session.selectedItem else { return }
        item.raw["owlBoundCell"] = .string(item.id.uuidString)
        session.owlReplaceItem(item)
    }
}

/// 顶栏唯一完成键 (D05): the one Done for text editing, for the top bar.
/// Wiring: EditorView shows this while text editing and the strip's own
/// Done is then removed, leaving exactly one.
struct OwlTextTopDone: View {
    @ObservedObject var session: EditorSession
    var body: some View {
        Button("完成") { session.canvas?.finishText() }
            .font(.subheadline.weight(.semibold))
            .frame(minWidth: 52, minHeight: 38)
            .accessibilityIdentifier("editor.type.topDone")
    }
}

/// 更多格式 (D05/D06): 删除线/标题级别/缩进/行距/绕排/公式/取消，
/// anchored under the strip's 更多 key. Mixed values read 多种.
struct OwlTextMoreFormats: View {
    @AppStorage(ZNDisclosureKeys.allMode) private var allTools = true
    @ObservedObject var session: EditorSession
    let box: TextBox
    var snapshot: (box: TextBox, rich: OwlRichText?)?
    var openFormula: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var notice: String?

    private var item: PageItem? { session.selectedItem }
    private var rich: OwlRichText { item?.owlRich ?? OwlRichText() }
    private var fullRange: NSRange { NSRange(location: 0, length: (box.string as NSString).length) }

    var body: some View {
        PanelChrome(fill: Color.board, done: { dismiss() }, progressiveTools: true) {
            Text("文字格式")
        } content: {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: Space.x2) {
                toggle("删除线", symbol: "strikethrough", on: strikeOn) {
                    applyRun { $0.strike = !(strikeOn ?? false) }
                }
                if rich.isMixed(in: fullRange, \.strike) {
                    Text("多种").font(.caption).foregroundStyle(Color.textSecondary)
                }
                Spacer(minLength: 0)
                Button { openFormula() } label: {
                    Label("插入公式", systemImage: "function")
                        .frame(minHeight: 44).padding(.horizontal, Space.x2)
                        .background(Color.well, in: RoundedRectangle.plate)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.type.formula")
            }
            headingRow
            if allTools {
            HStack(spacing: Space.x2) {
                stepper("缩进", value: indent, range: 0...6) { _, v in setParagraph { $0.indent = v } }
                stepper("行距", value: Int((lineSpacing * 10).rounded()), range: 8...30) { _, lineSpacingValue in
                    setParagraph { $0.lineSpacing = Double(lineSpacingValue) / 10 }
                }
            }
            Toggle("绕排（避开图片/图形）", isOn: Binding(
                get: { rich.wrapEnabled },
                set: { on in
                    mutateRich { $0.wrapEnabled = on }
                    if on { checkOverflow() }
                }))
                .font(.subheadline).foregroundStyle(Color.ink)
                .accessibilityIdentifier("editor.type.wrap")
            }
            if let notice {
                Text(notice).font(.footnote).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.x2) {
                Button("取消本次编辑", role: .destructive) { cancelEditing() }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("editor.type.cancel")
                Spacer(minLength: 0)
                Button("转个人手写训练") {
                    let count = OwlHandwritingTraining.train(from: box.string)
                    notice = "已加入 \(count) 条训练样本（只存在本机）。"
                }
                .frame(minHeight: 44)
                Button("清空训练", role: .destructive) {
                    OwlHandwritingTraining.clear()
                    notice = "个人手写训练样本已清空。"
                }
                .frame(minHeight: 44)
            }
            .font(.subheadline)
        }
        .padding(Space.x3)
        .frame(width: 360)
        }
    }

    private var strikeOn: Bool? {
        let values = rich.values(in: fullRange, \.strike)
        return values.count == 1 ? values[0] : nil
    }
    private var heading: Int { rich.paragraphs.first?.heading ?? 0 }
    private var indent: Int { rich.paragraphs.first?.indent ?? 0 }
    private var lineSpacing: Double { rich.paragraphs.first?.lineSpacing ?? 1.0 }

    private var headingRow: some View {
        HStack(spacing: Space.x2) {
            Text("标题级别").font(.subheadline).foregroundStyle(Color.ink)
            ForEach(0...3, id: \.self) { level in
                Button(level == 0 ? "正文" : "H\(level)") {
                    setParagraph { $0.heading = level }
                }
                .font(.subheadline.weight(heading == level ? .semibold : .regular))
                .frame(minWidth: 44, minHeight: 44)
                .background(heading == level ? Color.well : Color.clear, in: RoundedRectangle.plate)
                .overlay {
                    if heading == level {
                        RoundedRectangle.plate.strokeBorder(Color.accentColor, lineWidth: 1.5)
                    }
                }
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .foregroundStyle(Color.ink)
                .accessibilityIdentifier("editor.type.heading.\(level)")
                .accessibilityAddTraits(heading == level ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }

    private func toggle(_ title: String, symbol: String, on: Bool?,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(minHeight: 44).padding(.horizontal, Space.x2)
                .background(on == true ? Color.well : Color.clear, in: RoundedRectangle.plate)
                .overlay {
                    if on == true {
                        RoundedRectangle.plate.strokeBorder(Color.accentColor, lineWidth: 1.5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
        .font(.subheadline)
        .accessibilityIdentifier("editor.type.strike")
    }

    private func stepper(_ title: String, value: Int, range: ClosedRange<Int>,
                         set: @escaping (Int, Int) -> Void) -> some View {
        HStack(spacing: Space.x1) {
            Text(title).font(.subheadline).foregroundStyle(Color.ink)
            Button { set(value, max(range.lowerBound, value - 1)) } label: {
                Image(systemName: "minus").frame(width: 32, height: 44).contentShape(Rectangle())
            }
            Text("\(value)").font(.subheadline.monospacedDigit()).frame(minWidth: 24)
            Button { set(value, min(range.upperBound, value + 1)) } label: {
                Image(systemName: "plus").frame(width: 32, height: 44).contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
    }

    // MARK: Mutations

    private func mutateRich(_ change: (inout OwlRichText) -> Void) {
        guard var item else { return }
        var next = rich
        change(&next)
        item.owlRich = next
        session.owlReplaceItem(item)
    }

    /// 选区样式： with no live selection from the editor, the whole box
    /// is the range; PageStack can narrow it by reporting the range.
    private func applyRun(_ change: (inout OwlRichText.Run) -> Void) {
        mutateRich { $0.apply(change, to: fullRange) }
    }

    private func setParagraph(_ change: (inout OwlRichText.Paragraph) -> Void) {
        mutateRich { rich in
            for line in box.string.components(separatedBy: "\n").indices {
                var paragraph = rich.paragraph(forLine: line)
                change(&paragraph)
                if let index = rich.paragraphs.firstIndex(where: { $0.line == line }) {
                    rich.paragraphs[index] = paragraph
                }
            }
        }
    }

    /// 绕排溢出提示 (D06): reflow round the page's objects; if words no
    /// longer fit, say so and offer the way out in the notice.
    private func checkOverflow() {
        guard let item,
              let page = session.document.pages.indices.contains(session.currentPage)
                ? session.document.pages[session.currentPage] : nil else { return }
        let exclusions = OwlTextWrap.exclusions(for: item, among: page.items)
        let attributed = NSAttributedString(string: box.string,
                                            attributes: [.font: box.font()])
        let result = OwlTextWrap.layout(attributed: attributed, size: item.size,
                                        exclusions: exclusions, gap: CGFloat(rich.wrapGap))
        notice = result.overflow
            ? "文字被遮挡/溢出：扩大文字框，或关闭绕排。"
            : "已绕开 \(exclusions.count) 个对象重排。"
    }

    /// 取消快照 (D05): restore the box and rich as editing began, and
    /// tell the page stack to discard the live editor text.
    private func cancelEditing() {
        if let snapshot {
            session.updateText { $0 = snapshot.box }
            if var item {
                item.owlRich = snapshot.rich
                session.owlReplaceItem(item)
            }
        }
        NotificationCenter.default.post(name: OwlTextEditingCancel.note, object: nil)
        session.canvas?.finishText()
    }
}
