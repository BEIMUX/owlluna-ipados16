import SwiftUI
import PencilKit
import CoreImage
import Vision
import PhotosUI
import PDFKit

// MARK: - Wiring presentation boxes (F02/F03/G02/D03)

struct OwlMaskTarget: Identifiable {
    let id = UUID()
    let item: PageItem
    let pageID: UUID
}

struct OwlGrabState: Identifiable {
    let id = UUID()
    let page: NotebookPage
    let ink: PKDrawing
}

struct OwlWordBox: Identifiable {
    let id = UUID()
    let word: String
}

enum OwlLongPressKind: Identifiable {
    case selection, blank
    var id: String { self == .selection ? "selection" : "blank" }
}

/// Hosts a UIKit controller (dictionary lookup) in SwiftUI.
struct OwlControllerBox: UIViewControllerRepresentable {
    let controller: UIViewController
    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

/// Present the current session's clip picker, object long press and text
/// note actions even while the edit menu is closed.
struct OwlEditorWiringHost: View {
    @ObservedObject var session: EditorSession
    private var longPressKind: OwlLongPressKind? {
        get { session.owlLongPressMenu }
        nonmutating set { session.owlLongPressMenu = newValue }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let longPressKind {
                VStack(alignment: .leading, spacing: Space.x2) {
                    HStack {
                        Text(longPressKind == .selection ? "对象" : "页面")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button("关闭") { self.longPressKind = nil }
                    }
                    menu(longPressKind)
                }
                .padding(Space.x3)
                .frame(maxWidth: 460)
                .background(Color.board, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                .background { OwlOutsideTouch { self.longPressKind = nil } }
                .padding(Space.x3)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(longPressKind != nil)
        .sheet(item: $session.owlClipDrop) { target in
            OwlClipLibraryView(session: session, drop: target)
        }
        .onReceive(NotificationCenter.default.publisher(for: OwlObjectLongPress.note)) { note in
            guard let origin = note.object as? EditorSession, origin === session else { return }
            if let itemID = note.userInfo?[OwlObjectLongPress.itemIDKey] as? UUID,
               let page = session.document.pages.first(where: { page in
                   page.hasItems && page.items.contains { $0.id == itemID }
               }) {
                session.owlReselect(pageID: page.id, ids: [itemID])
                longPressKind = .selection
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: OwlTextNoteRequest.note)) { note in
            let kind = note.userInfo?[OwlTextNoteRequest.kindKey] as? String ?? ""
            if let box = note.userInfo?[OwlTextNoteRequest.selectionKey] as? OwlTextSelectionBox,
               let pageID = note.userInfo?[OwlTextNoteRequest.pageIDKey] as? UUID {
                session.owlEditNotice = OwlTextNoteApply.apply(
                    kind: kind, selection: box.selection, pageID: pageID, session: session,
                    comment: note.userInfo?[OwlTextNoteRequest.commentKey] as? String ?? "")
            } else {
                // Kind only: the line rects stayed with the canvas.
                session.owlEditNotice = String(
                    localized: "选字标注需要页面画布提供选区行框；请在选字栏里点标注，或等画布接上通知")
            }
        }
    }

    @ViewBuilder
    private func menu(_ kind: OwlLongPressKind) -> some View {
        switch kind {
        case .selection:
            OwlSelectionLongPressMenu(
                cut: { session.owlCutTargets(); longPressKind = nil },
                copy: { session.owlCopyTargets(); longPressKind = nil },
                copyAsImage: { session.owlCopyTargets(asImage: true); longPressKind = nil },
                duplicateInPlace: { session.owlDuplicateInPlaceTargets(); longPressKind = nil },
                saveToLibrary: { session.owlSaveTargetsToClipLibrary(); longPressKind = nil },
                more: {
                    longPressKind = nil
                    session.owlPanelRequest = .editMenu
                })
        case .blank:
            OwlBlankLongPressMenu(
                canPaste: session.owlCanPaste,
                paste: { session.owlPaste(); longPressKind = nil },
                insert: { longPressKind = nil; session.owlClipDrop = session.owlClipCentre() },
                newText: { longPressKind = nil; session.setTextPlacement(true) },
                pageActions: {
                    longPressKind = nil
                    session.owlPanelRequest = .editMenu
                })
        }
    }
}
