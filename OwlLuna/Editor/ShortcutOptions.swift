import SwiftUI

/// Start a private local drag. Keeping the payload types separate avoids crossing collection and shortcut drags.
enum OwlToolbarDrag {
    enum Kind: String {
        case collections = "app.owlluna.local-collection-order"
        case shortcuts = "app.owlluna.local-shortcut-order"
    }

    static func provider(type: Kind) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.rawValue, visibility: .ownProcess) { finish in
            finish(Data(), nil)
            return nil
        }
        return provider
    }
}

/// Visible tools remain mustard tiles, hidden tools plain; drag either kind to another slot.
struct ShortcutOptions: View {
    @ObservedObject var toolbox: Toolbox
    @State private var dragging: ToolExtra?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let count = textSize.isAccessibilitySize ? 1 : 2
        let width: CGFloat = textSize > .accessibility2 ? 440 : 328
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.x2) {
                Text("Shortcuts in the Tray").font(.headline).accessibilityAddTraits(.isHeader)
                Text("轻点显示或隐藏，长按拖动调整顺序。")
                    .font(.caption).foregroundStyle(Color.textSecondary)
                // Natural-width tags: each option's box is as wide as its
                // content, flowing onto the next row (not equal columns).
                OwlFlowLayout(spacing: Space.x2, rowSpacing: Space.x1) {
                    ForEach(Array(toolbox.shortcutOrder.enumerated()), id: \.element.id) { index, extra in
                        tile(extra, index: index)
                    }
                }
                Divider()
                Text("右上角工具").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ShortcutTag(extra: .layers, isShown: toolbox.extras.contains(.layers), fills: count == 1) {
                    toolbox.setExtra(.layers, shown: !toolbox.extras.contains(.layers))
                }
                .accessibilityIdentifier("editor.tools.shortcut.layers")
                Text("Shapes draws a line, arrow, circle, rectangle or triangle where you drag. Or draw one by hand and rest the pen a moment before lifting to straighten it.")
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Space.x3)
            .padding(.vertical, Space.x2)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(minWidth: 320, idealWidth: width, maxWidth: width, idealHeight: 420, maxHeight: 490, alignment: .leading)
    }

    private func tile(_ extra: ToolExtra, index: Int) -> some View {
        let shown = toolbox.extras.contains(extra)
        return ShortcutDropTile(extra: extra, isShown: shown, toggle: { toolbox.setExtra(extra, shown: !shown) }) {
            dragging = extra
            return OwlToolbarDrag.provider(type: .shortcuts)
        } drop: {
            guard let source = dragging else { return false }
            dragging = nil
            guard let from = toolbox.shortcutOrder.firstIndex(of: source),
                  let to = toolbox.shortcutOrder.firstIndex(of: extra) else { return false }
            toolbox.reorderShortcuts(IndexSet(integer: from), to: to > from ? to + 1 : to)
            return true
        }
        .accessibilityIdentifier("editor.tools.shortcut.\(extra.rawValue)")
        .accessibilityActions {
            if index > 0 {
                Button("上移工具") { toolbox.reorderShortcuts(IndexSet(integer: index), to: index - 1) }
            }
            if index + 1 < toolbox.shortcutOrder.count {
                Button("下移工具") { toolbox.reorderShortcuts(IndexSet(integer: index), to: index + 2) }
            }
        }
    }
}

private struct ShortcutDropTile: View {
    let extra: ToolExtra
    let isShown: Bool
    let toggle: () -> Void
    let drag: () -> NSItemProvider
    let drop: () -> Bool
    @State private var targeted = false

    var body: some View {
        ShortcutTag(extra: extra, isShown: isShown, fills: false, action: toggle)
            .overlay {
                if targeted {
                    RoundedRectangle.plate.strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onDrag(drag)
            .onDrop(of: [OwlToolbarDrag.Kind.shortcuts.rawValue], isTargeted: $targeted) { _ in drop() }
    }
}

/// A shortcut as a tag: mustard with a check mark while it stands in the tray, plain with a plus while it doesn't.
/// A plain tag is paper by day and a well at night.
private struct ShortcutTag: View {
    let extra: ToolExtra
    let isShown: Bool
    /// The whole width, with the name on as many lines as it needs.
    let fills: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let night = scheme == .dark
        let shape = RoundedRectangle.plate
        Button(action: action) {
            HStack(spacing: Space.x2) {
                Image(systemName: extra.symbol).font(.footnote.weight(.semibold))
                Text(extra.title)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: fills ? .infinity : nil, alignment: .leading)
                Image(systemName: isShown ? "checkmark" : "plus").font(.caption.weight(.bold)).opacity(isShown ? 1 : 0.6)
            }
            .foregroundStyle(isShown ? Color.onMustard : night ? Color.ink : Color.labelInk)
            .padding(.horizontal, Space.x3)
            .padding(.vertical, Space.x1)
            .frame(minHeight: 32)
            .background(isShown ? Color.mustard : ToolSwatch.paper(onDark: false, night: night), in: shape)
            .overlay { shape.strokeBorder(Color.hairline, lineWidth: 1) }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(extra.title)
        .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
    }
}


/// Left-aligned flow: subviews keep their natural size and wrap by row.
struct OwlFlowLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + rowSpacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + rowSpacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
