import Foundation

enum OwlFileFilter: Equatable {
    case all, pdf, image, word
}

enum OwlFileTarget: Equatable {
    case libraryVideo
    case pageVideo(UUID)
    case pageFile(UUID, OwlFileFilter)
}

/// Keeps the document picker's target immutable through dismissal, including
/// when the user immediately reopens the same picker from a different page.
struct OwlFilePresentation {
    struct Request: Identifiable {
        let id = UUID()
        let target: OwlFileTarget
    }
    private(set) var request: Request?
    private(set) var pendingID: UUID?

    mutating func open(_ target: OwlFileTarget) {
        guard request == nil else { return }
        let next = Request(target: target)
        request = next
        pendingID = next.id
    }

    mutating func appeared(_ id: UUID) {
        if pendingID == id { pendingID = nil }
    }

    mutating func take(_ id: UUID) -> OwlFileTarget? {
        guard let current = request, current.id == id else { return nil }
        request = nil
        pendingID = nil
        return current.target
    }

    mutating func cancel(_ id: UUID) { _ = take(id) }

    mutating func expire(_ id: UUID) -> Bool {
        guard pendingID == id else { return false }
        cancel(id)
        return true
    }
}

#if canImport(UIKit) && canImport(SwiftUI)
import UIKit
import SwiftUI
import UniformTypeIdentifiers

extension OwlFileTarget {
    var types: [UTType] {
        switch self {
        case .libraryVideo, .pageVideo: return [.movie, .video]
        case .pageFile(_, .word): return OwlDocumentImport.wordTypes
        case .pageFile(_, .pdf): return [.pdf]
        case .pageFile(_, .image): return [.image]
        case .pageFile(_, .all): return [.pdf, .image, .movie, .video] + OwlDocumentImport.types
        }
    }
}

/// A marker in this editor's window. UIKit presents the document picker
/// itself so the provider navigation and dismissal belong to the same controller.
struct OwlEditorDocumentPicker: UIViewRepresentable {
    let request: OwlFilePresentation.Request
    let appeared: (UUID) -> Void
    let finish: (UUID, URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UIView {
        let anchor = UIView()
        anchor.isUserInteractionEnabled = false
        context.coordinator.start(anchor)
        return anchor
    }

    func updateUIView(_ anchor: UIView, context: Context) {}

    static func dismantleUIView(_ anchor: UIView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor final class Coordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
        private let parent: OwlEditorDocumentPicker
        private weak var active: UIDocumentPickerViewController?
        private var task: Task<Void, Never>?

        init(parent: OwlEditorDocumentPicker) { self.parent = parent }

        private func presenter(for anchor: UIView) -> UIViewController? {
            guard let window = anchor.window else { return nil }
            var responder: UIResponder? = anchor
            while let next = responder, !(next is UIViewController) { responder = next.next }
            guard var host = responder as? UIViewController else { return nil }
            while let ancestor = host.parent { host = ancestor }
            guard host.viewIfLoaded?.window === window, host.presentedViewController == nil,
                  !host.isBeingPresented, !host.isBeingDismissed, host.transitionCoordinator == nil else { return nil }
            return host
        }

        func start(_ anchor: UIView) {
            BenchProbes.phase("pickerRequested")
            task = Task { @MainActor [weak self, weak anchor] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                    guard let self, let anchor else { return }
                    guard let host = self.presenter(for: anchor) else { continue }
                    let request = self.parent.request
                    let picker = UIDocumentPickerViewController(forOpeningContentTypes: request.target.types, asCopy: false)
                    picker.allowsMultipleSelection = false
                    picker.modalPresentationStyle = .formSheet
                    picker.delegate = self
                    self.active = picker
                    host.present(picker, animated: true) { [weak self, weak picker] in
                        guard let self, let picker, self.active === picker,
                              picker.viewIfLoaded?.window != nil else { return }
                        #if DEBUG
                        print("IMPORT_PICKER_STATE=system-window-visible")
                        #endif
                        BenchProbes.phase("pickerPresented")
                        self.parent.appeared(request.id)
                    }
                    picker.presentationController?.delegate = self
                    // If a menu won a presentation race, UIKit refuses the
                    // request synchronously. Try again only after it clears.
                    if picker.presentingViewController != nil { return }
                    self.active = nil
                    picker.delegate = nil
                }
            }
        }

        func stop() {
            task?.cancel()
            task = nil
            guard let picker = active else { return }
            active = nil
            picker.delegate = nil
            picker.presentationController?.delegate = nil
            if picker.presentingViewController != nil && !picker.isBeingDismissed {
                picker.dismiss(animated: false)
            }
        }

        private func complete(_ picker: UIDocumentPickerViewController, url: URL?) {
            guard active === picker else { return }
            active = nil
            BenchProbes.phase("pickerDismissed")
            parent.finish(parent.request.id, url)
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            complete(controller, url: urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            complete(controller, url: nil)
        }

        func presentationControllerDidDismiss(_ controller: UIPresentationController) {
            guard let picker = controller.presentedViewController as? UIDocumentPickerViewController else { return }
            complete(picker, url: nil)
        }
    }
}
#endif
