import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// UIKit's own shutter and review screen. "Use Photo" hands the still
/// straight to this notebook; nothing is written to the Photos library.
struct SystemStillCamera: UIViewControllerRepresentable {
    enum Outcome {
        case image(UIImage)
        case cancelled
        case noImage
        case unavailable
    }

    let finish: (Outcome) -> Void

    static var isAvailable: Bool {
        #if DEBUG
        if LaunchOptions.arguments.contains("-fakeCamera") { return false }
        #endif
        return UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> UIViewController {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            let coordinator = context.coordinator
            Task { @MainActor in coordinator.finishOnce(.unavailable) }
            return UIViewController()
        }
        let camera = UIImagePickerController()
        camera.delegate = context.coordinator
        camera.sourceType = .camera
        camera.mediaTypes = [UTType.image.identifier]
        camera.cameraCaptureMode = .photo
        camera.allowsEditing = false
        camera.modalPresentationStyle = .fullScreen
        return camera
    }

    func updateUIViewController(_ viewController: UIViewController, context: Context) {
        context.coordinator.finish = finish
    }

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var finish: (Outcome) -> Void
        private var finished = false

        init(finish: @escaping (Outcome) -> Void) { self.finish = finish }

        func finishOnce(_ outcome: Outcome) {
            guard !finished else { return }
            finished = true
            finish(outcome)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finishOnce(.cancelled) }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let image = info[.originalImage] as? UIImage else { return finishOnce(.noImage) }
            finishOnce(.image(image))
        }
    }
}
