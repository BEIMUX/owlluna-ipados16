import SwiftUI
import UIKit

// MARK: - A01 每标签独立工具 / 活动层 / 选择

/// What one tab had in hand when it was left: the tool, the helpers that
/// change what the pen does, the active layer and the selection. Page,
/// zoom and viewport already travel in `EditorPlace`; this is the rest of
/// A01's per-tab state, kept per notebook so switching tabs never leaks
/// one notebook's tool or selection into another. The layer is also
/// written through `OwlLayers.setCurrent`, which is already per notebook;
/// recording it here makes the restore explicit and survives the layer
/// panel being used in another tab meanwhile.
struct OwlTabToolState: Codable, Equatable {
    var choice: ToolChoice?
    var eraser: Eraser?
    var ruler = false
    var typing = false
    var shapesOut = false
    var layerID: UUID?
    var layerPageID: UUID?
    var selectionPageID: UUID?
    var selectionItemID: UUID?
    var multiPageID: UUID?
    var multiItemIDs: [UUID] = []
}

@MainActor
enum OwlTabStates {
    private static var memory: [UUID: OwlTabToolState] = [:]
    private static func key(_ notebook: UUID) -> String { "owlTabToolState.\(notebook.uuidString)" }

    static func snapshot(session: EditorSession) -> OwlTabToolState {
        let toolbox = Toolbox.shared
        var state = OwlTabToolState()
        state.choice = toolbox.choice
        state.eraser = toolbox.eraser
        state.ruler = toolbox.isRulerActive
        state.typing = toolbox.typesHandwriting
        state.shapesOut = toolbox.shape != nil
        state.layerID = session.owlCurrentLayer?.id
        state.layerPageID = session.shownPage?.id
        state.selectionPageID = session.selection?.pageID
        state.selectionItemID = session.selection?.itemID
        state.multiPageID = session.owlMultiPageID
        state.multiItemIDs = Array(session.owlMultiIDs)
        return state
    }

    static func capture(session: EditorSession) {
        let state = snapshot(session: session)
        memory[session.document.id] = state
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: key(session.document.id))
        }
    }

    static func saved(notebook: UUID) -> OwlTabToolState? {
        if let state = memory[notebook] { return state }
        guard let data = UserDefaults.standard.data(forKey: key(notebook)) else { return nil }
        return try? JSONDecoder().decode(OwlTabToolState.self, from: data)
    }

    static func restoreTools(_ state: OwlTabToolState, session: EditorSession) {
        let toolbox = Toolbox.shared
        if let eraser = state.eraser { toolbox.setEraser(eraser) }
        if let choice = state.choice {
            switch choice {
            case .pen(let id):
                if toolbox.preset(id) != nil { toolbox.take(choice) }
            case .eraser, .lasso:
                toolbox.take(choice)
            }
        }
        toolbox.isRulerActive = state.ruler && toolbox.extras.contains(.ruler)
        toolbox.typesHandwriting = state.typing && toolbox.extras.contains(.typing)
        if state.shapesOut != (toolbox.shape != nil), toolbox.extras.contains(.shapes) {
            toolbox.setShapesOut(state.shapesOut)
        }
        if let layerID = state.layerID, let page = session.shownPage,
           state.layerPageID == nil || state.layerPageID == page.id,
           OwlLayers.definitions(for: page, notebook: session.document.id).contains(where: { $0.id == layerID && !$0.isMaster }) {
            OwlLayers.setCurrent(layerID, notebook: session.document.id, page: page)
        }
    }

    /// Puts a tab's own tool, layer and selection back. A pen that has left
    /// the shelf, a layer that was deleted and a selection whose page or
    /// object is gone are each skipped on their own — the rest still lands.
    static func restore(session: EditorSession) {
        guard let state = saved(notebook: session.document.id) else { return }
        restoreTools(state, session: session)
        let pages = session.document.pages
        if let pageID = state.selectionPageID, let itemID = state.selectionItemID,
           let page = pages.first(where: { $0.id == pageID }),
           let item = page.items.first(where: { $0.id == itemID }),
           !OwlLayerLogic.isProtected(tagged: item.raw["layer"]?.stringValue,
                                      in: OwlLayers.layers(forPage: page, notebook: session.document.id)) {
            session.canvas?.select(ItemSelection(pageID: pageID, itemID: itemID))
            if session.selection == nil {
                session.selection = ItemSelection(pageID: pageID, itemID: itemID)
            }
        }
        if let multiPageID = state.multiPageID,
           let page = pages.first(where: { $0.id == multiPageID }) {
            let layers = OwlLayers.layers(forPage: page, notebook: session.document.id)
            let live = Set(page.items.filter {
                !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)
            }.map(\.id))
            let kept = Set(state.multiItemIDs).intersection(live)
            if !kept.isEmpty {
                session.owlMultiPageID = multiPageID
                session.owlMultiIDs = kept
            }
        }
    }

    static func forget(notebook: UUID) {
        memory[notebook] = nil
        UserDefaults.standard.removeObject(forKey: key(notebook))
    }
}

// MARK: - A03 吸附迟滞与插槽预览

/// The 16/30 hysteresis of A03: a dragged bar shows its landing slot once
/// its frame comes within 16 pt of an edge, keeps showing it while the
/// finger retreats to 22 pt, and only drops the preview past 30 pt.
/// Release inside the preview docks; release outside leaves the bar where
/// the existing landing rule puts it.
struct OwlSnapHysteresis: Equatable {
    static let enter: CGFloat = 16
    static let leave: CGFloat = 30

    private(set) var preview: OwlTrayPlacement.Edge?

    /// Feeds the moving frame's gaps to the four edges; returns the edge
    /// whose slot should be drawn, if any.
    mutating func update(gaps: [(OwlTrayPlacement.Edge, CGFloat)]) -> OwlTrayPlacement.Edge? {
        guard let nearest = gaps.min(by: { $0.1 < $1.1 }) else {
            preview = nil
            return nil
        }
        if let preview {
            let held = gaps.first { $0.0 == preview }?.1 ?? .infinity
            if held <= Self.leave {
                // A different edge much nearer takes the slot over.
                if nearest.0 != preview, nearest.1 <= Self.enter, nearest.1 < held - 8 {
                    self.preview = nearest.0
                }
                return self.preview
            }
            self.preview = nil
        }
        if nearest.1 <= Self.enter { preview = nearest.0 }
        return preview
    }

    mutating func reset() { preview = nil }

    /// The frame gaps of a bar of `bar` centred at `centre` in `room`.
    static func gaps(centre: CGPoint, room: CGSize, bar: CGSize) -> [(OwlTrayPlacement.Edge, CGFloat)] {
        let halfWidth = min(room.width / 2, max(0, bar.width / 2))
        let halfHeight = min(room.height / 2, max(0, bar.height / 2))
        return [
            (.top, centre.y - halfHeight),
            (.bottom, room.height - centre.y - halfHeight),
            (.leading, centre.x - halfWidth),
            (.trailing, room.width - centre.x - halfWidth)
        ]
    }
}

/// The dashed slot a dragged bar will land in, flush to its edge (接缝 0),
/// drawn in the middle area while the hysteresis preview is held.
struct OwlSnapSlotPreview: View {
    let edge: OwlTrayPlacement.Edge
    let along: Double
    let bar: CGSize
    let room: CGSize

    var body: some View {
        let centre = OwlTrayPlacement.centre(edge: edge, along: along, room: room, bar: bar)
        RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            .frame(width: max(bar.width, 44), height: max(bar.height, 40))
            .position(centre)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - A03 单排 / 双排 / 扇形

enum OwlTrayStyle: String, CaseIterable, Identifiable {
    case single, double, fan
    var id: String { rawValue }
    var title: String {
        switch self {
        case .single: "单排"
        case .double: "双排"
        case .fan: "扇形"
        }
    }
    static let storageKey = "owlTrayStyle"
    static var current: OwlTrayStyle {
        UserDefaults.standard.string(forKey: storageKey).flatMap(OwlTrayStyle.init(rawValue:)) ?? .single
    }
}

// MARK: - A04 CommandID 注册表与七类目录

/// The one registry every surface names a command by (A04): shortcut
/// slots, the catalogue, menus, keyboard and accessibility actions all
/// resolve through here, so an unknown or retired ID is skipped and
/// reported instead of silently doing nothing somewhere else.
enum OwlCatalogueCommandID: String, CaseIterable, Identifiable, Sendable {
    case undo, redo, deleteSelection
    case layers, pages, find, focusMode, exportNotebook, documentProperties
    case pen, eraser, typing
    case lasso, ruler, zoomWindow
    case shapes, penColor, penCollections
    case picture, text, sticker, link, video, table, subpage, symbols, tape

    var id: String { rawValue }

    enum Category: String, CaseIterable, Identifiable {
        case history = "撤销", view = "视图", writing = "书写", selection = "选择"
        case drawing = "绘制", media = "媒体", document = "文档"
        var id: String { rawValue }
    }

    var category: Category {
        switch self {
        case .undo, .redo, .deleteSelection: .history
        case .layers, .pages, .find, .focusMode: .view
        case .pen, .eraser, .typing: .writing
        case .lasso, .ruler, .zoomWindow: .selection
        case .shapes, .penColor, .penCollections: .drawing
        case .picture, .sticker, .video, .symbols: .media
        case .text, .link, .table, .subpage, .tape, .exportNotebook, .documentProperties: .document
        }
    }

    var title: String {
        switch self {
        case .undo: String(localized: "Undo")
        case .redo: String(localized: "Redo")
        case .deleteSelection: "删除所选"
        case .layers: ToolExtra.layers.title
        case .pages: "页面"
        case .find: "查找"
        case .focusMode: "专注模式"
        case .exportNotebook: String(localized: "Export")
        case .documentProperties: "文档属性"
        case .pen: "笔"
        case .eraser: String(localized: "Eraser")
        case .typing: ToolExtra.typing.title
        case .lasso: String(localized: "Lasso")
        case .ruler: ToolExtra.ruler.title
        case .zoomWindow: ToolExtra.zoomWindow.title
        case .shapes: ToolExtra.shapes.title
        case .penColor: ToolExtra.penColor.title
        case .penCollections: ToolExtra.penCollections.title
        case .picture: ToolExtra.picture.title
        case .text: ToolExtra.text.title
        case .sticker: ToolExtra.sticker.title
        case .link: ToolExtra.link.title
        case .video: ToolExtra.video.title
        case .table: ToolExtra.table.title
        case .subpage: ToolExtra.subpage.title
        case .symbols: ToolExtra.symbols.title
        case .tape: ToolExtra.tape.title
        }
    }

    var symbol: String {
        switch self {
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .deleteSelection: "trash"
        case .pages: "doc.on.doc"
        case .find: "magnifyingglass"
        case .focusMode: "rectangle.compress.vertical"
        case .exportNotebook: "square.and.arrow.up"
        case .documentProperties: "info.circle"
        case .pen: "pencil.tip"
        case .eraser: "eraser"
        case .lasso: "lasso"
        default: toolExtra?.symbol ?? "questionmark"
        }
    }

    /// The tray shortcut this command rides on, when it has one.
    var toolExtra: ToolExtra? {
        switch self {
        case .layers: .layerShortcut
        case .typing: .typing
        case .ruler: .ruler
        case .zoomWindow: .zoomWindow
        case .shapes: .shapes
        case .penColor: .penColor
        case .penCollections: .penCollections
        case .picture: .picture
        case .text: .text
        case .sticker: .sticker
        case .link: .link
        case .video: .video
        case .table: .table
        case .subpage: .subpage
        case .symbols: .symbols
        case .tape: .tape
        case .undo: .undo
        case .redo: .redo
        case .deleteSelection: .deleteSelection
        case .pages: .pages
        case .find: .find
        case .focusMode: .focusMode
        case .exportNotebook: .exportNotebook
        case .documentProperties: .documentProperties
        case .pen, .eraser, .lasso: nil
        }
    }

    static func command(for extra: ToolExtra) -> OwlCatalogueCommandID? {
        if extra == .layers { return .layers }
        return allCases.first { $0.toolExtra == extra }
    }

    /// The catalogue grouped by the spec's seven categories, in order.
    static var catalogue: [(Category, [OwlCatalogueCommandID])] {
        Category.allCases.map { category in
            (category, allCases.filter { $0.category == category })
        }
    }

    /// Resolves saved IDs, dropping unknown ones and naming them so the
    /// caller can report what was skipped (失效 ID 跳过并报告).
    static func resolve(_ raw: [String]) -> (commands: [OwlCatalogueCommandID], skipped: [String]) {
        var commands: [OwlCatalogueCommandID] = []
        var skipped: [String] = []
        for value in raw {
            if let command = OwlCatalogueCommandID(rawValue: value) {
                if !commands.contains(command) { commands.append(command) }
            } else {
                skipped.append(value)
            }
        }
        return (commands, skipped)
    }
}

/// The tray's fixed pieces (pens, eraser, lasso) as adjustable slots
/// (A04): their order and visibility are the reader's, so the lasso can
/// stand second and the eraser's slot can be removed — both stay in the
/// catalogue and come back from there. At least the pens always stand:
/// hiding the last writing tool would leave the tray with nothing to
/// write with and no way back except this panel.
enum OwlFixedSlots {
    static let orderKey = "owlTrayFixedOrder"
    static let hiddenKey = "owlTrayFixedHidden"
    static let defaults: [OwlCatalogueCommandID] = [.pen, .eraser, .lasso]

    static var order: [OwlCatalogueCommandID] {
        get {
            let saved = UserDefaults.standard.stringArray(forKey: orderKey) ?? []
            let resolved = OwlCatalogueCommandID.resolve(saved).commands.filter { defaults.contains($0) }
            return resolved + defaults.filter { !resolved.contains($0) }
        }
        set {
            UserDefaults.standard.set(newValue.map(\.rawValue), forKey: orderKey)
            NotificationCenter.default.post(name: .owlFixedSlotsDidChange, object: nil)
        }
    }

    static var hidden: Set<OwlCatalogueCommandID> {
        get {
            let saved = UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []
            return Set(OwlCatalogueCommandID.resolve(saved).commands.filter { $0 != .pen })
        }
        set {
            UserDefaults.standard.set(newValue.filter { $0 != .pen }.map(\.rawValue), forKey: hiddenKey)
            NotificationCenter.default.post(name: .owlFixedSlotsDidChange, object: nil)
        }
    }

    static var shown: [OwlCatalogueCommandID] { order.filter { !hidden.contains($0) } }

    static func move(_ command: OwlCatalogueCommandID, by step: Int) {
        var order = order
        guard let index = order.firstIndex(of: command),
              order.indices.contains(index + step) else { return }
        order.swapAt(index, index + step)
        self.order = order
    }

    static func setHidden(_ command: OwlCatalogueCommandID, _ isHidden: Bool) {
        guard command != .pen else { return }
        var hidden = hidden
        if isHidden { hidden.insert(command) } else { hidden.remove(command) }
        self.hidden = hidden
    }

    static func reset() {
        order = defaults
        hidden = []
    }
}

extension Notification.Name {
    static let owlFixedSlotsDidChange = Notification.Name("owlluna.fixedSlots.changed")
    static let owlTrayStyleDidChange = Notification.Name("owlluna.trayStyle.changed")
}

// MARK: - A06 四档宽度与紧凑底部面板

/// The four width tiers of A06. Each tier keeps its own fixed set; below
/// 700 only 返回 / 显隐 / 当前工具 / 撤销 / 更多 stay fixed and the rest
/// move behind 更多 or into the bottom panel.
enum OwlWidthTier: Equatable {
    case wide        // ≥1024
    case regular     // 700–1023
    case compact     // 360–699
    case tiny        // <360

    init(width: CGFloat) {
        switch width {
        case 1024...: self = .wide
        case 700..<1024: self = .regular
        case 360..<700: self = .compact
        default: self = .tiny
        }
    }

    var isCompact: Bool { self == .compact || self == .tiny }
    /// Popovers become a draggable bottom panel at most 72% tall.
    var usesBottomPanel: Bool { isCompact }
    var bottomPanelMaxFraction: CGFloat { 0.72 }
    /// The commands that stay fixed in the bar at this tier.
    var fixedCommands: [OwlCatalogueCommandID] {
        switch self {
        case .wide, .regular:
            [.layers, .undo, .redo, .deleteSelection, .exportNotebook]
        case .compact, .tiny:
            [.undo]
        }
    }
}

/// The compact-width panel of A06: anchored to the foot, at most 72% of
/// the height, draggable between a half and that maximum, with the title
/// and 完成 fixed while the content scrolls under them. Closing returns
/// focus to the button that opened it (the caller re-focuses its trigger).
struct OwlCompactBottomPanel<Content: View>: View {
    let title: String
    let done: () -> Void
    @ViewBuilder var content: () -> Content
    @State private var fraction: CGFloat = 0.55
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let maxHeight = geo.size.height * OwlWidthTier.compact.bottomPanelMaxFraction
            let height = min(maxHeight, max(240, geo.size.height * fraction - drag))
            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.textSecondary.opacity(0.5))
                    .frame(width: 40, height: 5)
                    .padding(.top, Space.x2)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .contentShape(Rectangle())
                    .gesture(DragGesture()
                        .updating($drag) { value, state, _ in state = value.translation.height }
                        .onEnded { value in
                            let next = fraction - value.translation.height / max(geo.size.height, 1)
                            fraction = min(OwlWidthTier.compact.bottomPanelMaxFraction, max(0.3, next))
                        })
                    .accessibilityLabel(Text("拖动调整面板高度"))
                HStack {
                    Text(title).font(.headline).foregroundStyle(Color.ink)
                    Spacer()
                    Button("完成", action: done)
                        .buttonStyle(.owlLuna(.primary, inBar: true))
                        .accessibilityIdentifier("panel.compact.done")
                }
                .padding(.horizontal, Space.x4)
                .padding(.bottom, Space.x2)
                Divider().overlay(Color.hairline)
                ScrollView { content() }
                    .scrollBounceBehavior(.basedOnSize)
            }
            .frame(height: height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .background(Color.board, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.hairline) }
            .shadow(color: .black.opacity(0.18), radius: 16, y: -4)
        }
        .ignoresSafeArea(edges: .bottom)
    }
}

/// How far a floating bar must move so the keyboard does not cover it
/// (A06): only the intersecting part is avoided, the insertion point
/// keeps 12 pt from the keyboard's edge, and a floating keyboard that
/// does not intersect the bar moves nothing. Derived from the live
/// keyboard frame, so the bar returns to its committed place by itself
/// when the keyboard goes away.
enum OwlKeyboardAvoidance {
    static func lift(bar: CGRect, keyboard: CGRect?, clearance: CGFloat = 12) -> CGFloat {
        guard let keyboard, !keyboard.isEmpty, bar.intersects(keyboard) else { return 0 }
        return max(0, bar.maxY - keyboard.minY + clearance)
    }
}

// MARK: - B04 只读挡笔

/// Swallows Pencil touches over the pages while a notebook is user
/// read-only, letting finger scrolling and link taps through, and says
/// why once per touch-down instead of silently ignoring the pen.
struct OwlReadOnlyPencilBlocker: UIViewRepresentable {
    let onAttempt: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onAttempt: onAttempt) }

    func makeUIView(context: Context) -> BlockerView {
        let view = BlockerView()
        view.backgroundColor = .clear
        view.onAttempt = context.coordinator.onAttempt
        return view
    }

    func updateUIView(_ view: BlockerView, context: Context) {
        view.onAttempt = onAttempt
    }

    final class Coordinator {
        let onAttempt: () -> Void
        init(onAttempt: @escaping () -> Void) { self.onAttempt = onAttempt }
    }

    final class BlockerView: UIView {
        var onAttempt: (() -> Void)?
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard bounds.contains(point) else { return nil }
            let pencil = event?.allTouches?.contains { $0.type == .pencil } ?? false
            return pencil ? self : nil
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            if touches.contains(where: { $0.type == .pencil }) { onAttempt?() }
        }
    }
}
