import SwiftUI

/// Bold, italic and underline, each with its place in a text box and its key.
enum TextEmphasis: String, CaseIterable, Identifiable {
    case bold, italic, underline

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .underline: "Underline"
        }
    }

    var key: KeyEquivalent {
        switch self {
        case .bold: "b"
        case .italic: "i"
        case .underline: "u"
        }
    }

    var path: WritableKeyPath<TextBox, Bool> {
        switch self {
        case .bold: \.isBold
        case .italic: \.isItalic
        case .underline: \.isUnderlined
        }
    }
}

/// The arrange bar offers a few quick toggles when there is room. Its style
/// shortcut opens the same in-place editor and strip used for typing.
struct TextStyleControls: View {
    @ObservedObject var session: EditorSession
    let box: TextBox
    let roomy: Bool
    let shortcuts: Bool

    var body: some View {
        HStack(spacing: 0) {
            if roomy {
                ForEach(TextEmphasis.allCases) { emphasis in
                    let on = box[keyPath: emphasis.path]
                    Button { session.updateText { $0[keyPath: emphasis.path].toggle() } } label: {
                        Label(emphasis.title, systemImage: emphasis.rawValue)
                    }
                    .background { if on { RoundedRectangle.thumb.fill(Color.well).padding(.horizontal, 3).padding(.vertical, 5) } }
                    .keyboardShortcut(shortcuts ? KeyboardShortcut(emphasis.key) : nil)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("editor.arrange.\(emphasis.rawValue)")
                }
            }
            Button { session.canvas?.editText() } label: { Label("Text Style", systemImage: "textformat.size") }
                .accessibilityIdentifier("editor.arrange.style")
        }
        .background {
            if shortcuts && !roomy {
                ForEach(TextEmphasis.allCases) { emphasis in
                    Button(emphasis.title) { session.updateText { $0[keyPath: emphasis.path].toggle() } }
                        .keyboardShortcut(KeyboardShortcut(emphasis.key))
                }
                .hidden()
                .accessibilityHidden(true)
            }
        }
    }
}

/// A kind of list as an icon. The dashes are drawn here, longer than the symbol's, which are too near its bullets to tell apart.
struct ListIcon: View {
    let list: TextBox.List?

    var body: some View {
        if list == .dash {
            Image(systemName: TextBox.List.bullet.symbol)
                .hidden()
                .overlay { DashedLines().fill().flipsForRightToLeftLayoutDirection(true) }
        } else {
            Image(systemName: list?.symbol ?? "text.alignleft")
        }
    }

    private struct DashedLines: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let marks = rect.insetBy(dx: rect.width * 0.1, dy: 0)
            let thick = max(rect.height * 0.11, 1), dash = marks.width * 0.27, words = marks.width * 0.42
            for row in [0.16, 0.5, 0.84] {
                let y = marks.minY + marks.height * row - thick / 2, round = CGSize(width: thick / 2, height: thick / 2)
                path.addRoundedRect(in: CGRect(x: marks.minX, y: y, width: dash, height: thick), cornerSize: round)
                path.addRoundedRect(in: CGRect(x: marks.minX + words, y: y, width: marks.width - words, height: thick), cornerSize: round)
            }
            return path
        }
    }
}

/// What a segment that is on stands on, as `OwlLunaSegmentedPicker` draws its chosen one.
struct SegmentThumb: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle.thumb
        Color.clear
            .board(in: shape)
            .overlay { if scheme == .dark { shape.fill(Color.ink.opacity(0.10)) } }
            .overlay { if contrast == .increased { shape.strokeBorder(Color.inkSecondary, lineWidth: 1) } }
            .padding(4)
    }
}
