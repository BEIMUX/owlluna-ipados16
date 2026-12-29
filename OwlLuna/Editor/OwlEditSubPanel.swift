import SwiftUI
import PencilKit
import CoreImage
import Vision
import PhotosUI
import PDFKit

// MARK: - Edit Menu sub-panels

struct OwlEditSubPanel: View {
    @ObservedObject var session: EditorSession
    let request: OwlPanelRequest
    var close: () -> Void

    @State private var widthText = ""
    @State private var heightText = ""
    @State private var rotationText = ""
    @State private var lockAspect = true
    @State private var lastSizeAxis: OwlSelectionGeometry.Axis = .width
    @State private var opacity = 1.0
    @State private var commentText = ""
    @State private var pageText = ""
    @State private var linkLabel = ""
    @State private var linkURL = ""
    @State private var loaded = false

    private var title: String {
        switch request {
        case .size: return "尺寸更改"
        case .opacity: return "透明度"
        case .align: return "对齐"
        case .filter, .typeFilter: return "按类型过滤"
        case .options: return "选择选项"
        case .comment: return "评论"
        case .goPage: return "定位页"
        case .migratePage: return "迁移 / 导入页面"
        case .pdfLink: return "链接目标"
        case .saveSymbol: return "保存为素材"
        default: return "编辑"
        }
    }

    var body: some View {
        PanelChrome(fill: Color.board, done: close, progressiveTools: request == .options || request == .typeFilter) {
            Text(title)
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x4) {
                    content
                }
                .padding(Space.x4)
            }
            .frame(width: 360)
            .frame(maxHeight: 560)
        }
        .onAppear(perform: load)
        .accessibilityIdentifier("editor.editMenu.sub.\(request.rawValue)")
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let (_, items) = session.owlTargets() {
            rotationText = OwlSelectionGeometry.display((items.first?.rotation ?? 0) * 180 / .pi)
            opacity = items.first?.owlOpacity ?? 1
        }
        if request == .size, let size = session.owlSelectionSize {
            widthText = OwlSelectionGeometry.display(size.width)
            heightText = OwlSelectionGeometry.display(size.height)
            if session.owlHasLasso { rotationText = "0" }
        }
        commentText = session.selectedItem?.owlComment ?? ""
        if let link = session.selectedItem?.link ?? session.selectedItem?.attachedLink {
            linkLabel = link.label
            if case .web(let url) = link.destination { linkURL = url.absoluteString }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch request {
        case .size: sizeContent
        case .opacity: opacityContent
        case .align: alignContent
        case .filter, .typeFilter: filterContent
        case .options: optionsContent
        case .comment: commentContent
        case .goPage: goPageContent
        case .migratePage: migrateContent
        case .pdfLink: pdfLinkContent
        case .saveSymbol: saveSymbolContent
        default: EmptyView()
        }
    }

    private func field(_ label: String, text: Binding<String>, keyboard: UIKeyboardType = .decimalPad) -> some View {
        HStack(spacing: Space.x3) {
            Text(label).foregroundStyle(Color.ink).frame(width: 72, alignment: .leading)
            TextField(label, text: text)
                .keyboardType(keyboard)
                .padding(.horizontal, Space.x3)
                .frame(minHeight: 42)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
        }
        .font(.subheadline)
    }

    private func applyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.owlLuna(.primary, compact: true))
            .frame(maxWidth: .infinity)
    }

    private var sizeContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            field("宽度 pt", text: Binding(get: { widthText }, set: { widthText = $0; lastSizeAxis = .width }))
            field("高度 pt", text: Binding(get: { heightText }, set: { heightText = $0; lastSizeAxis = .height }))
            Toggle("等比缩放", isOn: $lockAspect).foregroundStyle(Color.ink)
            applyButton("应用尺寸") {
                session.owlResizeTargets(width: OwlPenNumber.value(widthText, range: 0.001...100_000).map { CGFloat($0) },
                                         height: OwlPenNumber.value(heightText, range: 0.001...100_000).map { CGFloat($0) },
                                         lockAspect: lockAspect, last: lastSizeAxis)
                close()
            }
            Divider().overlay(Color.hairline)
            field(session.owlHasLasso ? "相对旋转 °" : "旋转 °", text: $rotationText, keyboard: .numbersAndPunctuation)
            applyButton("应用旋转角") {
                let text = rotationText.replacingOccurrences(of: ",", with: ".")
                guard let degrees = Double(text), degrees.isFinite else { session.owlNotice("请输入有效角度"); return }
                let angle = CGFloat(degrees.truncatingRemainder(dividingBy: 360))
                if session.owlHasLasso { session.owlRotateTargets(degrees: angle) }
                else { session.owlSetRotation(degrees: angle) }
                close()
            }
        }
    }

    private var opacityContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack {
                Text("不透明度").foregroundStyle(Color.ink)
                Spacer()
                Text(opacity.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            Slider(value: $opacity, in: 0.05...1)
            Text("透明度可反复调整，原图文件保持不变。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            applyButton("应用") {
                session.owlSetOpacity(opacity)
                close()
            }
        }
    }

    private var alignContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(spacing: Space.x2) {
                alignButton("左对齐", "align.horizontal.left") { session.owlAlignTargets(.left) }
                alignButton("水平居中", "align.horizontal.center") { session.owlAlignTargets(.centreH) }
                alignButton("右对齐", "align.horizontal.right") { session.owlAlignTargets(.right) }
            }
            HStack(spacing: Space.x2) {
                alignButton("顶对齐", "align.vertical.top") { session.owlAlignTargets(.top) }
                alignButton("垂直居中", "align.vertical.center") { session.owlAlignTargets(.centreV) }
                alignButton("底对齐", "align.vertical.bottom") { session.owlAlignTargets(.bottom) }
            }
            HStack(spacing: Space.x2) {
                alignButton("水平分布", "distribute.horizontal", enabled: session.owlTargetCount > 2) { session.owlDistributeTargets(horizontal: true) }
                alignButton("垂直分布", "distribute.vertical", enabled: session.owlTargetCount > 2) { session.owlDistributeTargets(horizontal: false) }
                alignButton("网格对齐", "grid") { session.owlGridTargets() }
            }
        }
    }

    private func alignButton(_ title: String, _ symbol: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button {
            action()
            close()
        } label: {
            VStack(spacing: Space.x1) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .foregroundStyle(Color.ink)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var filterContent: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("只选中这一类对象；之后套索也只选这一类（取消过滤恢复全部）。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            ForEach(OwlItemKind.all, id: \.key) { kind in
                Button {
                    session.owlFilterSelection(kind: kind.key)
                    close()
                } label: {
                    HStack(spacing: Space.x3) {
                        Image(systemName: kind.symbol).frame(width: 22)
                        Text(kind.name)
                        Spacer()
                        if session.owlTypeFilter == [kind.key] {
                            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        }
                    }
                    .foregroundStyle(Color.ink)
                    .font(.subheadline)
                    .padding(.horizontal, Space.x3)
                    .frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button("取消过滤（全部类型）") {
                session.owlFilterSelection(kind: nil)
                close()
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
        }
    }

    private var optionsContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Toggle("可选中锁定对象", isOn: $session.owlSelectLocked)
                .foregroundStyle(Color.ink)
            Toggle("只选当前层（套索）", isOn: $session.owlSelectCurrentLayerOnly)
                .foregroundStyle(Color.ink)
            Text("类型过滤：全选、过滤与套索只选勾选的类型；不勾选任何类型等于全部。套索设置里是反过来的「可选中种类」开关，改的是同一份过滤。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            ForEach(OwlItemKind.all, id: \.key) { kind in
                Toggle(kind.name, isOn: Binding(
                    get: { session.owlTypeFilter.contains(kind.key) },
                    set: { on in
                        if on { session.owlTypeFilter.insert(kind.key) }
                        else { session.owlTypeFilter.remove(kind.key) }
                    }))
                    .foregroundStyle(Color.ink)
                    .font(.subheadline)
            }
            Text("套索规则、形状（自由/矩形/拖扫）与加选/减选在笔栏的套索设置里。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
    }

    private var commentContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("评论会以气泡贴在对象旁，可再次打开编辑；导出 HTML 时随页面文字一起带出。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            TextEditor(text: $commentText)
                .frame(minHeight: 110)
                .padding(Space.x2)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            applyButton("保存评论") {
                session.owlSetComment(commentText)
                close()
            }
            if !commentText.isEmpty {
                Button("删除评论", role: .destructive) {
                    session.owlSetComment("")
                    close()
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
            }
        }
    }

    private var goPageContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("共 \(session.document.pages.count) 页，当前第 \(session.currentPage + 1) 页。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            field("页码", text: $pageText, keyboard: .numberPad)
            applyButton("定位") {
                if let number = Int(pageText) { session.go(to: number - 1) }
                close()
            }
            HStack(spacing: Space.x2) {
                Button("第一页") { session.go(to: 0); close() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                Button("最后一页") { session.go(to: session.document.pages.count - 1); close() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                Button("今天") { session.owlGoToToday(); close() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
            }
        }
    }

    private var migrateContent: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("点一页：把选中对象迁移过去（原位）；没有选中对象时把那一页的对象导入本页。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            ForEach(Array(session.document.pages.enumerated()), id: \.element.id) { index, page in
                Button {
                    if session.owlHasLasso || session.owlTargets() != nil {
                        session.owlMigrateTargets(toPage: page.id)
                    } else {
                        session.owlImportPageItems(fromPage: page.id)
                    }
                    close()
                } label: {
                    HStack {
                        Text("第 \(index + 1) 页").foregroundStyle(Color.ink)
                        if page.id == session.shownPage?.id {
                            Text("当前页").font(.caption).foregroundStyle(Color.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.textSecondary)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, Space.x3)
                    .frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(page.id == session.shownPage?.id && session.owlTargets() != nil)
            }
        }
    }

    private var pdfLinkContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("改选中链接（包括 PDF 链接）的名称与网址目标；页内目标在「添加链接」里重选。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            field("名称", text: $linkLabel, keyboard: .default)
            field("网址", text: $linkURL, keyboard: .URL)
            applyButton("保存目标") {
                guard let selection = session.owlSingleTarget else { close(); return }
                session.document.updateItems(onPage: selection.pageID,
                                             actionName: String(localized: "编辑链接目标")) { items in
                    guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
                    if var link = items[index].link {
                        link.label = linkLabel.trimmingCharacters(in: .whitespaces)
                        if let url = WebAddress.url(from: linkURL) {
                            link.destination = .web(url)
                        }
                        items[index].content = .link(link)
                    } else if var link = items[index].attachedLink {
                        link.label = linkLabel.trimmingCharacters(in: .whitespaces)
                        if let url = WebAddress.url(from: linkURL) {
                            link.destination = .web(url)
                        }
                        items[index].attachedLink = link
                    }
                }
                session.canvas?.refreshItemViews()
                close()
            }
        }
    }

    private var saveSymbolContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            OwlSymbolSaveView(session: session, didSave: close)
            if let first = OwlSymbolLibrary.saved().first {
                Button("覆盖最近的符号「\(first.name)」") {
                    session.owlOverwriteSymbol(first.id)
                    close()
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
            }
        }
    }
}
