import SwiftUI
import PencilKit

/// The tools, on one dockable board in the editor: the pens with their inks, the eraser, the lasso, and the
/// shortcuts chosen to stand beside them. It floats over the desk and takes nothing from the page's width; the page
/// stack leaves room under the last page for it.
struct ToolTray: View {
    @ObservedObject var session: EditorSession
    /// The width of the pane the tray stands in.
    let room: CGFloat
    /// Down the vertical bar of an iPhone Duo the tray is a column of the pens, the eraser and the lasso.
    var vertical = false
    /// Along the band across the top of an opened iPhone Duo held upright it is the same, in a row.
    var inBand = false
    var dockEdge: String? = nil
    typealias DockGesture = AnyGesture<SequenceGesture<LongPressGesture, DragGesture>.Value>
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
    @State private var reassigning: ToolExtra?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 48
    /// What is left under the tray, above the home indicator's margin or the zoom window.
    static let gap = Space.x2
    static let slot: CGFloat = 38
    static let button: CGFloat = 44
    private static let inset = Space.x2
    private static let rule: CGFloat = 17
    private static let margin = Space.x4
    private static let fade: CGFloat = 20

    /// How a tray is shared out: the width its pens get, in which they scroll if it is short, and how many shortcuts show.
    struct Plan: Equatable {
        var pens: CGFloat
        var extras: Int
    }

    /// The eraser, the lasso and the customise menu always show. Shortcuts give way, the last first, until three pens fit.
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
        Group {
            if vertical {
                if dockEdge != nil { dockedColumn } else { column }
            } else if inBand {
                row
            } else {
                tray
            }
        }
        .overlay(alignment: .topTrailing) {
            if session.isQuickZooming {
                Label("缩放", systemImage: "magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.onPrimaryCloth)
                    .padding(.horizontal, Space.x2).padding(.vertical, Space.x1)
                    .background(Color.primaryCloth, in: Capsule())
                    .offset(x: Space.x2, y: -Space.x3)
                    .accessibilityIdentifier("editor.tools.quickZoom")
            }
        }
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: session.isQuickZooming)
    }

    /// The pens scroll when the column is too short for them all.
    private var column: some View {
        let pens = toolbox.shelf.usable
        let rows = CGFloat(pens.count + (toolbox.shelf.isFull ? 0 : 1))
        return VStack(spacing: 0) {
            penRow(pens, axis: .vertical)
                .frame(maxHeight: rows * Self.slot)
                .mask { edgeFade(true, axis: .vertical) }
            Rectangle().fill(Color.hairline).frame(width: 24, height: 1).padding(.vertical, Space.x1)
            eraserButton
            lassoButton
            if toolbox.extras.contains(.penCollections) { collectionButton }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Tools"))
        .accessibilityIdentifier("editor.tools.tray")
    }

    /// The pens scroll when the band leaves too little room for them all.
    private var row: some View {
        let pens = toolbox.shelf.usable
        let slots = CGFloat(pens.count + (toolbox.shelf.isFull ? 0 : 1))
        return HStack(spacing: 0) {
            penRow(pens)
                .frame(maxWidth: slots * Self.slot)
                .frame(height: Self.button)
                .mask { edgeFade(true) }
            rule
            eraserButton
            lassoButton
            if toolbox.extras.contains(.penCollections) { collectionButton }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Tools"))
        .accessibilityIdentifier("editor.tools.tray")
    }

    /// The docked column has one scrolling stack and keeps the original
    /// Customise button at its end, even when space is tight.
    private var dockedColumn: some View {
        let pens = toolbox.shelf.usable
        let extras = shownTrayExtras
        let penLength = CGFloat(pens.count + (toolbox.shelf.isFull ? 0 : 1)) * Self.slot
        let toolsLength = penLength + CGFloat(2 + extras.count) * Self.button + Self.rule
        let toolsRoom = max(0, room - Self.button - Self.inset * 2)
        return VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    penItems(pens)
                    dockingSurface {
                        Rectangle().fill(Color.hairline).frame(width: 24, height: 1).padding(.vertical, Space.x2)
                            .frame(width: Self.button)
                    }
                    eraserButton
                    lassoButton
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
                ShapeStrip(session: session, toolbox: toolbox, axis: .vertical)
                    .alignmentGuide(.trailing) { $0[.leading] - Space.x2 }
                    .alignmentGuide(.leading) { $0[.trailing] + Space.x2 }
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var tray: some View {
        let pens = toolbox.shelf.usable
        let extras = shownTrayExtras
        let available = max(0, room)
        let plan = Self.plan(pens: pens.count, extras: extras.count, room: available)
        let scrollsPens = plan.pens < CGFloat(pens.count + (toolbox.shelf.isFull ? 0 : 1)) * Self.slot - 0.5
        let top = dockEdge == "top"
        HStack(spacing: 0) {
            if available < 260 || (!extras.isEmpty && plan.extras == 0) {
                // Don't drop shortcuts on a narrow split pane. The whole
                // tools section slides sideways, while Customise stays put.
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        penItems(pens)
                        rule
                        eraserButton
                        lassoButton
                        rule
                        ForEach(extras) { extraButton($0) }
                    }
                    .frame(height: Self.button)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .frame(width: max(0, available - Self.button - Self.inset * 2 - Self.margin))
            } else {
                penRow(pens)
                    .frame(width: plan.pens, height: Self.button)
                    .mask { edgeFade(scrollsPens) }
                rule
                eraserButton
                lassoButton
                rule
                if plan.extras < extras.count {
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) { ForEach(extras) { extraButton($0) } }
                    }
                    .frame(width: CGFloat(plan.extras) * Self.button, height: Self.button)
                } else {
                    ForEach(extras) { extraButton($0) }
                }
            }
            customiseButton
        }
        .padding(.horizontal, dockGesture == nil ? Self.inset : max(Self.inset, 12))
        .frame(height: Self.height)
        .overlay(alignment: .leading) {
            if dockGesture != nil { dockingSurface { Color.clear.frame(width: max(Self.inset, 12), height: Self.height) } }
        }
        .overlay(alignment: .trailing) {
            if dockGesture != nil { dockingSurface { Color.clear.frame(width: max(Self.inset, 12), height: Self.height) } }
        }
        .background { if top { Color.board } else { Color.clear } }
        .modifier(DockedTraySurface(top: top))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Tools"))
        .accessibilityIdentifier("editor.tools.tray")
        .accessibilityActions { dockingActions }
        .overlay(alignment: top ? .bottom : .top) {
            if toolbox.shape != nil {
                ShapeStrip(session: session, toolbox: toolbox, button: Self.shapeButton(room: room))
                    .alignmentGuide(.top) { $0[.bottom] + Space.x2 }
                    .alignmentGuide(.bottom) { $0[.top] - Space.x2 }
                    .transition(.opacity)
            }
        }
        .animation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion), value: toolbox.shape == nil)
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
            Rectangle().fill(Color.hairline).frame(width: 1, height: 24)
                .frame(width: Self.rule, height: Self.button)
        }
    }

    private var shownTrayExtras: [ToolExtra] {
        toolbox.shortcutOrder.filter(toolbox.extras.contains)
    }

    /// Hold the bar's own surface or a separator to drag. Button hit areas
    /// never run a second, racing dock gesture.
    @ViewBuilder private func dockingSurface<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if let dockGesture { content().contentShape(.interaction, Rectangle()).gesture(dockGesture) }
        else { content() }
    }

    @ViewBuilder private var dockingActions: some View {
        if let dock {
            Button("停靠到顶部") { dock("top") }
            Button("停靠到底部") { dock("bottom") }
            Button("停靠到左侧") { dock("leading") }
            Button("停靠到右侧") { dock("trailing") }
        }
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
            Button(action: addPen) { Label("New Pen", systemImage: "plus") }
                .buttonStyle(NewPenButtonStyle(turned: vertical))
                .accessibilityHint(Text("Adds a pen like the one in hand, in another colour"))
                .accessibilityIdentifier("editor.tools.add")
        }
    }

    private func penButton(_ pen: ToolPreset, at index: Int, of count: Int) -> some View {
        let inHand = toolbox.choice == .pen(pen.id) && !session.isQuickZooming, name = pen.name(light: InkStyle.inkIsLight(session))
        // The pen in hand opens; any other is taken up.
        return Button { if inHand { editing = pen.id } else { take(.pen(pen.id), named: name) } } label: {
            ToolSwatch(preset: pen, inUse: inHand, onDark: session.inkIsLight, turned: session.paperIsNight)
        }
        .buttonStyle(ToolSwatchButtonStyle(turned: vertical))
        .toolHold { change(pen) }
        .popover(isPresented: Binding(get: { editing == pen.id }, set: { if !$0, editing == pen.id { editing = nil } })) {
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
        return Button { if inHand { editingEraser = true } else { take(.eraser, named: String(localized: "Eraser")) } } label: {
            Label("Eraser", systemImage: "eraser")
        }
        .buttonStyle(TrayIconStyle(isOn: inHand))
        .toolHold(showEraser)
        .panel("Eraser", isPresented: $editingEraser) {
            ScrollView { EraserOptions(toolbox: toolbox) }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 420)
        }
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
            if toolbox.choice == .lasso { showingLassoOptions = true }
            else { take(.lasso, named: String(localized: "Lasso")) }
        } label: { Label("Lasso", systemImage: "lasso") }
        .buttonStyle(TrayIconStyle(isOn: inHand))
        .toolHold {
            take(.lasso, named: String(localized: "Lasso"))
            showingLassoOptions = true
        }
        .panel("套索设置", isPresented: $showingLassoOptions) { OwlLassoOptions() }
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
                .popover(isPresented: $showingColors) {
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
        return Button { use(extra) } label: { Label(extra.title, systemImage: extra.symbol) }
            .buttonStyle(TrayIconStyle(isOn: collectionsVisible))
            .toolHold { showingCollections = true }
            .popover(isPresented: $showingCollections) {
                PenCollectionsPanel(session: session)
                    .presentationBackground(Color.board)
                    .presentationCompactAdaptation(.popover)
            }
            .popover(isPresented: Binding(get: { reassigning == extra },
                                           set: { if !$0, reassigning == extra { reassigning = nil } })) {
                toolGrid(replacing: extra)
            }
            .accessibilityAddTraits(collectionsVisible ? .isSelected : [])
            .accessibilityHint(Text("轻点显示当前集合，长按管理集合"))
            .accessibilityActions {
                Button("管理笔集合") { showingCollections = true }
                Button("换这个按钮的工具") { reassigning = extra }
            }
    }

    private func styledShortcut(_ extra: ToolExtra, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(extra.title, systemImage: extra.symbol) }
            .buttonStyle(TrayIconStyle(isOn: on))
            .toolHold { reassigning = extra }
            .popover(isPresented: Binding(get: { reassigning == extra },
                                           set: { if !$0, reassigning == extra { reassigning = nil } })) {
                toolGrid(replacing: extra)
            }
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityHint(Text("长按换这个按钮的工具"))
    }

    /// Long-press tool grid: pick which tool occupies this button.
    private func toolGrid(replacing slot: ToolExtra) -> some View {
        PanelChrome(fill: Color.board, done: { reassigning = nil }) { Text("换工具") } content: {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: Space.x2), count: 4),
                      spacing: Space.x2) {
                ForEach(toolbox.shortcutOrder) { candidate in
                    Button {
                        toolbox.replaceShortcut(slot, with: candidate)
                        reassigning = nil
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: candidate.symbol).font(.title3)
                            Text(candidate.title).font(.caption2).lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        .frame(width: 76, height: 64)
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
        .presentationBackground(Color.board)
        .presentationCompactAdaptation(.popover)
    }

    private var customiseButton: some View {
        Button { customising = true } label: { Label("Customise Tools", systemImage: "slider.horizontal.3") }
            .buttonStyle(TrayIconStyle(isOn: customising))
            // A native popover owns re-anchoring and dismissal when the dock reflows. The old full-screen
            // PanelPresenter could keep its Boolean true while waiting for a recycled geometry marker.
            .popover(isPresented: $customising) {
                PanelChrome(fill: Color.board, done: { customising = false }) {
                    Text("Customise Tools")
                } content: {
                    ShortcutOptions(toolbox: toolbox)
                }
                .frame(idealWidth: 345, maxWidth: 380, idealHeight: 440, maxHeight: 510)
                .presentationBackground(Color.board)
            }
            .accessibilityIdentifier("editor.tools.customise")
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
    private let swatches: [UInt32] = [
        0x000000FF, 0x1D3557FF, 0x6C8EBFFF, 0xFFFFFFFF, 0xB91C1CFF,
        0xE5989BFF, 0x84A98CFF, 0x22D3EEFF, 0xF59E0BFF, 0x7C3AEDFF
    ]

    var body: some View {
        ScrollView {
            if let pen = toolbox.pen {
                OwlColourPaletteView(fallback: swatches, current: pen.tint,
                                     light: session.inkIsLight || session.paperIsNight,
                                     apply: { tint in toolbox.changePen(pen.id) { $0.setTint(tint) } },
                                     eyedropper: {
                                         session.armEyedropper { tint in
                                             toolbox.changePen(pen.id) { $0.setTint(tint) }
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
        .frame(minWidth: 320, maxWidth: 340, idealHeight: 470, maxHeight: 620)
    }
}

/// The shapes a drag on the page draws, on a strip over the tray, with Undo at its end. The shape picked wears the
/// frame the tool in hand does. Beside an iPhone Duo's rail it is a column.
struct ShapeStrip: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var toolbox: Toolbox
    var button = ToolTray.button
    var axis = Axis.horizontal

    var body: some View {
        let across = axis == .horizontal
        (across ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))) {
            ForEach(ShapeKind.allCases) { kind in
                let chosen = toolbox.shape == kind
                Button { pick(kind) } label: { Label(kind.title, systemImage: kind.symbol) }
                    .buttonStyle(TrayIconStyle(isOn: chosen, width: button))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityIdentifier("editor.tools.shape.\(kind.rawValue)")
            }
            Rectangle().fill(Color.hairline).frame(width: across ? 1 : 24, height: across ? 24 : 1).padding(across ? .horizontal : .vertical, Space.x2)
            Button { session.document.undoManager.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .buttonStyle(TrayIconStyle(width: button))
                .disabled(!session.canUndo)
                .accessibilityIdentifier("editor.tools.shapes.undo")
        }
        .padding(across ? .horizontal : .vertical, Space.x2)
        .frame(width: across ? nil : ToolTray.height, height: across ? ToolTray.height : nil)
        .board(in: RoundedRectangle.bar)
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
                .font(.system(size: 13, weight: .semibold))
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
