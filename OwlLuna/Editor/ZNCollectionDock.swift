import SwiftUI
import UniformTypeIdentifiers

enum ZNDockEntry: Codable, Equatable {
    case pen(ToolPreset), text(String, ZNTextStyle), shape(String), glyph(String), symbol(UUID, String), action(String)

    var title: String {
        switch self {
        case .pen(let pen): return pen.kindName + " " + pen.widthName
        case .text(let name, _), .symbol(_, let name): return name
        case .glyph(let glyph): return glyph
        case .shape(let kind): return ShapeKind(rawValue: kind)?.title ?? ""
        case .action(let key): return OwlFavorite(rawValue: key)?.title ?? ""
        }
    }

    @MainActor func use(in session: EditorSession) {
        switch self {
        case .pen(let pen):
            Toolbox.shared.setShapesOut(false)
            Toolbox.shared.takeExternal(pen)
        case .text(_, let style):
            ZNTextStyle.current = style
            if session.selectedItem?.text != nil || session.textDraft != nil {
                session.updateText { style.apply(to: &$0) }
            } else { session.addText() }
        case .shape(let kind):
            if let value = ShapeKind(rawValue: kind) { Toolbox.shared.pick(value) }
        case .glyph(let glyph): session.insertGlyph(glyph)
        case .symbol(let id, _):
            if let packs = try? OwlSymbolPacks.shared.read(), let pack = packs.first(where: { $0.id == id }) {
                let repeatStamp = UserDefaults.standard.bool(forKey: "owlSymbolContinuous")
                session.owlSymbolStamp = OwlSymbolStamp(pack: pack, continuous: repeatStamp, includeMovie: false)
                return
            }
            guard let symbol = OwlSymbolLibrary.saved().first(where: { $0.id == id }) else {
                return session.owlNotice("当前设备没有这个符号，请先导入对应的符号库。")
            }
            session.insertSymbol(symbol)
        case .action(let key): OwlFavorite(rawValue: key)?.perform(in: session)
        }
    }
}

struct ZNDockGroup: Codable, Identifiable {
    var id = UUID()
    var name: String
    var entries: [ZNDockEntry]
    static func next(_ index: Int, count: Int) -> Int { count > 0 ? (index + 1) % count : 0 }

    static func read(_ data: Data) throws -> [Self] {
        guard data.count <= 2_000_000 else { throw OwlDocumentError("合集文件过大。") }
        let groups = try JSONDecoder().decode([Self].self, from: data)
        guard !groups.isEmpty, groups.count <= 100, Set(groups.map(\.id)).count == groups.count,
              groups.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                $0.name.count <= 80 && $0.entries.count <= 200 && $0.entries.allSatisfy { !$0.title.isEmpty } })
        else { throw OwlDocumentError("无法读取合集名称或工具，请检查文件内容。") }
        return groups
    }

    @MainActor static func initial() -> [Self] {
        var groups = PenCollections.shared.collections.filter { !$0.pens.isEmpty }.map {
            Self(name: $0.name, entries: $0.pens.map(ZNDockEntry.pen))
        }
        if groups.isEmpty { groups.append(Self(name: "常用笔", entries: Toolbox.shared.shelf.usable.map(ZNDockEntry.pen))) }
        groups.append(Self(name: "文本样式", entries: [.text("标题", ZNTextStyle(size: 26, bold: true)),
            .text("正文", .current), .text("旁注", ZNTextStyle(size: 13, italic: true))]))
        groups.append(Self(name: "几何形状", entries: ShapeKind.allCases.map { .shape($0.rawValue) }))
        groups.append(Self(name: "符号", entries: OwlSymbolLibrary.glyphs.map { .glyph($0.glyph) }))
        let symbols = OwlSymbolLibrary.saved()
        let packs = (try? OwlSymbolPacks.shared.read()) ?? []
        let sets = OwlSymbolSets.sets()
        let unsorted = packs.filter { OwlSymbolSets.setID(of: $0.id) == nil }
        if !unsorted.isEmpty {
            groups.append(Self(name: "我的符号", entries: unsorted.map { .symbol($0.id, $0.name) }))
        }
        for set in sets {
            let entries = symbols.filter { OwlSymbolSets.setID(of: $0.id) == set.id }.map { ZNDockEntry.symbol($0.id, $0.name) }
            let placed = packs.filter { OwlSymbolSets.setID(of: $0.id) == set.id }.map { ZNDockEntry.symbol($0.id, $0.name) }
            if !entries.isEmpty || !placed.isEmpty {
                groups.append(Self(name: OwlSymbolSets.title(set.id, in: sets), entries: entries + placed))
            }
        }
        let actions: [OwlFavorite] = [.copy, .cut, .duplicate, .align, .rotate, .group, .ungroup, .grab]
        groups.append(Self(name: "选区操作", entries: actions.map { .action($0.rawValue) }))
        return groups
    }
}

private struct ZNDockFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct ZNCollectionDock: View {
    @ObservedObject var session: EditorSession
    @Binding var shown: Bool
    @AppStorage("znDockGroups") private var data = Data()
    @AppStorage("znDockSelected") private var index = 0
    @State private var groups = [ZNDockGroup]()
    @State private var manage = false

    var body: some View {
        Group {
            if groups.indices.contains(index) {
                let group = groups[index]
                HStack(spacing: 8) {
                    Button { manage = true } label: { Label(group.name, systemImage: "slider.horizontal.3").lineLimit(1) }
                        .frame(maxWidth: 140)
                    Divider()
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(group.entries.indices, id: \.self) { i in
                                let entry = group.entries[i]
                                Button { entry.use(in: session) } label: {
                                    HStack(spacing: 4) {
                                        if case .pen(let pen) = entry {
                                            Circle().fill(Color(uiColor: pen.uiColor)).frame(width: 12, height: 12)
                                        }
                                        Text(entry.title)
                                    }.padding(.horizontal, 10).frame(height: 32).background(Color.well, in: Capsule())
                                }
                            }
                        }
                    }.id(group.id)
                    Button { index = ZNDockGroup.next(index, count: groups.count) } label: {
                        Text("→\(ZNDockGroup.next(index, count: groups.count) + 1)").monospacedDigit()
                            .frame(minWidth: 44, minHeight: 40)
                    }.accessibilityLabel("下一组合集")
                }
                .font(.subheadline.weight(.medium)).buttonStyle(.plain)
                .padding(.horizontal, 12).frame(height: 42).background(Color.board, in: Capsule())
                .padding(.horizontal, 8).padding(.vertical, 2)
            } else { Color.clear.frame(height: 1) }
        }
        .onAppear { reload() }
        .onChange(of: data) { _ in reload() }
        .sheet(isPresented: $manage) {
            ZNDockManager(session: session, groups: $groups, index: $index, shown: $shown)
        }
        .onDisappear { save() }
        .onChange(of: manage) { open in if !open { save() } }
    }

    private func reload() {
        groups = (try? ZNDockGroup.read(data)) ?? ZNDockGroup.initial()
        if !groups.indices.contains(index) { index = 0 }
    }
    private func save() {
        if let encoded = try? JSONEncoder().encode(groups), !groups.isEmpty, encoded != data { data = encoded }
    }
}

private struct ZNDockManager: View {
    @ObservedObject var session: EditorSession
    @Binding var groups: [ZNDockGroup]
    @Binding var index: Int
    @Binding var shown: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var packs = (try? OwlSymbolPacks.shared.read()) ?? []
    @State private var importing = false
    @State private var exporting = false
    @State private var file: ZNDockFile?
    @State private var problem: String?
    @State private var draft = ""
    @State private var creating = false
    @State private var renaming = false

    var body: some View {
        NavigationStack {
            List {
                Section("我的合集") {
                    ForEach(groups.indices, id: \.self) { i in
                        Button { index = i } label: {
                            Label(groups[i].name, systemImage: i == index ? "checkmark.circle.fill" : "circle")
                        }
                    }
                    Button("新建合集") { draft = ""; creating = true }
                        .disabled(groups.count >= 100)
                }
                if groups.indices.contains(index) {
                    Section(groups[index].name) {
                        Button("重命名") { draft = groups[index].name; renaming = true }
                        ForEach(groups[index].entries.indices, id: \.self) { j in
                            Text(groups[index].entries[j].title)
                        }
                        .onDelete { groups[index].entries.remove(atOffsets: $0) }
                        .onMove { groups[index].entries.move(fromOffsets: $0, toOffset: $1) }
                        addMenu
                        Button("移除此合集", role: .destructive) {
                            groups.remove(at: index)
                            index = 0
                        }.disabled(groups.count == 1)
                    }
                }
                Section("新建文本与画笔") {
                    if let page = session.shownPage {
                        ZNLayerDefaults(layers: OwlLayers.definitions(for: page, notebook: session.document.id))
                    }
                }
                Section("共享合集") {
                    Button("导入合集文件…") { importing = true }
                    Button("导出全部合集…") {
                        do {
                            file = ZNDockFile(try JSONEncoder().encode(groups))
                            exporting = true
                        } catch { problem = "无法生成合集文件。" }
                    }
                    Text("合集文件以 JSON 保存。自存符号引用本机符号库，不包含笔记附件。").font(.footnote)
                }
                Button("收起合集栏") { dismiss(); shown = false }
            }
            .navigationTitle("合集管理")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .notice("新建合集", isPresented: $creating) {
            OwlField("合集名称", text: $draft)
            OwlAction("新建") { nameGroup(new: true) }
            OwlAction("取消", role: .cancel) {}
        }
        .notice("重命名", isPresented: $renaming) {
            OwlField("合集名称", text: $draft)
            OwlAction("保存") { nameGroup(new: false) }
            OwlAction("取消", role: .cancel) {}
        }
        .notice("合集管理", message: $problem)
        .owlFilePicker(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let source = try ZNDockGroup.read(Data(contentsOf: url, options: .mappedIfSafe))
                guard groups.count + source.count <= 100 else { problem = "最多保留一百组合集。"; return }
                let first = groups.count
                for var group in source {
                    group.id = UUID()
                    group.entries = group.entries.map { entry in
                        guard case .pen(var pen) = entry else { return entry }
                        pen.id = UUID()
                        return .pen(pen.withDrawableWidth)
                    }
                    groups.append(group)
                }
                index = first
            } catch { problem = "无法读取合集，请选择有效的合集文件。" }
        }
        .fileExporter(isPresented: $exporting, document: file, contentType: .json, defaultFilename: "常用合集") {
            if case .failure = $0 { problem = "未能导出合集，请检查存储位置。" }
        }
    }

    private func nameGroup(new: Bool) {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else { problem = "请输入一至八十个字的名称。"; return }
        if new {
            groups.append(ZNDockGroup(name: name, entries: []))
            index = groups.count - 1
        } else { groups[index].name = name }
    }

    private func add(_ entry: ZNDockEntry) {
        guard groups[index].entries.count < 200 else { problem = "这组已满，请新建合集。"; return }
        groups[index].entries.append(entry)
    }

    private var addMenu: some View {
        Menu("添加到此合集") {
            if let pen = Toolbox.shared.penToSave?.pen {
                Button("当前画笔") { var copy = pen; copy.id = UUID(); add(.pen(copy)) }
            }
            Menu("钢笔盒") {
                ForEach(PenCollections.shared.collections) { collection in
                    Button(collection.name) { for pen in collection.pens { add(.pen(pen)) } }
                }
            }
            Button("当前文本样式") {
                let style = session.selectedItem?.text.map { ZNTextStyle.capture($0) } ?? ZNTextStyle.current
                add(.text("样式 \(groups[index].entries.count + 1)", style))
            }
            Menu("几何形状") {
                ForEach(ShapeKind.allCases) { kind in Button(kind.title) { add(.shape(kind.rawValue)) } }
            }
            Menu("符号") {
                ForEach(OwlSymbolLibrary.glyphs, id: \.glyph) { item in Button(item.glyph) { add(.glyph(item.glyph)) } }
                ForEach(OwlSymbolLibrary.saved()) { symbol in Button(symbol.name) { add(.symbol(symbol.id, symbol.name)) } }
                ForEach(packs) { pack in Button(pack.name) { add(.symbol(pack.id, pack.name)) } }
            }
            Menu("选区操作") {
                ForEach(OwlFavorite.allCases) { action in Button(action.title) { add(.action(action.rawValue)) } }
            }
        }
    }
}
