import SwiftUI
import PencilKit
import CoreImage
import Vision
import PhotosUI
import PDFKit

// MARK: - Edit Menu panel (anchored, Build19 style)

/// The full Edit Menu: Cut/Copy/Paste up top, then every category from
/// ZoomNotes' Other list that this app's objects support. Every function is
/// a compact grid cell (icon + small label, four across) under its category,
/// so the whole menu is a short scroll instead of one tall row per function
/// with a long empty run after it. No function is dropped and every tap
/// does exactly what its old row did.
struct OwlEditMenuPanel: View {
    @ObservedObject var session: EditorSession
    var close: () -> Void
    var body: some View {
        OwlEditMenuContent(session: session, close: close, targets: session.owlTargets()?.items ?? [])
    }
}

private struct OwlEditMenuContent: View {
    let session: EditorSession
    var close: () -> Void
    let targets: [PageItem]
    @State private var notice: String?
    @State private var flow = OwlMenuFlow<Destination, OwlGrabState>()
    @State private var loading: Task<Void, Never>?

    private indirect enum Destination: Identifiable {
        case mask(OwlMaskTarget), recognize(UIImage), share(UIImage), lookup(String)
        case clips, gap, longPress(OwlLongPressKind)

        var id: String {
            switch self {
            case .mask: "mask"
            case .recognize: "recognize"
            case .share: "share"
            case .lookup: "lookup"
            case .clips: "clips"
            case .gap: "gap"
            case .longPress(let kind): kind.id
            }
        }
    }

    @State private var query = ""
    @State private var category: SectionID?

    init(session: EditorSession, close: @escaping () -> Void, targets: [PageItem]) {
        self.session = session
        self.close = close
        self.targets = targets
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Space.x2), count: 4)

    private var hasTargets: Bool { !targets.isEmpty }
    private var hasSelection: Bool { hasTargets || session.owlHasLasso }
    private var selectionTitle: String {
        var counts: [String] = []
        let objects = max(targets.count, session.lassoObjectCount)
        if objects > 0 { counts.append("\(objects) 个对象") }
        if session.inkSelectionCount > 0 { counts.append("\(session.inkSelectionCount) 笔") }
        return counts.isEmpty ? "编辑菜单" : "编辑菜单 · 已选 " + counts.joined(separator: "、")
    }
    private var hasImage: Bool { targets.contains { $0.assetFile != nil } }
    private var hasTable: Bool { targets.contains { $0.table != nil } }
    private var hasText: Bool { targets.contains { $0.text != nil } }
    private var anyLocked: Bool { targets.contains { $0.owlLocked } }
    private var grouped: Bool { targets.contains { $0.owlGroupID != nil } }

    // Build each grid separately on iPadOS 16. Avoid one very large nested
    // result-builder value and keep offscreen groups out of initial layout.
    private enum SectionID: CaseIterable, Hashable {
        case mainRow, eHubSection, selectionSection, operationsSection, moreObjectSection, textSection, propertiesSection, pageSection, styleSection, orderSection, transformSection, layersGroupLockSection, tableSection, imageSection, filterSizeAlignSection, indexSection
    }

    private func sectionTitle(_ id: SectionID) -> String {
        switch id {
        case .mainRow: "常用"
        case .eHubSection: "对象"
        case .selectionSection: "选择"
        case .operationsSection: "操作"
        case .moreObjectSection: "更多"
        case .textSection: "文字"
        case .propertiesSection: "属性"
        case .pageSection: "页面"
        case .styleSection: "样式"
        case .orderSection: "顺序"
        case .transformSection: "变换"
        case .layersGroupLockSection: "图层"
        case .tableSection: "表格"
        case .imageSection: "图片"
        case .filterSizeAlignSection: "对齐"
        case .indexSection: "索引"
        }
    }

    /// 逐命令全文检索索引：每分类实际命令名（与各 section 内 row 文案同步维护），
    /// 搜索命中命令名即显示其所属分类（用户 2026-12-24 顺手项）。
    private func sectionCommands(_ id: SectionID) -> [String] {
        switch id {
        case .mainRow: return ["剪切", "拷贝", "粘贴", "删除"]
        case .eHubSection: return ["对象", "图层", "链接"]
        case .selectionSection: return ["全选本页内容", "反选", "按类型过滤", "估算选区大小", "选择选项"]
        case .operationsSection: return ["原位粘贴", "粘贴为图片", "粘贴替换", "拷贝为图片", "抓图", "原位副本", "存入剪辑库", "剪辑库", "长按菜单", "复制", "保存为素材", "符号", "评论", "添加链接", "合并选中文字", "替换为图片", "投影", "挤出", "轮廓长度", "迁移到另一页", "移到新子页面"]
        case .moreObjectSection: return ["几何拆边", "镜像", "文本转手写训练", "清空手写训练", "微移"]
        case .textSection: return ["选字", "插入空隙", "识别本页文字", "拷贝选字", "朗读", "查词", "高亮", "下划线", "删除线", "评论", "加链接"]
        case .propertiesSection: return ["视频时间", "编辑图片", "编辑表格", "符号库", "页面样式", "图层", "PDF 链接目标"]
        case .pageSection: return ["定位页", "Go Page", "跳到今天", "清空本页", "复制页面属性", "加标签页", "子页面", "恢复隐藏对象", "导入其他页内容"]
        case .styleSection: return ["使用所选样式", "应用当前样式", "荧光笔移到最底层", "重置铅笔压感", "透明度"]
        case .orderSection: return ["移到最前", "移到最后", "前移一层", "后移一层"]
        case .transformSection: return ["水平翻转", "垂直翻转", "旋转", "尺寸更改", "微移"]
        case .layersGroupLockSection: return ["移到当前图层", "复制当前图层", "合并未锁定图层", "成组", "取消组", "组为图片", "锁定", "解锁", "解锁所有"]
        case .tableSection: return ["单元格编号", "单元格填日期", "求和", "柱状图", "折线图", "饼图", "提取表格文字", "文字入表"]
        case .imageSection: return ["编辑图片", "裁剪", "扫描校正", "透视", "裁掉透明边", "降低图片分辨率", "合并为图片", "蒙版", "识别图片文字", "OCR", "更新网络图片", "页面背景图", "压缩全文档图片"]
        case .filterSizeAlignSection: return ["对齐", "水平分布", "垂直分布", "网格对齐"]
        case .indexSection: return ["生成自动目录", "生成页面网格", "生成书签网格"]
        }
    }

    private var visibleSections: [SectionID] {
        SectionID.allCases.filter { id in
            (category == nil || category == id)
                && (query.isEmpty
                    || sectionTitle(id).localizedCaseInsensitiveContains(query)
                    || sectionCommands(id).contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.textSecondary)
                TextField("搜索编辑功能（命令或分类）", text: $query)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text("清除搜索"))
                }
            }
            .padding(.horizontal, 8).frame(minHeight: 44)
            .background(Color.well, in: RoundedRectangle.plate)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.x2) {
                    Button("全部") { category = nil }
                        .buttonStyle(.owlLuna(category == nil ? .primary : .secondary, compact: true))
                        .frame(minHeight: 44)
                    ForEach(SectionID.allCases, id: \.self) { id in
                        Button(sectionTitle(id)) { category = category == id ? nil : id }
                            .buttonStyle(.owlLuna(category == id ? .primary : .secondary, compact: true))
                            .frame(minHeight: 44)
                            .accessibilityAddTraits(category == id ? .isSelected : [])
                    }
                }
            }
            if visibleSections.isEmpty {
                Text("没有匹配的命令或分类。").font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
    }

    @inline(never)
    private func sectionView(_ id: SectionID) -> AnyView {
        switch id {
        case .mainRow: return AnyView(mainRow)
        case .eHubSection: return AnyView(eHubSection)
        case .selectionSection: return AnyView(selectionSection)
        case .operationsSection: return AnyView(operationsSection)
        case .moreObjectSection: return AnyView(moreObjectSection)
        case .textSection: return AnyView(textSection)
        case .propertiesSection: return AnyView(propertiesSection)
        case .pageSection: return AnyView(pageSection)
        case .styleSection: return AnyView(styleSection)
        case .orderSection: return AnyView(orderSection)
        case .transformSection: return AnyView(transformSection)
        case .layersGroupLockSection: return AnyView(layersGroupLockSection)
        case .tableSection: return hasTable ? AnyView(tableSection) : AnyView(EmptyView())
        case .imageSection: return hasImage ? AnyView(imageSection) : AnyView(EmptyView())
        case .filterSizeAlignSection: return AnyView(filterSizeAlignSection)
        case .indexSection: return AnyView(indexSection)
        }
    }

    // Keep each iPadOS 16 presentation chain small, including in Debug builds.
    @inline(never) private func menuBody() -> AnyView {
        AnyView(PanelChrome(fill: Color.board, done: close) {
            Text(selectionTitle).accessibilityIdentifier("editor.editMenu.title")
        } content: {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.x3) {
                    if let notice {
                        Text(notice)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.ink)
                            .padding(Space.x3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.well, in: RoundedRectangle.plate)
                    }
                    filterBar
                    ForEach(visibleSections, id: \.self) { id in
                        sectionView(id)
                    }
                }
                .padding(Space.x3)
            }
            // Identify only the scroll view. A modifier on PanelChrome
            // also labels its header children, hiding panel.done from UI tests.
            .accessibilityIdentifier("editor.editMenu.panel")
            // Wide enough for four readable cells; PanelPlacement clamps it
            // to the window and keeps its top below the docked top rows.
            .frame(minWidth: 0, idealWidth: 420, maxWidth: 440, maxHeight: 700)
        }
        .onReceive(session.$owlEditNotice) { value in
            if let value { notice = value }
        }
        )
    }

    @inline(never)
    private func grabView(_ grab: OwlGrabState) -> some View {
            OwlGrabToolView(page: grab.page, ink: grab.ink,
                            assets: session.document.package.assetsDirectory,
                            onInsert: { image, rect, _ in
                                Task { @MainActor in
                                    do {
                                        _ = try await OwlGrab.insert(
                                            image, document: session.document,
                                            pageID: grab.page.id, sourcePageID: grab.page.id,
                                            sourceRect: rect)
                                        session.canvas?.refreshItemViews()
                                        notice = String(localized: "已插入抓图（保留来源页与时间锚点）")
                                        flow.grab = nil
                                    } catch {
                                        notice = OwlMediaFailureCopy.message(
                                            for: error, fallback: String(localized: "抓图插入失败"))
                                    }
                                }
                            },
                            onCopy: { image in
                                UIPasteboard.general.image = image
                                notice = String(localized: "抓图已拷贝")
                                flow.grab = nil
                            },
                            onShare: { image in
                                flow.follow(with: .share(image))
                            },
                            onCancel: { flow.grab = nil })
    }

    @ViewBuilder
    private func destination(_ item: Destination) -> some View {
        switch item {
        case .mask(let target):
            OwlImageMaskPanel(session: session, item: target.item, pageID: target.pageID,
                              close: { flow.sheet = nil })
        case .recognize(let image):
            OwlRecognitionPanel(image: image) { text in
                guard !session.document.isSetAside else { return }
                var textBox = TextBox(string: text)
                textBox.fontSize = 17
                session.addItem(.text(textBox),
                                size: CGSize(width: 320, height: textBox.height(width: 320)),
                                actionName: String(localized: "识别文字副本"))
                notice = String(localized: "已生成可编辑文字副本，原图保留")
                flow.sheet = nil
            }
        case .share(let image): ShareSheet(items: [image])
        case .lookup(let word):
            if let controller = OwlTextActions.lookup(TextSelection(text: word, lines: [])) {
                OwlControllerBox(controller: controller)
            } else {
                Text("没有可查的词").padding()
            }
        case .clips: OwlClipLibraryView(session: session)
        case .gap: OwlInsertGapPanel(session: session, close: { flow.sheet = nil })
        case .longPress(let kind):
            owlLongPressMenu(kind)
                .padding(Space.x3)
                .frame(idealWidth: 420, maxWidth: 440)
        }
    }

    private func dismissed() {
        flow.didDismiss(active: !session.document.isSetAside && session.owlPanelRequest == .editMenu)
    }

    var body: some View {
        menuBody()
            .sheet(item: $flow.sheet, onDismiss: dismissed) { destination($0) }
            .fullScreenCover(item: $flow.grab, onDismiss: dismissed) { grabView($0) }
            .onDisappear {
                // A full-screen capture hides its parent. Keep that route alive.
                loading?.cancel()
                loading = nil
            }
    }

    @State private var showEHub = false

    private var eHubSection: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Button {
                showEHub.toggle()
            } label: {
                HStack(spacing: Space.x2) {
                    Image(systemName: "square.grid.2x2").frame(width: 22)
                    Text("对象 · 图层 · 链接").font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: showEHub ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Space.x2)
                .frame(minHeight: 44)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editor.editMenu.eHub")
            if showEHub {
                OwlEHubView(session: session)
            }
        }
    }

    private func handOff(_ request: OwlPanelRequest) {
        loading?.cancel()
        // Both panels share the same host. Swap its content in place.
        guard !session.document.isSetAside else { return }
        session.owlPanelRequest = request
    }

    private func act(_ action: () -> Void) {
        action()
        notice = session.owlEditNotice
    }

    private var mainRow: some View {
        HStack(spacing: Space.x2) {
            mainButton("剪切", "scissors") { act { session.owlCutTargets() }; close() }
            mainButton("拷贝", "doc.on.doc") { act { session.owlCopyTargets() } }
            mainButton("粘贴", "doc.on.clipboard") { act { session.owlPaste() } }
            mainButton("删除", "trash") { act { session.owlDeleteTargets() }; close() }
        }
    }

    private func mainButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.body)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(Color.ink)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(title == "粘贴" ? !session.owlCanPaste : !hasSelection)
        .opacity((title == "粘贴" ? !session.owlCanPaste : !hasSelection) ? 0.45 : 1)
    }

    private func section(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Text(title).metaStyle(.footnote).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: Space.x2) { rows() }
        }
    }

    /// One function, one grid cell: icon over a small label, in the same
    /// paper plate the main row uses. The full title stays the
    /// accessibility label even where the small label wraps to two lines.
    private func row(_ title: String, _ symbol: String, enabled: Bool = true,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.body).foregroundStyle(Color.ink)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(Color.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, Space.x1)
            .padding(.vertical, Space.x1)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(Text(title))
    }

    private var selectionSection: some View {
        section("选择") {
            row("全选本页内容", "checkmark.circle") { act { session.owlSelectAll() } }
            row("反选", "arrow.left.arrow.right.circle") { act { session.owlToggleSelection() } }
            row("按类型过滤…", "line.3.horizontal.decrease.circle") { handOff(.filter) }
            row("估算选区大小", "internaldrive", enabled: hasSelection) { act { session.owlStorageSize() } }
            row("选择选项…", "slider.horizontal.3") { handOff(.options) }
        }
    }

    private var operationsSection: some View {
        section("操作") {
            row("原位粘贴", "doc.on.clipboard", enabled: session.owlCanPaste) { act { session.owlPaste(inPlace: true) } }
            row("粘贴为图片", "photo.on.rectangle", enabled: session.owlCanPaste) { act { session.owlPasteAsImage() }; close() }
            row("粘贴替换", "arrow.triangle.2.circlepath", enabled: session.owlCanPaste && hasSelection) {
                act { session.owlPaste(replacing: true) }
            }
            row("拷贝为图片", "photo", enabled: hasSelection) { act { session.owlCopyTargets(asImage: true) } }
            row("抓图 Grab（选区转图片进剪贴板）", "camera.viewfinder", enabled: hasTargets) {
                act { session.owlGrabTargets() }
            }
            row("抓图工具（框选本页）", "viewfinder") { openGrabTool() }
            row("原位副本", "plus.square", enabled: hasSelection) { act { session.owlDuplicateInPlaceTargets() } }
            row("存入剪辑库", "film.stack", enabled: hasSelection) { act { session.owlSaveTargetsToClipLibrary() } }
            row("剪辑库…", "film") { flow.present(.clips) }
            row("长按菜单（选中）", "hand.tap", enabled: hasTargets) { flow.present(.longPress(.selection)) }
            row("长按菜单（空白页）", "hand.tap.fill") { flow.present(.longPress(.blank)) }
            row("复制", "plus.square.on.square", enabled: hasSelection) { act { session.owlDuplicateTargets() } }
            row("保存为素材（符号）…", "seal", enabled: hasSelection) { handOff(.saveSymbol) }
            row("评论…", "text.bubble", enabled: session.owlSingleTarget != nil) { handOff(.comment) }
            row("添加链接…", "link", enabled: session.owlSingleTarget != nil) { handOff(.addLink) }
            row("合并选中文字", "text.append", enabled: hasText) { act { session.owlMergeSelectedText() } }
            row("替换为图片", "photo.badge.arrow.down", enabled: hasTargets) { act { session.owlMergeTargetsToImage() }; close() }
            row("生成投影图片", "shadow", enabled: hasTargets) { act { session.owlShadowImage(extrusion: false) }; close() }
            row("生成挤出图片", "cube", enabled: hasTargets) { act { session.owlShadowImage(extrusion: true) }; close() }
            row("计算轮廓长度", "ruler", enabled: hasTargets) { act { session.owlCalculateLength() } }
            row("迁移到另一页…", "arrow.right.doc.on.clipboard", enabled: hasTargets) { handOff(.migratePage) }
            row("移到新子页面", "doc.on.doc", enabled: hasSelection) { act { session.owlMoveSelectionToSubpage() }; close() }
        }
    }

    /// 更多 (D04): split into edges, mirror about the page axis,
    /// one-display-pixel nudge, handwriting training.
    private var moreObjectSection: some View {
        section("更多对象操作") {
            row("几何拆边", "scissors", enabled: targets.contains { $0.shape != nil }) {
                act { session.owlSplitTargetsIntoEdges() }
            }
            row("绕页竖轴镜像", "arrow.left.and.right", enabled: hasTargets) {
                act { session.owlMirrorTargetsAboutPageAxis(verticalAxis: true) }
            }
            row("绕页横轴镜像", "arrow.up.and.down", enabled: hasTargets) {
                act { session.owlMirrorTargetsAboutPageAxis(verticalAxis: false) }
            }
            row("文本转手写训练", "pencil.and.scribble", enabled: hasText) {
                act { session.owlTrainHandwritingFromTargets() }
            }
            row("清空手写训练", "eraser.line.dashed") {
                OwlHandwritingTraining.clear()
                notice = String(localized: "个人手写训练样本已清空")
            }
            HStack(spacing: Space.x2) {
                Text("微移一显示像素").font(.subheadline).foregroundStyle(Color.ink)
                Spacer()
                pixelButton("chevron.left", dx: -1, dy: 0)
                pixelButton("chevron.right", dx: 1, dy: 0)
                pixelButton("chevron.up", dx: 0, dy: -1)
                pixelButton("chevron.down", dx: 0, dy: 1)
            }
            .padding(.horizontal, Space.x3)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .gridCellColumns(4)
        }
    }

    private func pixelButton(_ symbol: String, dx: Int, dy: Int) -> some View {
        Button { act { session.owlNudgeTargetsOnePixel(dx: dx, dy: dy) } } label: {
            Image(systemName: symbol)
                .frame(width: 36, height: 36)
                .background(Color.well, in: RoundedRectangle.plate)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!hasSelection)
        .accessibilityLabel(Text("微移一显示像素"))
    }

    /// 选字与空隙 (G02). Copy/speak/lookup act on the selected words
    /// here; highlight/underline/strikethrough/comment/link need the
    /// selection's line rects, which live with the canvas, so they post
    /// OwlTextNoteRequest for PageStack to apply (see NotebookFind).
    private var textSection: some View {
        section("选字 · 空隙 · 识别") {
            row("选字（PDF）", "text.cursor") {
                close()
                session.enter(.selectingText)
            }
            row("插入空隙…", "arrow.up.and.down.text.horizontal") { flow.present(.gap) }
            row("识别本页文字…", "text.viewfinder") { openRecognition() }
            if let selected = session.selectedText, !selected.isEmpty {
                row("拷贝选字", "doc.on.doc") {
                    notice = OwlTextActions.copy(
                        TextSelection(text: selected, lines: []),
                        copyRestricted: owlCopyRestricted())
                }
                row("朗读选字", "speaker.wave.2") {
                    OwlTextActions.speak(TextSelection(text: selected, lines: []))
                }
                row("停止朗读", "speaker.slash") { OwlTextActions.stopSpeaking() }
                row("查词", "character.book.closed") { flow.present(.lookup(selected)) }
                row("选字高亮", "highlighter") { postTextNote("highlight") }
                row("选字下划线", "underline") { postTextNote("underline") }
                row("选字删除线", "strikethrough") { postTextNote("strikethrough") }
                row("选字评论", "text.bubble") { postTextNote("comment") }
                row("选字加链接", "link") { postTextNote("link") }
            }
        }
    }

    /// Whether the shown page's source PDF forbids copying (G02).
    private func owlCopyRestricted() -> Bool {
        guard let page = session.shownPage,
              case .pdf(let file, _) = page.background,
              let document = PDFDocument(url: session.document.package.assetURL(file))
        else { return false }
        return PDFMarks.copyRestricted(document)
    }

    private func postTextNote(_ kind: String) {
        NotificationCenter.default.post(
            name: OwlTextNoteRequest.note, object: nil,
            userInfo: [OwlTextNoteRequest.kindKey: kind])
        notice = String(localized: "已把选字标注交给页面画布处理")
    }

    private func openGrabTool() {
        guard let page = session.shownPage else {
            notice = String(localized: "当前没有打开的页面")
            return
        }
        loading?.cancel()
        loading = Task { @MainActor in
            let ink = await session.document.ink(page.id)
            guard !Task.isCancelled, !session.document.isSetAside,
                  session.shownPage?.id == page.id, flow.idle else { return }
            flow.capture(OwlGrabState(page: page, ink: ink))
        }
    }

    private func openRecognition() {
        if let image = targets.first(where: { $0.assetFile != nil }),
           let file = image.assetFile,
           let loaded = UIImage(contentsOfFile:
               session.document.package.assetURL(file).path(percentEncoded: false)) {
            flow.present(.recognize(loaded))
            return
        }
        guard let page = session.shownPage else {
            notice = String(localized: "当前没有打开的页面")
            return
        }
        loading?.cancel()
        loading = Task { @MainActor in
            let ink = await session.document.ink(page.id)
            guard !Task.isCancelled, !session.document.isSetAside,
                  session.shownPage?.id == page.id, flow.idle else { return }
            let rendered = PageRenderer.image(of: page, ink: ink,
                                              assets: session.document.package.assetsDirectory,
                                              width: page.size.width, scale: 1.5)
            flow.present(.recognize(rendered))
        }
    }

    @ViewBuilder
    private func owlLongPressMenu(_ kind: OwlLongPressKind) -> some View {
        switch kind {
        case .selection:
            OwlSelectionLongPressMenu(
                cut: { act { session.owlCutTargets() }; flow.sheet = nil },
                copy: { act { session.owlCopyTargets() }; flow.sheet = nil },
                copyAsImage: { act { session.owlCopyTargets(asImage: true) }; flow.sheet = nil },
                duplicateInPlace: { act { session.owlDuplicateInPlaceTargets() }; flow.sheet = nil },
                saveToLibrary: { act { session.owlSaveTargetsToClipLibrary() }; flow.sheet = nil },
                more: { flow.sheet = nil })
        case .blank:
            OwlBlankLongPressMenu(
                canPaste: session.owlCanPaste,
                paste: { act { session.owlPaste() }; flow.sheet = nil },
                insert: { flow.follow(with: .clips) },
                newText: {
                    flow.sheet = nil
                    close()
                    session.setTextPlacement(true)
                },
                pageActions: { flow.sheet = nil })
        }
    }

    private var propertiesSection: some View {
        section("属性") {
            row("关联当前视频时间", "play.rectangle", enabled: hasSelection) {
                close()
                session.editVideoAnchors?(false)
            }
            row("解除全部视频时间关联", "link.badge.minus",
                enabled: targets.contains { $0.raw["owlTimeAnchors"] != nil }) {
                close()
                session.editVideoAnchors?(true)
            }
            row("编辑图片…", "photo.badge.gearshape", enabled: hasImage) { handOff(.imageEdit) }
            row("编辑表格…", "tablecells", enabled: hasTable) { handOff(.table) }
            row("符号库…", "face.smiling") { handOff(.symbols) }
            row("页面样式…", "doc.plaintext") { handOff(.pageStyle) }
            row("图层…", "square.3.layers.3d") { handOff(.layers) }
            row("PDF 链接目标…", "doc.richtext",
                enabled: targets.contains { $0.isPDFLink || $0.link != nil }) { handOff(.pdfLink) }
        }
    }

    private var pageSection: some View {
        section("页面") {
            row("定位页 Go Page…", "arrow.right.to.line") { handOff(.goPage) }
            row("跳到今天的日期页", "calendar") { act { session.owlGoToToday() }; close() }
            row("清空本页（未锁定）", "eraser") { act { session.owlClearPage() }; close() }
            row("复制页面属性到全部页", "doc.on.doc.fill") { act { session.owlCopyPagePropertiesToAll() } }
            row("加标签页（子页面）", "plus.rectangle.on.rectangle") { act { session.owlAddTabbedPage() }; close() }
            row("恢复隐藏对象", "eye") { act { session.owlResetHidden() } }
            row("导入其他页内容…", "square.and.arrow.down") { handOff(.migratePage) }
        }
    }

    private var styleSection: some View {
        section("样式") {
            row("使用所选样式（取到当前笔）", "eyedropper", enabled: hasText) { act { session.owlUseStyleOfSelected() } }
            row("应用当前样式到选中", "paintbrush", enabled: hasTargets) { act { session.owlApplyStyleToSelected() } }
            row("荧光笔移到最底层", "highlighter") { act { session.owlHighlightToBack() } }
            row("重置铅笔压感", "pencil.tip") { act { session.owlResetPencilPressure() } }
            row("透明度…", "circle.lefthalf.filled", enabled: hasTargets) { handOff(.opacity) }
        }
    }

    private var orderSection: some View {
        section("叠放顺序") {
            row("移到最前", "square.3.layers.3d.top.filled", enabled: hasTargets) { act { session.owlOrderTargets(.front) } }
            row("移到最后", "square.3.layers.3d.bottom.filled", enabled: hasTargets) { act { session.owlOrderTargets(.back) } }
            row("前移一层", "chevron.up.square", enabled: hasTargets) { act { session.owlOrderTargets(.forward) } }
            row("后移一层", "chevron.down.square", enabled: hasTargets) { act { session.owlOrderTargets(.backward) } }
        }
    }

    private var transformSection: some View {
        section("变换") {
            row("水平翻转", "arrow.left.and.right.righttriangle.left.righttriangle.right", enabled: hasSelection) {
                act { session.owlFlipTargets(horizontal: true) }
            }
            row("垂直翻转", "arrow.up.and.down.righttriangle.up.righttriangle.down", enabled: hasSelection) {
                act { session.owlFlipTargets(horizontal: false) }
            }
            row("旋转 90°", "rotate.right", enabled: hasSelection) { act { session.owlRotateTargets(degrees: 90) } }
            row("旋转 -90°", "rotate.left", enabled: hasSelection) { act { session.owlRotateTargets(degrees: -90) } }
            row("尺寸更改…", "arrow.up.left.and.arrow.down.right", enabled: hasSelection) { handOff(.size) }
            HStack(spacing: Space.x2) {
                Text("微移").font(.subheadline).foregroundStyle(Color.ink)
                Spacer()
                nudgeButton("chevron.left", dx: -1, dy: 0)
                nudgeButton("chevron.right", dx: 1, dy: 0)
                nudgeButton("chevron.up", dx: 0, dy: -1)
                nudgeButton("chevron.down", dx: 0, dy: 1)
            }
            .padding(.horizontal, Space.x3)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .gridCellColumns(4)
        }
    }

    private func nudgeButton(_ symbol: String, dx: CGFloat, dy: CGFloat) -> some View {
        Button { act { session.owlNudgeTargets(dx: dx, dy: dy) } } label: {
            Image(systemName: symbol)
                .frame(width: 36, height: 36)
                .background(Color.well, in: RoundedRectangle.plate)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!hasSelection)
        .accessibilityLabel(Text("微移"))
    }

    private var layersGroupLockSection: some View {
        section("图层 · 组 · 锁定") {
            row("移到当前图层", "square.3.layers.3d.down.forward", enabled: hasSelection) {
                act { session.owlMoveTargetsToCurrentLayer() }
            }
            row("复制当前图层", "plus.square.on.square") { act { session.owlDuplicateCurrentLayer() } }
            row("合并未锁定图层", "square.stack.3d.down.right") { act { session.owlFlattenUnlockedLayers() } }
            row("成组", "square.grid.2x2", enabled: targets.count > 1) { act { session.owlGroupTargets() } }
            row("取消组", "square.grid.2x2.fill", enabled: grouped) { act { session.owlUngroupTargets() } }
            row("组为图片", "photo.stack", enabled: targets.count > 1) {
                act { session.owlMergeTargetsToImage(grouped: true) }
                close()
            }
            row("锁定", "lock", enabled: hasTargets && !anyLocked) { act { session.owlSetLocked(true) } }
            row("解锁", "lock.open", enabled: anyLocked) { act { session.owlSetLocked(false) } }
            row("解锁所有", "lock.open.fill") { act { session.owlUnlockAll() } }
        }
    }

    private var tableSection: some View {
        section("表格") {
            row("给单元格编号", "number", enabled: hasTable) { act { session.owlNumberTableCells(dates: false) } }
            row("给单元格填日期", "calendar.badge.plus", enabled: hasTable) { act { session.owlNumberTableCells(dates: true) } }
            row("选中数字求和", "sum") { act { session.owlSumSelectedNumbers() } }
            row("选中数字作柱状图", "chart.bar") { act { session.owlPlotSelectedNumbers(kind: "bar") }; close() }
            row("选中数字作折线图", "chart.line.uptrend.xyaxis") { act { session.owlPlotSelectedNumbers(kind: "line") }; close() }
            row("选中数字作饼图", "chart.pie") { act { session.owlPlotSelectedNumbers(kind: "pie") }; close() }
            row("提取表格文字", "text.badge.minus", enabled: hasTable) { act { session.owlExtractTableText() } }
            row("文字入表", "text.badge.plus", enabled: hasTable) { act { session.owlInsertTableText() } }
        }
    }

    private var imageSection: some View {
        section("图片") {
            row("编辑图片（裁剪/边框/圆角…）", "crop") { handOff(.imageEdit) }
            row("扫描校正（四角透视）", "doc.viewfinder") { handOff(.scanCorrect) }
            row("裁掉透明边", "scissors") { act { session.owlTrimImageEdges() } }
            row("降低图片分辨率", "arrow.down.right.and.arrow.up.left") { act { session.owlReduceImageResolution() } }
            row("合并为图片", "photo.stack") { act { session.owlMergeTargetsToImage() }; close() }
            row("蒙版/校正…", "circle.lefthalf.filled") {
                if let (pageID, items) = session.owlTargets(),
                   let image = items.first(where: { $0.assetFile != nil }) {
                    flow.present(.mask(OwlMaskTarget(item: image, pageID: pageID)))
                } else {
                    notice = String(localized: "先选中一张图片")
                }
            }
            row("识别图片文字 OCR", "text.viewfinder") { act { session.owlRecogniseImageText() }; close() }
            row("识别文字（确认转副本）…", "text.viewfinder") { openRecognition() }
            row("更新网络图片", "arrow.clockwise") { act { session.owlUpdateWebImage() } }
            row("生成页面背景图", "photo.artframe") { act { session.owlPageBackgroundImage(create: true) }; close() }
            row("清除页面背景图", "photo.artframe.fill") { act { session.owlPageBackgroundImage(create: false) } }
            row("压缩全文档图片", "arrow.down.doc") { act { session.owlCompressAllImages() } }
        }
    }

    private var filterSizeAlignSection: some View {
        section("对齐 · 分布") {
            row("对齐…", "align.horizontal.left", enabled: targets.count > 1) { handOff(.align) }
            row("水平分布", "distribute.horizontal", enabled: targets.count > 2) {
                act { session.owlDistributeTargets(horizontal: true) }
            }
            row("垂直分布", "distribute.vertical", enabled: targets.count > 2) {
                act { session.owlDistributeTargets(horizontal: false) }
            }
            row("网格对齐", "grid", enabled: targets.count > 1) { act { session.owlGridTargets() } }
        }
    }

    private var indexSection: some View {
        section("索引") {
            row("生成自动目录", "list.number") { act { session.owlCreateDirectory(sources: ["page", "bookmark", "heading"], showPageNumbers: true, fontSize: 17) } }
            row("生成页面网格", "square.grid.3x3") { act { session.owlCreateGrid(kind: "page", columns: 3) } }
            row("生成书签网格", "bookmark") { act { session.owlCreateGrid(kind: "bookmark", columns: 3) } }
        }
    }
}
