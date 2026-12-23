import SwiftUI

/// A card open on the page for ink: on what the lasso caught, or where bare paper was tapped or held to paste.
struct InkMenu: Equatable {
    /// What it opens beside, in the page view's points.
    var rect: CGRect
    /// Where in the page stack to paste. Nil on caught ink, which the card recolours, widens, cuts, copies, duplicates or deletes.
    var pastePoint: CGPoint?
    /// The clipboard holds a picture, not ink.
    var picture = false
    var hasObjects = false
    var clipDrop: OwlClipDrop?
}

/// Where a pasted picture goes: on the page that was held, or on a page of its own beside it.
enum PicturePlacing {
    case here, pageBefore, pageAfter
}

/// Lies clear over the pages and hangs the ink's card where the page stack says the ink or the tap is.
struct InkCard: View {
    @ObservedObject var session: EditorSession
    @ObservedObject private var library = OwlClipLibrary.shared
    /// Kept while the card closes, so its rows stay as they were until it has gone.
    @State private var last: InkMenu?
    /// The same for how the ink looked, once it has been let go.
    @State private var look: InkLook?

    init(session: EditorSession) { self.session = session }

    var body: some View {
        Color.clear
            .cardMenu((session.inkMenu ?? last)?.picture == true ? Text("Picture")
                      : (session.inkMenu ?? last)?.hasObjects == true ? Text("Lasso Selection") : Text("Ink"),
                      isPresented: Binding(get: { session.inkMenu != nil }, set: { if !$0 { session.inkMenu = nil } }),
                      under: (session.inkMenu ?? last)?.rect ?? .zero) { rows }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .legacyOnChange(of: session.inkMenu) { _, menu in if let menu { last = menu } }
            .legacyOnChange(of: session.inkLook, initial: true) { _, now in if let now { look = now } }
    }

    @ViewBuilder
    private var rows: some View {
        if let menu = session.inkMenu ?? last, let point = menu.pastePoint {
            if session.owlHasObjectClipboard {
                Button { session.owlPaste(at: menu.clipDrop) } label: { Label("粘贴可编辑选区", systemImage: "doc.on.clipboard") }
                    .accessibilityIdentifier("editor.clipboard.pasteObjects")
            }
            if menu.picture {
                Button { session.canvas?.pastePicture(at: point, placing: .here) } label: { Label("Paste Here", systemImage: "doc.on.clipboard") }
                    .accessibilityIdentifier("editor.picture.paste")
                Button { session.canvas?.pastePicture(at: point, placing: .pageBefore) } label: { Label("Paste as Page Before", systemImage: "arrow.up.doc") }
                    .accessibilityIdentifier("editor.picture.pasteBefore")
                Button { session.canvas?.pastePicture(at: point, placing: .pageAfter) } label: { Label("Paste as Page After", systemImage: "arrow.down.doc") }
                    .accessibilityIdentifier("editor.picture.pasteAfter")
            } else if InkClipboard.hasInk {
                Button { session.canvas?.pasteInk(at: point) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                    .accessibilityIdentifier("editor.ink.paste")
            }
            if let drop = menu.clipDrop, !library.index.cards.isEmpty {
                Button {
                    session.inkMenu = nil
                    session.owlClipDrop = drop
                } label: { Label("剪辑库…", systemImage: "film.stack") }
                .accessibilityIdentifier("editor.clipboard.open")
            }
        } else {
            let containsObjects = (session.inkMenu ?? last)?.hasObjects == true
            if !containsObjects, !session.document.isReadOnly, let look = session.inkLook ?? look {
                InkColourRow(session: session, look: look)
                InkWidthRow(session: session, look: look)
                MenuBreak()
            }
            if !session.document.isReadOnly {
                Button { session.owlCutTargets() } label: { Label("Cut", systemImage: "scissors") }
                    .accessibilityIdentifier("editor.ink.cut")
            }
            Button { session.owlCopyTargets() } label: { Label("Copy", systemImage: "doc.on.doc") }
                .accessibilityIdentifier("editor.ink.copy")
            Button { session.owlSaveTargetsToClipLibrary() } label: { Label("存入剪辑库", systemImage: "film.stack") }
                .accessibilityIdentifier("editor.clipboard.save")
            Button {
                session.inkMenu = nil
                session.owlPanelRequest = .saveSymbol
            } label: { Label("存为符号", systemImage: "seal") }
            .accessibilityIdentifier("editor.symbols.saveLasso")
            if !session.document.isReadOnly {
                Button { session.canvas?.duplicateInkSelection() } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                    .accessibilityIdentifier("editor.ink.duplicate")
                Button(role: .destructive) { session.canvas?.deleteInkSelection() } label: { Label("Delete", systemImage: "trash") }
                    .accessibilityIdentifier("editor.ink.delete")
            }
        }
    }
}
