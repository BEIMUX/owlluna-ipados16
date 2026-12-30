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
    private(set) var submittedID: UUID?

    mutating func open(_ target: OwlFileTarget) {
        guard request == nil else { return }
        let next = Request(target: target)
        request = next
        pendingID = next.id
    }

    /// 在调用 UIKit 前领取一次。系统可能延后展示，不能从同步返回值推断失败。
    mutating func submit(_ id: UUID) -> Bool {
        guard request?.id == id, pendingID == id, submittedID == nil else { return false }
        pendingID = nil
        submittedID = id
        return true
    }

    mutating func appeared(_ id: UUID) {
        if submittedID == id { submittedID = nil }
    }

    mutating func take(_ id: UUID) -> OwlFileTarget? {
        guard let current = request, current.id == id else { return nil }
        request = nil
        pendingID = nil
        submittedID = nil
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
        case .pageFile(_, .all): return [.pdf, .image, .movie, .video] + OwlDocumentImport.types + OwlGoodNotesImport.types
        }
    }
}

/// 请求发出后，系统文件服务可以独立于原菜单、面板和 SwiftUI 视图运行。
@MainActor
final class OwlSystemDocumentPickerCoordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    static let shared = OwlSystemDocumentPickerCoordinator()
    private var active: UIDocumentPickerViewController?
    private var reply: ((Result<[URL], Error>?) -> Void)?

    func open(in window: UIWindow, types: [UTType], multiple: Bool,
              appeared: @escaping () -> Void = {},
              finish: @escaping (Result<[URL], Error>?) -> Void) {
        guard active == nil else { return finish(.failure(OwlDocumentError("请先完成上一次文件选择。"))) }
        let picker = prepare(types: types, multiple: multiple, finish: finish)
        BenchProbes.phase("pickerRequested")
        Task { @MainActor in
            var candidate: UIViewController?
            for _ in 0..<120 {
                try? await Task.sleep(for: .milliseconds(65))
                guard active === picker else { return }
                guard window.windowScene?.activationState == .foregroundActive,
                      !window.isHidden, var host = window.rootViewController else { continue }
                while let next = host.presentedViewController { host = next }
                guard host.viewIfLoaded?.window === window, !host.isBeingPresented, !host.isBeingDismissed,
                      host.transitionCoordinator == nil, !(host is UIAlertController),
                      !(host is UIDocumentPickerViewController) else { candidate = nil; continue }
                guard candidate === host else { candidate = host; continue }
                host.present(picker, animated: true) { [weak self, weak picker] in
                    guard let self, let picker, self.active === picker else { return }
                    BenchProbes.phase("pickerPresented")
                    appeared()
                }
                picker.presentationController?.delegate = self
                return
            }
            complete(picker, .failure(OwlDocumentError("文件浏览器未能打开，请关闭其他弹窗后重试。")))
        }
    }

    // 备份目录需要写入原位置，所有文件都以副本形式导入。
    private func prepare(types: [UTType], multiple: Bool, finish: @escaping (Result<[URL], Error>?) -> Void) -> UIDocumentPickerViewController {
        let picker = types == [.folder]
            ? UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
            : UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = multiple
        picker.modalPresentationStyle = .formSheet
        picker.delegate = self
        active = picker
        reply = finish
        return picker
    }

    private func complete(_ picker: UIDocumentPickerViewController, _ result: Result<[URL], Error>?) {
        guard active === picker else { return }
        let finish = reply
        active = nil
        reply = nil
        BenchProbes.phase("pickerDismissed")
        finish?(result)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard !urls.isEmpty else { return complete(controller, .failure(OwlDocumentError("未收到所选文件，请重新选择。"))) }
        complete(controller, .success(urls))
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { complete(controller, nil) }
    func presentationControllerDidDismiss(_ controller: UIPresentationController) {
        guard let picker = controller.presentedViewController as? UIDocumentPickerViewController else { return }
        complete(picker, nil)
    }
}

private struct OwlPickerWindow: UIViewRepresentable {
    let start: @MainActor (UIWindow) -> Void
    final class Anchor: UIView {
        var open: (@MainActor (UIWindow) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window, let open else { return }
            self.open = nil
            Task { @MainActor in open(window) }
        }
    }
    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        view.open = start
        return view
    }
    func updateUIView(_ view: Anchor, context: Context) {}
}

struct OwlEditorDocumentPicker: View {
    let request: OwlFilePresentation.Request
    let submit: (UUID) -> Bool
    let appeared: (UUID) -> Void
    let finish: (UUID, URL?) -> Void
    var failure: (String) -> Void = { _ in }
    var body: some View {
        OwlPickerWindow { window in
            guard submit(request.id) else { return }
            OwlSystemDocumentPickerCoordinator.shared.open(in: window, types: request.target.types, multiple: false,
                appeared: { appeared(request.id) }) { result in
                if case .failure(let error)? = result { failure(error.localizedDescription) }
                finish(request.id, try? result?.get().first)
            }
        }
    }
}

private struct OwlFileModifier: ViewModifier {
    @Binding var presented: Bool
    let types: [UTType]
    let multiple: Bool
    let receive: (Result<[URL], Error>) -> Void
    @State private var problem: String?
    @State private var pending = false

    func body(content: Content) -> some View {
        content.background {
            if presented {
                OwlPickerWindow { window in
                    guard presented, !pending else { return }
                    pending = true
                    OwlSystemDocumentPickerCoordinator.shared.open(in: window, types: types, multiple: multiple) { result in
                        if case .failure(let error)? = result { problem = error.localizedDescription }
                        if case .success(let urls)? = result { receive(.success(urls)) }
                        presented = false
                        pending = false
                    }
                }
            }
        }.notice("无法选择文件", message: $problem)
    }
}

extension View {
    func owlFilePicker(isPresented: Binding<Bool>, allowedContentTypes: [UTType], allowsMultipleSelection: Bool,
                       onCompletion: @escaping (Result<[URL], Error>) -> Void) -> some View {
        modifier(OwlFileModifier(presented: isPresented, types: allowedContentTypes,
                                 multiple: allowsMultipleSelection, receive: onCompletion))
    }
    func owlFilePicker(isPresented: Binding<Bool>, allowedContentTypes: [UTType],
                       onCompletion: @escaping (Result<URL, Error>) -> Void) -> some View {
        owlFilePicker(isPresented: isPresented, allowedContentTypes: allowedContentTypes, allowsMultipleSelection: false) {
            onCompletion($0.map { $0[0] })
        }
    }
}
#endif
