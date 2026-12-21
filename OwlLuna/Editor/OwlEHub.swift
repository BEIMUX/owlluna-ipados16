import SwiftUI

/// The E-group hub inside the Edit Menu panel (anchored under the top
/// rows like every other panel): connectors, shapes, tables/charts,
/// symbols/clips, layers note, sub-documents, links, directory/network.
/// The section strip shows every section in one row, nothing folded away.
struct OwlEHubView: View {
    @ObservedObject var session: EditorSession
    @State private var section = "E01"
    @State private var notice: String?

    private let sections = ["E01", "E02", "E03", "E04", "E05", "E06", "E07", "E08"]
    private let titles = ["连接", "形状", "表格", "符号", "图层", "子文档", "链接", "目录"]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            // One strip, all eight sections visible at once.
            HStack(spacing: 4) {
                ForEach(Array(sections.enumerated()), id: \.element) { index, key in
                    Button {
                        section = key
                    } label: {
                        VStack(spacing: 1) {
                            Text(key).font(.caption2.weight(.bold))
                            Text(titles[index]).font(.caption2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .foregroundStyle(section == key ? Color.white : Color.ink)
                        .background(section == key ? Color.accentColor : Color.paper,
                                    in: RoundedRectangle.plate)
                        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(key) \(titles[index])"))
                    .accessibilityAddTraits(section == key ? [.isSelected] : [])
                }
            }
            if let notice {
                Text(notice).font(.footnote.weight(.semibold)).foregroundStyle(Color.ink)
                    .padding(Space.x2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.well, in: RoundedRectangle.plate)
            }
            switch section {
            case "E01": OwlE01Section(session: session, notice: $notice)
            case "E02": OwlE02Section(session: session, notice: $notice)
            case "E03": OwlE03Section(session: session, notice: $notice)
            case "E04": OwlE04Section(session: session, notice: $notice)
            case "E05": OwlE05Section(session: session, notice: $notice)
            case "E06": OwlE06Section(session: session, notice: $notice)
            case "E07": OwlE07Section(session: session, notice: $notice)
            default: OwlE08Section(session: session, notice: $notice)
            }
        }
        .onAppear {
            session.owlRefreshSubpagePreviews()
            notice = session.owlEditNotice
        }
        .onReceive(session.$owlEditNotice) { notice = $0 }
    }
}

/// Shared bits for the E sections, in the panel's existing look.
enum OwlEUI {
    @ViewBuilder
    static func row(_ title: String, _ symbol: String, enabled: Bool = true,
                    action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.x2) {
                Image(systemName: symbol).frame(width: 22)
                Text(title).font(.subheadline).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.x2)
            .frame(minHeight: 40)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(Text(title))
    }

    @ViewBuilder
    static func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Color.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    static func chips<T: Hashable>(_ options: [(T, String)], current: T,
                                   pick: @escaping (T) -> Void) -> some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.0) { option in
                Button(option.1) { pick(option.0) }
                    .font(.caption.weight(current == option.0 ? .bold : .regular))
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .foregroundStyle(current == option.0 ? Color.white : Color.ink)
                    .background(current == option.0 ? Color.accentColor : Color.paper,
                                in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(current == option.0 ? [.isSelected] : [])
            }
        }
    }
}

// MARK: E01

private struct OwlE01Section: View {
    @ObservedObject var session: EditorSession
    @Binding var notice: String?
    @State private var autoConnect = EditorSession.owlAutoConnect

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            OwlEUI.note("用形状条拖线，端点落到对象边上即吸附绑定；移动/旋转/缩放对象，箭头贴边跟随。删对象线保留并标红叉，撤销重绑；整组复制连线改绑副本，不影响原线。")
            Toggle("自动连线（手绘直线转连接线）", isOn: $autoConnect)
                .font(.subheadline).foregroundStyle(Color.ink)
                .onChange(of: autoConnect) { EditorSession.owlAutoConnect = $0 }
            OwlEUI.row("把本页手绘直线改为连接线", "point.3.connected.trianglepath.dotted",
                       enabled: autoConnect) {
                session.owlAutoConnectPage()
            }
            if let spec = session.selectedItem?.connector {
                Text(spec.isBroken ? "选中线已断链：可在「线条」面板重新绑定或改自由端。"
                     : "选中线：\(spec.style.title)\(spec.dashed ? "·虚线" : "")，绕行点 \(spec.waypoints.count) 个。")
                    .font(.footnote).foregroundStyle(spec.isBroken ? Color.red : Color.textSecondary)
                OwlEUI.row("加绕行点", "arrow.triangle.turn.up.right.diamond") {
                    session.addConnectorWaypoint()
                }
                OwlEUI.row("线条样式/标签/重绑…", "arrow.up.right") {
                    session.owlPanelRequest = .connectorStyle
                }
            } else {
                OwlEUI.row("把选中对象连接到…", "point.3.connected.trianglepath.dotted",
                           enabled: session.selection != nil) {
                    session.owlPanelRequest = .connectTo
                }
            }
        }
    }
}

// MARK: E02

private struct OwlE02Section: View {
    @ObservedObject var session: EditorSession
    @Binding var notice: String?
    @State private var points: [CGPoint] = []
    @State private var tolerance = 12.0
    @State private var floodWarning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: 4) {
                ForEach([OwlShapeSpec.Kind.rectangle, .ellipse, .triangle, .diamond, .polygon],
                        id: \.rawValue) { kind in
                    Button(kind.title) { session.addShapeObject(kind: kind) }
                        .font(.caption)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(Color.ink)
                        .background(Color.paper, in: RoundedRectangle.plate)
                        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                        .buttonStyle(.plain)
                }
            }
            Text("逐点自定义形状：在下面板上依次点落顶点，点「闭合」成形（点回首点附近也闭合）。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            GeometryReader { geo in
            ZStack {
                RoundedRectangle.plate.fill(Color.paper)
                RoundedRectangle.plate.strokeBorder(Color.hairline)
                Canvas { context, size in
                    guard points.count > 1 else { return }
                    var path = Path()
                    path.move(to: CGPoint(x: points[0].x * size.width, y: points[0].y * size.height))
                    for point in points.dropFirst() {
                        path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
                    }
                    if points.count > 2 { path.closeSubpath() }
                    context.stroke(path, with: .color(Color.accentColor), lineWidth: 2)
                    for point in points {
                        context.fill(Path(ellipseIn: CGRect(
                            x: point.x * size.width - 4, y: point.y * size.height - 4,
                            width: 8, height: 8)), with: .color(Color.accentColor))
                    }
                }
            }
            .frame(width: geo.size.width, height: 150)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                let point = CGPoint(x: min(max(value.location.x / max(geo.size.width, 1), 0), 1),
                                    y: min(max(value.location.y / 150, 0), 1))
                if let first = points.first, points.count >= 3,
                   hypot(point.x - first.x, point.y - first.y) < 0.06 {
                    session.addCustomShape(points: points)
                    points = []
                } else {
                    points.append(point)
                }
            })
            .accessibilityLabel(Text("逐点形状画板，已点 \(points.count) 个点"))
            }
            .frame(height: 150)
            HStack(spacing: Space.x2) {
                Button("闭合成形（\(points.count) 点）") {
                    session.addCustomShape(points: points)
                    points = []
                }
                .buttonStyle(.owlLuna(.primary, compact: true))
                .disabled(points.count < 3)
                Button("清除点") { points = [] }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    .disabled(points.isEmpty)
            }
            OwlAccessibleSlider(title: "倒色容差", value: $tolerance, range: 0...40)
            OwlEUI.row("区域倒色（选中形状或套索闭合笔迹）", "paintbucket") {
                floodWarning = session.owlFloodFill(tolerance: tolerance)
            }
            if let floodWarning {
                Text(floodWarning).font(.footnote.weight(.semibold)).foregroundStyle(Color.red)
                Button("确认倒色") {
                    _ = session.owlFloodFill(tolerance: tolerance, confirmed: true)
                    self.floodWarning = nil
                }
                .buttonStyle(.owlLuna(.primary, compact: true))
            }
            OwlEUI.row("笔迹转形状（套索选中）", "lasso.and.sparkles") { session.owlInkToShape() }
            OwlEUI.row("抽取选中图片边界", "photo.on.rectangle.angled",
                       enabled: session.selectedItem?.assetFile != nil) { session.owlImageBoundary() }
            OwlEUI.row("选中形状拆成可擦线段", "scissors",
                       enabled: session.selectedItem?.shape != nil) { session.owlSplitShapeToSegments() }
            OwlEUI.row("形状填充/平铺/布尔/窗口…", "pentagon",
                       enabled: session.selectedItem?.shape != nil) {
                session.owlPanelRequest = .shapeStyle
            }
        }
    }
}

// MARK: E03

private struct OwlE03Section: View {
    @ObservedObject var session: EditorSession
    @Binding var notice: String?
    @State private var chartKind = OwlChartSpec.Kind.bar
    @State private var chartTitle = ""
    @State private var palette = 0
    @State private var bindData = true
    @State private var numberStart = 1
    @State private var numberByColumn = false
    @State private var dateStart = Date.now
    @State private var bindRow = 0
    @State private var bindCol = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            OwlEUI.row("选中数字求和（空格/非法会提示排除）", "sum") { session.owlSumNumbersE() }
            Text("制图").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            OwlEUI.chips(OwlChartSpec.Kind.allCases.map { ($0, $0.title) }, current: chartKind) {
                chartKind = $0
            }
            HStack(spacing: Space.x2) {
                TextField("图表标题（可空）", text: $chartTitle)
                    .textFieldStyle(.roundedBorder)
                Picker("配色", selection: $palette) {
                    ForEach(OwlChartArt.paletteNames.indices, id: \.self) { index in
                        Text(OwlChartArt.paletteNames[index]).tag(index)
                    }
                }
                .pickerStyle(.menu)
            }
            Toggle("绑定表格数据（源格变化会提示）", isOn: $bindData)
                .font(.subheadline).foregroundStyle(Color.ink)
            OwlEUI.row("用选中数字创建图表", "chart.bar") {
                session.owlCreateChart(kind: chartKind, title: chartTitle,
                                       palette: palette, bind: bindData)
            }
            if let chart = session.selectedItem?.owlChart {
                Text("选中图表：\(chart.kind.title)\(session.selectedItem?.owlChartStale == true ? " · 数据已变化" : "")\(chart.sourceTableID != nil ? " · 已绑定" : " · 快照")")
                    .font(.footnote)
                    .foregroundStyle(session.selectedItem?.owlChartStale == true ? Color.red : Color.textSecondary)
                OwlEUI.chips(OwlChartSpec.Kind.allCases.map { ($0, $0.title) }, current: chart.kind) { kind in
                    session.owlUpdateSelectedChart { $0.kind = kind }
                }
                HStack(spacing: Space.x3) {
                    Toggle("标签", isOn: Binding(get: { chart.showLabels },
                                                set: { on in session.owlUpdateSelectedChart { $0.showLabels = on } }))
                    Toggle("数值", isOn: Binding(get: { chart.showValues },
                                                set: { on in session.owlUpdateSelectedChart { $0.showValues = on } }))
                    Toggle("百分比", isOn: Binding(get: { chart.showPercent },
                                                  set: { on in session.owlUpdateSelectedChart { $0.showPercent = on } }))
                }
                .font(.subheadline).foregroundStyle(Color.ink)
                HStack(spacing: Space.x2) {
                    Button("按源数据重算") { session.owlUpdateSelectedChart({ _ in }, refreshData: true) }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                        .disabled(chart.sourceTableID == nil)
                    Button("解除绑定保留快照") { session.owlUnbindSelectedChart() }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                        .disabled(chart.sourceTableID == nil)
                }
            }
            Text("编号与日历").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            Stepper("起始数 \(numberStart)", value: $numberStart, in: -100...1000)
                .font(.subheadline).foregroundStyle(Color.ink)
            Toggle("按列编号（默认按行）", isOn: $numberByColumn)
                .font(.subheadline).foregroundStyle(Color.ink)
            DatePicker("起始日", selection: $dateStart, displayedComponents: .date)
                .font(.subheadline).foregroundStyle(Color.ink)
            HStack(spacing: Space.x2) {
                Button("编号") {
                    session.owlNumberTableE(start: numberStart, dates: false,
                                            startDate: dateStart, byColumn: numberByColumn,
                                            calendar: false)
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                Button("填日期") {
                    session.owlNumberTableE(start: numberStart, dates: true,
                                            startDate: dateStart, byColumn: numberByColumn,
                                            calendar: false)
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                Button("转日历") {
                    session.owlNumberTableE(start: 1, dates: false, startDate: dateStart,
                                            byColumn: false, calendar: true)
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
            }
            Text("单元格绑定").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            HStack(spacing: Space.x3) {
                Stepper("行 \(bindRow + 1)", value: $bindRow, in: 0...19)
                Stepper("列 \(bindCol + 1)", value: $bindCol, in: 0...9)
            }
            .font(.subheadline).foregroundStyle(Color.ink)
            OwlEUI.row("把同选的另一对象绑定到此单元格", "link.badge.plus") {
                session.owlBindObjectToCell(row: bindRow, col: bindCol)
            }
            OwlEUI.row("解除选中对象的单元格绑定", "link.badge.minus") {
                session.owlUnbindCellObjects()
            }
            OwlEUI.note("拖分隔线改行高/列宽、删行列影响预览在「编辑表格」面板里。")
        }
    }
}

// MARK: E04

private struct OwlE04Section: View {
    @ObservedObject var session: EditorSession
    @Binding var notice: String?
    @State private var packs: [OwlSymbolPack] = []
    @State private var clips: [OwlSymbolPack] = []
    @State private var symbolName = "我的符号"
    @State private var search = ""
    @State private var continuous = false
    @State private var includeResources = true
    @State private var capacity = OwlSymbolPacks.clipCapacity
    @State private var previewPack: OwlSymbolPack?

    private var shownPacks: [OwlSymbolPack] {
        search.isEmpty ? packs : packs.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: Space.x2) {
                TextField("符号名称", text: $symbolName).textFieldStyle(.roundedBorder)
                Button("存选中为符号") {
                    session.owlSavePackAsSymbol(name: symbolName.isEmpty ? "我的符号" : symbolName,
                                                setID: nil)
                    reload()
                }
                .buttonStyle(.owlLuna(.primary, compact: true))
            }
            OwlEUI.note("多对象连同连接线、图片资源、笔迹一起存，放置后可解组；删库条目不影响已放置实例。")
            TextField("搜索符号", text: $search).textFieldStyle(.roundedBorder)
            Toggle("持续放置（点一次放一份，不关面板）", isOn: $continuous)
                .font(.subheadline).foregroundStyle(Color.ink)
            Toggle("包含音视频资源（关=只留封面引用）", isOn: $includeResources)
                .font(.subheadline).foregroundStyle(Color.ink)
            if shownPacks.isEmpty {
                OwlEUI.note("还没有多对象符号。选中对象（或套索笔迹）后存入。")
            }
            ForEach(shownPacks) { pack in
                HStack(spacing: Space.x2) {
                    Button {
                        session.owlPlacePack(pack, includeResources: includeResources)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pack.name).font(.subheadline).foregroundStyle(Color.ink).lineLimit(1)
                            Text("\(pack.objectCount) 个对象\(pack.hasInk ? "＋笔迹" : "")\(pack.externalLinks.isEmpty ? "" : " · 外链 \(pack.externalLinks.count)")\(pack.hasLocalVideo ? " · 含视频" : "")")
                                .font(.caption).foregroundStyle(Color.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button("预览") { previewPack = pack }
                        .font(.caption)
                    Button(role: .destructive) {
                        OwlSymbolPacks.removePack(pack.id)
                        reload()
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("删除符号 \(pack.name)"))
                }
                .padding(.horizontal, Space.x2)
                .frame(minHeight: 44)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            }
            if let previewPack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("预览「\(previewPack.name)」").font(.subheadline.weight(.semibold))
                    Text("\(previewPack.objectCount) 个对象，资源 \(previewPack.assets.count) 个文件\(previewPack.hasInk ? "，含笔迹" : "")。点符号名即落到当前页中心，过大等比适应视口。")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                    ForEach(previewPack.externalLinks, id: \.self) { link in
                        Text("外链：\(link)").font(.caption).foregroundStyle(Color.textSecondary).lineLimit(1)
                    }
                    Button("关闭预览") { self.previewPack = nil }.font(.caption)
                }
                .padding(Space.x2)
                .background(Color.well, in: RoundedRectangle.plate)
            }
            Text("剪辑历史").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            Stepper("容量 \(capacity)", value: $capacity, in: 1...50)
                .font(.subheadline).foregroundStyle(Color.ink)
                .onChange(of: capacity) { OwlSymbolPacks.clipCapacity = $0 }
            if clips.isEmpty {
                OwlEUI.note("拷贝对象后会出现在这里，可再次放置。")
            }
            ForEach(clips) { clip in
                OwlEUI.row("\(clip.name) · \(clip.createdAt.formatted(.dateTime.hour().minute()))",
                           "doc.on.clipboard") {
                    session.owlPlacePack(clip, includeResources: includeResources)
                }
            }
            HStack(spacing: Space.x2) {
                Button("记录选中到剪辑历史") { session.owlRecordClip(); reload() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                Button("清空剪辑历史", role: .destructive) {
                    OwlSymbolPacks.clearClips()
                    reload()
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
            }
            OwlEUI.row("恢复选中文字的原字体", "textformat") { session.owlRestoreFonts() }
            OwlEUI.row("打开符号库（分组/内置符号）", "face.smiling") {
                session.owlPanelRequest = .symbols
            }
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        packs = OwlSymbolPacks.packs()
        clips = OwlSymbolPacks.clips()
    }
}

// MARK: E05

private struct OwlE05Section: View {
    @ObservedObject var session: EditorSession
    @Binding var notice: String?

    var body: some View {
        let layers = OwlLayers.layers(notebook: session.document.id)
        let current = OwlLayers.currentLayer(notebook: session.document.id)
        VStack(alignment: .leading, spacing: Space.x2) {
            OwlEUI.note("图层定义随文档保存（同步/备份带走）；墨迹与对象都归当前层，锁/隐藏当前层会停止写入并提示选可写层。母版层可限定适用页、排除页，编辑前在图层面板看影响页数。")
            ForEach(layers) { layer in
                HStack(spacing: Space.x2) {
                    Image(systemName: layer.visible ? "eye" : "eye.slash")
                    Text(layer.name).font(.subheadline).lineLimit(1)
                    if layer.isMaster {
                        Text("母版 · 排除 \(layer.excludedPageIDs.count) 页")
                            .font(.caption).foregroundStyle(Color.accentColor)
                    }
                    if layer.id == current?.id {
                        Text("当前").font(.caption.weight(.bold)).foregroundStyle(Color.accentColor)
                    }
                    Spacer()
                    Text("\(Int(layer.opacity * 100))%").font(.caption.monospacedDigit())
                        .foregroundStyle(Color.textSecondary)
                    Image(systemName: layer.locked ? "lock.fill" : "lock.open")
                        .foregroundStyle(Color.textSecondary)
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Space.x2)
                .frame(minHeight: 36)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            }
            OwlEUI.row("打开图层面板（母版适用/排除/删层迁移）", "square.3.layers.3d") {
                session.owlPanelRequest = .layers
            }
        }
    }
}

// MARK: E06

private struct OwlE06Section: View {
    @ObservedObject var session: EditorSession
    @Binding var notice: String?
    @State private var confirmDeleteDoc = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            if !session.owlBreadcrumb.isEmpty,
               OwlSubStack.depth(notebook: session.document.id) > 0 {
                HStack(spacing: 4) {
                    ForEach(Array(session.owlBreadcrumb.enumerated()), id: \.offset) { index, crumb in
                        if index > 0 { Image(systemName: "chevron.right").font(.caption2) }
                        Button(crumb.title) {
                            // Long-press equivalent: jump to any ancestor.
                            session.owlJumpToAncestor(index)
                        }
                        .font(.caption.weight(index == session.owlBreadcrumb.count - 1 ? .bold : .regular))
                        .lineLimit(1)
                    }
                }
                .foregroundStyle(Color.ink)
            }
            if let position = session.owlSubDocPosition {
                Text(position).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
                HStack(spacing: Space.x2) {
                    Button("子文档加页") { session.owlAddSubDocPage() }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                    Button("删本页", role: .destructive) { session.owlDeleteSubDocPage() }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                    Button("返回上一层") { session.leaveSubpage() }
                        .buttonStyle(.owlLuna(.primary, compact: true))
                }
            }
            OwlEUI.row("新建子文档（空白）", "doc.on.doc") {
                session.addSubpage(title: "子页面")
                session.owlRefreshSubpagePreviews()
            }
            OwlEUI.row("选区迁入子文档（含墨迹）", "arrow.right.doc.on.clipboard") {
                session.owlMoveSelectionToSubpage()
            }
            OwlEUI.row("已有 PDF 第一页转子文档", "doc.richtext") {
                session.owlSubDocFromPDF(allPages: false)
            }
            OwlEUI.row("PDF 全部页网格转子文档", "square.grid.3x3") {
                session.owlSubDocFromPDF(allPages: true)
            }
            if let childID = session.selectedItem?.subpageID {
                let references = session.owlSubpageReferences(of: childID)
                let siblings = session.owlSubDocPages(of: childID)
                Text("选中入口：子文档 \(siblings.count) 页，共 \(references.count) 个入口（第 \(references.map { String($0.page) }.joined(separator: "、")) 页）。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
                OwlEUI.row("进入子文档", "arrow.down.right.square") {
                    if let page = session.selection?.pageID {
                        session.enterSubpage(childID, from: page)
                    }
                }
                OwlEUI.row("只移除入口（保留子文档）", "minus.square") {
                    session.owlRemoveSubpageEntry()
                }
                OwlEUI.row("展开版（入口+返回链接）", "doc.on.doc.fill") {
                    session.owlExpandSubDocument()
                }
                if confirmDeleteDoc {
                    Text("删除整个子文档（\(siblings.count) 页和 \(references.count) 个入口）？可撤销。")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Color.red)
                    HStack(spacing: Space.x2) {
                        Button("确认删除子文档", role: .destructive) {
                            session.owlDeleteSubDocument()
                            confirmDeleteDoc = false
                        }
                        .buttonStyle(.owlLuna(.primary, compact: true))
                        Button("取消") { confirmDeleteDoc = false }
                            .buttonStyle(.owlLuna(.secondary, compact: true))
                    }
                } else {
                    OwlEUI.row("删除整个子文档…", "trash") { confirmDeleteDoc = true }
                }
            }
            OwlEUI.note("进入前保存父页、缩放、视口、工具和入口；返回恢复并选中入口。删入口与删子文档分开，防环。")
        }
    }
}

// MARK: E07

private struct OwlE07Section: View {
    @ObservedObject var session: EditorSession
    @Binding var notice: String?
    @State private var targetPage: UUID?
    @State private var kind = "page"
    @State private var region = "full"
    @State private var backlink = true
    @State private var date = Date.now
    @State private var confirmHost: String?
    @AppStorage("owlLinkBrowseTap") private var browseTap = true
    @AppStorage("owlLinkPenFollow") private var penFollow = false

    private var regionRect: CGRect? {
        switch region {
        case "top": CGRect(x: 0, y: 0, width: 1, height: 0.4)
        case "middle": CGRect(x: 0, y: 0.3, width: 1, height: 0.4)
        case "bottom": CGRect(x: 0, y: 0.6, width: 1, height: 0.4)
        case "left": CGRect(x: 0, y: 0, width: 0.45, height: 1)
        case "right": CGRect(x: 0.55, y: 0, width: 0.45, height: 1)
        default: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            OwlEUI.chips([("page", "其他页"), ("region", "本页区域"),
                          ("bookmark", "书签"), ("date", "日期")], current: kind) { kind = $0 }
            if kind == "date" {
                DatePicker("日期", selection: $date, displayedComponents: .date)
                    .font(.subheadline).foregroundStyle(Color.ink)
                let candidates = session.owlDateCandidates(date)
                if candidates.isEmpty {
                    OwlEUI.note("这一天没有候选页（日记页或正文含日期）。")
                }
                ForEach(candidates, id: \.page.id) { candidate in
                    OwlEUI.row("第 \(candidate.index + 1) 页 · \(candidate.page.bookmarkTitle(number: candidate.index + 1))",
                               "calendar") { targetPage = candidate.page.id }
                }
            } else if kind == "bookmark" {
                ForEach(Array(session.document.pages.enumerated().filter { $0.element.bookmark != nil }),
                        id: \.element.id) { index, page in
                    OwlEUI.row(page.bookmarkTitle(number: index + 1), "bookmark") {
                        targetPage = page.id
                    }
                }
            } else {
                Picker("目标页", selection: $targetPage) {
                    Text("选择目标页").tag(UUID?.none)
                    ForEach(Array(session.document.pages.enumerated()), id: \.element.id) { index, page in
                        Text("第 \(index + 1) 页\(page.owlSubTitle.map { " · \($0)" } ?? "")")
                            .tag(UUID?.some(page.id))
                    }
                }
                .pickerStyle(.menu)
                .font(.subheadline)
            }
            if kind == "region" {
                OwlEUI.chips([("full", "整页"), ("top", "上部"), ("middle", "中部"),
                              ("bottom", "下部"), ("left", "左半"), ("right", "右半")],
                             current: region) { region = $0 }
            }
            Toggle("同时创建双向回链", isOn: $backlink)
                .font(.subheadline).foregroundStyle(Color.ink)
            OwlEUI.row("把链接附到选中对象", "link.badge.plus",
                       enabled: session.selection != nil && targetPage != nil) {
                guard let targetPage else { return }
                session.owlAttachLinkE(
                    PageLink(target: targetPage),
                    kind: kind == "page" ? nil : kind,
                    region: kind == "region" ? regionRect : nil,
                    date: kind == "date" ? date.formatted(.iso8601.year().month().day()) : nil,
                    backlink: backlink)
            }
            HStack(spacing: Space.x2) {
                Button("打开选中链接") {
                    confirmHost = session.owlOpenSelectedLink()
                }
                .buttonStyle(.owlLuna(.primary, compact: true))
                Button("返回（栈 \(OwlLinkStack.depth(notebook: session.document.id))）") {
                    session.owlLinkBack()
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                Button("取消本页回链") { session.owlRemoveBacklinks() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
            }
            if let confirmHost {
                Text("外链主机：\(confirmHost)，确认首次打开？")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Color.red)
                HStack(spacing: Space.x2) {
                    Button("确认打开") {
                        _ = session.owlOpenSelectedLink(confirmedHost: true)
                        self.confirmHost = nil
                    }
                    .buttonStyle(.owlLuna(.primary, compact: true))
                    Button("取消") { self.confirmHost = nil }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                }
            }
            Toggle("浏览工具轻点跟随链接", isOn: $browseTap)
                .font(.subheadline).foregroundStyle(Color.ink)
            Toggle("笔触短点击跟随（默认关）", isOn: $penFollow)
                .font(.subheadline).foregroundStyle(Color.ink)
            OwlEUI.note("编辑工具单点选中、长按/安排栏「打开链接」；所有跳转压入返回栈。穿透窗口在形状面板设置，写字落目标页。")
            let broken = session.owlBrokenLinks
            if !broken.isEmpty {
                Text("失效链接 \(broken.count) 条").font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.red)
                ForEach(broken) { item in
                    HStack(spacing: Space.x2) {
                        Text(item.link?.label.isEmpty == false ? item.link!.label : "链接")
                            .font(.subheadline).lineLimit(1)
                        Spacer()
                        Menu("重新指定") {
                            ForEach(Array(session.document.pages.enumerated()), id: \.element.id) { index, page in
                                Button("第 \(index + 1) 页") {
                                    session.owlRepairLink(itemID: item.id, toPage: page.id)
                                }
                            }
                        }
                        Button("移除", role: .destructive) {
                            session.owlRepairLink(itemID: item.id, toPage: nil)
                        }
                    }
                    .font(.subheadline)
                }
            }
        }
    }
}

// MARK: E08

private struct OwlE08Section: View {
    @ObservedObject var session: EditorSession
    @Binding var notice: String?
    @State private var sources: Set<String> = ["page", "bookmark", "heading"]
    @State private var showNumbers = true
    @State private var dirFontSize = 17.0
    @State private var gridKind = "page"
    @State private var gridColumns = 3
    @State private var depth = 1
    @State private var includeBacklinks = true
    @State private var includeCross = false
    @State private var nodeLimit = 30
    @State private var nodes: [EditorSession.OwlNetNode] = []
    @State private var truncated = false
    @State private var previewNode: EditorSession.OwlNetNode?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("自动目录").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            HStack(spacing: Space.x3) {
                Toggle("页标题", isOn: sourceBinding("page"))
                Toggle("书签", isOn: sourceBinding("bookmark"))
                Toggle("文字标题", isOn: sourceBinding("heading"))
            }
            .font(.subheadline).foregroundStyle(Color.ink)
            Toggle("显示页码", isOn: $showNumbers)
                .font(.subheadline).foregroundStyle(Color.ink)
            OwlAccessibleSlider(title: "目录字号", value: $dirFontSize, range: 12...28, unit: "pt")
            let entries = session.owlDirectoryEntries(sources: sources)
            OwlEUI.note(entries.isEmpty ? "预览：暂无条目"
                        : "预览 \(entries.count) 行：" + entries.prefix(4)
                            .map { "\($0.title)（\($0.pageNumber)）" }.joined(separator: "、"))
            OwlEUI.row("生成/刷新目录（保留手写补注）", "list.number") {
                session.owlCreateDirectory(sources: sources, showPageNumbers: showNumbers,
                                           fontSize: CGFloat(dirFontSize))
            }
            Text("网格").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            OwlEUI.chips([("page", "页面网格"), ("bookmark", "书签网格"), ("tab", "页签网格")],
                         current: gridKind) { gridKind = $0 }
            Stepper("列数 \(gridColumns)", value: $gridColumns, in: 2...6)
                .font(.subheadline).foregroundStyle(Color.ink)
            OwlEUI.row("生成网格（放不下自动分页）", "square.grid.3x3") {
                session.owlCreateGrid(kind: gridKind, columns: gridColumns)
            }
            Text("关系网络").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            Stepper("展开深度 \(depth)", value: $depth, in: 1...4)
                .font(.subheadline).foregroundStyle(Color.ink)
            HStack(spacing: Space.x3) {
                Toggle("回链", isOn: $includeBacklinks)
                Toggle("跨本", isOn: $includeCross)
            }
            .font(.subheadline).foregroundStyle(Color.ink)
            Stepper("最多节点 \(nodeLimit)（批加载上限）", value: $nodeLimit, in: 5...100, step: 5)
                .font(.subheadline).foregroundStyle(Color.ink)
            OwlEUI.row("从当前页展开关系网络", "point.3.connected.trianglepath.dotted") {
                let result = session.owlRelationNetwork(
                    depth: depth, includeBacklinks: includeBacklinks,
                    includeCross: includeCross, limit: nodeLimit)
                nodes = result.nodes
                truncated = result.truncated
                previewNode = nil
            }
            if truncated {
                OwlEUI.note("节点太多已截断（环路用已访问集阻止，不会无限展开）。")
            }
            ForEach(nodes) { node in
                Button {
                    if previewNode?.id == node.id, !node.isCrossNotebook,
                       let index = session.document.index(of: node.id) {
                        session.go(to: index)
                    } else {
                        previewNode = node
                    }
                } label: {
                    HStack(spacing: Space.x2) {
                        Text("深度 \(node.depth)").font(.caption2.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.leading, CGFloat(node.depth) * 14)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(node.title).font(.subheadline).foregroundStyle(Color.ink).lineLimit(1)
                            if previewNode?.id == node.id {
                                Text(node.preview.isEmpty ? "（无文字预览）再点打开" : "\(node.preview) · 再点打开")
                                    .font(.caption).foregroundStyle(Color.textSecondary).lineLimit(2)
                            }
                        }
                        Spacer()
                        if node.isBacklink {
                            Text("回链").font(.caption2).foregroundStyle(Color.textSecondary)
                        }
                        if node.isCrossNotebook {
                            Text("跨本").font(.caption2).foregroundStyle(Color.textSecondary)
                        }
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Space.x2)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            }
        }
    }

    private func sourceBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { sources.contains(key) },
                set: { on in
                    if on { sources.insert(key) } else { sources.remove(key) }
                })
    }
}

extension OwlSubStack {
    static func depth(notebook: UUID) -> Int { stack(notebook: notebook).count }
}

extension EditorSession {
    /// Breadcrumb jump to an ancestor level (long-press equivalent).
    func owlJumpToAncestor(_ level: Int) {
        let stack = OwlSubStack.stack(notebook: document.id)
        guard level < stack.count else { return }
        let entry = stack[level]
        OwlSubStack.truncate(notebook: document.id, to: level)
        subpageTrail = Array(subpageTrail.prefix(level))
        if let place = entry.place {
            canvas?.restore(place: place)
            if let index = document.index(of: entry.parentPageID) { pageDidChange(index) }
        } else if let index = document.index(of: entry.parentPageID) {
            go(to: index)
        }
        if let entryID = entry.entryItemID {
            canvas?.select(ItemSelection(pageID: entry.parentPageID, itemID: entryID))
        }
        owlRefreshSubpagePreviews()
    }
}
SWIFT
echo done