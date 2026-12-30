import SwiftUI

/// 对照录屏真图 08、09（`08_pick_function_page_actions.jpg`、`09_pick_function_image_actions.jpg`）：
/// 从工具总表右下角「全量指令库」直入的可搜索、可折叠全量动作指令树（100% 地道中文 + 每项左侧 `?` 即时说明 + 底部 `基本 | 一切` 分级过滤）。
struct ZNPickFunctionTreeView: View {
    @ObservedObject var session: EditorSession
    let use: (ToolExtra) -> Void
    let onBack: () -> Void
    let onClosePanel: () -> Void

    @AppStorage(ZNDisclosureKeys.allMode) private var showAll = true
    @State private var query = ""
    @State private var expandedGroups: Set<String> = ["clipboard", "page", "image", "arrange"]

    struct CommandEntry: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let help: String
        let basic: Bool
        let keepsPanelOpen: Bool
        let action: () -> Void
    }

    struct CommandGroup: Identifiable {
        let id: String
        let title: String
        let items: [CommandEntry]
    }

    private var groups: [CommandGroup] {
        [
            CommandGroup(id: "clipboard", title: "剪贴板与选区动作", items: [
                CommandEntry(
                    id: "copy",
                    title: "复制所选内容",
                    symbol: "doc.on.doc",
                    help: "将当前圈选的手写笔迹或页面对象存入笔记剪贴板。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlCopyTargets(asImage: false) },
                CommandEntry(
                    id: "paste",
                    title: "常规粘贴",
                    symbol: "doc.on.clipboard",
                    help: "将剪贴板中的笔迹、文本或图片粘贴到当前视口中心。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlPaste() },
                CommandEntry(
                    id: "pasteInPlace",
                    title: "原位精准粘贴",
                    symbol: "target",
                    help: "按照源页面的完全相同坐标位置粘贴，适合跨页对齐套印。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlPaste(inPlace: true) },
                CommandEntry(
                    id: "pasteReplace",
                    title: "粘贴并替换当前选区",
                    symbol: "arrow.triangle.2.circlepath.doc.on.clipboard",
                    help: "用剪贴板内容直接替换当前选中对象所在的包围矩形。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlPaste(replacing: true) },
                CommandEntry(
                    id: "pasteAsImage",
                    title: "以高清位图格式粘贴",
                    symbol: "photo.on.rectangle",
                    help: "将剪贴板中的矢量笔迹或复合对象栅格化为单张透明底图片插入。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlPasteAsImage() },
                CommandEntry(
                    id: "saveSymbol",
                    title: "将选中内容存为复用符号…",
                    symbol: "star.square.on.square",
                    help: "把当前手绘图形、公式或组合图文存入符号库，随时一键盖章复用。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlPanelRequest = .saveSymbol },
                CommandEntry(
                    id: "unlockAll",
                    title: "解锁本页所有锁定对象",
                    symbol: "lock.open.display",
                    help: "一键解除当前页上单个对象的锁定保护（不影响图层级锁定）。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlUnlockAll() },
                CommandEntry(
                    id: "group",
                    title: "编组所选对象",
                    symbol: "square.grid.2x2",
                    help: "将多个独立对象绑定为一个整体，点选其中任一成员即同步选中整组。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlGroupTargets() }
            ]),
            CommandGroup(id: "arrange", title: "1 像素微调与排版测量", items: [
                CommandEntry(
                    id: "nudgeLeft",
                    title: "向左微移 1 像素",
                    symbol: "arrow.left.to.line",
                    help: "将当前选中对象向左精确微移 1 pt（可连续点按精细对齐表格线）。",
                    basic: false,
                    keepsPanelOpen: true
                ) { session.owlNudgeTargetsOnePixel(dx: -1, dy: 0) },
                CommandEntry(
                    id: "nudgeRight",
                    title: "向右微移 1 像素",
                    symbol: "arrow.right.to.line",
                    help: "将当前选中对象向右精确微移 1 pt。",
                    basic: false,
                    keepsPanelOpen: true
                ) { session.owlNudgeTargetsOnePixel(dx: 1, dy: 0) },
                CommandEntry(
                    id: "nudgeUp",
                    title: "向上微移 1 像素",
                    symbol: "arrow.up.to.line",
                    help: "将当前选中对象向上精确微移 1 pt。",
                    basic: false,
                    keepsPanelOpen: true
                ) { session.owlNudgeTargetsOnePixel(dx: 0, dy: -1) },
                CommandEntry(
                    id: "nudgeDown",
                    title: "向下微移 1 像素",
                    symbol: "arrow.down.to.line",
                    help: "将当前选中对象向下精确微移 1 pt。",
                    basic: false,
                    keepsPanelOpen: true
                ) { session.owlNudgeTargetsOnePixel(dx: 0, dy: 1) },
                CommandEntry(
                    id: "alignPanel",
                    title: "对齐与等距分布面板…",
                    symbol: "align.horizontal.center",
                    help: "打开左中右对齐、上下等距分布及网格排列面板。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlPanelRequest = .align },
                CommandEntry(
                    id: "highlightBack",
                    title: "所选荧光笔一键沉底",
                    symbol: "square.2.layers.3d.bottom.filled",
                    help: "把选中的荧光笔涂抹移至黑字墨水底层，消除字迹发灰遮挡。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlHighlightToBack() },
                CommandEntry(
                    id: "calcLen",
                    title: "测量所选路径长度与数值求和",
                    symbol: "ruler",
                    help: "计算选中线段/图形周长，或自动汇总选中文本中的数字总和。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlCalculateLength() }
            ]),
            CommandGroup(id: "page", title: "页面与手账规划动作", items: [
                CommandEntry(
                    id: "copyPageProps",
                    title: "将当前页纸张属性应用到全本",
                    symbol: "doc.on.doc.fill",
                    help: "把当前页的纸张模板、底色与边距设置同步复制到所有普通页。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlCopyPagePropertiesToAll() },
                CommandEntry(
                    id: "goToPage",
                    title: "跳转到指定页码…",
                    symbol: "arrow.right.doc.on.clipboard",
                    help: "输入页码快速定位并滚至对应页面。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlPanelRequest = .goPage },
                CommandEntry(
                    id: "resetHidden",
                    title: "恢复本页所有隐藏对象",
                    symbol: "eye",
                    help: "一键重新显示当前页曾被单独设为隐藏的对象与注释。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlResetHidden() },
                CommandEntry(
                    id: "goToToday",
                    title: "跳转到今日日期关联页",
                    symbol: "calendar.badge.clock",
                    help: "在手账或日程笔记中自动检索并跳转到绑定今天日期的页面。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlGoToToday() },
                CommandEntry(
                    id: "addTabbedPage",
                    title: "新建带侧边索引标签页",
                    symbol: "menubar.dock.rectangle",
                    help: "在当前页后创建带彩色侧边快速切换标签的分节页面。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlAddTabbedPage() },
                CommandEntry(
                    id: "pdfLinksEditable",
                    title: "将 PDF 原生目录与链接转为可编辑热区…",
                    symbol: "link.badge.plus",
                    help: "提取导入 PDF 页面上的内嵌跳转链接，转为可自由拖动改向的交互链接框。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlPanelRequest = .pdfLink },
                CommandEntry(
                    id: "migratePage",
                    title: "跨页迁移选中内容或导入他页元素…",
                    symbol: "arrow.right.page.on.clipboard",
                    help: "将选中内容移动到指定页，或将其他页面的图文拉取到本页。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlPanelRequest = .migratePage }
            ]),
            CommandGroup(id: "index", title: "自动索引与网格目录", items: [
                CommandEntry(
                    id: "pageGrid",
                    title: "生成页面缩略导航网格",
                    symbol: "square.grid.3x3",
                    help: "在当前页自动排版生成各章节页面的可点击缩略图导航矩阵。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlCreateIndex(kind: "pages") },
                CommandEntry(
                    id: "bookmarkGrid",
                    title: "生成视图书签跳转索引",
                    symbol: "bookmark.square",
                    help: "汇总本笔记已保存的视图书签并在页面上生成一键跳转目录。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlCreateIndex(kind: "bookmarks") }
            ]),
            CommandGroup(id: "image", title: "图像精修、抠图与扫描校正", items: [
                CommandEntry(
                    id: "imageEdit",
                    title: "编辑图像（裁剪 / 抠透明色 / 遮罩）…",
                    symbol: "crop",
                    help: "打开图像精修工作台：自由裁剪、按容差抠除白底背景色、形状蒙版遮罩。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlPanelRequest = .imageEdit },
                CommandEntry(
                    id: "trimEdges",
                    title: "自动裁除图片四周白边",
                    symbol: "viewfinder.rectangular",
                    help: "自动检测并切除课件截图或扫描图四周多余的纯色空白边缘。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlTrimImageEdges() },
                CommandEntry(
                    id: "opacityPanel",
                    title: "调整图像与对象透明度…",
                    symbol: "circle.lefthalf.filled",
                    help: "无损调节所选图片、贴纸或形状的不透明度百分比。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlPanelRequest = .opacity },
                CommandEntry(
                    id: "scanCorrect",
                    title: "四点透视扫描拉正（黑板/书页校正）…",
                    symbol: "perspective",
                    help: "拖动四个角点将斜拍的课堂板书、PPT 或书页一键透视展平为端正矩形。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlPanelRequest = .scanCorrect },
                CommandEntry(
                    id: "dropShadow",
                    title: "为图片添加柔和立体投影",
                    symbol: "square.on.square.intersection.dashed",
                    help: "为选中图片或贴纸渲染自然纸面悬浮投影，提升手账层次感。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlShadowImage(extrusion: false) },
                CommandEntry(
                    id: "reduceRes",
                    title: "压缩所选大图分辨率（释放内存）",
                    symbol: "arrow.down.right.and.arrow.up.left",
                    help: "将超清原图按文档阅读清晰度智能降采样，大幅减小笔记体积并防闪退。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlReduceImageResolution() },
                CommandEntry(
                    id: "mergeToImage",
                    title: "将所选多对象与笔迹合并为单张图片",
                    symbol: "photo.stack",
                    help: "把当前圈选的手写批注、图形与底图合成为一张完整高清图片。",
                    basic: true,
                    keepsPanelOpen: false
                ) { session.owlMergeTargetsToImage() },
                CommandEntry(
                    id: "setBgImage",
                    title: "将选中图片固定为本页底层背景图",
                    symbol: "photo.artframe",
                    help: "把选中图片沉入纸张背景层锁死，书写与套索不再误碰底图。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlPageBackgroundImage(create: true) },
                CommandEntry(
                    id: "clearBgImage",
                    title: "清除本页固定的底层背景图",
                    symbol: "xmark.rectangle",
                    help: "移除当前页设置的自定义图片底纹，恢复标准纸张模板。",
                    basic: false,
                    keepsPanelOpen: false
                ) { session.owlPageBackgroundImage(create: false) }
            ])
        ]
    }

    var body: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(spacing: 0) {
            // 搜索框
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                TextField("搜索全部页面、选区与图像功能…", text: $query)
                    .font(.subheadline)
                    .accessibilityIdentifier("editor.pickFunction.search")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.textSecondary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(Color.well, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, Space.x3)
            .padding(.vertical, Space.x2)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        let filtered = group.items.filter { item in
                            (showAll || item.basic) && (
                                trimmed.isEmpty
                                || item.title.localizedCaseInsensitiveContains(trimmed)
                                || item.help.localizedCaseInsensitiveContains(trimmed)
                                || group.title.localizedCaseInsensitiveContains(trimmed)
                            )
                        }
                        if !filtered.isEmpty {
                            let isExpanded = !trimmed.isEmpty || expandedGroups.contains(group.id)
                            groupHeader(group.title, id: group.id, expanded: isExpanded)
                            if isExpanded {
                                ForEach(filtered) { item in
                                    commandRow(item)
                                    Divider().padding(.leading, 36)
                                }
                            }
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)

            ZNPanelFooter(
                switchTitle: "返回网格",
                onSwitch: onBack
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.pickFunction.tree")
    }

    private func groupHeader(_ title: String, id: String, expanded: Bool) -> some View {
        Button {
            withAnimation(Motion.quick) {
                if expandedGroups.contains(id) {
                    expandedGroups.remove(id)
                } else {
                    expandedGroups.insert(id)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.textSecondary)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink)
                Spacer()
            }
            .padding(.horizontal, Space.x3)
            .frame(height: 36)
            .background(Color.well.opacity(0.55))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("editor.pickFunction.group.\(id)")
    }

    private func commandRow(_ item: CommandEntry) -> some View {
        ZNHelpRow(help: item.help) {
            Button {
                item.action()
                if !item.keepsPanelOpen {
                    onClosePanel()
                }
            } label: {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .lineLimit(1)
                    Image(systemName: item.symbol)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 24)
                }
                .padding(.trailing, 8)
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editor.pickFunction.cmd.\(item.id)")
        }
        .padding(.leading, 8)
        .padding(.vertical, 2)
    }
}
