import SwiftUI
import UIKit

/// 数据描述，不创建 SwiftUI 输入框或额外的模态宿主。
struct OwlAlertPart {
    enum Kind { case field, action, message }
    let kind: Kind
    let label: String
    var value: Binding<String>?
    var secure = false
    var keyboard = UIKeyboardType.default
    var role = UIAlertAction.Style.default
    var perform: @MainActor () -> Void = {}
    var blocked = false
    var identifier: String?

    func disabled(_ flag: Bool) -> Self { var copy = self; copy.blocked = flag; return copy }
    func keyboardType(_ type: UIKeyboardType) -> Self { var copy = self; copy.keyboard = type; return copy }
    func accessibilityIdentifier(_ id: String) -> Self { var copy = self; copy.identifier = id; return copy }
}

func OwlField(_ title: String, text: Binding<String>, secure: Bool = false) -> OwlAlertPart {
    OwlAlertPart(kind: .field, label: title, value: text, secure: secure)
}
func OwlAction(_ title: String, role: UIAlertAction.Style = .default,
               action: @escaping @MainActor () -> Void) -> OwlAlertPart {
    OwlAlertPart(kind: .action, label: title, role: role, perform: action)
}
func OwlMessage(_ message: String) -> OwlAlertPart { OwlAlertPart(kind: .message, label: message) }

@resultBuilder
enum OwlAlertBuilder {
    static func buildExpression(_ part: OwlAlertPart) -> [OwlAlertPart] { [part] }
    static func buildBlock(_ groups: [OwlAlertPart]...) -> [OwlAlertPart] { groups.flatMap { $0 } }
    static func buildOptional(_ group: [OwlAlertPart]?) -> [OwlAlertPart] { group ?? [] }
    static func buildEither(first: [OwlAlertPart]) -> [OwlAlertPart] { first }
    static func buildEither(second: [OwlAlertPart]) -> [OwlAlertPart] { second }
    static func buildArray(_ groups: [[OwlAlertPart]]) -> [OwlAlertPart] { groups.flatMap { $0 } }
}

extension View {
    @MainActor
    func notice(_ title: String, isPresented: Binding<Bool>, message: String? = nil,
                @OwlAlertBuilder content: () -> [OwlAlertPart]) -> some View {
        // 未弹出的行不需要 UIKit 视图。只增减背景锚点，保持宿主的身份和焦点。
        background {
            if isPresented.wrappedValue {
                OwlAlertAnchor(title: title, flag: isPresented, message: message, parts: content())
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
    @MainActor
    func notice(_ title: String, message: Binding<String?>) -> some View {
        notice(title, isPresented: Binding(isPresent: message), message: message.wrappedValue) {
            OwlAction("好", role: .cancel) {}
        }
    }
}

private struct OwlAlertAnchor: UIViewRepresentable {
    let title: String
    let flag: Binding<Bool>
    let message: String?
    let parts: [OwlAlertPart]
    var actions: [OwlAlertPart] { parts.filter { $0.kind == .action } }
    var detail: String? { parts.first { $0.kind == .message }?.label ?? message }
    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ view: Marker, context: Context) {
        view.request = flag.wrappedValue ? self : nil
        OwlSystemAlertPresenter.shared.update(view)
    }
    static func dismantleUIView(_ view: Marker, coordinator: ()) {
        view.request = nil
        OwlSystemAlertPresenter.shared.update(view)
    }
    final class Marker: UIView {
        var request: OwlAlertAnchor?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            OwlSystemAlertPresenter.shared.update(self)
        }
    }
}

/// 锚点绑定所属窗口。菜单退出、前一个系统框退出和下一个呈现串行进行。
@MainActor
final class OwlSystemAlertPresenter {
    static let shared = OwlSystemAlertPresenter()
    private typealias Marker = OwlAlertAnchor.Marker
    private var queue: [Marker] = []
    private weak var active: Marker?
    private weak var alert: UIAlertController?
    private weak var candidate: UIViewController?
    private var pending = false
    private var finishing = false

    fileprivate func update(_ view: OwlAlertAnchor.Marker) {
        if active === view, let alert {
            guard !finishing else { return }
            guard let data = view.request, view.window != nil else {
                finishing = true
                alert.dismiss(animated: true) { self.finished() }
                return
            }
            // 输入变化由原绑定驱动校验，不重建文本框或重置插入点。
            if alert.message != data.detail { alert.message = data.detail }
            for (action, spec) in zip(alert.actions, data.actions) { action.isEnabled = !spec.blocked }
            return
        }
        if view.request == nil || view.window == nil {
            queue.removeAll { $0 === view }
        } else if !queue.contains(where: { $0 === view }) {
            queue.append(view)
        }
        schedule()
    }

    private func finished() {
        active = nil
        alert = nil
        candidate = nil
        finishing = false
        schedule()
    }

    private func schedule() {
        guard !pending, !finishing, alert == nil, !queue.isEmpty else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            self.pending = false
            self.advance()
        }
    }

    private func advance() {
        queue.removeAll { $0.window == nil || $0.request?.flag.wrappedValue != true }
        guard !finishing, alert == nil, let index = queue.firstIndex(where: {
            $0.window?.windowScene?.activationState == .foregroundActive
        }) else {
            if !queue.isEmpty { schedule() }
            return
        }
        let view = queue[index]
        guard let window = view.window, var top = window.rootViewController,
              let request = view.request else { return schedule() }
        while let next = top.presentedViewController { top = next }
        guard !(top is UIAlertController), !(top is UIDocumentPickerViewController),
              !top.isBeingPresented, !top.isBeingDismissed, top.transitionCoordinator == nil,
              top.viewIfLoaded?.window === window else {
            candidate = nil
            return schedule()
        }
        guard candidate === top else { candidate = top; return schedule() }
        candidate = nil
        queue.remove(at: index)
        let alert = UIAlertController(title: request.title, message: request.detail, preferredStyle: .alert)
        self.alert = alert
        active = view
        for spec in request.parts where spec.kind == .field {
            alert.addTextField { field in
                field.placeholder = spec.label
                field.text = spec.value?.wrappedValue
                field.keyboardType = spec.keyboard
                field.isSecureTextEntry = spec.secure
                field.autocorrectionType = .no
                field.autocapitalizationType = .none
                field.accessibilityIdentifier = spec.identifier
                field.addAction(UIAction { [weak field] _ in
                    spec.value?.wrappedValue = field?.text ?? ""
                }, for: .editingChanged)
            }
        }
        for (i, spec) in request.actions.enumerated() {
            let action = UIAlertAction(title: spec.label, style: spec.role) { [weak self, weak view] _ in
                self?.complete(view, at: i)
            }
            action.accessibilityIdentifier = spec.identifier
            action.isEnabled = !spec.blocked
            alert.addAction(action)
        }
        if alert.actions.isEmpty {
            alert.addAction(UIAlertAction(title: "好", style: .cancel) { [weak self, weak view] _ in
                self?.complete(view, at: -1)
            })
        }
        top.present(alert, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak view, weak alert] in
            guard let view, self.active === view, !self.finishing,
                  alert?.presentingViewController == nil else { return }
            self.finished()
            self.update(view)
        }
    }

    private func complete(_ view: Marker?, at index: Int) {
        guard !finishing, let view, active === view, let request = view.request else { return }
        finishing = true
        let actions = request.actions
        view.request = nil
        // UIKit 自动关闭。先保留当前被编辑对象，动作完成后再清理源绑定。
        func settled() {
            if let alert, alert.presentingViewController != nil || alert.isBeingDismissed {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { settled() }
                return
            }
            if actions.indices.contains(index) { actions[index].perform() }
            if request.flag.wrappedValue { request.flag.wrappedValue = false }
            finished()
        }
        DispatchQueue.main.async { settled() }
    }
}

extension Binding where Value == Bool {
    /// True while `optional` holds a value; set to false, it clears it.
    @MainActor
    init<Wrapped>(isPresent optional: Binding<Wrapped?>) {
        self.init(get: { optional.wrappedValue != nil }, set: { if !$0 { optional.wrappedValue = nil } })
    }
}
