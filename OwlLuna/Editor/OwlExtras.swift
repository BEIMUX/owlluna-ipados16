import SwiftUI

// MARK: - Pen collections （笔集合）

/// A saved set of pens. The main tray keeps Cynthia's everyday pens;
/// opening a collection shows a second, independently draggable tray.
struct PenCollection: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var pens: [ToolPreset]
}

@MainActor
final class PenCollections: ObservableObject {
    static let shared = PenCollections()
    @Published private(set) var collections: [PenCollection] = []
    @Published var openID: UUID?

    private let key = "owlPenCollections"
    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([PenCollection].self, from: data) {
            collections = saved
        }
    }

    var open: PenCollection? { collections.first { $0.id == openID } }

    func saveCurrent(named name: String) {
        let pens = Toolbox.shared.shelf.usable
        guard !pens.isEmpty else { return }
        collections.append(PenCollection(name: name.isEmpty ? "集合 \(collections.count + 1)" : name, pens: pens))
        persist()
    }

    func delete(_ collection: PenCollection) {
        collections.removeAll { $0.id == collection.id }
        if openID == collection.id { openID = nil }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(collections) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

struct PenCollectionsPanel: View {
    @ObservedObject private var store = PenCollections.shared
    @State private var newName = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("我的笔集合") {
                    if store.collections.isEmpty {
                        Text("还没有集合。把常用笔调好后，在下面保存成一个集合。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.collections) { collection in
                        Button {
                            store.openID = collection.id
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(collection.name).foregroundStyle(.primary)
                                    Text("\(collection.pens.count) 支笔").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if store.openID == collection.id {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { store.delete(collection) } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                    if store.openID != nil {
                        Button("关闭集合笔栏") { store.openID = nil; dismiss() }
                    }
                }
                Section("保存当前笔栏为集合") {
                    TextField("集合名称", text: $newName)
                    Button("保存") {
                        store.saveCurrent(named: newName.trimmingCharacters(in: .whitespaces))
                        newName = ""
                    }
                }
            }
            .navigationTitle("笔集合")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

/// The second tray showing an open collection's pens.
struct PenCollectionTray: View {
    let collection: PenCollection
    @ObservedObject private var toolbox = Toolbox.shared
    @ObservedObject private var store = PenCollections.shared

    var body: some View {
        HStack(spacing: 0) {
            Text(collection.name)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.leading, 10)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(collection.pens) { pen in
                        Button { toolbox.takeExternal(pen) } label: {
                            ToolSwatch(preset: pen, inUse: toolbox.choice == .pen(pen.id),
                                       onDark: false, turned: false)
                        }
                        .buttonStyle(.plain)
                        .frame(width: ToolTray.slot, height: ToolTray.button)
                    }
                }
            }
            Button { store.openID = nil } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .frame(width: 36, height: ToolTray.button)
        }
        .padding(.horizontal, 4)
        .frame(height: ToolTray.height)
        .frame(maxWidth: 560)
        .board(in: RoundedRectangle.bar)
    }
}

// MARK: - Layers （图层）

struct OwlLayer: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var visible = true
}

enum OwlLayers {
    private static func key(_ notebook: UUID) -> String { "owlLayers.\(notebook.uuidString)" }

    static func layers(notebook: UUID) -> [OwlLayer] {
        guard let data = UserDefaults.standard.data(forKey: key(notebook)),
              let saved = try? JSONDecoder().decode([OwlLayer].self, from: data), !saved.isEmpty
        else { return [OwlLayer(name: "图层 1")] }
        return saved
    }

    static func save(_ layers: [OwlLayer], notebook: UUID) {
        if let data = try? JSONEncoder().encode(layers) {
            UserDefaults.standard.set(data, forKey: key(notebook))
        }
        let hidden = layers.filter { !$0.visible }.map { $0.id.uuidString }
        var all = Set(UserDefaults.standard.stringArray(forKey: "owlHiddenLayers") ?? [])
        all.subtract(layers.map { $0.id.uuidString })
        all.formUnion(hidden)
        UserDefaults.standard.set(Array(all), forKey: "owlHiddenLayers")
    }

    static func isHidden(_ item: PageItem) -> Bool {
        guard let layer = item.raw["layer"]?.stringValue else { return false }
        return (UserDefaults.standard.stringArray(forKey: "owlHiddenLayers") ?? []).contains(layer)
    }
}

struct OwlLayersPanel: View {
    @ObservedObject var session: EditorSession
    @State private var layers: [OwlLayer] = []
    @State private var newName = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("图层（点眼睛显示/隐藏）") {
                    ForEach(layers) { layer in
                        HStack {
                            Text(layer.name)
                            Spacer()
                            if session.selection != nil {
                                Button("选中内容放此层") {
                                    session.setSelectedLayer(layer.id)
                                }
                                .font(.caption)
                            }
                            Button {
                                toggle(layer)
                            } label: {
                                Image(systemName: layer.visible ? "eye" : "eye.slash")
                                    .foregroundStyle(layer.visible ? Color.accentColor : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .swipeActions {
                            if layers.count > 1 {
                                Button(role: .destructive) { remove(layer) } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                Section("新建图层") {
                    TextField("图层名称", text: $newName)
                    Button("添加") {
                        let name = newName.trimmingCharacters(in: .whitespaces)
                        layers.append(OwlLayer(name: name.isEmpty ? "图层 \(layers.count + 1)" : name))
                        newName = ""
                        persist()
                    }
                }
                if session.selection == nil {
                    Section {
                        Text("先在页面上选中图片、截图或文字，再打开图层，就可以把它放到某个图层。隐藏图层后，它上面的内容不显示。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("图层")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .onAppear { layers = OwlLayers.layers(notebook: session.document.id) }
        }
    }

    private func toggle(_ layer: OwlLayer) {
        guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        layers[index].visible.toggle()
        persist()
        session.canvas?.refreshItemViews()
    }

    private func remove(_ layer: OwlLayer) {
        layers.removeAll { $0.id == layer.id }
        persist()
        session.canvas?.refreshItemViews()
    }

    private func persist() {
        OwlLayers.save(layers, notebook: session.document.id)
    }
}

// MARK: - Recording marker （录音标志）

extension PageLink {
    var owlRecordingLink: Bool {
        if case .web(let url) = destination { return url.host == "owl-recording.invalid" }
        return false
    }

    var owlRecordingID: UUID? {
        guard owlRecordingLink, case .web(let url) = destination else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    static func owlRecording(id: UUID, label: String) -> PageLink {
        PageLink(.web(URL(string: "https://owl-recording.invalid/\(id.uuidString)")!), label: label)
    }
}

/// Floating playback bar for a recording marker: play/pause, progress
/// slider to drag, close.
struct RecordingPlaybackBar: View {
    @ObservedObject var recorder: NotebookRecorder
    @State private var scrubbing: Double?

    var body: some View {
        if let id = recorder.playingID,
           let recording = recorder.recordings.first(where: { $0.id == id }) {
            HStack(spacing: 12) {
                Button {
                    if recorder.isPaused { recorder.resume() } else { recorder.pause() }
                } label: {
                    Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill")
                        .font(.title3)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(recording.name).font(.caption.weight(.semibold)).lineLimit(1)
                    Slider(value: Binding(
                        get: { scrubbing ?? recorder.currentTime },
                        set: { scrubbing = $0 }),
                        in: 0...max(recording.duration, 1)) { editing in
                        if !editing, let scrubbing {
                            recorder.seek(to: scrubbing)
                            self.scrubbing = nil
                        }
                    }
                }
                Text("\(clock(scrubbing ?? recorder.currentTime)) / \(clock(recording.duration))")
                    .font(.caption.monospacedDigit())
                Button { recorder.stopPlayback() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(maxWidth: 520)
            .board(in: RoundedRectangle.bar)
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
