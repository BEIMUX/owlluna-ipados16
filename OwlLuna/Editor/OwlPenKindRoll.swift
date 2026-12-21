import SwiftUI
import PencilKit

/// The eight pen kinds (C01) in the current UI style: one row of pockets,
/// each with the line that kind writes, named under it. Tapping chooses;
/// the chosen kind's pocket is lit. Every kind works on iPadOS 16.6 —
/// they are self-drawn (`OwlPenKind`), not PencilKit's newer inks.
struct OwlPenKindRoll: View {
    @Binding var kind: OwlPenKind
    let ink: Color
    let paper: Color
    var night = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(OwlPenKind.allCases) { each in
                Button { kind = each } label: {
                    VStack(spacing: 2) {
                        OwlPenSampleLine(kind: each, width: each.defaultWidth, ink: ink)
                            .frame(height: 26)
                        Text(each.displayName)
                            .font(.caption2.weight(each == kind ? .semibold : .regular))
                            .foregroundStyle(each == kind ? Color.ink : Color.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                    .background(each == kind ? Color.well : Color.clear,
                                in: RoundedRectangle.plate)
                    .overlay {
                        if each == kind {
                            RoundedRectangle.plate.strokeBorder(Color.accentColor, lineWidth: 1.5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(each.displayName))
                .accessibilityAddTraits(each == kind ? .isSelected : [])
                .accessibilityIdentifier("editor.tools.pen.kind.\(each.rawValue)")
            }
        }
        .padding(4)
        .background(paper, in: RoundedRectangle.plate)
        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline, lineWidth: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("笔种"))
    }
}

/// The line a kind writes, drawn the way the kind behaves: drafting and
/// highlighter one breadth, chisel swelling across its cut, nib and felt
/// swelling with pressure, pencil grainy, watercolour a translucent wash.
/// Width is the pen's set width (0 draws the hairline).
struct OwlPenSampleLine: View {
    let kind: OwlPenKind
    let width: Double
    let ink: Color

    var body: some View {
        Canvas { context, size in
            guard size.width > 8, size.height > 4 else { return }
            let steps = 48
            let base = max(CGFloat(width == 0 ? ToolPreset.hairlineExport : width), 0.4)
            var points: [CGPoint] = []
            for step in 0...steps {
                let t = CGFloat(step) / CGFloat(steps)
                let x = 4 + (size.width - 8) * t
                let y = size.height / 2 - sin(t * .pi * 2.2) * size.height * 0.26
                points.append(CGPoint(x: x, y: y))
            }
            // A filled ribbon whose half-breadth follows the kind's own
            // breadth factor along the wave, like the live line.
            var left: [CGPoint] = [], right: [CGPoint] = []
            for (index, point) in points.enumerated() {
                let before = points[max(index - 1, 0)], after = points[min(index + 1, points.count - 1)]
                var dx = after.x - before.x, dy = after.y - before.y
                let length = max(hypot(dx, dy), 0.001)
                dx /= length; dy /= length
                let t = CGFloat(index) / CGFloat(steps)
                let force = 0.45 + 0.9 * sin(t * .pi)          // press in the middle
                let direction = atan2(dy, dx)
                var factor = kind.breadthFactor(force: force, direction: direction,
                                                azimuth: -0.6, altitude: 0.9, speed: 300)
                if kind == .drafting || kind == .highlighter || kind == .chisel {
                    factor *= 0.35 + 0.65 * min(1, min(t, 1 - t) * 6)
                }
                let radius = min(base * factor / 2, size.height * 0.46)
                left.append(CGPoint(x: point.x - dy * radius, y: point.y + dx * radius))
                right.append(CGPoint(x: point.x + dy * radius, y: point.y - dx * radius))
            }
            var path = Path()
            path.move(to: left[0])
            for point in left.dropFirst() { path.addLine(to: point) }
            for point in right.reversed() { path.addLine(to: point) }
            path.closeSubpath()
            context.fill(path, with: .color(ink.opacity(Double(kind.alphaShare))))
            if kind == .pencil {
                // Grain: a few paper-coloured flecks over the line.
                var seed: UInt64 = 0x9E3779B97F4A7C15
                for point in points where Int(point.x) % 3 == 0 {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let jitter = CGFloat((seed >> 33) % 5) - 2
                    context.fill(Path(ellipseIn: CGRect(x: point.x, y: point.y + jitter, width: 1.4, height: 1.4)),
                                 with: .color(.white.opacity(0.35)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The big sample line in the pen panel: tap it to preview the kind,
/// drag horizontally across it to set the width (C01 横拖调宽), long-press
/// to change kind without opening anything else （长按换种）.
struct OwlPenSampleBar: View {
    let pen: ToolPreset
    let ink: Color
    let paper: Color
    let setWidth: (Double) -> Void
    let switchKind: (OwlPenKind) -> Void
    @State private var dragStartWidth: Double?

    var body: some View {
        OwlPenSampleLine(kind: pen.shownKind, width: pen.width, ink: ink)
            .frame(height: 44)
            .frame(maxWidth: .infinity)
            .background(paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline, lineWidth: 1) }
            .overlay(alignment: .trailing) {
                Text(pen.isHairline ? "发丝线" : "\(pen.widthName) pt")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.textSecondary)
                    .padding(.trailing, Space.x2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { drag in
                        if dragStartWidth == nil { dragStartWidth = pen.width }
                        guard let start = dragStartWidth else { return }
                        // 160 pt of travel doubles/halves-ish across the
                        // useful range; fine at the thin end, coarse broad.
                        let scaled = start * pow(2, Double(drag.translation.width) / 160)
                        let next = start == 0
                            ? max(0, Double(drag.translation.width) / 40)
                            : scaled
                        setWidth(min(max(next, 0), ToolPreset.greatestWidth))
                    }
                    .onEnded { _ in dragStartWidth = nil }
            )
            .contextMenu {
                ForEach(OwlPenKind.allCases) { each in
                    Button {
                        switchKind(each)
                    } label: {
                        if each == pen.shownKind {
                            Label(each.displayName, systemImage: "checkmark")
                        } else {
                            Label(each.displayName, systemImage: each.symbol)
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(pen.kindName)样线，线宽 \(pen.widthName)"))
            .accessibilityHint(Text("横拖调线宽，长按换笔种"))
            .accessibilityIdentifier("editor.tools.pen.sample")
    }
}
