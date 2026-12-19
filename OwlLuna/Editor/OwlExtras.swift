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
    @ObservedObject private var toolbox = Toolbox.shared
    @State private var index = 0
    @State private var managing = false
    @Environment(\.dismiss) private var dismiss

    private var current: PenCollection? {
        guard !store.collections.isEmpty else { return nil }
        return store.collections[min(index, store.collections.count - 1)]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Text(current?.name ?? "笔集合").font(.headline)
                Spacer()
                Button("下一组") {
                    if !store.collections.isEmpty {
                        index = (index + 1) % store.collections.count
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            if let current {
                Text("SAVED STYLES - \(current.name)")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                List {
                    ForEach(current.pens) { pen in
                        Button { toolbox.takeExternal(pen) } label: {
                            HStack(spacing: 12) {
                                WavePreview(pen: pen).frame(width: 64, height: 24)
                                Text(String(format: "%.1f 铅%@",
                                            pen.width,
                                            pen.opacity < 0.99 ? String(format: ", Op %.2f", pen.opacity) : ""))
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Image(systemName: "info.circle").foregroundStyle(.tint)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if managing {
                        Button(role: .destructive) { store.delete(current) } label: {
                            Label("删除这个集合", systemImage: "trash")
                        }
                    }
                }
                .listStyle(.plain)
            } else {
                Text("还没有集合。把常用笔调好后点下面 + 保存。")
                    .foregroundStyle(.secondary).padding()
                Spacer()
            }
            Divider()
            HStack {
                Button("集合") {
                    if let current { store.openID = current.id }
                    dismiss()
                }
                Spacer()
                Button { store.saveCurrent(named: "") } label: {
                    Image(systemName: "plus").font(.title3)
                }
                Spacer()
                Button("管理") { managing.toggle() }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 380, height: 520)
    }
}

/// The wavy line preview of a saved pen.
struct WavePreview: View {
    let pen: ToolPreset
    var body: some View {
        Canvas { context, size in
            var path = Path()
            let mid = size.height / 2
            path.move(to: CGPoint(x: 2, y: mid))
            for x in stride(from: 2.0, through: Double(size.width - 2), by: 2.0) {
                let y = mid + sin(x / 9) * Double(size.height) * 0.28
                path.addLine(to: CGPoint(x: x, y: y))
            }
            context.stroke(path, with: .color(Color(uiColor: pen.uiColor)),
                           style: StrokeStyle(lineWidth: max(1.5, min(pen.width, 8)), lineCap: .round))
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
    @State private var search = ""
    @State private var managing = false
    @State private var backgroundOpacity = 1.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("完成") { dismiss() }
                Spacer()
                Text("Master layers").foregroundStyle(.tint)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            HStack(spacing: 18) {
                Button {
                    layers.append(OwlLayer(name: "\(layers.count + 1)"))
                    persist()
                } label: { Image(systemName: "plus").font(.title3) }
                Image(systemName: "line.3.horizontal").foregroundStyle(.tint)
                Spacer()
                Button("管理") { managing.toggle() }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索", text: $search)
            }
            .padding(8)
            .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12).padding(.vertical, 8)
            Text("页面图层").font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 6)
            List {
                ForEach(layers.filter { search.isEmpty || $0.name.contains(search) }) { layer in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(layer.name)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor, lineWidth: 0.7))
                            Spacer()
                            if session.selection != nil {
                                Button("放此层") { session.setSelectedLayer(layer.id) }
                                    .font(.caption)
                            }
                            Text("当前").foregroundStyle(.tint)
                            Image(systemName: "checkmark.circle").foregroundStyle(.tint)
                        }
                        HStack {
                            Text("显示").foregroundStyle(.tint)
                            Button { toggle(layer) } label: {
                                Image(systemName: layer.visible ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(.tint)
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            Image(systemName: layer.visible ? "eye" : "eye.slash").foregroundStyle(.secondary)
                            Image(systemName: "lock.open").foregroundStyle(.secondary)
                        }
                        Slider(value: .constant(layer.visible ? 1.0 : 0.0), in: 0...1)
                            .disabled(true)
                        if managing, layers.count > 1 {
                            Button(role: .destructive) { remove(layer) } label: {
                                Label("删除图层", systemImage: "trash")
                            }
                            .font(.caption)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .listStyle(.plain)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("背景").font(.caption).foregroundStyle(.secondary)
                Text("背景不透明度").foregroundStyle(.tint)
                Slider(value: $backgroundOpacity, in: 0...1)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            HStack {
                Spacer()
                Button("Pin") {}.foregroundStyle(.tint)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(width: 400, height: 640)
        .onAppear { layers = OwlLayers.layers(notebook: session.document.id) }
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

// MARK: - ZoomNotes-style tool strip & page rail

/// The third row under the tabs, the way ZoomNotes lays it out: tools on
/// the left in small circles, layers and saved pens in the middle, colour
/// swatches on the right. Thin blue line icons on a light bar.
struct ZoomToolStrip: View {
    @ObservedObject var session: EditorSession
    var use: (ToolExtra) -> Void
    var layers: () -> Void
    @ObservedObject private var toolbox = Toolbox.shared
    @State private var showingCollections = false
    @State private var showingPenSettings = false

    private let blue = Color(red: 0.25, green: 0.5, blue: 0.95)
    private let swatches: [UInt32] = [
        0x000000FF, 0x1D3557FF, 0x6C8EBFFF, 0xFFFFFFFF, 0xB91C1CFF,
        0xE5989BFF, 0x84A98CFF, 0x22D3EEFF, 0xF59E0BFF, 0x7C3AEDFF
    ]

    var body: some View {
        HStack(spacing: 2) {
            tool("pencil.tip", active: isPen) {
                // ZoomNotes logic: press the current tool again for its
                // settings; otherwise take the tool up.
                if isPen { showingPenSettings = true }
                else if let pen = toolbox.shelf.usable.first { toolbox.take(.pen(pen.id)) }
            }
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                showingPenSettings = true
            })
            .popover(isPresented: $showingPenSettings) { PenSettingsPopover() }
            tool("textformat", active: false) { use(.text) }
            tool("eraser", active: toolbox.choice == .eraser) { toolbox.take(.eraser) }
            tool("lasso", active: toolbox.choice == .lasso) { toolbox.take(.lasso) }
            tool("square.on.circle", active: toolbox.shape != nil) { use(.shapes) }
            tool("photo", active: false) { use(.picture) }
            tool("face.smiling", active: false) { use(.sticker) }
            tool("ruler", active: toolbox.isRulerActive) { use(.ruler) }
            tool("plus.magnifyingglass", active: session.isZoomWindowOpen) { use(.zoomWindow) }
            Spacer(minLength: 8)
            tool("square.3.layers.3d", active: false) { layers() }
            tool("square.stack.3d.up", active: PenCollections.shared.openID != nil) {
                showingCollections = true
            }
            ForEach(swatches, id: \.self) { swatch in
                Button { setColor(swatch) } label: {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(uiColor: ToolPreset.uiColor(swatch)))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.18), lineWidth: 0.5))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .frame(width: 30, height: 34)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 38)
        .background(Color(red: 0.93, green: 0.93, blue: 0.92))
        .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.12)).frame(height: 0.5) }
        .popover(isPresented: $showingCollections) { PenCollectionsPanel().frame(width: 340, height: 440) }
    }

    private var isPen: Bool {
        if case .pen = toolbox.choice { return true }
        return false
    }

    private func setColor(_ swatch: UInt32) {
        guard let pen = toolbox.pen else { return }
        toolbox.changePen(pen.id) { $0.setTint(swatch) }
    }

    private func tool(_ symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .light))
                .foregroundStyle(active ? Color.white : blue)
                .frame(width: 32, height: 32)
                .background(active ? blue : Color.clear, in: Circle())
                .overlay(Circle().stroke(blue.opacity(active ? 0 : 0.55), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .frame(width: 36, height: 38)
    }
}

/// The slim page rail down the left edge: previous/next page, page count,
/// add page — like ZoomNotes' side strip.
struct ZoomPageRail: View {
    @ObservedObject var session: EditorSession

    var body: some View {
        VStack(spacing: 2) {
            railButton("doc.badge.arrow.up") {
                session.go(to: max(session.currentPage - 1, 0))
            }
            Text("\(session.currentPage + 1)/\(session.document.pages.count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Color(red: 0.25, green: 0.5, blue: 0.95))
            railButton("doc.badge.plus") { session.addPage(after: session.currentPage) }
            railButton("doc.badge.arrow.down") {
                session.go(to: min(session.currentPage + 1, session.document.pages.count - 1))
            }
        }
        .padding(.vertical, 6).padding(.horizontal, 3)
        .background(Color.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(red: 0.25, green: 0.5, blue: 0.95).opacity(0.5), lineWidth: 0.5))
    }

    private func railButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(Color(red: 0.25, green: 0.5, blue: 0.95))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
    }
}

/// ZoomNotes-style side settings for the current pen: shown by pressing
/// the pen button again or long-pressing it. Pen types, thickness slider
/// over a preview, opacity, save current pen.
struct PenSettingsPopover: View {
    @ObservedObject private var toolbox = Toolbox.shared
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("笔设置").font(.headline)
            if let pen = toolbox.pen {
                HStack(spacing: 8) {
                    ForEach(toolbox.shelf.usable) { preset in
                        Button { toolbox.take(.pen(preset.id)) } label: {
                            ToolSwatch(preset: preset, inUse: preset.id == pen.id,
                                       onDark: false, turned: false)
                        }
                        .buttonStyle(.plain)
                    }
                }
                // Preview line, thickness follows the slider.
                Capsule()
                    .fill(Color(uiColor: pen.uiColor))
                    .frame(height: max(1, min(pen.width, 24)))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                HStack {
                    Text("粗细").font(.caption)
                    Slider(value: Binding(
                        get: { pen.width },
                        set: { value in toolbox.changePen(pen.id) { $0.width = value } }),
                        in: 0.25...30)
                    Text(String(format: "%.1f", pen.width)).font(.caption.monospacedDigit())
                }
                HStack {
                    Text("不透明").font(.caption)
                    Slider(value: Binding(
                        get: { pen.opacity },
                        set: { value in toolbox.changePen(pen.id) { $0.opacity = value } }),
                        in: ToolPreset.leastOpacity...1)
                    Text(pen.opacityName).font(.caption.monospacedDigit())
                }
                Button(saved ? "已保存到笔集合" : "保存当前笔") {
                    PenCollections.shared.saveCurrent(named: "")
                    saved = true
                }
                .disabled(saved)
            } else {
                Text("先选一支笔").foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}
