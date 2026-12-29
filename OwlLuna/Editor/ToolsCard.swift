import SwiftUI

/// ZoomNotes 9.5.0 p.39 风格紧凑 5 列方块图标网格「工具总表」弹窗（A04）。
/// 点击任意工具立即启用（面板被 Pin 固定时保持常驻以便连续调用），右上提供一键原地切换「调整笔栏」自定义视图。
struct ToolsCard: View {
    @ObservedObject var session: EditorSession
    let use: (ToolExtra) -> Void
    @StateObject private var toolbox = Toolbox.shared
    @State private var showingPanel = false

    static let symbol = "pencil.and.ruler"

    var body: some View {
        let changing = toolbox.penHelpersOn
        Button {
            showingPanel.toggle()
        } label: {
            Label("工具", systemImage: Self.symbol)
        }
        .buttonStyle(TrayIconStyle(mustard: !changing.isEmpty))
        .modifier(PanelPresenter(isPresented: $showingPanel) {
            ZNToolsGridPanel(session: session, toolbox: toolbox, use: use) {
                showingPanel = false
            }
        })
        .accessibilityValue(Text(changing.map(\.title).formatted(.list(type: .and))))
        .accessibilityHint(Text("打开七大类紧凑方块工具总表与笔栏自定义"))
        .accessibilityAddTraits(changing.isEmpty ? [] : .isSelected)
        .recordsPanelTrigger()
        .accessibilityIdentifier("editor.tools.card")
        .anchorPreference(key: ToolsPlateKey.self, value: .bounds) { $0 }
    }
}

/// ZoomNotes 5 列高密度方块图标网格工具面板 + 原地切换笔栏自定义。
private struct ZNToolsGridPanel: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var toolbox: Toolbox
    let use: (ToolExtra) -> Void
    let close: () -> Void

    @State private var query = ""
    @State private var customisingTray = false
    @Environment(\.panelClose) private var panelClose

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)

    private func trigger(_ extra: ToolExtra) {
        if let panelClose, extra == .importWord || extra == .importPDF || extra == .importImage || extra == .picture {
            panelClose(then: { use(extra) })
            return
        }
        use(extra)
        if let panelClose {
            panelClose()
        } else {
            close()
        }
    }

    var body: some View {
        PanelChrome(fill: Color.board, done: close) {
            HStack(spacing: Space.x2) {
                Text(customisingTray ? "自定义笔栏工具" : "工具总表")
                Spacer(minLength: 4)
                Button {
                    withAnimation(Motion.quick) { customisingTray.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: customisingTray ? "square.grid.3x3" : "slider.horizontal.3")
                        Text(customisingTray ? "返回总表" : "自定义")
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.onPrimaryCloth.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("editor.tools.card.toggleCustomise")
            }
        } content: {
            if customisingTray {
                ShortcutOptions(toolbox: toolbox, close: close)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.footnote)
                            .foregroundStyle(Color.textSecondary)
                        TextField("搜索七大类工具…", text: $query)
                            .font(.subheadline)
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Color.textSecondary)
                                    .frame(width: 32, height: 32)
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
                        VStack(alignment: .leading, spacing: Space.x3) {
                            ForEach(OwlCatalogueCommandID.catalogue, id: \.0.id) { category, commands in
                                let extras = commands.compactMap(\.toolExtra).filter { extra in
                                    extra != .layers && (
                                        query.isEmpty
                                        || extra.title.localizedCaseInsensitiveContains(query)
                                        || category.rawValue.localizedCaseInsensitiveContains(query)
                                    )
                                }
                                if !extras.isEmpty {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(category.rawValue)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Color.textSecondary)
                                            .padding(.horizontal, 2)
                                        LazyVGrid(columns: columns, spacing: 6) {
                                            ForEach(extras) { extra in
                                                tile(extra)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(Space.x3)
                    }
                    .accessibilityIdentifier("editor.tools.card.list")
                    .scrollBounceBehavior(.basedOnSize)
                }
                .frame(minWidth: 0, idealWidth: 392, maxWidth: 392)
                .frame(idealHeight: 500, maxHeight: 580)
            }
        }
    }

    private func tile(_ extra: ToolExtra) -> some View {
        let active = toolbox.isOn(extra, zoomWindowOpen: session.isZoomWindowOpen)
        return Button {
            trigger(extra)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: extra.symbol)
                    .font(.system(size: 18, weight: .medium))
                    .frame(height: 22)
                Text(extra.title)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(active ? Color(hex: 0x1B2230) : Color.ink)
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.horizontal, 3)
            .background(
                active ? Color.mustard : Color.paper,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(active ? Color.ink.opacity(0.35) : Color.hairline, lineWidth: active ? 1.5 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(extra.title))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("editor.tools.card.\(extra.rawValue)")
    }
}

/// Where the Tools plate stands, for the strip of shapes to stand level with it.
struct ToolsPlateKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

extension ShapeStrip {
    /// What is left between the strip and the rail or the band.
    static let gap = Space.x2

    /// How long the strip is along its buttons: the shapes, a rule and Undo.
    static func length(button: CGFloat = ToolTray.button) -> CGFloat {
        CGFloat(ShapeKind.allCases.count + 1) * button + 1 + Space.x2 * 4
    }

    /// Where a strip of `length` starts so that it is centred on `mid`, kept within `extent` where it fits.
    static func start(at mid: CGFloat, length: CGFloat, within extent: CGFloat) -> CGFloat {
        min(max(mid - length / 2, 0), max(extent - length, 0))
    }
}

extension View {
    /// While Shapes is out, stands its strip as a column on the page beside the rail, level with the Tools plate, or as a
    /// row hanging under the band, past the `clearing` points that the Pages column or the running head takes.
    func shapeStripBeside(session: EditorSession, rail: VerticalBar?, band: TopBand?, clearing: CGFloat = 0) -> some View {
        modifier(ShapeStripBeside(session: session, rail: rail, band: band, clearing: clearing))
    }
}

private struct ShapeStripBeside: ViewModifier {
    let session: EditorSession
    let rail: VerticalBar?
    let band: TopBand?
    let clearing: CGFloat
    @StateObject private var toolbox = Toolbox.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let out = toolbox.shape != nil
        content.overlayPreferenceValue(ToolsPlateKey.self) { anchor in
            GeometryReader { proxy in
                if out, let anchor { strip(plate: proxy[anchor], in: proxy.size).transition(.opacity) }
            }
            .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: out)
        }
    }

    @ViewBuilder
    private func strip(plate: CGRect, in size: CGSize) -> some View {
        let length = ShapeStrip.length()
        if let rail {
            let top = ShapeStrip.start(at: plate.midY, length: length, within: size.height)
            let away = ToolTray.height + ShapeStrip.gap + clearing
            ShapeStrip(session: session, toolbox: toolbox, axis: .vertical)
                .offset(x: rail.edge == .trailing ? -away : away, y: top)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: rail.edge == .trailing ? .topLeading : .topTrailing)
        } else if let band {
            let drop = max(band.height - band.top - ToolTray.button, 0) / 2
            ShapeStrip(session: session, toolbox: toolbox)
                .offset(x: ShapeStrip.start(at: plate.midX, length: length, within: size.width), y: plate.maxY + drop + clearing + ShapeStrip.gap)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
