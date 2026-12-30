import SwiftUI
import PhotosUI

@MainActor
final class OwlPenPalettes: ObservableObject {
    static let shared = OwlPenPalettes()
    @Published private(set) var selection: OwlPenPaletteSelection
    /// Colours the user kept one by one, newest first: the strip over the palette.
    @Published private(set) var savedColours: [UInt32]
    @Published private(set) var recent: [UInt32] = []
    private let defaults: UserDefaults
    private let key = "owlPenPalettes.v1"
    private let savedKey = "owlSavedColours.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        recent = defaults.array(forKey: "owlRecentInk") as? [UInt32] ?? []
        selection = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(OwlPenPaletteSelection.self, from: $0) }
            ?? OwlPenPaletteSelection()
        savedColours = defaults.data(forKey: savedKey).flatMap { try? JSONDecoder().decode([UInt32].self, from: $0) } ?? []
    }

    func select(_ id: UUID) {
        selection.select(id)
        persist()
    }

    func remember(_ tint: UInt32) {
        guard recent.first != tint else { return }
        recent = [tint] + Array(recent.filter { $0 != tint }.prefix(11))
        defaults.set(recent, forKey: "owlRecentInk")
    }

    func reorder(_ source: String, onto target: UUID) -> Bool {
        guard let id = UUID(uuidString: source),
              let from = selection.custom.firstIndex(where: { $0.id == id }),
              let to = selection.custom.firstIndex(where: { $0.id == target }), from != to else { return false }
        var changed = selection
        for _ in 0..<abs(to - from) { changed.movePalette(id, by: to > from ? 1 : -1) }
        selection = changed
        persist()
        return true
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

    func renamePalette(_ id: UUID, to name: String) {
        selection.renamePalette(id, to: name)
        persist()
    }

    func movePalette(_ id: UUID, by step: Int) {
        selection.movePalette(id, by: step)
        persist()
    }

    /// Edit one named collection's swatches in place, from its strip.
    func editSwatches(of id: UUID, _ edit: (inout [UInt32]) -> Void) {
        var changed = selection
        guard changed.editSwatches(of: id, edit) else { return }
        selection = changed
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
        .notice("删除这个色盘？", isPresented: $removing) {
            OwlAction("取消", role: .cancel) {}
            OwlAction("删除", role: .destructive) {
                if let id = draft.existing { store.delete(id) }
                close()
            }
            OwlMessage("已设置的笔颜色和页面上的笔迹不会改变。")
        }
    }
}

// MARK: - Colour band （横向色带）

/// Every colour collection as its own strip, one under another, with all of
/// its colours tiled in the strip: no entering a collection to see or pick
/// its colours. A strip's … menu renames, reorders and deletes the
/// collection and adds the current colour; holding a tile moves or removes
/// it. 编辑 keeps the batch editor and RGB / HSV / mixer detail.
/// Applying a colour is the caller's work; this view only chooses.
private struct OwlHueWheel: View {
    let tint: UInt32
    let apply: (UInt32) -> Void
    @State private var lastHue = 0.0

    var body: some View {
        let hsv = OwlColourMath.hsv(of: tint)
        let hue = hsv.saturation == 0 ? lastHue : hsv.hue
        let colours = (0...24).map { Color(hue: Double($0) / 24, saturation: 1, brightness: 1) }
        VStack {
            ZStack {
                Circle().strokeBorder(AngularGradient(colors: colours, center: .center), lineWidth: 21)
                    .contentShape(Circle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        let p = drag.location
                        let angle = atan2(Double(p.y - 104), Double(p.x - 104)) * 180 / .pi
                        lastHue = angle < 0 ? angle + 360 : angle
                        apply(OwlColourMath.tint(hue: lastHue, saturation: hsv.saturation, value: hsv.value))
                    })
                Circle().stroke(Color.white, lineWidth: 2).frame(width: 15, height: 15)
                    .offset(x: 93).rotationEffect(.degrees(hue)).allowsHitTesting(false)
                LinearGradient(colors: [.white, Color(hue: hue / 360, saturation: 1, brightness: 1)],
                               startPoint: .leading, endPoint: .trailing)
                    .overlay(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
                    .frame(width: 110, height: 110)
                    .overlay {
                        Circle().stroke(Color.white, lineWidth: 2).shadow(radius: 2).frame(width: 10, height: 10)
                            .offset(x: (hsv.saturation - 50) * 1.1, y: (50 - hsv.value) * 1.1)
                    }
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        lastHue = hue
                        apply(OwlColourMath.tint(hue: hue, saturation: Double(drag.location.x) / 1.1,
                                                 value: 100 - Double(drag.location.y) / 1.1))
                    })
            }.frame(width: 208, height: 208)
            HStack {
                Text("配色建议").font(.caption)
                ForEach([-30, 30, 120, 180, 240], id: \.self) { delta in
                    let colour = OwlColourMath.tint(hue: hue + Double(delta), saturation: max(40, hsv.saturation),
                                                    value: max(55, hsv.value))
                    Button { apply(colour) } label: {
                        Circle().fill(Color(uiColor: ToolPreset.uiColor(colour))).frame(width: 30, height: 30)
                    }.buttonStyle(.plain).accessibilityLabel(Text(OwlPenPaletteSelection.hex(colour)))
                }
            }
        }
    }
}

struct OwlColourPaletteView: View {
    /// The built-in swatches, shown while no custom palette is chosen.
    let fallback: [UInt32]
    let current: UInt32
    /// Ink is shown light (Chalkboard / night paper), so swatches are shown as they write there.
    var light = false
    let apply: (UInt32) -> Void
    /// Arms page sampling and closes the panel around this view. Nil where there is no page to sample.
    var eyedropper: (() -> Void)? = nil
    var samplePalette: ((Bool) -> Void)? = nil
    @AppStorage("owlDockedPalette") private var dockID = ""
    @AppStorage("znTrayInlinePalette") private var inlinePalette = true
    @AppStorage("owlPaletteNames") private var showNames = true
    @State private var query = ""
    @State private var paletteMessage = ""
    @State private var precisionHSV = false
    @State private var floating = true

    @ObservedObject private var store = OwlPenPalettes.shared
    @State private var draft: OwlPaletteDraft?
    @State private var editing = false
    @State private var detail = false
    @State private var detailMode = DetailMode.palettes
    @State private var dragTint: UInt32?
    @State private var dragOffset: CGSize = .zero
    @State private var suppressTapUntil = Date.distantPast
    @State private var renamingPalette: OwlPenPalette?
    @State private var paletteNameDraft = ""
    @State private var deletingPalette: OwlPenPalette?
    @State private var photoItem: PhotosPickerItem?
    @State private var extracted: [UInt32] = []
    @Environment(\.colorScheme) private var scheme

    private enum DetailMode: String, CaseIterable {
        case rgb = "RGB", hsv = "HSV", precise = "1.0", mixer = "混色", palettes = "色盘"
    }
    private static let rowHeight: CGFloat = 38
    /// Dragging a swatch this far right takes it out of the palette.
    private static let dragOut: CGFloat = 88

    private var swatches: [UInt32] { store.selection.swatches(fallback: fallback) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            headerRow
            currentColourRow
            if !editing {
                modePicker
                if !store.recent.isEmpty {
                    HStack(spacing: 3) {
                        Text("最近").font(.caption)
                        ForEach(store.recent, id: \.self) { tint in
                            Button { apply(tint) } label: {
                                Rectangle().fill(InkStyle.shown(tint, light: light)).frame(height: 28)
                            }.buttonStyle(.plain).accessibilityLabel(Text(OwlPenPaletteSelection.hex(tint)))
                        }
                    }
                }
            }
            if !paletteMessage.isEmpty { Text(paletteMessage).font(.caption).foregroundStyle(Color.tomato) }
            if !extracted.isEmpty { extractedRow }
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
            } else { modeContent }
        }
        .onDisappear { store.remember(current) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("颜色"))
        .notice("颜色集合改名", isPresented: Binding(get: { renamingPalette != nil },
                                                  set: { if !$0 { renamingPalette = nil } })) {
            OwlField("集合名称", text: $paletteNameDraft)
            OwlAction("取消", role: .cancel) { renamingPalette = nil }
            OwlAction("保存") {
                if let renamingPalette { store.renamePalette(renamingPalette.id, to: paletteNameDraft) }
                renamingPalette = nil
            }.disabled(paletteNameDraft.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .notice("删除这个颜色集合？", isPresented: Binding(get: { deletingPalette != nil },
                                                      set: { if !$0 { deletingPalette = nil } })) {
            OwlAction("取消", role: .cancel) { deletingPalette = nil }
            OwlAction("删除", role: .destructive) {
                if let deletingPalette { store.delete(deletingPalette.id) }
                deletingPalette = nil
            }
            OwlMessage("已设置的笔颜色和页面上的笔迹不会改变。")
        }
    }

    /// One strip a collection: the built-in set, then each of the user's,
    /// every colour tiled in its strip and picked with a tap.
    private var paletteStrips: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack {
                Menu {
                    Button("复制当前色盘") { beginPalette(swatches) }
                    if let samplePalette {
                        Button("吸取画布颜色新建色盘") { samplePalette(true) }
                        Button("吸取画布颜色加入当前色盘") { samplePalette(false) }
                    }
                    Button("从剪贴板图片新建色盘") { pasteColours(append: false) }
                    Button("从剪贴板图片加入当前色盘") { pasteColours(append: true) }
                } label: { Image(systemName: "plus").frame(width: 36, height: 36) }
                .accessibilityLabel(Text("添加色盘"))
                TextField("搜索色盘", text: $query).textFieldStyle(.roundedBorder)
                Toggle("名称", isOn: $showNames).fixedSize()
            }
            if query.isEmpty || "默认色盘".contains(query) {
                colourStrip(name: "默认色盘", swatches: fallback, palette: nil)
            }
            ForEach(store.selection.custom.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }) { palette in
                colourStrip(name: palette.name, swatches: palette.swatches, palette: palette)
                    .dropDestination(for: String.self) { strings, _ in
                        store.reorder(strings.first ?? "", onto: palette.id)
                    }
            }
            Button {
                editing = true
                draft = OwlPaletteDraft(copying: [current])
            } label: {
                Label("新建颜色集合", systemImage: "plus")
                    .frame(minHeight: 40).padding(.horizontal, Space.x2)
                    .background(Color.well, in: RoundedRectangle.plate)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(.subheadline)
            .foregroundStyle(Color.ink)
            .accessibilityIdentifier("editor.tools.colour.newPalette")
            .accessibilityHint(Text("以当前色为第一块颜色新建集合，可在编辑里批量改"))
        }
        .accessibilityIdentifier("editor.tools.colour.strips")
    }

    private func colourStrip(name: String, swatches: [UInt32], palette: OwlPenPalette?) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            HStack(spacing: Space.x2) {
                if let palette {
                    Image(systemName: "line.3.horizontal").padding(6)
                        .draggable(palette.id.uuidString).accessibilityLabel(Text("拖动调整色盘顺序"))
                }
                if showNames { Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(1) }
                Text("\(swatches.count) 色").font(.caption).foregroundStyle(Color.textSecondary)
                if let palette, store.selection.selected == palette.id {
                    Image(systemName: "checkmark.circle.fill").font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel(Text("当前编辑的集合"))
                }
                Spacer(minLength: 0)
                let id = palette?.id ?? OwlPenPaletteSelection.defaultID
                Button(dockID == id.uuidString && inlinePalette ? "取消停靠" : "停靠") {
                    if dockID == id.uuidString && inlinePalette { dockID = "" }
                    else { store.select(id); dockID = id.uuidString; inlinePalette = true }
                }.font(.caption).buttonStyle(.borderless)
                stripMenu(palette: palette)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 28), spacing: 5)], spacing: 5) {
                ForEach(Array(swatches.enumerated()), id: \.offset) { index, tint in
                    colourTile(tint, index: index, palette: palette)
                }
            }
        }
        .padding(Space.x2)
        .background(Color.paper, in: RoundedRectangle.plate)
        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("颜色集合 \(name)，\(swatches.count) 色"))
    }

    private func stripMenu(palette: OwlPenPalette?) -> some View {
        Menu {
            if let palette {
                Button { store.select(palette.id) } label: {
                    Label("设为当前集合", systemImage: "checkmark.circle")
                }
                Button {
                    store.editSwatches(of: palette.id) { if !$0.contains(current) { $0.append(current) } }
                } label: { Label("加入当前色", systemImage: "plus.square") }
                Button {
                    paletteNameDraft = palette.name
                    renamingPalette = palette
                } label: { Label("改名", systemImage: "pencil") }
                Button {
                    editing = true
                    draft = OwlPaletteDraft(palette)
                } label: { Label("批量编辑颜色", systemImage: "slider.horizontal.3") }
                Button { store.movePalette(palette.id, by: -1) } label: {
                    Label("集合上移", systemImage: "arrow.up")
                }
                Button { store.movePalette(palette.id, by: 1) } label: {
                    Label("集合下移", systemImage: "arrow.down")
                }
                Divider()
                Button(role: .destructive) { deletingPalette = palette } label: {
                    Label("删除集合", systemImage: "trash")
                }
            } else {
                Button {
                    editing = true
                    draft = OwlPaletteDraft(copying: fallback)
                } label: { Label("复制为新集合", systemImage: "plus.square.on.square") }
                Button { store.keepColour(current) } label: {
                    Label("把当前色加入已保存颜色", systemImage: "bookmark")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(Color.textSecondary)
                .frame(width: 36, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("集合操作"))
    }

    private func colourTile(_ tint: UInt32, index: Int, palette: OwlPenPalette?) -> some View {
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
                .frame(height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(ToolPreset.colorName(tint, light: light)) \(OwlPenPaletteSelection.hex(tint))"))
        .accessibilityAddTraits(tint == current ? .isSelected : [])
        .contextMenu {
            if let palette {
                Button {
                    store.editSwatches(of: palette.id) { list in
                        guard list.indices.contains(index), index > 0 else { return }
                        list.swapAt(index, index - 1)
                    }
                } label: { Label("左移", systemImage: "arrow.left") }
                Button {
                    store.editSwatches(of: palette.id) { list in
                        guard list.indices.contains(index), index < list.count - 1 else { return }
                        list.swapAt(index, index + 1)
                    }
                } label: { Label("右移", systemImage: "arrow.right") }
                Button(role: .destructive) {
                    store.editSwatches(of: palette.id) { list in
                        if list.indices.contains(index) { list.remove(at: index) }
                    }
                } label: { Label("从集合移除", systemImage: "trash") }
            }
            Button { store.keepColour(tint) } label: {
                Label("加入已保存颜色", systemImage: "bookmark")
            }
        }
    }

    /// The current colour with its hex and RGB side by side (C03):
    /// typing #336699 shows 51, 102, 153 as it is typed, before it is
    /// applied. Always on show, not buried in the editor.
    private var currentColourRow: some View {
        let rgb = OwlColourMath.rgb(of: current)
        return HStack(spacing: Space.x2) {
            RoundedRectangle.plate
                .fill(InkStyle.shown(current, light: light))
                .overlay { RoundedRectangle.plate.strokeBorder(Color.ink.opacity(0.25), lineWidth: 1) }
                .frame(width: 44, height: 36)
            OwlColourHexField(tint: current) { apply($0) }
            Text("R \(rgb.red)  G \(rgb.green)  B \(rgb.blue)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.textSecondary)
                .accessibilityIdentifier("editor.tools.colour.rgbReadout")
            Spacer(minLength: 0)
            PhotosPicker(selection: $photoItem, matching: .images) {
                Image(systemName: "photo.on.rectangle")
                    .font(.body)
                    .frame(width: 44, height: 36)
                    .background(Color.well, in: RoundedRectangle.plate)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("从图片提取"))
            .help("从图片提取")
            .accessibilityIdentifier("editor.tools.colour.extract")
        }
        .font(.subheadline)
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
        .legacyOnChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    extracted = OwlEyedropper.dominantColours(of: image)
                }
                photoItem = nil
            }
        }
    }

    /// Extracted candidates: preview first, then save as a palette or
    /// add to the saved strip (C03 先预览再存）.
    private var extractedRow: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Text("图片主色（点选使用）").font(.caption).foregroundStyle(Color.textSecondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: Space.x2)],
                      alignment: .leading, spacing: Space.x2) {
                ForEach(extracted, id: \.self) { tint in
                    Button { apply(tint) } label: {
                        RoundedRectangle.plate
                            .fill(InkStyle.shown(tint, light: light))
                            .overlay { RoundedRectangle.plate.strokeBorder(Color.ink.opacity(0.25), lineWidth: 1) }
                            .frame(width: 36, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(OwlPenPaletteSelection.hex(tint)))
                }
            }
            HStack(spacing: Space.x2) {
                Button {
                    beginPalette(extracted)
                    extracted = []
                } label: {
                    Label("存为新色盘", systemImage: "paintpalette")
                        .frame(minHeight: 36).padding(.horizontal, Space.x2)
                        .background(Color.well, in: RoundedRectangle.plate)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("editor.tools.colour.extractSave")
                Button { extracted = [] } label: {
                    Text("不要了")
                        .frame(minHeight: 36).padding(.horizontal, Space.x2)
                        .background(Color.well, in: RoundedRectangle.plate)
                        .contentShape(Rectangle())
                }
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .buttonStyle(.plain)
            .foregroundStyle(Color.ink)
        }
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
            Text("已保存颜色集合").font(.caption).foregroundStyle(Color.textSecondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: Space.x2)], alignment: .leading, spacing: Space.x2) {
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
                            Button { store.moveSavedColour(tint, by: -1) } label: { Label("左移", systemImage: "arrow.left") }
                            Button { store.moveSavedColour(tint, by: 1) } label: { Label("右移", systemImage: "arrow.right") }
                            Button(role: .destructive) { store.forgetColour(tint) } label: { Label("移除", systemImage: "trash") }
                        }
                    }
            }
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
        .frame(maxHeight: Self.rowHeight * 9)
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
            modePicker
            modeContent
        }
        .padding(Space.x2)
        .background(Color.well, in: RoundedRectangle.plate)
        .accessibilityIdentifier("editor.tools.colour.detailSection")
    }

    private func beginPalette(_ colours: [UInt32]) {
        editing = true
        detail = false
        draft = OwlPaletteDraft(copying: colours)
    }

    private func pasteColours(append: Bool) {
        paletteMessage = ""
        guard let image = UIPasteboard.general.image else {
            paletteMessage = "请先复制一张图片，并允许粘贴。"
            return
        }
        let colours = OwlEyedropper.dominantColours(of: image)
        guard !colours.isEmpty else { paletteMessage = "没有提取到可用颜色。"; return }
        if append {
            let extra = colours.filter { !swatches.contains($0) }
            guard swatches.count + extra.count <= OwlPenPaletteSelection.limit else {
                paletteMessage = "当前色盘空间不足，请另存为新色盘。"; return
            }
            store.editSwatches(fallback: fallback) { $0.append(contentsOf: extra) }
        } else { beginPalette(colours) }
    }

    private var modePicker: some View {
        OwlLunaSegmentedPicker("颜色详情", selection: $detailMode, options: DetailMode.allCases) { Text($0.rawValue) }
    }

    @ViewBuilder private var modeContent: some View {
            switch detailMode {
            case .palettes: paletteStrips
            case .precise:
                HStack {
                    Picker("通道", selection: $precisionHSV) {
                        Text("红绿蓝").tag(false)
                        Text("色相、饱和度、明度").tag(true)
                    }.pickerStyle(.segmented)
                    Toggle("小数", isOn: $floating).fixedSize()
                }
                if floating { fractions }
                else if precisionHSV { hsvChannels } else { rgbChannels }
            case .rgb: rgbChannels
            case .hsv:
                OwlHueWheel(tint: current, apply: apply)
                hsvChannels
            case .mixer:
                InkMixer(color: ToolPreset.uiColor(current), inset: false) { apply(ToolPreset.bytes(of: $0) | 0xFF) }
            }
    }

    private var fractions: some View {
        let rgb = OwlColourMath.rgb(of: current)
        let hsv = OwlColourMath.hsv(of: current)
        let values = precisionHSV ? [hsv.hue / 360, hsv.saturation / 100, hsv.value / 100]
            : [Double(rgb.red) / 255, Double(rgb.green) / 255, Double(rgb.blue) / 255]
        return ForEach(0..<3, id: \.self) { i in
            OwlColourChannelRow(title: (precisionHSV ? ["H","S","V"] : ["R","G","B"])[i],
                                value: values[i], range: 0...1) { value in
                var v = values
                v[i] = value
                if precisionHSV {
                    apply(OwlColourMath.tint(hue: v[0] * 360, saturation: v[1] * 100, value: v[2] * 100))
                } else {
                    let bytes = v.map { Int(($0 * 255).rounded()) }
                    apply(OwlColourMath.tint(red: bytes[0], green: bytes[1], blue: bytes[2]))
                }
            }
        }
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
            Slider(value: Binding(get: { value }, set: apply), in: range, step: range.upperBound == 1 ? 0.001 : 1)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(displayValue + unit))
            HStack(spacing: 1) {
                TextField(displayValue, text: $draft)
                    .keyboardType(range.upperBound == 1 ? .decimalPad : .numberPad)
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit { commit() }
                    .multilineTextAlignment(.trailing)
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 58, height: 36)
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
        .onAppear { draft = displayValue }
        .legacyOnChange(of: displayValue) { _, value in if !focused { draft = value } }
        .legacyOnChange(of: focused) { _, isFocused in
            draft = isFocused ? "" : displayValue
            invalid = false
        }
    }

    private var displayValue: String {
        range.upperBound == 1 ? String(format: "%.3f", value) : String(Int(value.rounded()))
    }
    private func commit() {
        guard let entered = Double(draft.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), range.contains(entered) else {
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
            // While a valid hex is being typed, its RGB shows beside it
            // at once (#336699 -> 51, 102, 153), before applying.
            if focused, let entered = OwlColourMath.tint(hex: draft) {
                let rgb = OwlColourMath.rgb(of: entered)
                Text("\(rgb.red), \(rgb.green), \(rgb.blue)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("editor.tools.colour.hexRGB")
            }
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
