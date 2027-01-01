import SwiftUI

/// 对照录屏真图 10、14、17、20 画布左下边缘紧凑页面快捷竖条：
/// 自上而下依次为：`上一页 | 页码(1/N) | 下一页/+加页 | 退子页/链接 | 大纲/页面 | 单页纸张设置 | 文档与页面属性`，并支持一键贴边折叠为微胶囊。
struct ZNLeftEdgePagesBar: View {
    @ObservedObject private var workspace = OwlWorkspaces.shared
    @ObservedObject var session: EditorSession
    var onOpenPageNavigator: () -> Void
    var onGoToPageNumber: () -> Void
    var onOpenPagePaperSettings: () -> Void
    var onOpenProperties: () -> Void

    @AppStorage("znLeftEdgePagesBarCollapsed") private var collapsed = false

    var body: some View {
        if session.mode == .writing {
            if collapsed {
                Button {
                    withAnimation(Motion.quick) { collapsed = false }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "chevron.compact.right")
                            .font(.system(size: 12, weight: .bold))
                        Text("\(session.owlPageNumber)")
                            .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(Color.ink)
                    .frame(width: 22, height: 46)
                    .background(Color.board.opacity(0.94), in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.hairline, lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.1), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("展开左下页面快捷条"))
                .accessibilityIdentifier("editor.leftPagesBar.expand")
            } else {
                let pageNum = session.owlPageNumber
                let pageCount = max(session.owlPageCount, 1)
                let prevIndex = session.owlAdjacentPage(from: session.currentPage, delta: -1)
                let nextIndex = session.owlAdjacentPage(from: session.currentPage, delta: 1)
                let canReturnSubOrLink = session.owlCanGoUp || !session.owlLinkReturnStack.isEmpty

                VStack(spacing: 2) {
                    // 1. 上一页
                    railButton(
                        symbol: "arrow.left.square",
                        label: "上一页",
                        id: "editor.leftPagesBar.prev",
                        disabled: prevIndex == nil
                    ) {
                        if let prevIndex {
                            session.go(to: prevIndex)
                        }
                    }

                    // 2. 当前页码 (1/N)
                    if workspace.current.shows("pageNumber") {
                    Button(action: onGoToPageNumber) {
                        VStack(spacing: 1) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11, weight: .medium))
                            Text("\(pageNum)/\(pageCount)")
                                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.65)
                        }
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 32, height: 34)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("第 \(pageNum) 页，共 \(pageCount) 页，点按跳转页码"))
                    .accessibilityIdentifier("editor.leftPagesBar.pageNumber")
                    }

                    // 3. 下一页 / 末页一键新建加页
                    railButton(
                        symbol: nextIndex == nil && !session.document.isReadOnly ? "doc.badge.plus" : "arrow.right.square",
                        label: nextIndex == nil && !session.document.isReadOnly ? "在当前页后新建一页" : "下一页",
                        id: "editor.leftPagesBar.nextOrAdd",
                        disabled: nextIndex == nil && session.document.isReadOnly
                    ) {
                        if let nextIndex {
                            session.go(to: nextIndex)
                        } else if !session.document.isReadOnly {
                            session.addPage(after: session.currentPage)
                        }
                    }

                    Divider().frame(width: 22)

                    // 4. 退回上级母页或链接前页
                    railButton(
                        symbol: "arrow.up.doc",
                        label: "退回上级页面或上一链接位置",
                        id: "editor.leftPagesBar.exitSubpage",
                        disabled: !canReturnSubOrLink
                    ) {
                        if session.owlCanGoUp {
                            session.leaveSubpage()
                        } else if !session.owlLinkReturnStack.isEmpty {
                            session.owlLinkBack()
                        }
                    }

                    // 5. 页面大纲与缩略图管理器
                    railButton(
                        symbol: "list.bullet.indent",
                        label: "页面大纲与目录",
                        id: "editor.leftPagesBar.outlines"
                    ) {
                        onOpenPageNavigator()
                    }

                    // 6. 单页纸张与留白设置
                    railButton(
                        symbol: "gearshape",
                        label: "当前页纸张设置",
                        id: "editor.leftPagesBar.pageSettings"
                    ) {
                        onOpenPagePaperSettings()
                    }

                    // 7. 页面与文档信息属性
                    railButton(
                        symbol: "info.circle",
                        label: "文档与页面属性",
                        id: "editor.leftPagesBar.properties"
                    ) {
                        onOpenProperties()
                    }

                    // 8. 紧凑折叠钮
                    Button {
                        withAnimation(Motion.quick) { collapsed = true }
                    } label: {
                        Image(systemName: "chevron.compact.left")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.textSecondary)
                            .frame(width: 32, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("收起左下页面快捷条"))
                    .accessibilityIdentifier("editor.leftPagesBar.collapse")
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 2)
                .frame(width: OwlChromeMetrics.BottomControls.railWidth)
                .background(Color.board.opacity(0.95), in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(Color.ink.opacity(0.22), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("editor.leftPagesBar")
            }
        }
    }

    @ViewBuilder
    private func railButton(
        symbol: String,
        label: String,
        id: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        if workspace.current.shows(String(id.split(separator: ".").last ?? "")) {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(disabled ? Color.textSecondary.opacity(0.38) : Color.accentColor)
                .frame(width: 32, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(id)
        }
    }
}
