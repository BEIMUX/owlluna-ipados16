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
    @State private var dock: TextPlacement.ToolbarDock?
    @State private var dragStart: CGPoint?
    @GestureState private var translation: CGSize = .zero

    var body: some View {
        GeometryReader { pane in
            let global = pane.frame(in: .global)
            let region = page.intersection(global)
            if !region.isNull, !region.isEmpty {
                let keyboardTop = anchor.position.keyboardTop ?? region.maxY
                let viewport = CGRect(x: region.minX - global.minX, y: region.minY - global.minY, width: region.width,
                                      height: min(region.height, max(0, keyboardTop - region.minY)))
                let bar = CGSize(width: min(680, max(1, viewport.width - 16)), height: TypeStrip.height)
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
                TypeStrip(session: session, box: box, shortcuts: shortcuts,
                          move: move(from: resting, frame: global, viewport: viewport, walk: walk))
                    .frame(width: bar.width, height: bar.height)
                    .position(x: origin.x + bar.width / 2, y: origin.y + bar.height / 2)
            }
        }
        .legacyOnChange(of: translation) { if translation == .zero { dragStart = nil } }
        .dynamicTypeSize(...barTextLimit)
    }

    private func move(from resting: CGPoint, frame: CGRect, viewport: CGRect, walk: CGRect) -> ToolTray.DockGesture {
        AnyGesture(LongPressGesture(minimumDuration: 0.25, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 3, coordinateSpace: .global))
            .updating($translation) { value, state, _ in
                if case .second(true, let drag?) = value { state = drag.translation }
            }
            .onChanged { value in
                if case .second(true, _) = value, dragStart == nil { dragStart = resting }
            }
            .onEnded { value in
                defer { dragStart = nil }
                guard case .second(true, let drag?) = value else { return }
                let start = dragStart ?? resting
                let origin = CGPoint(x: start.x + drag.translation.width, y: start.y + drag.translation.height)
                let finger = CGPoint(x: drag.location.x - frame.minX, y: drag.location.y - frame.minY)
                dock = TextPlacement.landed(origin: origin, finger: finger, walk: walk, viewport: viewport)
            })
    }
}

/// All options live within this single horizontally scrollable control strip.
/// The grip and Done are fixed, not buttons hidden behind a formatting card.
struct TypeStrip: View {
    @ObservedObject var session: EditorSession
    let box: TextBox
    let shortcuts: Bool
    let move: ToolTray.DockGesture
    @Environment(\.colorSchemeContrast) private var contrast

    static let height: CGFloat = 48

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "circle.grid.2x2.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.textSecondary)
                .frame(width: 32, height: 44)
                .contentShape(Rectangle())
                .gesture(move)
                .accessibilityHidden(true)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    emphasis
                    divider
                    Text(TextBox.pointsLabel(box.fontSize))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.ink)
                        .frame(minWidth: 48)
                        .fixedSize()
                        .accessibilityIdentifier("editor.type.size")
                    TextSizeStrip(session: session, box: box).frame(width: 190)
                    ForEach(TextBox.sizes, id: \.points) { preset in
                        choice(selected: box.fontSize == preset.points, identifier: "editor.type.preset.\(Int(preset.points))") {
                            session.updateText { $0.fontSize = preset.points }
                        } label: {
                            Text(verbatim: "\(Int(preset.points))").font(.callout.monospacedDigit())
                                .accessibilityLabel(Text(preset.name))
                        }
                    }
                    divider
                    faces
                    divider
                    alignment
                    divider
                    lists
                    divider
                    colours
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .scrollIndicators(.visible)
            .accessibilityLabel(Text("文字样式，横向滑动查看更多"))
            Button("Done") { session.canvas?.finishText() }
                .buttonStyle(.owlLuna(.primary, compact: true))
                .font(.callout.weight(.semibold))
                .fixedSize()
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("editor.type.done")
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
        .board(in: RoundedRectangle.bar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Text Style"))
        .accessibilityIdentifier("editor.type.strip")
    }

    private var divider: some View {
        Rectangle().fill(plateEdge(contrast)).frame(width: 1, height: 25).accessibilityHidden(true)
    }

    private func choice<Label: View>(selected: Bool, identifier: String, action: @escaping () -> Void,
                                     @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            label()
                .font(.body.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.ink : Color.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .frame(minWidth: 44, minHeight: 44)
                .background { if selected { SegmentThumb() } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private var emphasis: some View {
        HStack(spacing: 0) {
            ForEach(TextEmphasis.allCases) { emphasis in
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
                FaceName(box: box, face: face)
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

    private var colours: some View {
        let onDark = session.inkIsLight || session.paperIsNight
        let paper = Color(uiColor: session.inkIsLight ? PageRenderer.paperColor(.charcoal) : PageRenderer.paperColor(.white, night: session.paperIsNight))
        return HStack(spacing: 3) {
            Image(systemName: "textformat").foregroundStyle(Color.textSecondary).accessibilityHidden(true)
            ForEach(TextBox.Tint.allCases) { tint in
                choice(selected: box.tint == tint, identifier: "editor.type.colour.\(tint.rawValue)") {
                    session.updateText { $0.tint = tint }
                } label: {
                    swatch(Color(uiColor: tint.color(onDark: onDark)), paper: paper).accessibilityLabel(Text(tint.displayName))
                }
            }
            divider
            Image(systemName: "highlighter").foregroundStyle(Color.textSecondary).accessibilityHidden(true)
            ForEach([nil] + TextBox.Highlight.allCases.map(Optional.some), id: \.self) { highlight in
                choice(selected: box.highlight == highlight, identifier: "editor.type.highlight.\(highlight?.rawValue ?? "none")") {
                    session.updateText { $0.highlight = highlight }
                } label: {
                    swatch(highlight.map { Color(uiColor: $0.color(onDark: onDark)) }, paper: paper)
                        .accessibilityLabel(Text(highlight?.displayName ?? String(localized: "No Highlight")))
                }
            }
        }
    }

    private func swatch(_ tint: Color?, paper: Color) -> some View {
        ZStack {
            RoundedRectangle.plate.fill(paper).frame(width: 22, height: 22)
                .overlay { RoundedRectangle.plate.strokeBorder(plateEdge(contrast), lineWidth: 1) }
            if let tint {
                RoundedRectangle.thumb.fill(tint).frame(width: 15, height: 15)
            } else {
                Image(systemName: "line.diagonal").font(.caption).foregroundStyle(Color.tomato)
            }
        }
    }
}

private struct FaceName: View {
    let box: TextBox
    let face: TextBox.Face
    @ScaledMetric(relativeTo: .callout) private var size: CGFloat = 17

    var body: some View {
        var sample = box
        sample.face = face
        sample.fontSize = size
        return Text(face.displayName).font(Font(sample.font())).underline(box.isUnderlined)
    }
}
