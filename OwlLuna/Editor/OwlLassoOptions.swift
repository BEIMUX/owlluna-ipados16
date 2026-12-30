import SwiftUI

/// 套索设置 (D01): range, shape （自由/矩形/拖扫）, how a catch combines
/// with the standing selection （替换/加选/减选）, and the catch filters —
/// which kinds may be caught, whether locked objects may be viewed, and
/// current-layer-only. The filters write the session's
/// `owlTypeFilter`/`owlSelectLocked`/`owlSelectCurrentLayerOnly`, which
/// `catchInk` reads on every catch, so they govern the lasso itself and
/// not just select-all.
struct OwlLassoOptions: View {
    @AppStorage(ZNDisclosureKeys.allMode) private var allTools = true
    @ObservedObject var session: EditorSession
    @AppStorage(OwlLassoRule.key) private var rule: OwlLassoRule = .touching
    @AppStorage(OwlLassoShape.key) private var shape: OwlLassoShape = .free
    @AppStorage(OwlLassoCombine.key) private var combine: OwlLassoCombine = .replace
    @AppStorage("owlSelection.lineWidthFollows") private var lineWidthFollows = true
    @AppStorage("owlSelection.fontSizeFollows") private var fontSizeFollows = true
    @AppStorage("owlSelection.rotationSnaps") private var rotationSnaps = true
    @AppStorage("owlSelection.pinchScales") private var pinchScales = false
    @AppStorage("owlSelection.anchor") private var anchor: OwlSelectionSettings.Anchor = .diagonal
    @AppStorage(ZNAlignment.key) private var alignmentGuides = true
    @AppStorage(OwlStrokeLink.key) private var strokeLink = false

    /// Kinds the lasso can catch, in menu order. PDF 链接 and 学习胶带
    /// stay with their own tools and are never lasso-caught.
    private static let kinds: [(key: String, name: String)] = [
        ("ink", "手写"), ("shape", "图形"), ("text", "文字"), ("table", "表格"),
        ("image", "图片"), ("screenshot", "截图"), ("recording", "录音"),
        ("video", "视频"), ("timecard", "时间卡"), ("link", "链接"),
        ("sticker", "贴纸"), ("connector", "连接线"), ("subpage", "子页面"),
    ]
    /// Every kind the shared type filter knows, including the two the
    /// lasso never catches, so turning one kind off here does not
    /// silently narrow select-all beyond that kind.
    private static let allFilterKinds = Set(kinds.map(\.key) + ["pdfLink", "tape"])

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.x3) {
                Toggle("拖动时吸附并显示对齐虚线", isOn: $alignmentGuides)
                    .toggleStyle(.owlLuna)
                Text("选择范围").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                OwlLunaSegmentedPicker("选择范围", selection: $rule, options: OwlLassoRule.allCases) { option in
                    Text(option == .touching ? "碰到就选" : "完全框住才选")
                }
                .accessibilityIdentifier("editor.tools.lasso.coverage")
                if shape == .sweep {
                    Text("拖扫固定为碰到就选：拖过的圆圈碰到什么就选什么。")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                }

                Text("框选形状").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                OwlLunaSegmentedPicker("框选形状", selection: $shape, options: OwlLassoShape.allCases) { option in
                    Text(option == .rectangle ? "矩形" : option == .sweep ? "拖扫" : "自由套索")
                }
                .accessibilityIdentifier("editor.tools.lasso.shape")

                Text("与已有选区").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                OwlLunaSegmentedPicker("与已有选区", selection: $combine, options: OwlLassoCombine.allCases) { option in
                    Text(option == .replace ? "替换" : option == .add ? "加选" : "减选")
                }
                .accessibilityIdentifier("editor.tools.lasso.combine")
                Text(combine == .replace
                     ? "新圈选替换已有选区；拖选区本身可以移动它。"
                     : "在已有选区上继续圈选，抬手才生效；取消拖动选区不变。移动选区请先切回替换。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)

                Text("可选中种类").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                          alignment: .leading, spacing: Space.x2) {
                    ForEach(Self.kinds, id: \.key) { kind in
                        Toggle(kind.name, isOn: allowed(kind.key))
                            .foregroundStyle(Color.ink)
                            .font(.subheadline)
                            .accessibilityIdentifier("editor.tools.lasso.kind.\(kind.key)")
                    }
                }
                Text("关掉的种类套索不会选中（录音、时间卡、截图与普通图片/链接分开算）。PDF 链接与学习胶带用各自的工具，不进套索。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)

                Toggle("可选中锁定对象（只查看，移动/删除仍需解锁）", isOn: $session.owlSelectLocked)
                    .foregroundStyle(Color.ink)
                    .font(.subheadline)
                    .accessibilityIdentifier("editor.tools.lasso.selectLocked")
                Toggle("只选当前层", isOn: $session.owlSelectCurrentLayerOnly)
                    .foregroundStyle(Color.ink)
                    .font(.subheadline)
                    .accessibilityIdentifier("editor.tools.lasso.currentLayerOnly")
                Text("隐藏层永远选不中；锁定层即使打开上面两项也受保护。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)

                if allTools {
                Text("选区变换").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                Toggle("缩放时线宽跟随", isOn: $lineWidthFollows)
                    .foregroundStyle(Color.ink).font(.subheadline)
                    .accessibilityIdentifier("editor.tools.selection.lineWidthFollows")
                Toggle("缩放时字号跟随", isOn: $fontSizeFollows)
                    .foregroundStyle(Color.ink).font(.subheadline)
                    .accessibilityIdentifier("editor.tools.selection.fontSizeFollows")
                Toggle("旋转吸附", isOn: $rotationSnaps)
                    .foregroundStyle(Color.ink).font(.subheadline)
                    .accessibilityIdentifier("editor.tools.selection.rotationSnaps")
                Toggle("双指缩放所选（两指都在框内才生效）", isOn: $pinchScales)
                    .foregroundStyle(Color.ink).font(.subheadline)
                    .accessibilityIdentifier("editor.tools.selection.pinchScales")
                Text("关掉时双指始终缩放页面；打开后一指在框内一指在框外也只缩放页面。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
                OwlLunaSegmentedPicker("角柄锚定", selection: $anchor,
                                       options: OwlSelectionSettings.Anchor.allCases) { option in
                    Text(option.displayName)
                }
                .accessibilityIdentifier("editor.tools.selection.anchor")
                Toggle("笔触链接（笔尖落在链接上打开）", isOn: $strokeLink)
                    .foregroundStyle(Color.ink).font(.subheadline)
                    .accessibilityIdentifier("editor.tools.selection.strokeLink")
                }
            }
            .padding(Space.x4)
        }
        .frame(width: 360)
        .frame(maxHeight: 560)
        ZNPanelFooter(onSwitch: { allTools.toggle() })
    }

    /// A kind toggle reads as "allowed": the shared filter is empty for
    /// "every kind", so switching one off materialises the rest, and
    /// switching the last one back on returns to empty.
    private func allowed(_ key: String) -> Binding<Bool> {
        Binding(
            get: { session.owlTypeFilter.isEmpty || session.owlTypeFilter.contains(key) },
            set: { on in
                if on {
                    guard !session.owlTypeFilter.isEmpty else { return }
                    session.owlTypeFilter.insert(key)
                    if session.owlTypeFilter == Self.allFilterKinds {
                        session.owlTypeFilter = []
                    }
                } else if session.owlTypeFilter.isEmpty {
                    session.owlTypeFilter = Self.allFilterKinds.subtracting([key])
                } else {
                    session.owlTypeFilter.remove(key)
                }
            })
    }
}
