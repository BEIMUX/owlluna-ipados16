import SwiftUI

/// The navigator's top bar while pages are being selected: Select All or Deselect All, Invert, the count,
/// and Done, which stops selecting (取消).
struct PageSelectionTopBar: ToolbarContent {
    let count: Int
    let everything: Bool
    /// Select All in words where the bar has room, its symbol where it hasn't.
    let words: Bool
    let selectAll: () -> Void
    let deselectAll: () -> Void
    let invert: () -> Void
    let done: () -> Void
    let doneWidth: (CGFloat) -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            HStack(spacing: Space.x2) {
            Group {
                let button = Button { everything ? deselectAll() : selectAll() } label: {
                    Label { everything ? Text("Deselect All") : Text("Select All") } icon: {
                        Image(systemName: everything ? "rectangle.stack" : "checkmark.rectangle.stack")
                    }
                }
                if words {
                    button.labelStyle(.titleOnly).buttonStyle(.owlLuna(.secondary, inBar: true))
                } else {
                    button.buttonStyle(.plateIcon)
                }
            }
            .accessibilityHint(everything ? Text("Deselects every page") : Text("Selects every page"))
            .accessibilityIdentifier("navigator.selection.all")
            Button(action: invert) { Label("Invert Selection", systemImage: "arrow.triangle.2.circlepath") }
                .buttonStyle(.plateIcon)
                .accessibilityHint(Text("Ticks every page that isn't ticked, and unticks the rest"))
                .accessibilityIdentifier("navigator.selection.invert")
            }
        }
        .boardBackground()
        ToolbarItem(placement: .principal) {
            PageSelectionCount(count: count)
                .accessibilityIdentifier("navigator.selection.count")
        }
        .boardBackground()
        ToolbarItem(placement: .confirmationAction) {
            Button("Done", action: done)
                .buttonStyle(.owlLuna(.primary, inBar: true))
                .accessibilityLabel(count == 0 ? Text("Done") : Text("\(count) selected, done"))
                .accessibilityHint(Text("Stops selecting pages"))
                .accessibilityIdentifier("navigator.selection.done")
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { doneWidth($0) }
        }
        .boardBackground()
    }
}

/// How many pages are ticked, as the bar's title.
struct PageSelectionCount: View {
    let count: Int

    var body: some View {
        Text("\(count) selected")
            .font(.headline.monospacedDigit())
            .foregroundStyle(Color.ink)
            .lineLimit(1)
            .modifier(BarLimit(active: true))
    }
}

/// The actions at the navigator's foot while pages are being selected: Move, Duplicate, Tags, Export of just
/// the ticked pages and More (insert beside them, bookmark, sub-page level) together, Delete on its own.
struct PageSelectionFootBar: ToolbarContent {
    let count: Int
    let pageCount: Int
    let words: Bool
    let isDuplicating: Bool
    let move: (_ slot: Int, _ announcement: String) -> Void
    let duplicate: () -> Void
    let tag: () -> Void
    let export: (ExportJob.Format) -> Void
    /// Insert a blank page before the first ticked page / after the last.
    let insertBefore: () -> Void
    let insertAfter: () -> Void
    /// Bookmark or unbookmark, offered only while exactly one page is ticked; nil hides it.
    let bookmark: (() -> Void)?
    let bookmarked: Bool
    /// Make the ticked pages sub-pages of the page on show; nil when that page is itself ticked.
    let makeSubpages: (() -> Void)?
    /// Lift ticked sub-pages back to the top level; nil when none of them is one.
    let promote: (() -> Void)?
    let delete: () -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            BarGroup {
                PageMoveMenu(count: count, pageCount: pageCount, words: words, move: move)
                Button(action: duplicate) { PageActionLabel("Duplicate", systemImage: PageAction.duplicate, words: words) }
                    .disabled(isDuplicating)
                    .accessibilityHint(Text("Copies the selected pages after the last of them"))
                    .accessibilityIdentifier("navigator.selection.duplicate")
                Button(action: tag) { PageActionLabel("Tags…", systemImage: PageAction.tags, words: words) }
                    .accessibilityHint(Text("Adds or removes tags on the selected pages"))
                    .accessibilityIdentifier("navigator.selection.tags")
                OwlLunaMenu(count == 1 ? Text("Export Page") : Text("Export \(count) Pages")) {
                    Button { export(.pdf) } label: { Label("PDF", systemImage: "doc.richtext") }
                    Button { export(.html) } label: { Label("HTML", systemImage: "globe") }
                    Button { export(.images) } label: { Label("Images", systemImage: "photo") }
                    Button { export(.svg) } label: { Label("SVG", systemImage: "scribble.variable") }
                    Button { export(.text) } label: { Label("Text", systemImage: "text.alignleft") }
                } label: {
                    PageActionLabel("Export", systemImage: PageAction.export, words: words)
                }
                .accessibilityHint(Text("Exports only the selected pages"))
                .accessibilityIdentifier("navigator.selection.export")
                OwlLunaMenu(Text("More")) {
                    Button(action: insertBefore) { Label("Insert Page Before", systemImage: "arrow.up.doc") }
                    Button(action: insertAfter) { Label("Insert Page After", systemImage: "doc.badge.plus") }
                    if let bookmark {
                        Button(action: bookmark) {
                            Label(bookmarked ? "Remove Bookmark" : "Bookmark",
                                  systemImage: bookmarked ? "bookmark.slash" : "bookmark")
                        }
                    }
                    if makeSubpages != nil || promote != nil { MenuBreak() }
                    if let makeSubpages {
                        Button(action: makeSubpages) { Label("Make Sub-pages of Current Page", systemImage: "arrow.turn.down.right") }
                    }
                    if let promote {
                        Button(action: promote) { Label("Move to Top Level", systemImage: "arrow.turn.up.left") }
                    }
                } label: {
                    PageActionLabel("More", systemImage: PageAction.more, words: words)
                }
                .accessibilityIdentifier("navigator.selection.more")
            }
            .disabled(count == 0)
            Spacer()
            BarGroup {
                Button(role: .destructive, action: delete) { PageActionLabel("Delete", systemImage: PageAction.delete, words: words) }
                    .accessibilityHint(Text("Asks before deleting the selected pages"))
                    .accessibilityIdentifier("navigator.selection.delete")
            }
            .disabled(count == 0)
        }
        .boardBackground()
    }
}

enum PageAction {
    static let move = "arrow.up.arrow.down"
    static let duplicate = "plus.square.on.square"
    static let tags = "tag"
    static let export = "square.and.arrow.up"
    static let more = "ellipsis.circle"
    static let delete = "trash"
}

/// A foot-bar action: its word beside its symbol where there is room, the symbol alone where not. Its name is read out either way.
/// The word is always ink: tomato, which Delete's symbol wears, is too faint on the bar for text.
struct PageActionLabel: View {
    let title: LocalizedStringKey
    let systemImage: String
    let words: Bool

    init(_ title: LocalizedStringKey, systemImage: String, words: Bool) {
        self.title = title
        self.systemImage = systemImage
        self.words = words
    }

    var body: some View {
        if words {
            Label { Text(title).foregroundStyle(Color.ink) } icon: { Image(systemName: systemImage) }
                .labelStyle(.titleAndIcon)
                .font(.callout.weight(.medium))
                .imageScale(.medium)
        } else {
            Label(title, systemImage: systemImage)
        }
    }
}

/// The foot bar in words, laid out off screen to tell whether they fit.
struct PageSelectionFootMeasure: View {
    var body: some View {
        HStack(spacing: Space.x4) {
            BarGroup {
                Button {} label: { PageActionLabel("Move", systemImage: PageAction.move, words: true) }
                Button {} label: { PageActionLabel("Duplicate", systemImage: PageAction.duplicate, words: true) }
                Button {} label: { PageActionLabel("Tags…", systemImage: PageAction.tags, words: true) }
                Button {} label: { PageActionLabel("Export", systemImage: PageAction.export, words: true) }
                Button {} label: { PageActionLabel("More", systemImage: PageAction.more, words: true) }
            }
            BarGroup {
                Button(role: .destructive) {} label: { PageActionLabel("Delete", systemImage: PageAction.delete, words: true) }
            }
        }
        .fixedSize()
    }
}

/// Holds first responder while pages are selected, as the page stack's anchor does under the sheet, so Escape ends selecting,
/// ⌘A selects every page, Delete asks to delete and ⌘Z undoes. A card, a notice or a sheet over the navigator takes the keys instead.
struct PageSelectionKeys: UIViewRepresentable {
    let everything: Bool
    let canDelete: Bool
    let undoManager: UndoManager
    let selectAll: () -> Void
    let done: () -> Void
    let delete: () -> Void
    /// Called once the keys are let go, for the editor to take them back.
    let released: () -> Void

    func makeUIView(context: Context) -> KeyHolder { KeyHolder() }

    func updateUIView(_ view: KeyHolder, context: Context) {
        view.everything = everything
        view.canDelete = canDelete
        view.documentUndo = undoManager
        view.onSelectAll = selectAll
        view.onDone = done
        view.onDelete = delete
        view.onRelease = released
    }

    static func dismantleUIView(_ view: KeyHolder, coordinator: ()) {
        view.resignFirstResponder()
        let release = view.onRelease
        DispatchQueue.main.async { release?() }
    }

    final class KeyHolder: UIView {
        var everything = false
        var canDelete = false
        var onSelectAll: (() -> Void)?
        var onDone: (() -> Void)?
        var onDelete: (() -> Void)?
        var onRelease: (() -> Void)?
        weak var documentUndo: UndoManager?

        override var canBecomeFirstResponder: Bool { true }
        override var undoManager: UndoManager? { documentUndo ?? super.undoManager }

        private var isCovered: Bool {
            var responder = next
            while let current = responder, !(current is UIViewController) { responder = current.next }
            var screen = responder as? UIViewController
            while let parent = screen?.parent { screen = parent }
            return screen?.presentedViewController != nil
        }

        override var keyCommands: [UIKeyCommand]? {
            guard !isCovered else { return [] }
            var commands = [UIKeyCommand(title: String(localized: "Done"), action: #selector(finish), input: UIKeyCommand.inputEscape, modifierFlags: [])]
            if !everything {
                commands.append(UIKeyCommand(title: String(localized: "Select All"), action: #selector(selectEvery), input: "a", modifierFlags: .command))
            }
            if canDelete {
                commands.append(UIKeyCommand(title: String(localized: "Delete"), action: #selector(deletePicked), input: UIKeyCommand.inputDelete, modifierFlags: []))
            }
            for command in commands { command.wantsPriorityOverSystemBehavior = true }
            return commands
        }

        @objc private func finish() { if !isCovered { onDone?() } }

        @objc private func selectEvery() { if !isCovered, !everything { onSelectAll?() } }

        @objc private func deletePicked() { if !isCovered, canDelete { onDelete?() } }

        /// The system's own Select All and Delete, which the menu bar sends for ⌘A and the Delete key.
        override func selectAll(_ sender: Any?) { selectEvery() }

        override func delete(_ sender: Any?) { deletePicked() }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            switch action {
            case #selector(selectAll(_:)): !isCovered && !everything
            case #selector(delete(_:)): !isCovered && canDelete
            default: super.canPerformAction(action, withSender: sender)
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            NotificationCenter.default.removeObserver(self)
            guard window != nil else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(fieldEnded(_:)), name: UITextField.textDidEndEditingNotification, object: nil)
            DispatchQueue.main.async { self.takeKeysBack() }
        }

        /// Takes the keys back once a notice's field is done with them.
        @objc private func fieldEnded(_ note: Notification) {
            if (note.object as? UIView)?.window === window { takeKeysBack() }
        }

        private func takeKeysBack() {
            guard window != nil, !isFirstResponder else { return }
            DispatchQueue.main.async { if self.window != nil { self.becomeFirstResponder() } }
        }
    }
}
