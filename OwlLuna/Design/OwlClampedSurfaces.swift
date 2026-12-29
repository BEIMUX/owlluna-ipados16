import SwiftUI
import UIKit

/// 系统 sheet / alert / More 菜单的中间区钳制。
/// 事实：UIKit 的 sheet 与 alert 位置由系统决定，App 无法把它们钳到
/// 停靠行（顶栏/标签行/顶停靠托盘）以下的中间区；系统 Menu 同样
/// 只保证不超出屏幕，不认中间区。所以规则是：
/// - 有停靠行（panelTopInset > 0）时，一律用 PanelPresenter 的卡片/
///   通知舞台替代呈现，它们走 DockedChrome 同一钳制；
/// - 无停靠行（资料库等）时才用系统 sheet/alert。
/// 分享面板是 popover 形态，可以钳：锚点矩形下移到中间区上沿。

extension View {
    /// 钳制版 sheet：编辑器内（有停靠行）走中间区卡片，
    /// 资料库（无停靠行）走系统 sheet。
    func owlClampedSheet<Content: View>(_ title: LocalizedStringKey,
                                        isPresented: Binding<Bool>,
                                        @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(OwlClampedSheet(title: Text(title), isPresented: isPresented, sheetContent: content))
    }

    @MainActor
    func owlClampedAlert(_ title: String, isPresented: Binding<Bool>, message: String? = nil,
                         @OwlAlertBuilder actions: () -> [OwlAlertPart]) -> some View {
        notice(title, isPresented: isPresented, message: message, content: actions)
    }
}

private struct OwlClampedSheet<SheetContent: View>: ViewModifier {
    let title: Text
    @Binding var isPresented: Bool
    @ViewBuilder var sheetContent: () -> SheetContent
    @Environment(\.panelTopInset) private var topInset
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content anchor: Content) -> some View {
        if topInset > 0 || sizeClass != .compact {
            // 中间区卡片：PanelStage 已按 DockedChrome.floor 钳制顶边，
            // 高度不够时卡内滚动，不长回停靠行。
            anchor.modifier(PanelPresenter(isPresented: $isPresented) {
                PanelChrome(done: { isPresented = false }) { title } content: { sheetContent() }
            })
        } else {
            anchor.sheet(isPresented: $isPresented) {
                sheetContent().presentationBackground(Color.surface)
                    .presentationCornerRadius(Radius.sheet).appModels()
            }
        }
    }
}

/// More 菜单的替代呈现：系统 Menu 无法钳制到中间区，
/// 这里用同一 PanelPresenter 卡片列行，锚在按钮下、顶边钳在中间区。
struct OwlMoreMenu<Label: View, Rows: View>: View {
    @ViewBuilder var label: () -> Label
    @ViewBuilder var rows: (_ close: @escaping () -> Void) -> Rows
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: { label() }
            .accessibilityLabel(Text("更多"))
            .modifier(PanelPresenter(isPresented: $shown) {
                PanelChrome { Text("更多") } content: {
                    VStack(alignment: .leading, spacing: 0) {
                        rows { shown = false }
                    }
                    .frame(minWidth: 240, alignment: .leading)
                }
            })
    }
}

/// 分享面板钳制：UIActivityViewController 在 iPad 上是 popover，
/// 把锚点矩形下移到中间区上沿（floor）以下再呈现，箭头指向 floor 线。
@MainActor
enum OwlClampedSharePresenter {
    static func present(items: [Any], anchorRect: CGRect, topInset: CGFloat) {
        guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first,
              var top = window.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        let controller = UIActivityViewController(activityItems: items,
                                                  applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            var rect = anchorRect
            if topInset > 0, rect.maxY < topInset {
                rect = CGRect(x: rect.minX, y: topInset, width: max(rect.width, 1), height: 1)
            }
            popover.sourceRect = rect
            popover.permittedArrowDirections = [.up]
        }
        top.present(controller, animated: true)
    }
}
