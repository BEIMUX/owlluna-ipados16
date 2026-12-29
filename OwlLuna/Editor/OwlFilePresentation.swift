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

/// This view lives on the editor, outside the transient menus. SwiftUI owns
/// the sheet; the picker owns document selection and provider permissions.
struct OwlEditorDocumentPicker: UIViewControllerRepresentable {
    let request: OwlFilePresentation.Request
    let appeared: (UUID) -> Void
    let finish: (UUID, URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: request.target.types, asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        context.coordinator.observeWindow(of: picker)
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    static func dismantleUIViewController(_ picker: UIDocumentPickerViewController, coordinator: Coordinator) {
        coordinator.observer?.cancel()
        picker.delegate = nil
    }

    @MainActor final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: OwlEditorDocumentPicker
        var observer: Task<Void, Never>?

        init(parent: OwlEditorDocumentPicker) { self.parent = parent }

        func observeWindow(of picker: UIDocumentPickerViewController) {
            observer = Task { @MainActor [weak self, weak picker] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                    guard let self, let picker else { return }
                    if picker.viewIfLoaded?.window != nil {
                        parent.appeared(parent.request.id)
                        return
                    }
                }
            }
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.finish(parent.request.id, urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.finish(parent.request.id, nil)
        }
    }
}
#endif
