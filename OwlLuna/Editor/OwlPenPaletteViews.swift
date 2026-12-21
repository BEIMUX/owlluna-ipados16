import SwiftUI

@MainActor
final class OwlPenPalettes: ObservableObject {
    static let shared = OwlPenPalettes()
    @Published private(set) var selection: OwlPenPaletteSelection
    /// Colours the user kept one by one, newest first: the strip over the palette.
    @Published private(set) var savedColours: [UInt32]
    private let defaults: UserDefaults
    private let key = "owlPenPalettes.v1"
    private let savedKey = "owlSavedColours.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selection = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(OwlPenPaletteSelection.self, from: $0) }
            ?? OwlPenPaletteSelection()
        savedColours = defaults.data(forKey: savedKey).flatMap { try? JSONDecoder().decode([UInt32].self, from: $0) } ?? []
    }

    func select(_ id: UUID) {
        selection.select(id)
        persist()
    }

    func save(id: UUID?, name: String, list: String) throws {
        var changed = selection
        try changed.save(id: id, name: name, list: list)
        selection = changed
        persist()
    }

    func delete(_ id: UUID) {
        selection.delete(id)
        persist()
    }

    /// Reorder / remove a swatch of the palette on show; see `editSwatches`.
    func editSwatches(fallback: [UInt32], _ edit: (inout [UInt32]) -> Void) {
        var changed = selection
        guard changed.editSwatches(fallback: fallback, edit) else { return }
        selection = changed
        persist()
    }

    /// Keeps a colour on the saved strip. Keeping one already there brings it to the front.
    func keepColour(_ tint: UInt32) {
        savedColours.removeAll { $0 == tint }
        savedColours.insert(tint, at: 0)
        savedColours = Array(savedColours.prefix(24))
        persistSaved()
    }

    func forgetColour(_ tint: UInt32) {
        savedColours.removeAll { $0 == tint }
        persistSaved()
    }

    func moveSavedColour(_ tint: UInt32, by step: Int) {
        guard let from = savedColours.firstIndex(of: tint),
              savedColours.indices.contains(from + step) else { return }
        savedColours.swapAt(from, from + step)
        persistSaved()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(selection) { defaults.set(data, forKey: key) }
    }

    private func persistSaved() {
        if let data = try? JSONEncoder().encode(savedColours) { defaults.set(data, forKey: savedKey) }
    }
}

struct OwlPaletteDraft: Identifiable {
    let id = UUID()
    let existing: UUID?
    let name: String
    let list: String

    init(_ palette: OwlPenPalette? = nil, copying swatches: [UInt32] = []) {
        existing = palette?.id
        name = palette?.name ?? ""
        list = (palette?.swatches ?? swatches).map(OwlPenPaletteSelection.hex).joined(separator: "\n")
    }
}

/// Switching this menu never changes a pen. It only changes which colours the user can select.
struct OwlPaletteControls: View {
    @ObservedObject var store: OwlPenPalettes
    let currentSwatches: [UInt32]
    @Binding var draft: OwlPaletteDraft?

    var body: some View {
        HStack(spacing: Space.x2) {
            Menu {
                Button {
                    draft = nil
                    store.select(OwlPenPaletteSelection.defaultID)
                } label: {
                    if store.selection.active == nil { Label("默认色盘", systemImage: "checkmark") }
                    else { Text("默认色盘") }
                }
                ForEach(store.selection.custom) { palette in
                    Button {
                        draft = nil
                        store.select(palette.id)
                    } label: {
                        if store.selection.selected == palette.id { Label(palette.name, systemImage: "checkmark") }
                        else { Text(palette.name) }
                    }
                }
            } label: {
                HStack(spacing: Space.x2) {
                    Image(systemName: "paintpalette")
                    Text(store.selection.active?.name ?? "默认色盘").lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
                .frame(minHeight: 44)
                .padding(.horizontal, Space.x2)
                .background(Color.well, in: RoundedRectangle.plate)
            }
            .accessibilityIdentifier("editor.tools.palettes.switch")
            Spacer(minLength: 0)
            Menu {
                Button {
                    draft = OwlPaletteDraft()
                } label: { Label("新建／批量导入", systemImage: "plus") }
                Button {
                    draft = OwlPaletteDraft(copying: store.selection.active?.swatches ?? currentSwatches)
                } label: { Label("复制为新色盘", systemImage: "plus.square.on.square") }
                if let palette = store.selection.active {
                    Button {
                        draft = OwlPaletteDraft(palette)
                    } label: { Label("批量编辑颜色", systemImage: "slider.horizontal.3") }
                }
            } label: {
                Label("管理色盘", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("editor.tools.palettes.manage")
        }
        .foregroundStyle(Color.ink)
    }
}

struct OwlPaletteEditor: View {
    let draft: OwlPaletteDraft
    @ObservedObject var store: OwlPenPalettes
    let close: () -> Void
    @State private var name: String
    @State private var list: String
    @State private var color = Color.accentColor
    @State private var error: String?
    @State private var removing = false

    init(draft: OwlPaletteDraft, store: OwlPenPalettes, close: @escaping () -> Void) {
        self.draft = draft
        self.store = store
        self.close = close
        _name = State(initialValue: draft.name)
        _list = State(initialValue: draft.list)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text(draft.existing == nil ? "新建色盘" : "编辑色盘")
                .font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            TextField("色盘名称", text: $name).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("editor.tools.palettes.name")
            Text("输入或粘贴 #RRGGBB，换行、空格和逗号均可分隔。")
                .font(.caption).foregroundStyle(Color.textSecondary)
            TextEditor(text: $list)
                .font(.callout.monospaced())
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .frame(minHeight: 100, idealHeight: 120, maxHeight: 140)
                .background(Color.board, in: RoundedRectangle.plate)
                .accessibilityLabel("色盘颜色")
                .accessibilityIdentifier("editor.tools.palettes.hex")
            HStack {
                ColorPicker("选颜色", selection: $color, supportsOpacity: false)
                Button("加入列表") {
                    let hex = OwlPenPaletteSelection.hex(ToolPreset.bytes(of: UIColor(color)))
                    list += (list.isEmpty ? "" : "\n") + hex
                }
            }
            .font(.subheadline)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                if draft.existing != nil {
                    Button("删除", role: .destructive) { removing = true }
                }
                Spacer(minLength: 0)
                Button("取消", action: close)
                Button("保存") {
                    do {
                        try store.save(id: draft.existing, name: name, list: list)
                        close()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .fontWeight(.semibold)
                .accessibilityIdentifier("editor.tools.palettes.save")
            }
        }
        .padding(Space.x2)
        .background(Color.well, in: RoundedRectangle.plate)
        .alert("删除这个色盘？", isPresented: $removing) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if let id = draft.existing { store.delete(id) }
                close()
            }
        } message: { Text("已设置的笔颜色和页面上的笔迹不会改变。") }
    }
}

// MARK: - Colour band （横向色带）

/// Every colour of every palette at once, as one band of tiles wrapping onto
/// as many rows as it needs: no entering a palette to see its colours, no
/// name under each tile. Management — switching, creating, reordering and
/// removing swatches, RGB / HSV / mixer detail — lives behind 编辑.
/// Applying a colour is the caller's work; this view only chooses.
struct OwlColourPaletteView: View {
    /// The built-in swatches, shown while no custom palette is chosen.
    let fallback: [UInt32]
    let current: UInt32
    /// Ink is shown light (Chalkboard / night paper), so swatches are shown as they write there.
    var light = false
    let apply: (UInt32) -> Void
    /// Arms page sampling and closes the panel around this view. Nil where there is no page to sample.
    var eyedropper: (() -> Void)? = nil

    @ObservedObject private var store = OwlPenPalettes.shared
    @State private var draft: OwlPaletteDraft?
    @State private var editing = false
    @State private var detail = false
    @State private var detailMode = DetailMode.rgb
    @State private var dragTint: UInt32?
    @State private var dragOffset: CGSize = .zero
    @State private var suppressTapUntil = Date.distantPast
    @Environment(\.colorScheme) private var scheme

    private enum DetailMode: String, CaseIterable { case rgb = "RGB", hsv = "HSV", mixer = "混色" }
    private static let rowHeight: CGFloat = 44
    /// Dragging a swatch this far right takes it out of the palette.
    private static let dragOut: CGFloat = 88

    private var swatches: [UInt32] { store.selection.swatches(fallback: fallback) }

    /// All palettes' colours flattened into the one band, first occurrence
    /// wins so a colour kept in two palettes shows once.
    private var bandColours: [UInt32] {
        var seen = Set<UInt32>()
        var colours: [UInt32] = []
        for tint in fallback + store.selection.custom.flatMap(\.swatches) where seen.insert(tint).inserted {
            colours.append(tint)
        }
        return colours
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            headerRow
            if editing {
                OwlPaletteControls(store: store, currentSwatches: fallback, draft: $draft)
                if let draft {
                    OwlPaletteEditor(draft: draft, store: store) { self.draft = nil }
                        .id(draft.id)
                }
            }
            if !store.savedColours.isEmpty { savedStrip }
            if editing {
                Text("正在编辑「\(store.selection.active?.name ?? "默认色盘")」：长按拖动排序，拖出右侧移除。")
                    .font(.caption).foregroundStyle(Color.textSecondary)
                swatchList
                if detail { detailSection }
            } else {
                colourBand
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("颜色"))
    }

    /// The band itself: every colour a tile, all visible, tap to use.
    private var colourBand: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 30), spacing: 6)], spacing: 6) {
            ForEach(bandColours, id: \.self) { tint in
                Button { apply(tint) } label: {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(InkStyle.shown(tint, light: light))
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.ink.opacity(scheme == .dark ? 0.45 : 0.25), lineWidth: 1) }
                        .overlay {
                            if tint == current {
                                Image(systemName: "checkmark").font(.caption.weight(.bold))
                                    .foregroundStyle(.white).shadow(color: .black, radius: 2)
                            }
                        }
                        .frame(height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(ToolPreset.colorName(tint, light: light)) \(OwlPenPaletteSelection.hex(tint))"))
                .accessibilityAddTraits(tint == current ? .isSelected : [])
            }
        }
        .accessibilityIdentifier("editor.tools.colour.band")
    }

    /// Eyedropper, keep-current and the detail disclosure, as one row of the selector.
    private var headerRow: some View {
        HStack(spacing: Space.x2) {
            if let eyedropper {
                Button(action: eyedropper) {
                    Label("取色", systemImage: "eyedropper")
                        .frame(minHeight: 44).padding(.horizontal, Space.x2)
                        .background(Color.well, in: RoundedRectangle.plate)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.tools.colour.eyedropper")
                .accessibilityHint(Text("点页面任意处，把那里的颜色设为当前色"))
            }
            Button { store.keepColour(current) } label: {
                Label("保存当前色", systemImage: "bookmark")
                    .frame(minHeight: 44).padding(.horizontal, Space.x2)
                    .background(Color.well, in: RoundedRectangle.plate)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("editor.tools.colour.keep")
            Spacer(minLength: 0)
            if editing {
                Button { detail.toggle() } label: {
                    HStack(spacing: Space.x1) {
                        Text("颜色详情")
                        Image(systemName: detail ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                    }
                    .frame(minHeight: 44).padding(.horizontal, Space.x2)
                    .background(Color.well, in: RoundedRectangle.plate)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.tools.colour.detail")
                .accessibilityAddTraits(detail ? .isSelected : [])
            }
            Button {
                editing.toggle()
                if !editing { draft = nil; detail = false }
            } label: {
                Text(editing ? "完成" : "编辑")
                    .fontWeight(editing ? .semibold : .regular)
                    .frame(minHeight: 44).padding(.horizontal, Space.x2)
                    .background(Color.well, in: RoundedRectangle.plate)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("editor.tools.colour.edit")
            .accessibilityHint(Text(editing ? "回到颜色带" : "管理色盘、排序颜色、RGB 与 HSV"))
        }
        .font(.subheadline)
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
    }

    /// Colours kept one by one. Tap to use; hold for move / remove.
    private var savedStrip: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Text("已保存颜色").font(.caption).foregroundStyle(Color.textSecondary)
            ScrollView(.horizontal) {
                HStack(spacing: Space.x2) {
                    ForEach(store.savedColours, id: \.self) { tint in
                        Button { apply(tint) } label: {
                            RoundedRectangle.plate
                                .fill(InkStyle.shown(tint, light: light))
                                .overlay { RoundedRectangle.plate.strokeBorder(Color.ink.opacity(0.25), lineWidth: 1) }
                                .overlay {
                                    if tint == current {
                                        Image(systemName: "checkmark").font(.caption.weight(.bold))
                                            .foregroundStyle(.white).shadow(color: .black, radius: 2)
                                    }
                                }
                                .frame(width: 36, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(OwlPenPaletteSelection.hex(tint)))
                        .accessibilityAddTraits(tint == current ? .isSelected : [])
                        .contextMenu {
                            if editing {
                                Button { store.moveSavedColour(tint, by: -1) } label: { Label("左移", systemImage: "arrow.left") }
                                Button { store.moveSavedColour(tint, by: 1) } label: { Label("右移", systemImage: "arrow.right") }
                                Button(role: .destructive) { store.forgetColour(tint) } label: { Label("移除", systemImage: "trash") }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
        }
        .accessibilityIdentifier("editor.tools.colour.saved")
    }

    /// The palette itself, one colour a row. Long-press and drag reorders; dragging out to the right removes.
    private var swatchList: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(swatches.enumerated()), id: \.element) { index, tint in
                    swatchRow(tint, index: index)
                    if index < swatches.count - 1 {
                        Rectangle().fill(Color.hairline).frame(height: 1).padding(.leading, 76)
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: Self.rowHeight * 6)
        .background(Color.board, in: RoundedRectangle.plate)
        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline, lineWidth: 1) }
        .accessibilityIdentifier("editor.tools.colour.list")
    }

    private func swatchRow(_ tint: UInt32, index: Int) -> some View {
        let chosen = tint == current
        let dragging = dragTint == tint
        let removing = dragging && dragOffset.width > Self.dragOut
        return HStack(spacing: Space.x3) {
            RoundedRectangle(cornerRadius: 5)
                .fill(InkStyle.shown(tint, light: light))
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.ink.opacity(scheme == .dark ? 0.45 : 0.25), lineWidth: 1) }
                .frame(width: 56, height: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text(ToolPreset.colorName(tint, light: light)).font(.subheadline).foregroundStyle(Color.ink).lineLimit(1)
                Text(OwlPenPaletteSelection.hex(tint)).font(.caption.monospaced()).foregroundStyle(Color.textSecondary)
            }
            Spacer(minLength: 0)
            if removing {
                Label("松手移除", systemImage: "trash").font(.caption.weight(.semibold)).foregroundStyle(.red)
            } else if chosen {
                Image(systemName: "checkmark").font(.subheadline.weight(.bold)).foregroundStyle(Color.accentColor)
            }
            Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Space.x3)
        .frame(height: Self.rowHeight)
        .background(removing ? Color.red.opacity(0.12) : chosen ? Color.well : Color.clear)
        .contentShape(Rectangle())
        .offset(dragging ? dragOffset : .zero)
        .shadow(color: .black.opacity(dragging ? 0.25 : 0), radius: dragging ? 6 : 0, y: dragging ? 3 : 0)
        .zIndex(dragging ? 1 : 0)
        .onTapGesture {
            guard dragTint == nil, Date.now >= suppressTapUntil else { return }
            apply(tint)
        }
        .simultaneousGesture(dragGesture(tint: tint, index: index))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(ToolPreset.colorName(tint, light: light)) \(OwlPenPaletteSelection.hex(tint))"))
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(Text("轻点使用；长按拖动排序，拖出右侧移除"))
        .accessibilityActions {
            if index > 0 { Button("上移") { move(tint, by: -1) } }
            if index < swatches.count - 1 { Button("下移") { move(tint, by: 1) } }
            if swatches.count > 1 { Button("从色盘移除") { remove(tint) } }
        }
    }

    private func dragGesture(tint: UInt32, index: Int) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                if case .second(true, let drag) = value, let drag {
                    if dragTint != tint { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                    dragTint = tint
                    dragOffset = drag.translation
                }
            }
            .onEnded { _ in
                guard dragTint == tint else { return }
                let offset = dragOffset
                dragTint = nil
                dragOffset = .zero
                suppressTapUntil = Date.now.addingTimeInterval(0.35)
                if offset.width > Self.dragOut {
                    remove(tint)
                } else {
                    let rows = Int((offset.height / Self.rowHeight).rounded())
                    let target = OwlPenPaletteSelection.dropIndex(from: index, rows: rows, count: swatches.count)
                    if target != index { move(tint, to: target) }
                }
            }
    }

    private func move(_ tint: UInt32, by step: Int) {
        guard let from = swatches.firstIndex(of: tint) else { return }
        move(tint, to: from + step)
    }

    private func move(_ tint: UInt32, to target: Int) {
        store.editSwatches(fallback: fallback) { list in
            guard let from = list.firstIndex(of: tint), list.indices.contains(target) else { return }
            list.remove(at: from)
            list.insert(tint, at: target)
        }
    }

    private func remove(_ tint: UInt32) {
        store.editSwatches(fallback: fallback) { $0.removeAll { $0 == tint } }
    }

    // MARK: Detail

    private var detailSection: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: Space.x3) {
                RoundedRectangle.plate
                    .fill(InkStyle.shown(current, light: light))
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.ink.opacity(0.25), lineWidth: 1) }
                    .frame(width: 56, height: 40)
                OwlColourHexField(tint: current) { apply($0) }
                Spacer(minLength: 0)
                Button { store.keepColour(current) } label: {
                    Label("保存", systemImage: "plus").frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("把当前色加入已保存颜色"))
            }
            OwlLunaSegmentedPicker("颜色详情", selection: $detailMode, options: DetailMode.allCases) { Text($0.rawValue) }
            switch detailMode {
            case .rgb: rgbChannels
            case .hsv: hsvChannels
            case .mixer:
                InkMixer(color: ToolPreset.uiColor(current), inset: false) { apply(ToolPreset.bytes(of: $0) | 0xFF) }
            }
        }
        .padding(Space.x2)
        .background(Color.well, in: RoundedRectangle.plate)
        .accessibilityIdentifier("editor.tools.colour.detailSection")
    }

    private var rgbChannels: some View {
        let rgb = OwlColourMath.rgb(of: current)
        return VStack(spacing: Space.x1) {
            OwlColourChannelRow(title: "R", value: Double(rgb.red), range: 0...255) {
                apply(OwlColourMath.tint(red: Int($0.rounded()), green: rgb.green, blue: rgb.blue))
            }
            OwlColourChannelRow(title: "G", value: Double(rgb.green), range: 0...255) {
                apply(OwlColourMath.tint(red: rgb.red, green: Int($0.rounded()), blue: rgb.blue))
            }
            OwlColourChannelRow(title: "B", value: Double(rgb.blue), range: 0...255) {
                apply(OwlColourMath.tint(red: rgb.red, green: rgb.green, blue: Int($0.rounded())))
            }
        }
    }

    private var hsvChannels: some View {
        let hsv = OwlColourMath.hsv(of: current)
        return VStack(spacing: Space.x1) {
            OwlColourChannelRow(title: "H", value: hsv.hue, range: 0...359, unit: "°") {
                apply(OwlColourMath.tint(hue: $0, saturation: hsv.saturation, value: hsv.value))
            }
            OwlColourChannelRow(title: "S", value: hsv.saturation, range: 0...100, unit: "%") {
                apply(OwlColourMath.tint(hue: hsv.hue, saturation: $0, value: hsv.value))
            }
            OwlColourChannelRow(title: "V", value: hsv.value, range: 0...100, unit: "%") {
                apply(OwlColourMath.tint(hue: hsv.hue, saturation: hsv.saturation, value: $0))
            }
        }
    }
}

/// One channel: a slider and a number field that agree. Typing a value and confirming applies it;
/// an out-of-range entry is refused and the field goes back to the value in force.
private struct OwlColourChannelRow: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var unit = ""
    let apply: (Double) -> Void
    @State private var draft = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Space.x2) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                .frame(width: 18, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { apply($0.rounded()) }), in: range, step: 1)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text("\(Int(value.rounded()))\(unit)"))
            HStack(spacing: 1) {
                TextField("\(Int(value.rounded()))", text: $draft)
                    .keyboardType(.numberPad)
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit { commit() }
                    .multilineTextAlignment(.trailing)
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 44, height: 36)
                    .accessibilityLabel(Text("\(title) 数值"))
                if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(Color.textSecondary) }
                if focused {
                    Button(action: commit) {
                        Image(systemName: "checkmark").frame(width: 32, height: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("应用数值"))
                }
            }
            .padding(.horizontal, Space.x1)
            .background(Color.board, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(invalid ? Color.red : Color.hairline, lineWidth: 1) }
        }
        .onAppear { draft = "\(Int(value.rounded()))" }
        .legacyOnChange(of: value) { _, value in if !focused { draft = "\(Int(value.rounded()))" } }
        .legacyOnChange(of: focused) { _, isFocused in
            draft = isFocused ? "" : "\(Int(value.rounded()))"
            invalid = false
        }
    }

    private func commit() {
        guard let entered = Double(draft.trimmingCharacters(in: .whitespaces)), range.contains(entered) else {
            invalid = true
            return
        }
        apply(entered)
        focused = false
    }
}

/// The current colour as #RRGGBB, typed or read.
private struct OwlColourHexField: View {
    let tint: UInt32
    let apply: (UInt32) -> Void
    @State private var draft = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Space.x1) {
            TextField(OwlPenPaletteSelection.hex(tint), text: $draft)
                .font(.subheadline.monospaced())
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focused)
                .onSubmit { commit() }
                .frame(width: 92, height: 40)
                .accessibilityLabel(Text("十六进制颜色"))
                .accessibilityIdentifier("editor.tools.colour.hex")
            if focused {
                Button(action: commit) {
                    Image(systemName: "checkmark").frame(width: 36, height: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("应用颜色"))
            }
        }
        .padding(.horizontal, Space.x2)
        .background(Color.board, in: RoundedRectangle.plate)
        .overlay { RoundedRectangle.plate.strokeBorder(invalid ? Color.red : Color.hairline, lineWidth: 1) }
        .onAppear { draft = OwlPenPaletteSelection.hex(tint) }
        .legacyOnChange(of: tint) { _, tint in if !focused { draft = OwlPenPaletteSelection.hex(tint) } }
        .legacyOnChange(of: focused) { _, isFocused in
            draft = isFocused ? "" : OwlPenPaletteSelection.hex(tint)
            invalid = false
        }
    }

    private func commit() {
        guard let entered = OwlColourMath.tint(hex: draft) else { invalid = true; return }
        apply(entered)
        focused = false
    }
}
