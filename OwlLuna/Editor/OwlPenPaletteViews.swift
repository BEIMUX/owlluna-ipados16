import SwiftUI

@MainActor
final class OwlPenPalettes: ObservableObject {
    static let shared = OwlPenPalettes()
    @Published private(set) var selection: OwlPenPaletteSelection
    private let defaults: UserDefaults
    private let key = "owlPenPalettes.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selection = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(OwlPenPaletteSelection.self, from: $0) }
            ?? OwlPenPaletteSelection()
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

    private func persist() {
        if let data = try? JSONEncoder().encode(selection) { defaults.set(data, forKey: key) }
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
