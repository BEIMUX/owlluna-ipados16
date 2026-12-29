import SwiftUI

/// Colour swatches shared by the shape and connector panels, in the pen
/// palette's own colours.
enum OwlGEColours {
    static let swatches: [(name: String, value: UInt32)] = [
        ("墨色", 0x1B22_30FF), ("番茄红", 0xD94F_30FF), ("橙", 0xE887_2BFF),
        ("芥末黄", 0xE8B0_23FF), ("苔绿", 0x5B8C_5AFF), ("青", 0x2FA3_9AFF),
        ("钴蓝", 0x2B5C_E8FF), ("梅紫", 0x8E44_ADFF), ("粉", 0xF07F_A8FF),
        ("棕", 0x8A5A_33FF), ("灰", 0x8A8F_98FF), ("白", 0xFFFF_FFFF),
    ]
}

struct OwlGEColourRow: View {
    let title: String
    let current: UInt32?
    let pick: (UInt32) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text(title).font(.subheadline).foregroundStyle(Color.ink)
            HStack(spacing: Space.x2) {
                ForEach(OwlGEColours.swatches, id: \.value) { swatch in
                    Button { pick(swatch.value) } label: {
                        Circle()
                            .fill(Color(uiColor: ToolPreset.uiColor(swatch.value)))
                            .frame(width: 28, height: 28)
                            .overlay {
                                Circle().strokeBorder(current == swatch.value ? Color.accentColor : Color.hairline,
                                                      lineWidth: current == swatch.value ? 3 : 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(title) \(swatch.name)"))
                    .accessibilityAddTraits(current == swatch.value ? [.isSelected] : [])
                }
            }
        }
    }
}

/// Fill, stroke and boolean combination for the selected shape object.
/// Opened from the arrange bar over the page ("形状"), anchored under the
/// top rows like the other Edit Menu panels.
struct OwlShapePanel: View {
    @AppStorage(ZNDisclosureKeys.allMode) private var allTools = true
    @ObservedObject var session: EditorSession
    var close: (() -> Void)? = nil
    @State private var booleanTarget: UUID?

    private var spec: OwlShapeSpec? { session.selectedItem?.shape }
    private var otherShapes: [PageItem] {
        guard let selection = session.selection,
              let page = session.document.pages.first(where: { $0.id == selection.pageID }) else { return [] }
        return page.items.filter { $0.shape != nil && $0.id != selection.itemID }
    }

    var body: some View {
        PanelChrome(fill: Color.board, done: { close?() }, progressiveTools: true) {
            Text("形状\(spec.map { " · \($0.kind.title)" } ?? "")")
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x4) {
                    if let spec {
                        shapePreview(spec)
                        Text("填充").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                        fillSection(spec)
                        Text("描边与几何").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                        strokeSection(spec)
                        if spec.kind == .polygon {
                            Stepper("边数 \(spec.sides)", value: Binding(
                                get: { spec.sides },
                                set: { value in session.updateSelectedShape { $0.sides = value } }), in: 3...12)
                                .font(.subheadline).foregroundStyle(Color.ink)
                        }
                        if spec.kind == .rectangle || spec.kind == .diamond {
                            HStack {
                                Text("圆角").font(.subheadline).foregroundStyle(Color.ink)
                                Slider(value: Binding(get: { Double(spec.cornerRadius) },
                                                      set: { value in session.updateSelectedShape { $0.cornerRadius = CGFloat(value) } }),
                                       in: 0...60, step: 1)
                                Text("\(Int(spec.cornerRadius))").monospacedDigit().foregroundStyle(Color.textSecondary)
                            }
                        }
                        if allTools {
                            patternSection(spec)
                            windowSection(spec)
                            booleanSection
                        }
                        Text("拖动形状移动，四角缩放，旋转柄转动；连接在它上面的线会贴着边跟随。区域倒色与逐点自定义形状在编辑菜单「形状」分类。")
                            .font(.footnote).foregroundStyle(Color.textSecondary)
                    } else {
                        Text("先选中页面上的一个形状。").font(.subheadline).foregroundStyle(Color.textSecondary)
                    }
                }
                .padding(Space.x4)
                .frame(width: 430, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 620)
        }
        .accessibilityIdentifier("editor.shape.panel")
    }

    /// Live preview (Build 51 4C): fill, stroke and geometry as edited.
    private func shapePreview(_ spec: OwlShapeSpec) -> some View {
        let fill = spec.fill.map { Color(uiColor: ToolPreset.uiColor($0)).opacity(spec.fillOpacity) }
        let stroke = Color(uiColor: ToolPreset.uiColor(spec.stroke))
        return ZStack {
            Color.paper
            shapePath(spec)
                .fill(fill ?? Color.clear)
            shapePath(spec)
                .stroke(stroke, lineWidth: max(1, spec.strokeWidth))
        }
        .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
        .clipShape(RoundedRectangle.plate)
        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
        .accessibilityLabel(Text("形状预览：\(spec.kind.title)"))
    }

    private func shapePath(_ spec: OwlShapeSpec) -> Path {
        let rect = CGRect(x: 60, y: 14, width: 280, height: 68)
        switch spec.kind {
        case .ellipse:
            return Path(ellipseIn: rect)
        case .rectangle:
            return Path(roundedRect: rect, cornerRadius: min(spec.cornerRadius, 30))
        case .triangle, .diamond, .polygon, .path:
            let sides = spec.kind == .triangle ? 3 : spec.kind == .diamond ? 4 : max(3, spec.sides)
            var path = Path()
            for i in 0..<sides {
                let angle = -Double.pi / 2 + Double(i) * 2 * Double.pi / Double(sides)
                let point = CGPoint(x: rect.midX + cos(angle) * rect.width / 2,
                                    y: rect.midY + sin(angle) * rect.height / 2)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
            return path
        }
    }

    private func fillSection(_ spec: OwlShapeSpec) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Toggle("填充", isOn: Binding(get: { spec.fill != nil },
                                         set: { on in session.updateSelectedShape { $0.fill = on ? ($0.fill ?? $0.stroke) : nil } }))
                .font(.subheadline).foregroundStyle(Color.ink)
            if spec.fill != nil {
                OwlGEColourRow(title: "填充色", current: spec.fill) { value in
                    session.updateSelectedShape { $0.fill = value }
                }
                HStack {
                    Text("填充不透明度").font(.subheadline).foregroundStyle(Color.ink)
                    Slider(value: Binding(get: { spec.fillOpacity },
                                          set: { value in session.updateSelectedShape { $0.fillOpacity = value } }),
                           in: 0.05...1, step: 0.05)
                    Text("\(Int(spec.fillOpacity * 100))%").monospacedDigit().foregroundStyle(Color.textSecondary)
                }
            }
        }
    }

    private func strokeSection(_ spec: OwlShapeSpec) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            OwlGEColourRow(title: "描边色", current: spec.stroke) { value in
                session.updateSelectedShape { $0.stroke = value }
            }
            HStack {
                Text("描边宽").font(.subheadline).foregroundStyle(Color.ink)
                Slider(value: Binding(get: { Double(spec.strokeWidth) },
                                      set: { value in session.updateSelectedShape { $0.strokeWidth = CGFloat(value) } }),
                       in: 0...16, step: 0.5)
                Text(String(format: "%.1f", spec.strokeWidth)).monospacedDigit().foregroundStyle(Color.textSecondary)
            }
        }
    }

    private func patternSection(_ spec: OwlShapeSpec) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("平铺填充").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            HStack(spacing: 4) {
                ForEach([(nil, "无"), ("dots", "圆点"), ("lines", "斜线"),
                         ("grid", "网格"), ("crosses", "十字")] as [(String?, String)],
                        id: \.1) { option in
                    Button(option.1) {
                        session.updateSelectedShape { shape in
                            shape.fillPattern = option.0
                            if option.0 != nil, shape.fill == nil { shape.fill = shape.stroke }
                        }
                    }
                    .font(.caption.weight(spec.fillPattern == option.0 ? .bold : .regular))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(spec.fillPattern == option.0 ? Color.white : Color.ink)
                    .background(spec.fillPattern == option.0 ? Color.accentColor : Color.paper,
                                in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    .buttonStyle(.plain)
                }
            }
            if spec.fillPattern != nil {
                HStack {
                    Text("平铺间距").font(.subheadline).foregroundStyle(Color.ink)
                    Slider(value: Binding(get: { Double(spec.tileScale) },
                                          set: { value in session.updateSelectedShape { $0.tileScale = CGFloat(value) } }),
                           in: 8...60, step: 1)
                    Text("\(Int(spec.tileScale))").monospacedDigit().foregroundStyle(Color.textSecondary)
                }
                HStack(spacing: 4) {
                    ForEach([("both", "横纵平铺"), ("h", "横向"), ("v", "纵向")], id: \.0) { option in
                        Button(option.1) {
                            session.updateSelectedShape { $0.tileAxis = option.0 }
                        }
                        .font(.caption.weight(spec.tileAxis == option.0 ? .bold : .regular))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(spec.tileAxis == option.0 ? Color.white : Color.ink)
                        .background(spec.tileAxis == option.0 ? Color.accentColor : Color.paper,
                                    in: RoundedRectangle.plate)
                        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @State private var throughText = ""

    private func windowSection(_ spec: OwlShapeSpec) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("裁切页签 / 穿透窗口").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            HStack(spacing: 4) {
                ForEach([(nil, "无"), ("clipPrev", "前一页"), ("clipNext", "后一页"),
                         ("through", "穿透")] as [(String?, String)], id: \.1) { option in
                    Button(option.1) {
                        if option.0 == "through" {
                            // Default target: the next page; pick below to change.
                            let pages = session.document.pages
                            let next = pages.indices.contains(session.currentPage + 1)
                                ? pages[session.currentPage + 1].id : pages.first?.id
                            session.owlSetShapeWindow(kind: "through", pageID: next)
                        } else {
                            session.owlSetShapeWindow(kind: option.0, pageID: nil)
                        }
                    }
                    .font(.caption.weight(spec.windowKind == option.0 ? .bold : .regular))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(spec.windowKind == option.0 ? Color.white : Color.ink)
                    .background(spec.windowKind == option.0 ? Color.accentColor : Color.paper,
                                in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    .buttonStyle(.plain)
                }
            }
            if spec.windowKind == "through" {
                Picker("目标页", selection: Binding(
                    get: { spec.windowPageID },
                    set: { pageID in session.owlSetShapeWindow(kind: "through", pageID: pageID) })) {
                    ForEach(Array(session.document.pages.enumerated()), id: \.element.id) { index, page in
                        Text("第 \(index + 1) 页").tag(UUID?.some(page.id))
                    }
                }
                .pickerStyle(.menu)
                .font(.subheadline)
                Toggle("穿透书写（写字落目标页）", isOn: Binding(
                    get: { spec.throughWrite },
                    set: { on in session.updateSelectedShape { $0.throughWrite = on } }))
                    .font(.subheadline).foregroundStyle(Color.ink)
                HStack(spacing: Space.x2) {
                    TextField("在窗口里写…", text: $throughText)
                        .textFieldStyle(.roundedBorder)
                    Button("写入目标页") {
                        session.owlThroughWrite(throughText)
                        throughText = ""
                    }
                    .buttonStyle(.owlLuna(.primary, compact: true))
                    .disabled(throughText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if spec.windowKind != nil {
                Button("刷新窗口预览") { session.owlRefreshShapeWindow() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                if spec.windowKind == "through", spec.windowPageID == nil {
                    Text("目标已丢失：重新选目标页，或选「无」取消窗口。")
                        .font(.footnote).foregroundStyle(Color.red)
                }
            }
        }
    }

    @ViewBuilder
    private var booleanSection: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("布尔运算").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            if otherShapes.isEmpty {
                Text("本页没有另一个形状。先用形状条再画一个闭合形状，压到它上面再回来。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            } else {
                ForEach(otherShapes) { other in
                    let chosen = booleanTarget == other.id
                    Button {
                        booleanTarget = chosen ? nil : other.id
                    } label: {
                        HStack {
                            Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                            Text("\(other.shape?.kind.title ?? "形状") · \(Int(other.size.width))×\(Int(other.size.height))")
                            Spacer()
                        }
                        .font(.subheadline).foregroundStyle(Color.ink)
                        .frame(minHeight: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? [.isSelected] : [])
                }
                if let target = booleanTarget,
                   let other = otherShapes.first(where: { $0.id == target }) {
                    let overlap = session.booleanIntersectionArea(with: target)
                    let preview = session.booleanPreviewAreas(with: target)
                    Text("次序：下方形状减上方形状（差集）。预览面积 并 \(preview?.union ?? 0) / 交 \(preview?.intersect ?? 0) / 差 \(preview?.subtract ?? 0) 平方页点。")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                    Button("交换上下次序（差集反向）") {
                        session.owlSwapShapeOrder(with: target)
                    }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                    HStack(spacing: Space.x2) {
                        ForEach(EditorSession.OwlBooleanOp.allCases, id: \.rawValue) { op in
                            Button(op.title) {
                                session.booleanSelected(op, with: other.id)
                                booleanTarget = nil
                            }
                            .buttonStyle(.owlLuna(.secondary, compact: true))
                            .disabled(op == .intersect && overlap < 1)
                            .accessibilityIdentifier("editor.shape.boolean.\(op.rawValue)")
                        }
                    }
                    if overlap < 1 {
                        Text("没有交集，交集不可用。").font(.footnote).foregroundStyle(Color.textSecondary)
                    }
                }
            }
        }
    }
}

/// Line style, arrows, label and binding for the selected connector.
/// Opened from the arrange bar ("线条").
struct OwlConnectorPanel: View {
    @ObservedObject var session: EditorSession
    var close: (() -> Void)? = nil
    @State private var labelDraft = ""
    @State private var loadedFor: UUID?

    private var spec: OwlConnectorSpec? { session.selectedItem?.connector }

    var body: some View {
        PanelChrome(fill: Color.board, done: { close?() }) {
            Text("连接线")
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x4) {
                    if let spec {
                        bindingLine(spec)
                        styleRow(spec)
                        Toggle("起点箭头", isOn: Binding(get: { spec.arrowAtStart },
                                                        set: { on in session.updateSelectedConnector { $0.arrowAtStart = on } }))
                        Toggle("终点箭头", isOn: Binding(get: { spec.arrowAtEnd },
                                                        set: { on in session.updateSelectedConnector { $0.arrowAtEnd = on } }))
                        Toggle("虚线", isOn: Binding(get: { spec.dashed },
                                                    set: { on in session.updateSelectedConnector { $0.dashed = on } }))
                        OwlGEColourRow(title: "线色", current: spec.color) { value in
                            session.updateSelectedConnector { $0.color = value }
                        }
                        HStack {
                            Text("线宽").font(.subheadline).foregroundStyle(Color.ink)
                            Slider(value: Binding(get: { Double(spec.width) },
                                                  set: { value in session.updateSelectedConnector { $0.width = CGFloat(value) } }),
                                   in: 0.5...12, step: 0.5)
                            Text(String(format: "%.1f", spec.width)).monospacedDigit().foregroundStyle(Color.textSecondary)
                        }
                        labelSection(spec)
                        waypointSection(spec)
                        rebindSection(spec)
                        if spec.sourceID != nil || spec.targetID != nil {
                            Button("断开连接（线留在原地）", role: .destructive) {
                                session.disconnectSelectedConnector()
                            }
                            .font(.subheadline)
                            .accessibilityIdentifier("editor.connector.disconnect")
                        }
                        Text("移动、旋转、缩放两端对象，箭头贴着边跟随；删掉对象线保留并标红叉，撤销后重新绑定。")
                            .font(.footnote).foregroundStyle(Color.textSecondary)
                    } else {
                        Text("先选中页面上的一条连接线。").font(.subheadline).foregroundStyle(Color.textSecondary)
                    }
                }
                .padding(Space.x4)
                .frame(width: 430, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 620)
        }
        .onAppear { loadLabel() }
        .accessibilityIdentifier("editor.connector.panel")
    }

    private func bindingLine(_ spec: OwlConnectorSpec) -> some View {
        let text: String = if spec.isBroken {
            "已断链：被连的对象已删除，线冻结在最后位置；撤销删除可重新绑定。"
        } else if spec.sourceID != nil && spec.targetID != nil {
            "两端都已绑定对象。"
        } else if spec.sourceID != nil || spec.targetID != nil {
            "一端绑定对象，另一端自由。"
        } else {
            "自由线，两端未绑定。用形状条拖线时把端点落在对象边上即可吸附绑定。"
        }
        return Text(text).font(.footnote).foregroundStyle(spec.isBroken ? Color.red : Color.textSecondary)
    }

    private func styleRow(_ spec: OwlConnectorSpec) -> some View {
        HStack(spacing: Space.x2) {
            Text("线型").font(.subheadline).foregroundStyle(Color.ink)
            ForEach(OwlConnectorSpec.Style.allCases, id: \.rawValue) { style in
                Button(style.title) { session.updateSelectedConnector { $0.style = style } }
                    .buttonStyle(.owlLuna(spec.style == style ? .primary : .secondary, compact: true))
                    .accessibilityIdentifier("editor.connector.style.\(style.rawValue)")
            }
        }
    }

    private func labelSection(_ spec: OwlConnectorSpec) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("线上的文字").font(.subheadline).foregroundStyle(Color.ink)
            HStack(spacing: Space.x2) {
                TextField("例如：导致 / 包含", text: $labelDraft)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("editor.connector.label")
                Button("放上") {
                    let label = labelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    session.updateSelectedConnector { $0.label = label }
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
            }
            HStack {
                Text("位置").font(.subheadline).foregroundStyle(Color.ink)
                Slider(value: Binding(get: { spec.labelPosition },
                                      set: { value in session.updateSelectedConnector { $0.labelPosition = value } }),
                       in: 0...1, step: 0.05)
                Text("\(Int(spec.labelPosition * 100))%").monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            Toggle("标签沿线方向", isOn: Binding(get: { spec.labelAlong },
                                                set: { on in session.updateSelectedConnector { $0.labelAlong = on } }))
                .font(.subheadline).foregroundStyle(Color.ink)
            HStack {
                Text("标签偏移").font(.subheadline).foregroundStyle(Color.ink)
                Slider(value: Binding(get: { Double(spec.labelOffset) },
                                      set: { value in session.updateSelectedConnector { $0.labelOffset = CGFloat(value) } }),
                       in: -80...80, step: 2)
                Text("\(Int(spec.labelOffset))").monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            Text("曲线标签按弧长定位；线太短时标签自动外置。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
    }

    private func waypointSection(_ spec: OwlConnectorSpec) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack {
                Text("绕行点").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                Spacer()
                Button("加绕行点") { session.addConnectorWaypoint() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
            }
            ForEach(Array(spec.waypoints.enumerated()), id: \.offset) { index, point in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("点 \(index + 1) · 沿线 \(Int(point.x * 100))% · 偏移 \(Int(point.y))")
                            .font(.caption).foregroundStyle(Color.textSecondary)
                        Spacer()
                        Button("删除", role: .destructive) {
                            session.removeConnectorWaypoint(at: index)
                        }
                        .font(.caption)
                    }
                    Slider(value: Binding(get: { Double(point.x) },
                                          set: { session.moveConnectorWaypoint(at: index, t: $0, offset: nil) }),
                           in: 0.02...0.98, step: 0.02)
                    Slider(value: Binding(get: { Double(point.y) },
                                          set: { session.moveConnectorWaypoint(at: index, t: nil, offset: $0) }),
                           in: -300...300, step: 5)
                }
            }
        }
    }

    private func rebindSection(_ spec: OwlConnectorSpec) -> some View {
        let candidates: [PageItem] = {
            guard let selection = session.selection,
                  let page = session.document.pages.first(where: { $0.id == selection.pageID })
            else { return [] }
            return page.items.filter { $0.connector == nil && $0.id != selection.itemID }
        }()
        return VStack(alignment: .leading, spacing: Space.x2) {
            Text("端点绑定").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            ForEach([true, false], id: \.self) { isStart in
                HStack(spacing: Space.x2) {
                    Text(isStart ? "起点" : "终点").font(.subheadline).foregroundStyle(Color.ink)
                    Menu(isStart
                         ? (spec.sourceBroken ? "已断链" : spec.sourceID == nil ? "自由端" : "已绑定")
                         : (spec.targetBroken ? "已断链" : spec.targetID == nil ? "自由端" : "已绑定")) {
                        Button("自由端") { session.rebindConnectorEnd(start: isStart, to: nil) }
                        ForEach(candidates) { item in
                            Button(item.shape?.kind.title ?? item.owlKindName) {
                                session.rebindConnectorEnd(start: isStart, to: item.id)
                            }
                        }
                    }
                    .font(.subheadline)
                    Spacer()
                }
            }
        }
    }

    private func loadLabel() {
        guard loadedFor != session.selection?.itemID else { return }
        loadedFor = session.selection?.itemID
        labelDraft = spec?.label ?? ""
    }
}

/// Pick the object the selected one joins to. Opened from the arrange bar
/// ("连接到…") on any object that is not itself a connector.
struct OwlConnectPanel: View {
    @ObservedObject var session: EditorSession
    var close: (() -> Void)? = nil

    private var candidates: [PageItem] {
        guard let selection = session.selection,
              let page = session.document.pages.first(where: { $0.id == selection.pageID }) else { return [] }
        return page.items.filter { $0.connector == nil && $0.content != .unknown && $0.id != selection.itemID }
    }

    var body: some View {
        PanelChrome(fill: Color.board, done: { close?() }) {
            Text("连接到…")
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x2) {
                    if candidates.isEmpty {
                        Text("本页没有别的对象可连。先放一个形状、文字框或图片，再回来连接。")
                            .font(.subheadline).foregroundStyle(Color.textSecondary)
                    } else {
                        Text("点一个对象，箭头从当前对象连到它；之后移动或旋转任一对象，箭头贴边跟随。")
                            .font(.footnote).foregroundStyle(Color.textSecondary)
                        ForEach(candidates) { item in
                            Button {
                                session.connectSelected(to: item.id)
                                close?()
                            } label: {
                                HStack(spacing: Space.x3) {
                                    Image(systemName: item.shape != nil ? "pentagon" : item.text != nil ? "character.textbox" : "photo")
                                        .frame(width: 22)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(title(of: item)).font(.subheadline).lineLimit(1)
                                        Text("\(Int(item.size.width))×\(Int(item.size.height)) · 位置 \(Int(item.center.x)), \(Int(item.center.y))")
                                            .font(.caption).foregroundStyle(Color.textSecondary)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right").foregroundStyle(Color.textSecondary)
                                }
                                .foregroundStyle(Color.ink)
                                .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(Space.x4)
                .frame(width: 430, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 560)
        }
        .accessibilityIdentifier("editor.connect.panel")
    }

    private func title(of item: PageItem) -> String {
        if let shape = item.shape { return shape.kind.title }
        if let text = item.text?.string.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return String(text.prefix(28))
        }
        return item.owlKindName
    }
}
