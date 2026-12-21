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
    @ObservedObject var session: EditorSession
    let box: TextBox
    let shortcuts: Bool
    /// A portrait page: items shrink a step further and faces read "Aa" in
    /// their own face, so still everything shows without scrolling.
    var compact = false
    let move: ToolTray.DockGesture

    private var itemWidth: CGFloat { compact ? 26 : 30 }
    @State private var gate = TrayHoldGate()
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
            ForEach(TextBox.sizes, id: \.points) { preset in
                choice(selected: box.fontSize == preset.points, identifier: "editor.type.preset.\(Int(preset.points))") {
                    session.updateText { $0.fontSize = preset.points }
                } label: {
                    Text(verbatim: "\(Int(preset.points))").font(.footnote.monospacedDigit())
                        .accessibilityLabel(Text(preset.name))
                }
            }
            Spacer(minLength: 2)
            divider
            faces
            Spacer(minLength: 2)
            divider
            alignment
            divider
            lists
            Button("Done") { if !gate.tapSuppressed { session.canvas?.finishText() } }
                .buttonStyle(.owlLuna(.primary, compact: true))
                .trayHold(gate: gate) {}
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .frame(minWidth: compact ? 48 : 52, minHeight: 38)
                .accessibilityIdentifier("editor.type.done")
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
        .frame(height: 36)
    }

    private func colourLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).font(.caption2)
            Text(title).font(.caption.weight(.semibold))
        }
        .foregroundStyle(Color.textSecondary)
        .fixedSize()
        .frame(minHeight: 36)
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
