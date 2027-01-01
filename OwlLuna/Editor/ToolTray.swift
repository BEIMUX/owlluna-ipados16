import SwiftUI
import PencilKit

/// The tools, on one dockable board in the editor: the pens with their inks, the eraser, the lasso, and the
/// shortcuts chosen to stand beside them. It floats over the desk and takes nothing from the page's width; the page
/// stack leaves room under the last page for it.
struct ToolTray: View {
    @ObservedObject private var workspace = OwlWorkspaces.shared
    @ObservedObject var session: EditorSession
    /// The width of the pane the tray stands in.
    let room: CGFloat
    /// Down the vertical bar of an iPhone Duo the tray is a column of the pens, the eraser and the lasso.
    var vertical = false
    /// Along the band across the top of an opened iPhone Duo held upright it is the same, in a row.
    var inBand = false
    var dockEdge: String? = nil
    typealias DockGesture = OwlDockGesture
    var dockGesture: DockGesture? = nil
    var dock: ((String) -> Void)? = nil
    var collectionsVisible = false
    let use: (ToolExtra) -> Void
    @StateObject private var toolbox = Toolbox.shared
    @State private var hidden: Edge.Set = []
    @State private var editing: UUID?
    @State private var editingEraser = false
    @State private var customising = false
    @State private var showingCollections = false
    @State private var showingColors = false
    @State private var showingLassoOptions = false
    /// The shortcut being replaced, only ever set inside the customise panel.
    @State private var reassigning: ToolExtra?
    /// A shortcut with no panel of its own, held: its small menu is showing.
    @State private var menuExtra: ToolExtra?
    /// One gate for every button on the bar: a hold that opens a panel or
    /// drags the tray must not also fire the button's tap on release.
    @State private var gate = TrayHoldGate()
    @State private var primaryTaps = OwlPrimaryToolTaps<ToolChoice>()
    @State private var pendingSettings: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase
    @State private var trayAnchor: CGPoint?
    /// Where the tray stands in the window, for keeping its indicators
    /// and shape strip below the docked chrome wherever it is docked.
    @State private var trayFrame = CGRect.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.panelTopInset) private var dockedFloor
    /// Bumped when the fixed slots or the tray style change in the
    /// customise panel, so the bar re-lays itself out at once (A03/A04).
    @State private var layoutTick = 0
    @AppStorage(OwlTrayStyle.storageKey) private var trayStyleRaw = OwlTrayStyle.single.rawValue
    @AppStorage("znToolTrayCollapsed") private var znTrayCollapsed = false
    @AppStorage("znTrayInlinePalette") private var znTrayInlinePalette = true
    @AppStorage("owlDockedPalette") private var dockID = ""
    @ObservedObject private var palettes = OwlPenPalettes.shared
    @Environment(\.colorScheme) private var scheme
    private var trayStyle: OwlTrayStyle { OwlTrayStyle(rawValue: trayStyleRaw) ?? .single }

    /// The arrow edge a card from this tray prefers: out of the docked
    /// row into the middle area, beside a side tray, above a foot tray.
    /// Floating, the docked-chrome plan chooses by room.
    private var popoverArrow: Edge? {
        switch dockEdge {
        case "top": .top
        case "bottom": .bottom
        case "leading": .leading
        case "trailing": .trailing
        default: inBand ? .top : nil
        }
    }

    /// One of the three top rows, all 40 tall.
    static let height: CGFloat = 40
    /// What is left under the tray, above the home indicator's margin or the zoom window.
    static let gap = Space.x2
    static let slot: CGFloat = 34
    static let button: CGFloat = 36
    private static let inset = Space.x2
    private static let rule: CGFloat = 13
    private static let margin = Space.x4
    private static let fade: CGFloat = 20

    /// How a tray is shared out: the width its pens get, in which they scroll if it is short, and how many shortcuts show.
    struct Plan: Equatable {
        var pens: CGFloat
        var extras: Int
    }

    /// Kept for callers that still ask how a tray would be shared out. The tray
    /// itself no longer hides shortcuts to fit: it is as wide as its content,
    /// and scrolls as one strip when the room is short (see `tray`).
    static func plan(pens: Int, extras: Int, room: CGFloat) -> Plan {
        let need: CGFloat = CGFloat(pens + (pens < ToolShelf.limit ? 1 : 0)) * slot
        let fixed: CGFloat = button * 3 + rule * 2 + inset * 2
        let space: CGFloat = room - margin * 2 - fixed
        var shown = extras
        while shown > 0, space - CGFloat(shown) * button < min(need, slot * 3) { shown -= 1 }
        return Plan(pens: max(min(need, space - CGFloat(shown) * button), slot), extras: shown)
    }

    /// The strip of shapes keeps within the pane while the tray does, its buttons narrowing as far as their wells when they must.
    static func shapeButton(room: CGFloat) -> CGFloat {
        min(button, max(ToolSwatch.side, (room - margin * 2 - rule - inset * 2) / CGFloat(ShapeKind.allCases.count + 1)))
    }

    var body: some View {
        let _ = layoutTick
        return Group {
            if vertical {
                if dockEdge != nil { dockedColumn } else { column }
            } else if inBand {
                row
            } else {
                tray
            }
        }
        .modifier(TrayDockGesture(gesture: dockGesture))
        .trayDragFreeze()
        .onDisappear { cancelPrimaryTaps() }
        .legacyOnChange(of: scenePhase) { _, phase in
            if phase != .active { cancelPrimaryTaps() }
        }
        .legacyOnChange(of: toolbox.choice) { _, tool in
            if let key = primaryTaps.key, key != tool { cancelPrimaryTaps() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .owlFixedSlotsDidChange)) { _ in layoutTick += 1 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global).integral } action: { frame in
            if trayFrame != frame { trayFrame = frame }
        }
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin in
            if let trayAnchor, hypot(origin.x - trayAnchor.x, origin.y - trayAnchor.y) > 12 {
                cancelPrimaryTaps()
                gate.trayMoved()
                self.trayAnchor = origin
            } else if trayAnchor == nil {
                trayAnchor = origin
            }
        }
    }

    // Inline trays share the docked order and expose every configured shortcut.
    private var column: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                fixedPieces(pens: workspacePens, axis: .vertical)
                ForEach(shownTrayExtras) { extraButton($0) }
                customiseButton
            }
        }
        .frame(width: Self.button)
        .accessibilityIdentifier("editor.tools.tray")
    }

    private var row: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                fixedPieces(pens: workspacePens)
                rule
                ForEach(shownTrayExtras) { extraButton($0) }
                customiseButton
            }
        }
        .frame(height: Self.button)
        .accessibilityIdentifier("editor.tools.tray")
    }

    /// The docked column has one scrolling stack and keeps the original
    /// Customise button at its end, even when space is tight.
    private var workspacePens: [ToolPreset] {
        toolbox.shelf.usable.filter { workspace.current.shows("pen." + $0.shownKind.rawValue) }
    }

    private var dockedColumn: some View {
        let pens = workspacePens
        let extras = shownTrayExtras
        let penLength = CGFloat(pens.count + (toolbox.shelf.isFull ? 0 : 1)) * Self.slot
        let toolsLength = penLength + CGFloat(2 + extras.count) * Self.button + Self.rule
        let toolsRoom = max(0, room - Self.button - Self.inset * 2)
        return VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    fixedPieces(pens: pens, axis: .vertical)
                    dockingSurface {
                        Rectangle().fill(Color.hairline).frame(width: 24, height: 1).padding(.vertical, Space.x2)
                            .frame(width: Self.button)
                    }
                    ForEach(extras) { extraButton($0) }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .vertical)
            .frame(height: min(toolsLength, toolsRoom))
            customiseButton
        }
        .padding(.vertical, Self.inset)
        .frame(width: Self.height)
        .overlay(alignment: .top) {
            if dockGesture != nil { dockingSurface { Color.clear.frame(width: Self.height, height: Self.inset) } }
        }
        .overlay(alignment: .bottom) {
            if dockGesture != nil { dockingSurface { Color.clear.frame(width: Self.height, height: Self.inset) } }
        }
        .board(in: RoundedRectangle.bar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Tools"))
        .accessibilityIdentifier("editor.tools.tray")
        .accessibilityActions { dockingActions }
        .environment(\.panelsOpenBeside, true)
        .overlay(alignment: dockEdge == "leading" ? .trailing : .leading) {
            if toolbox.shape != nil {
                ShapeStrip(session: session, toolbox: toolbox, axis: .vertical, gate: gate, dockGesture: dockGesture)
                    .alignmentGuide(.trailing) { $0[.leading] - Space.x2 }
                    .alignmentGuide(.leading) { $0[.trailing] + Space.x2 }
                    .transition(.opacity)
            }
        }
    }

    /// The bar at its content's full width — every pen, the eraser, the
    /// lasso, every shortcut and customise — floating or docked alike; it
    /// never shrinks by hiding tools. Only when the room the editor gives it
    /// is shorter than the content does the whole strip scroll sideways,
    /// with faded ends and chevrons saying so.
    @ViewBuilder
    private var tray: some View {
        let top = dockEdge == "top"
        if znTrayCollapsed {
            collapsedTrayCapsule(top: top)
        } else {
            let pens = workspacePens
            let extras = shownTrayExtras
            let penSlots = CGFloat(pens.count + (toolbox.shelf.isFull ? 0 : 1))
            let hasInlinePalette = znTrayInlinePalette && toolbox.pen?.inkType != nil
            let inlineExtraWidth: CGFloat = hasInlinePalette ? (Self.rule + 412) : 0
            let collapseButtonWidth: CGFloat = 28
            let content = collapseButtonWidth + penSlots * Self.slot + Self.rule * 2
                + CGFloat(2 + extras.count + 1) * Self.button + inlineExtraWidth + Self.inset * 2
            let available = room > 0 ? room : content
            let width = min(content, available)
            let scrolls = content > width + 0.5
            // The shape strip stands under the tray wherever standing over it
            // would put it in the docked rows: top-docked, or floated up
            // against them. At the foot it stands over the tray as before.
            let stripBelow = top || (dockedFloor > 0 && !trayFrame.isEmpty
                && trayFrame.minY - Space.x2 - Self.height < dockedFloor)
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Button {
                            withAnimation(Motion.quick) { znTrayCollapsed = true }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.textSecondary)
                                .frame(width: collapseButtonWidth, height: Self.button)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("折叠主工具栏"))
                        .accessibilityIdentifier("editor.tools.collapse")

                        fixedPieces(pens: pens)
                        if let activePen = toolbox.pen, let activeInk = activePen.inkType, znTrayInlinePalette {
                            rule
                            znInlinePalette(pen: activePen, ink: activeInk)
                        }
                        rule
                        if trayStyle == .fan {
                            fanExtras(extras)
                        } else {
                            ForEach(extras) { extraButton($0) }
                        }
                        customiseButton
                    }
                    .padding(.horizontal, Self.inset)
                    .frame(height: Self.button)
                    if trayStyle == .double {
                        Divider().overlay(Color.hairline)
                        secondRow
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollIndicators(.hidden)
            .legacyScrollChange(for: Edge.Set.self) { geometry in
                let x = geometry.contentOffset.x, end = geometry.contentSize.width - geometry.containerSize.width
                return (x > 1 ? Edge.Set.leading : []).union(x < end - 1 ? .trailing : [])
            } action: { _, edges in hidden = edges }
            .frame(width: width, height: trayStyle == .double ? Self.height * 2 : Self.height)
            .mask { edgeFade(scrolls) }
            .overlay(alignment: .leading) { if scrolls, hidden.contains(.leading) { scrollHint("chevron.left") } }
            .overlay(alignment: .trailing) {
                if scrolls, hidden.isEmpty || hidden.contains(.trailing) { scrollHint("chevron.right") }
            }
            .background { if top { Color.board } else { Color.clear } }
            .modifier(DockedTraySurface(top: top))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Tools"))
            .accessibilityIdentifier("editor.tools.tray")
            .accessibilityActions { dockingActions }
            .overlay(alignment: stripBelow ? .bottom : .top) {
                if toolbox.shape != nil {
                    ShapeStrip(session: session, toolbox: toolbox, button: Self.shapeButton(room: room), gate: gate, dockGesture: dockGesture)
                        .alignmentGuide(.top) { $0[.bottom] + Space.x2 }
                        .alignmentGuide(.bottom) { $0[.top] - Space.x2 }
                        .transition(.opacity)
                }
            }
            .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: toolbox.shape == nil)
        }
    }

    private func collapsedTrayCapsule(top: Bool) -> some View {
        let light = InkStyle.inkIsLight(session)
        let activePen = toolbox.pen
        let toolTitle: String = {
            switch toolbox.choice {
            case .pen: return activePen.map { "\($0.kindName) · \($0.widthName)" } ?? "画笔"
            case .eraser: return "橡皮"
            case .lasso: return "套索"
            }
        }()
        return Button {
            withAnimation(Motion.quick) { znTrayCollapsed = false }
        } label: {
            HStack(spacing: 6) {
                if let pen = activePen {
                    Circle()
                        .fill(InkStyle.shown(pen.tint, light: light))
                        .frame(width: 12, height: 12)
                        .overlay { Circle().strokeBorder(Color.hairline, lineWidth: 0.8) }
                } else {
                    Image(systemName: toolbox.choice == .eraser ? "eraser" : "lasso")
                        .font(.caption.weight(.semibold))
                }
                Text(toolTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.ink)
                Image(systemName: "chevron.right.2")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 12)
            .frame(height: Self.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background { if top { Color.board } else { Color.clear } }
        .modifier(DockedTraySurface(top: top))
        .accessibilityLabel(Text("展开主工具栏（当前 \(toolTitle)）"))
        .accessibilityIdentifier("editor.tools.tray")
    }

    /// 对照录屏真图 10 与 14：主栏中部实时纸纹笔触预览块 + 线宽徽标 + 8 快捷色块 + 7 档预设粗细圆点。
    @ViewBuilder
    private func znInlinePalette(pen: ToolPreset, ink: PKInkingTool.InkType) -> some View {
        let onDark = session.inkIsLight
        let turned = session.paperIsNight
        let night = scheme == .dark && !onDark
        let solid = ToolSwatch.ink(pen, onDark: onDark, solid: true, turned: turned)
        let paper = ToolSwatch.paper(onDark: onDark, night: night)
        let light = onDark || turned
        let custom = palettes.selection.custom.first { $0.id.uuidString == dockID }
        let fallback = dockID == OwlPenPaletteSelection.defaultID.uuidString
            ? TrayPenColors.defaults : Array(ToolPreset.palette(for: ink).prefix(8))
        let swatches = custom?.swatches ?? fallback
        let presetWidths: [Double] = [0.25, 0.5, 1.0, 2.0, 3.5, 6.0, 10.0]

        HStack(spacing: 6) {
            if workspace.current.shows("preview") {
            Button {
                editing = pen.id
            } label: {
                HStack(spacing: 4) {
                    ZNLiveStrokePreviewStrip(
                        kind: ink,
                        width: pen.width,
                        inkColor: solid,
                        paperColor: paper,
                        opacity: pen.opacity,
                        compact: true
                    )
                    .frame(width: 62)

                    Text(pen.widthName)
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.ink)
                        .padding(.horizontal, 5)
                        .frame(height: 24)
                        .background(Color.well, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("当前笔触预览，线宽 \(pen.widthName)"))
            .accessibilityIdentifier("editor.tools.inlinePreview")
            }
            if workspace.current.shows("colours") {

            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
                ForEach(swatches, id: \.self) { tint in
                    let isSelected = tint == pen.tint
                    Button {
                        palettes.remember(tint)
                        toolbox.changePen(pen.id) { $0.setTint(tint) }
                    } label: {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(InkStyle.shown(tint, light: light))
                            .frame(width: 17, height: 17)
                            .overlay {
                                RoundedRectangle(cornerRadius: 3)
                                    .strokeBorder(
                                        isSelected ? Color.accentColor : Color.ink.opacity(0.28),
                                        lineWidth: isSelected ? 2 : 0.8
                                    )
                            }
                            .padding(2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(ToolPreset.colorName(tint, light: light)))
                }
            }
            }
            .frame(width: 189, height: 30)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("editor.tools.quickColours")
            }

            // 3. 7 档预设粗细圆点（一键秒切线宽）
            HStack(spacing: 2) {
                ForEach(Array(presetWidths.enumerated()).filter { workspace.current.shows("width." + String($0.offset)) }, id: \.offset) { idx, targetW in
                    let active = abs(pen.width - targetW) < 0.14
                    let dotDiameter = CGFloat(2.5 + Double(idx) * 1.55)
                    Button {
                        let valid = ToolPreset.widths(of: ink)
                        let clamped = min(max(targetW, valid.lowerBound), valid.upperBound)
                        toolbox.changePen(pen.id) { $0.width = clamped }
                    } label: {
                        ZStack {
                            if active {
                                Circle()
                                    .strokeBorder(Color.accentColor, lineWidth: 1.3)
                                    .frame(width: 19, height: 19)
                            }
                            Circle()
                                .fill(active ? Color.accentColor : Color.ink.opacity(0.65))
                                .frame(width: dotDiameter, height: dotDiameter)
                        }
                        .frame(width: 20, height: 26)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("线宽 \(String(format: "%.2g", targetW))"))
                    .accessibilityIdentifier("editor.tools.widthDot.\(idx)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("editor.tools.quickWidths")
        }
    }

    /// The pens fade out at an end they run on past.
    private func edgeFade(_ scrolls: Bool, axis: Axis = .horizontal) -> some View {
        let across = axis == .horizontal
        let start = scrolls && hidden.contains(across ? .leading : .top), end = scrolls && hidden.contains(across ? .trailing : .bottom)
        return (across ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))) {
            LinearGradient(colors: [.black.opacity(start ? 0 : 1), .black], startPoint: across ? .leading : .top, endPoint: across ? .trailing : .bottom)
                .frame(width: across ? Self.fade : nil, height: across ? nil : Self.fade)
            Color.black
            LinearGradient(colors: [.black, .black.opacity(end ? 0 : 1)], startPoint: across ? .leading : .top, endPoint: across ? .trailing : .bottom)
                .frame(width: across ? Self.fade : nil, height: across ? nil : Self.fade)
        }
    }

    private var rule: some View {
        dockingSurface {
            Rectangle().fill(Color.hairline).frame(width: 1, height: 20)
                .frame(width: Self.rule, height: Self.button)
        }
    }

    /// Says the strip runs on past this end. Never takes a touch.
    private func scrollHint(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color.textSecondary)
            .frame(width: 16, height: 16)
            .background(Color.board.opacity(0.85), in: Circle())
            .overlay { Circle().strokeBorder(Color.hairline, lineWidth: 1) }
            .padding(.horizontal, 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }


    /// The fan form (A03): the shortcuts stand on a shallow arc over the
    /// tray's line, spread from its middle, each still its own button.
    private func fanExtras(_ extras: [ToolExtra]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(extras.enumerated()), id: \.element.id) { index, extra in
                let middle = Double(extras.count - 1) / 2
                let step = middle == 0 ? 0 : (Double(index) - middle) / middle
                extraButton(extra)
                    .offset(y: -CGFloat(14 * (1 - step * step)))
                    .rotationEffect(.degrees(step * 10))
            }
        }
        .accessibilityIdentifier("editor.tools.fan")
    }

    private var shownTrayExtras: [ToolExtra] {
        // Layers lives fixed at the left of the function bar (spec E05), not as a
        // hideable tray shortcut.
        toolbox.shortcutOrder.filter { $0 != .layers && toolbox.extras.contains($0) }
    }

    /// The bar's own surface and separators are plain content now: the dock
    /// drag is one simultaneous gesture on the whole bar (see
    /// `TrayDockGesture`), so holding anywhere — a button included — and
    /// moving drags the bar, while a still hold on a button opens that
    /// tool's own panel on release (`trayHold`).
    @ViewBuilder private func dockingSurface<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().contentShape(.interaction, Rectangle())
    }

    @ViewBuilder private var dockingActions: some View {
        if let dock {
            Button("停靠到顶部") { dock("top") }
            Button("停靠到底部") { dock("bottom") }
            Button("停靠到左侧") { dock("leading") }
            Button("停靠到右侧") { dock("trailing") }
        }
    }

    /// The fixed pieces in the order the reader arranged them, hidden
    /// ones left out (A04). The pens are one piece; eraser and lasso
    /// can stand wherever — or nowhere — the reader put them, and both
    /// remain callable from the catalogue.
    @ViewBuilder
    private func fixedPieces(pens: [ToolPreset], axis: Axis = .horizontal) -> some View {
        ForEach(OwlFixedSlots.shown) { command in
            switch command {
            case .pen: penItems(pens)
            case .eraser: eraserButton
            case .lasso: lassoButton
            default: EmptyView()
            }
        }
    }

    /// The second row of the double-row tray (A03): it follows the tool
    /// in hand — a pen gets its colour and collections, the eraser its
    /// settings, the lasso its options — instead of repeating row one.
    private var secondRow: some View {
        HStack(spacing: 0) {
            switch toolbox.choice {
            case .pen:
                extraButton(.penColor)
                extraButton(.penCollections)
                Text("当前工具：笔").font(.caption).foregroundStyle(Color.textSecondary)
            case .eraser:
                Button { if !gate.tapSuppressed { showEraser() } } label: {
                    Label("橡皮设置", systemImage: "eraser")
                }
                .buttonStyle(TrayIconStyle())
                Text("当前工具：橡皮").font(.caption).foregroundStyle(Color.textSecondary)
            case .lasso:
                Button { if !gate.tapSuppressed { showingLassoOptions = true } } label: {
                    Label("套索设置", systemImage: "lasso")
                }
                .buttonStyle(TrayIconStyle())
                Text("当前工具：套索").font(.caption).foregroundStyle(Color.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.inset)
        .frame(height: Self.button)
        .accessibilityIdentifier("editor.tools.secondRow")
    }

    // MARK: Pens

    private func penRow(_ pens: [ToolPreset], axis: Axis = .horizontal) -> some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return ScrollViewReader { proxy in
            ScrollView(axis == .horizontal ? .horizontal : .vertical) {
                layout {
                    penItems(pens)
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: axis == .horizontal ? .horizontal : .vertical)
            .scrollIndicators(.hidden)
            .legacyScrollChange(for: Edge.Set.self) { geometry in
                // A tray with no width yet has no edges to report. The column and the band's row always have their room.
                guard room > 0 || inBand || vertical else { return [] }
                if axis == .vertical {
                    let y = geometry.contentOffset.y, end = geometry.contentSize.height - geometry.containerSize.height
                    return (y > 1 ? Edge.Set.top : []).union(y < end - 1 ? .bottom : [])
                }
                let x = geometry.contentOffset.x, end = geometry.contentSize.width - geometry.containerSize.width
                return (x > 1 ? Edge.Set.leading : []).union(x < end - 1 ? .trailing : [])
            } action: { _, edges in hidden = edges }
            .legacyOnChange(of: toolbox.choice) { _, choice in
                guard case .pen(let id) = choice, editing != id else { return }
                withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { proxy.scrollTo(id) }
            }
            .legacyOnChange(of: pens.map(\.id)) {
                guard case .pen(let id) = toolbox.choice else { return }
                withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { proxy.scrollTo(id) }
            }
        }
    }

    /// The same pen buttons, whether in a fixed-width shelf or one scrolling dock.
    @ViewBuilder
    private func penItems(_ pens: [ToolPreset]) -> some View {
        ForEach(Array(pens.enumerated()), id: \.element.id) { index, pen in
            penButton(pen, at: index, of: pens.count).id(pen.id)
        }
        if !toolbox.shelf.isFull {
            Button { if !gate.tapSuppressed { addPen() } } label: { Label("New Pen", systemImage: "plus") }
                .buttonStyle(NewPenButtonStyle(turned: vertical))
                .trayHold(gate: gate) { addPen() }
                .accessibilityHint(Text("Adds a pen like the one in hand, in another colour"))
                .accessibilityIdentifier("editor.tools.add")
        }
    }

    private func penButton(_ pen: ToolPreset, at index: Int, of count: Int) -> some View {
        let inHand = toolbox.choice == .pen(pen.id) && !session.isQuickZooming, name = pen.name(light: InkStyle.inkIsLight(session))
        // The pen in hand opens; any other is taken up.
        return Button {
            tapPrimary(.pen(pen.id), named: name) { editing = pen.id }
        } label: {
            ToolSwatch(preset: pen, inUse: inHand, onDark: session.inkIsLight, turned: session.paperIsNight)
        }
        .buttonStyle(ToolSwatchButtonStyle(turned: vertical))
        .trayHold(gate: gate) { cancelPrimaryTaps(); change(pen) }
        .dockedPopover(isPresented: Binding(get: { editing == pen.id }, set: { if !$0, editing == pen.id { editing = nil } }), arrowEdge: popoverArrow) {
            OwlPenOptionsCard(id: pen.id, toolbox: toolbox, onDark: session.inkIsLight, turned: session.paperIsNight, session: session,
                              finish: { editing = nil }, remove: { remove(pen) })
        }
        .accessibilityLabel(Text(name))
        .accessibilityValue(pen.opacity < 1 ? Text("线宽 \(pen.widthName)，不透明度 \(pen.opacityName)")
                                            : Text("线宽 \(pen.widthName)"))
        .accessibilityAddTraits(inHand ? .isSelected : [])
        .accessibilityActions {
            Button("Change Pen") { change(pen) }
            if index > 0 { Button(vertical ? "Move Up" : "Move Left") { toolbox.shelf.move(pen.id, by: -1) } }
            if index < count - 1 { Button(vertical ? "Move Down" : "Move Right") { toolbox.shelf.move(pen.id, by: 1) } }
            if count > 1 { Button("Remove") { remove(pen) } }
        }
        .accessibilityShowsLargeContentViewer { Label(name, systemImage: pen.symbol) }
        .accessibilityIdentifier("editor.tools.\(index + 1)")
    }

    private func cancelPrimaryTaps() {
        pendingSettings?.cancel()
        pendingSettings = nil
        primaryTaps.cancel()
    }

    private func isActiveTool(_ choice: ToolChoice) -> Bool {
        toolbox.choice == choice && !session.isQuickZooming &&
            !(choice == .eraser && toolbox.isTemporaryEraser)
    }

    private func tapPrimary(_ choice: ToolChoice, named name: String, settings: @escaping () -> Void) {
        guard !gate.tapSuppressed else { cancelPrimaryTaps(); return }
        pendingSettings?.cancel()
        pendingSettings = nil
        let action = primaryTaps.tap(choice, active: isActiveTool(choice),
                                     at: ProcessInfo.processInfo.systemUptime, tripleEnabled: OwlTripleTap.isEnabled)
        switch action {
        case .select: take(choice, named: name)
        case .settings: settings()
        case .triple: OwlTripleTap.perform()
        case .deferSettings:
            pendingSettings = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(OwlTapSequence.window)) }
                catch { return }
                guard !Task.isCancelled, primaryTaps.key == choice else { return }
                primaryTaps.cancel()
                pendingSettings = nil
                if !gate.tapSuppressed && isActiveTool(choice) && scenePhase == .active { settings() }
            }
        }
    }

    private func take(_ choice: ToolChoice, named name: String) {
        toolbox.take(choice)
        UISelectionFeedbackGenerator().selectionChanged()
        LegacyAccessibility.Announcement(name).post()
    }

    /// Takes a pen up and opens its options, where it is also moved along the tray or taken off it.
    private func change(_ pen: ToolPreset) {
        guard editing != pen.id else { return }
        editing = pen.id
        toolbox.take(.pen(pen.id))
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// The new pen opens, so its colour can be chosen straight away.
    private func addPen() {
        guard let id = toolbox.addPen() else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            editing = id
        }
    }

    private func remove(_ pen: ToolPreset) {
        if editing == pen.id { editing = nil }
        toolbox.removePen(pen.id)
        LegacyAccessibility.Announcement(String(localized: "\(pen.name(light: InkStyle.inkIsLight(session))) removed from the tools")).post()
    }

    // MARK: Eraser, lasso and shortcuts

    private var eraserButton: some View {
        let inHand = toolbox.choice == .eraser && !session.isQuickZooming
        return Button {
            tapPrimary(.eraser, named: String(localized: "Eraser")) { editingEraser = true }
        } label: {
            Label("Eraser", systemImage: "eraser")
        }
        .buttonStyle(TrayIconStyle(isOn: inHand))
        .trayHold(gate: gate) { cancelPrimaryTaps(); showEraser() }
        .panel("Eraser", isPresented: $editingEraser) {
            ScrollView { EraserOptions(toolbox: toolbox) }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 560)
        }
        .accessibilityHint(Text(toolbox.isTemporaryEraser ? "临时橡皮，轻点改为常用橡皮" : "再次轻点打开橡皮擦设置"))
        .accessibilityValue(toolbox.eraser.highlighterOnly ? Text("\(toolbox.eraser.kind.displayName)，仅荧光笔") : Text(toolbox.eraser.kind.displayName))
        .accessibilityAddTraits(inHand ? .isSelected : [])
        .accessibilityActions { Button("橡皮擦设置") { showEraser() } }
        .accessibilityIdentifier("editor.tools.eraser")
    }

    private func showEraser() {
        take(.eraser, named: String(localized: "Eraser"))
        editingEraser = true
    }

    private var lassoButton: some View {
        let inHand = toolbox.choice == .lasso && !session.isQuickZooming
        // Tap takes it up; tapping again (or holding) opens its settings, as with the pen and eraser.
        return Button {
            tapPrimary(.lasso, named: String(localized: "Lasso")) { showingLassoOptions = true }
        } label: { Label("Lasso", systemImage: "lasso") }
        .buttonStyle(TrayIconStyle(isOn: inHand))
        .trayHold(gate: gate) {
            cancelPrimaryTaps()
            take(.lasso, named: String(localized: "Lasso"))
            showingLassoOptions = true
        }
        .panel("套索设置", isPresented: $showingLassoOptions) { OwlLassoOptions(session: session) }
        .accessibilityAddTraits(inHand ? .isSelected : [])
        .accessibilityHint(Text("再点一次打开套索设置"))
        .accessibilityActions { Button("套索设置") { showingLassoOptions = true } }
        .accessibilityIdentifier("editor.tools.lasso")
    }

    private func extraButton(_ extra: ToolExtra) -> some View {
        extraControl(extra)
            .accessibilityIdentifier("editor.tools.extra.\(extra.rawValue)")
    }

    @ViewBuilder private func extraControl(_ extra: ToolExtra) -> some View {
        switch extra {
        case .penCollections:
            collectionButton
        case .penColor:
            styledShortcut(extra, on: showingColors) {
                if toolbox.pen == nil { toolbox.takePen() }
                showingColors = true
            }
                .dockedPopover(isPresented: $showingColors, arrowEdge: popoverArrow) {
                    PanelChrome(fill: Color.board, done: { showingColors = false }) { Text("笔颜色") } content: {
                        TrayPenColors(toolbox: toolbox, session: session) { showingColors = false }
                    }
                    .presentationBackground(Color.board)
                    .presentationCompactAdaptation(.popover)
                }
        default:
            styledShortcut(extra, on: toolbox.isOn(extra, zoomWindowOpen: session.isZoomWindowOpen)) { use(extra) }
        }
    }

    private var collectionButton: some View {
        let extra = ToolExtra.penCollections
        return Button { if !gate.tapSuppressed { cancelPrimaryTaps(); use(extra) } } label: { Label(extra.title, systemImage: extra.symbol) }
            .buttonStyle(TrayIconStyle(isOn: collectionsVisible))
            .owlToolKeyTaps(single: {}, double: { if !gate.tapSuppressed { showingCollections = true } })
            .trayHold(gate: gate) { showingCollections = true }
            .dockedPopover(isPresented: $showingCollections, arrowEdge: popoverArrow) {
                PenCollectionsPanel(session: session)
                    .presentationBackground(Color.board)
                    .presentationCompactAdaptation(.popover)
            }
            .accessibilityAddTraits(collectionsVisible ? .isSelected : [])
            .accessibilityHint(Text("轻点显示当前集合，长按管理集合；长按拖动移动笔栏"))
            .accessibilityActions {
                Button("管理笔集合") { showingCollections = true }
            }
    }

    /// Shortcuts whose tap already opens their own panel or picker: holding
    /// one opens that same subordinate function, never a replace grid.
    private func hasOwnPanel(_ extra: ToolExtra) -> Bool {
        switch extra {
        case .importWord, .importPDF, .importImage, .picture, .sticker, .link, .video, .layers, .table, .subpage, .symbols, .penColor, .penCollections:
            true
        case .undo, .redo, .deleteSelection, .pages, .find, .focusMode, .exportNotebook, .documentProperties, .layerShortcut: false
        case .text, .tape, .ruler, .zoomWindow, .typing, .shapes:
            false
        }
    }

    private func styledShortcut(_ extra: ToolExtra, on: Bool, action: @escaping () -> Void) -> some View {
        Button { if !gate.tapSuppressed { cancelPrimaryTaps(); action() } } label: { Label(extra.title, systemImage: extra.symbol) }
            .buttonStyle(TrayIconStyle(isOn: on))
            .owlToolKeyTaps(single: {}, double: {})
            .trayHold(gate: gate) {
                // Hold still and let go: the tool's own function. Replacing a
                // shortcut lives in the customise panel, entered on purpose.
                if hasOwnPanel(extra) { action() } else { menuExtra = extra }
            }
            .recordsPanelTrigger()
            .dockedPopover(isPresented: Binding(get: { menuExtra == extra },
                                           set: { if !$0, menuExtra == extra { menuExtra = nil } }), arrowEdge: popoverArrow) {
                shortcutMenu(extra, action: action)
            }
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityHint(Text(hasOwnPanel(extra)
                ? "长按打开这个工具的功能；长按拖动移动笔栏"
                : "长按打开这个工具的菜单；长按拖动移动笔栏"))
    }

    /// The small menu for a shortcut with no panel of its own.
    private func shortcutMenu(_ extra: ToolExtra, action: @escaping () -> Void) -> some View {
        PanelChrome(fill: Color.board, done: { menuExtra = nil }) { Text(extra.title) } content: {
            VStack(alignment: .leading, spacing: Space.x1) {
                Button {
                    menuExtra = nil
                    action()
                } label: {
                    Label("使用", systemImage: extra.symbol)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.tools.extra.menu.use")
                Button {
                    menuExtra = nil
                    customising = true
                } label: {
                    Label("在调整模式中替换这个工具", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.tools.extra.menu.customise")
                Text("替换、显示或隐藏、调整顺序都在调整模式里。")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.ink)
            .padding(Space.x3)
            .frame(width: 260)
        }
        .presentationBackground(Color.board)
        .presentationCompactAdaptation(.popover)
    }

    /// Replace grid, reached only from inside the customise panel: pick which
    /// tool occupies this shortcut's place.
    private func toolGrid(replacing slot: ToolExtra) -> some View {
        PanelChrome(fill: Color.board, done: { reassigning = nil }) { Text("替换「\(slot.title)」") } content: {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: Space.x2)],
                          spacing: Space.x2) {
                    // Layers is fixed in the function row, never a tray slot:
                    // offering it here would make the replaced slot vanish.
                    ForEach(toolbox.shortcutOrder.filter { $0 != .layers }) { candidate in
                        Button {
                            toolbox.replaceShortcut(slot, with: candidate)
                            reassigning = nil
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: candidate.symbol).font(.title3)
                                Text(candidate.title).font(.caption2).lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(width: 68, height: 56)
                            .background(candidate == slot ? Color.well : Color.clear,
                                        in: RoundedRectangle.plate)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(candidate == slot ? .isSelected : [])
                    }
                }
                .padding(Space.x3)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }


    @ViewBuilder
    private var customiseContent: some View {
        if let slot = reassigning {
            toolGrid(replacing: slot)
        } else {
            PanelChrome(fill: Color.board, done: { customising = false }) {
                Text("自定义工具")
            } content: {
                ShortcutOptions(toolbox: toolbox, close: { customising = false },
                                replacements: AnyView(replaceSection))
            }
        }
    }

    private var customiseButton: some View {
        Button { if !gate.tapSuppressed { customising = true } } label: {
            Label("自定义工具", systemImage: "slider.horizontal.3")
        }
            .buttonStyle(TrayIconStyle(isOn: customising))
            .trayHold(gate: gate) { customising = true }
            .modifier(PanelPresenter(isPresented: $customising, beside: vertical) {
                customiseContent
                    .frame(minWidth: 0, idealWidth: 408, maxWidth: 440, minHeight: 0,
                           idealHeight: 580, maxHeight: 720, alignment: .topLeading)
            })
            .legacyOnChange(of: customising) { _, open in if !open { reassigning = nil } }
            .accessibilityIdentifier("editor.tools.customise")
    }

    /// Replacing a shortcut starts here, in the customise panel, on purpose:
    /// pick the shortcut standing in the tray, then its replacement.
    private var replaceSection: some View {
        let shown = shownTrayExtras
        return VStack(alignment: .leading, spacing: Space.x2) {
            Text("替换快捷工具").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            if shown.isEmpty {
                Text("笔栏上还没有快捷工具。先在上面点亮一个，再回来替换它。")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            } else {
                OwlFlowLayout(spacing: Space.x2, rowSpacing: Space.x2) {
                        ForEach(shown) { extra in
                            Button { reassigning = extra } label: {
                                HStack(spacing: Space.x1) {
                                    Image(systemName: extra.symbol).font(.footnote.weight(.semibold))
                                    Text(extra.title).font(.footnote.weight(.semibold)).lineLimit(1)
                                    Image(systemName: "arrow.left.arrow.right").font(.caption2)
                                }
                                .foregroundStyle(Color.ink)
                                .padding(.horizontal, Space.x2)
                                .frame(minHeight: OwlChromeMetrics.hit)
                                .background(Color.well, in: RoundedRectangle.plate)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("editor.tools.customise.replace.\(extra.rawValue)")
                            .accessibilityHint(Text("选择哪个工具替换它"))
                        }
                }
            }
        }
        .padding(.horizontal, Space.x3)
        .padding(.vertical, Space.x2)
    }
}

/// The editor's hold-then-drag dock gesture, run simultaneously with the
/// bar's buttons and its sideways scroll: a tap taps, a quick swipe scrolls,
/// a still hold followed by travel drags the whole bar to its landing.
struct TrayDockGesture: ViewModifier {
    let gesture: ToolTray.DockGesture?

    @ViewBuilder func body(content: Content) -> some View {
        if let gesture { content.simultaneousGesture(gesture) } else { content }
    }
}

private struct DockedTraySurface: ViewModifier {
    let top: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if top { content } else { content.board(in: RoundedRectangle.bar) }
    }
}

private struct TrayPenColors: View {
    @ObservedObject var toolbox: Toolbox
    @ObservedObject var session: EditorSession
    let close: () -> Void
    static let defaults: [UInt32] = [
        0x000000FF, 0x1D3557FF, 0x6C8EBFFF, 0xFFFFFFFF, 0xB91C1CFF,
        0xE5989BFF, 0x84A98CFF, 0x22D3EEFF, 0xF59E0BFF, 0x7C3AEDFF
    ]

    var body: some View {
        ScrollView {
            if let pen = toolbox.pen {
                OwlColourPaletteView(fallback: Self.defaults, current: pen.tint,
                                     light: session.inkIsLight || session.paperIsNight,
                                     apply: { tint in toolbox.changePen(pen.id) { $0.setTint(tint) } },
                                     eyedropper: {
                                         session.armEyedropper { tint in
                                             OwlPenPalettes.shared.remember(tint)
                                             toolbox.changePen(pen.id) { $0.setTint(tint) }
                                         }
                                         close()
                                     }, samplePalette: { create in
                                         session.armEyedropper { tint in
                                             let store = OwlPenPalettes.shared
                                             if create {
                                                 try? store.save(id: nil, name: "画布取色 \(store.selection.custom.count + 1)",
                                                                 list: OwlPenPaletteSelection.hex(tint))
                                             } else {
                                                 store.editSwatches(fallback: Self.defaults) { $0.append(tint) }
                                             }
                                         }
                                         close()
                                     })
                    .padding(Space.x3)
            } else {
                Text("先选一支笔，再调整颜色。").foregroundStyle(Color.textSecondary)
                    .padding(Space.x3)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(minWidth: 400, maxWidth: 440, idealHeight: 520, maxHeight: 700)
    }
}

/// The shapes a drag on the page draws, on a strip over the tray, with Undo at its end. The shape picked wears the
/// frame the tool in hand does. Beside an iPhone Duo's rail it is a column.
struct ShapeStrip: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var toolbox: Toolbox
    var button = ToolTray.button
    var axis = Axis.horizontal
    /// The tray's hold gate, so holding a shape to drag the tray doesn't also pick it.
    var gate = TrayHoldGate()
    /// The tray's dock gesture: holding the shape strip and moving
    /// drags the whole tray (the strip rides with it), as holding the
    /// tray itself does. Nil in the system rail/band, which is fixed.
    var dockGesture: ToolTray.DockGesture? = nil

    var body: some View {
        let across = axis == .horizontal
        (across ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))) {
            ForEach(ShapeKind.allCases) { kind in
                let chosen = toolbox.shape == kind
                Button { if !gate.tapSuppressed { pick(kind) } } label: { Label(kind.title, systemImage: kind.symbol) }
                    .buttonStyle(TrayIconStyle(isOn: chosen, width: button))
                    .trayHold(gate: gate) { pick(kind) }
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityIdentifier("editor.tools.shape.\(kind.rawValue)")
            }
            Rectangle().fill(Color.hairline).frame(width: across ? 1 : 20, height: across ? 20 : 1).padding(across ? .horizontal : .vertical, Space.x2)
            Button { if !gate.tapSuppressed { session.document.undoManager.undo() } } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .buttonStyle(TrayIconStyle(width: button))
                .trayHold(gate: gate) { session.document.undoManager.undo() }
                .disabled(!session.canUndo)
                .accessibilityIdentifier("editor.tools.shapes.undo")
        }
        .padding(across ? .horizontal : .vertical, Space.x2)
        .frame(width: across ? nil : ToolTray.height, height: across ? ToolTray.height : nil)
        .board(in: RoundedRectangle.bar)
        .modifier(TrayDockGesture(gesture: dockGesture))
        .trayDragFreeze()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Shapes"))
        .accessibilityIdentifier("editor.tools.shapes")
    }

    private func pick(_ kind: ShapeKind) {
        guard toolbox.shape != kind else { return }
        toolbox.pick(kind)
        UISelectionFeedbackGenerator().selectionChanged()
        LegacyAccessibility.Announcement(kind.title).post()
    }
}

private struct NewPenButtonStyle: ButtonStyle {
    var turned = false

    func makeBody(configuration: Configuration) -> some View {
        Icon(configuration: configuration, turned: turned)
    }

    private struct Icon: View {
        let configuration: Configuration
        let turned: Bool
        @Environment(\.accessibilityShowBorders) private var showBorders

        /// An empty label waiting for a pen, so it isn't taken for the bar's Add.
        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.ink)
                .frame(width: ToolSwatch.side, height: ToolSwatch.side)
                .background { if configuration.isPressed || showBorders { ToolSwatch.shape.fill(Color.well) } }
                .overlay {
                    ToolSwatch.shape.strokeBorder(Color.ink.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                .frame(width: turned ? ToolTray.button : ToolTray.slot, height: turned ? ToolTray.slot : ToolTray.button)
                .contentShape(Rectangle())
                .contentShape(.hoverEffect, RoundedRectangle.plate.inset(by: 1))
                .hoverEffect(.highlight)
                .accessibilityShowsLargeContentViewer { configuration.label.labelStyle(.titleAndIcon) }
        }
    }
}
