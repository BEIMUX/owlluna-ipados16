import SwiftUI
import MapKit
import CoreLocation

// MARK: - B04 用户只读

/// A notebook the reader set read-only themselves (B04), apart from the
/// access lock （谁能打开） and the newer-version read-only （文件保护）.
/// Kept in defaults for instant checks everywhere and mirrored into the
/// manifest's library extra by the property page, so it travels with the
/// notebook. While on: batch move/rename/tag skip it with a stated
/// reason, and the editor refuses new content with the reason shown
/// instead of a silent guard.
enum OwlUserReadOnly {
    private static let key = "owlUserReadOnlyIDs"
    static let manifestKey = "owlUserReadOnly"

    static var ids: Set<UUID> {
        Set((UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)))
    }

    static func isOn(_ id: UUID) -> Bool { ids.contains(id) }

    static func set(_ on: Bool, for id: UUID) {
        var ids = ids
        if on { ids.insert(id) } else { ids.remove(id) }
        UserDefaults.standard.set(ids.map(\.uuidString), forKey: key)
        NotificationCenter.default.post(name: .owlUserReadOnlyDidChange, object: id)
    }

    /// Why an action was refused, in words the reader can act on.
    static func reason(title: String) -> String {
        "「\(title)」已设为只读，所以没有改动它。在文档属性里关掉只读后可再试。"
    }
}

extension Notification.Name {
    static let owlUserReadOnlyDidChange = Notification.Name("owlluna.userReadOnly.changed")
}

// MARK: - B04 地理位置 / B01 地图视图

/// Where a notebook belongs on the map (B04). Set by tapping the map in
/// the property page; cleared there too, after which the map no longer
/// shows it. Sharing/export never carries it: it lives only here.
struct OwlGeoPlace: Codable, Equatable, Identifiable {
    var notebookID: UUID
    var latitude: Double
    var longitude: Double
    var name: String
    var id: UUID { notebookID }
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

enum OwlGeoStore {
    private static let key = "owlGeoPlaces.v1"

    static var all: [OwlGeoPlace] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([OwlGeoPlace].self, from: data)) ?? []
    }

    static func place(for id: UUID) -> OwlGeoPlace? { all.first { $0.notebookID == id } }

    static func set(_ place: OwlGeoPlace?) {
        var places = all
        if let place {
            places.removeAll { $0.notebookID == place.notebookID }
            places.append(place)
        }
        if let data = try? JSONEncoder().encode(places) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func clear(_ id: UUID) {
        let places = all.filter { $0.notebookID != id }
        if let data = try? JSONEncoder().encode(places) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// The library as a map (B01): every notebook with a place stands at it;
/// tapping a pin opens the notebook. Notebooks without a place are
/// counted, not hidden silently.
struct OwlLibraryMapView: View {
    let records: [NotebookRecord]
    let open: (NotebookRecord) -> Void
    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 30.66, longitude: 104.06),
        span: MKCoordinateSpan(latitudeDelta: 2.5, longitudeDelta: 2.5))

    var body: some View {
        let placed = OwlGeoStore.all.compactMap { place -> (OwlGeoPlace, NotebookRecord)? in
            guard let record = records.first(where: { $0.id == place.notebookID }),
                  !record.isTrashed, !record.isLocked else { return nil }
            return (place, record)
        }
        VStack(spacing: 0) {
            Map(coordinateRegion: $region, annotationItems: placed.map(\.0)) { place in
                MapAnnotation(coordinate: place.coordinate) {
                    Button {
                        if let record = records.first(where: { $0.id == place.notebookID }) { open(record) }
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "book.closed.fill")
                                .font(.title3)
                                .foregroundStyle(Color.accentColor)
                                .padding(6)
                                .background(Color.board, in: Circle())
                                .overlay { Circle().strokeBorder(Color.hairline) }
                            Text(place.name.isEmpty
                                 ? (records.first { $0.id == place.notebookID }?.title ?? "")
                                 : place.name)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.ink)
                                .lineLimit(1)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.board.opacity(0.9), in: Capsule())
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(place.name))
                }
            }
            Text(placed.isEmpty
                 ? "还没有本子设了地理位置。在文档属性里点地图即可给本子定位，之后它会出现在这里。"
                 : "地图上 \(placed.count) 本；其余 \(max(records.count - placed.count, 0)) 本未设位置。锁定本不在地图上显示。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.x3)
                .background(Color.paper)
        }
        .onAppear {
            if let first = placed.first?.0 {
                region.center = first.coordinate
                region.span = MKCoordinateSpan(latitudeDelta: 0.6, longitudeDelta: 0.6)
            }
        }
        .accessibilityIdentifier("library.map")
    }
}

/// Tap-to-place map for the property page. A tap drops the pin; the
/// caller reads the coordinate back through the binding.
struct OwlMapPickerView: UIViewRepresentable {
    @Binding var coordinate: CLLocationCoordinate2D?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.tapped(_:)))
        map.addGestureRecognizer(tap)
        context.coordinator.map = map
        if let coordinate {
            map.setRegion(MKCoordinateRegion(center: coordinate,
                                             span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)),
                          animated: false)
        }
        context.coordinator.refreshPin()
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.refreshPin()
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: OwlMapPickerView
        weak var map: MKMapView?
        init(_ parent: OwlMapPickerView) { self.parent = parent }

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let map else { return }
            parent.coordinate = map.convert(gesture.location(in: map), toCoordinateFrom: map)
            refreshPin()
        }

        func refreshPin() {
            guard let map else { return }
            map.removeAnnotations(map.annotations)
            if let coordinate = parent.coordinate {
                let pin = MKPointAnnotation()
                pin.coordinate = coordinate
                map.addAnnotation(pin)
            }
        }
    }
}

// MARK: - B01 批量逐项报告

/// The result of a batch action, item by item (B01): how many succeeded,
/// which were kept back and why. Failed items stay ticked in the shelf
/// so the reader can fix the cause and retry just those.
struct OwlBatchReport: Identifiable {
    struct Line: Identifiable {
        var id: UUID
        var title: String
        var ok: Bool
        var reason: String?
        /// The copy a duplicate made, so the batch can be undone (B01).
        var copyID: UUID?
    }
    let id = UUID()
    var action: String
    var lines: [Line]
    var succeeded: Int { lines.filter(\.ok).count }
    var failed: [Line] { lines.filter { !$0.ok } }
    var summary: String {
        failed.isEmpty
            ? "\(action)：\(succeeded) 本成功。"
            : "\(action)：\(succeeded) 本成功，\(failed.count) 本保留（仍勾选）。"
    }
}

struct OwlBatchReportView: View {
    let report: OwlBatchReport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(report.summary).font(.headline).foregroundStyle(Color.ink)
                }
                ForEach(report.lines) { line in
                    HStack(alignment: .top, spacing: Space.x2) {
                        Image(systemName: line.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(line.ok ? Color.accentColor : Color.tomato)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.title).foregroundStyle(Color.ink)
                            if let reason = line.reason {
                                Text(reason).font(.footnote).foregroundStyle(Color.textSecondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("批量结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
        .accessibilityIdentifier("library.batchReport")
    }
}

/// Package size on disk, for 大小排序 and the property page. Cached per
/// notebook until its modified date moves.
enum OwlNotebookSize {
    private static var cache: [UUID: (Date, Int64)] = [:]

    static func bytes(of record: NotebookRecord, root: StorageRoot) -> Int64 {
        if let hit = cache[record.id], hit.0 == record.modifiedAt { return hit.1 }
        let url = root.package(record.id)
        var total: Int64 = 0
        if let walker = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
            for case let file as URL in walker {
                if let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                   values.isRegularFile == true {
                    total += Int64(values.fileSize ?? 0)
                }
            }
        }
        cache[record.id] = (record.modifiedAt, total)
        return total
    }

    static func name(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// How many links elsewhere in the library point at a notebook (B01
/// 永久删除列链接数）: counted from the manifests on disk, by notebook
/// ID, so renaming or moving never changes the count (B04).
enum OwlIncomingLinks {
    static func count(to target: UUID, among records: [NotebookRecord], root: StorageRoot) -> Int {
        var total = 0
        for record in records where record.id != target {
            let url = root.package(record.id).appending(path: NotebookPackage.manifestFile)
            guard let data = try? Data(contentsOf: url),
                  let manifest = try? ManifestCodec.decode(data, fallbackID: record.id).manifest else { continue }
            for page in manifest.pages {
                for item in page.items {
                    if case .link(let link) = item.content,
                       case .notebook(let notebook, _, _) = link.destination, notebook == target {
                        total += 1
                    }
                    if let attached = item.attachedLink,
                       case .notebook(let notebook, _, _) = attached.destination, notebook == target {
                        total += 1
                    }
                }
            }
        }
        return total
    }
}

// MARK: - B02 笔记本模板（保存与冻结）

/// A saved notebook template (B02): sample paper defaults, cover, layer
/// set and date rule, frozen at a version. Creating from it copies the
/// frozen values into the new notebook; editing the template afterwards
/// never reaches back into notebooks already made from it.
struct OwlNotebookTemplate: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var version = 1
    var templateRaw: String
    var paperColorRaw: String
    var pageSizeRaw: String
    var coverStyleRaw: String
    var clothRaw: String
    var inksRaw: [String]
    var layerNames: [String]
    var layerMaster: [Bool]
    /// "none" / "journal" （手账日期规则） / "datedTitle"
    var dateRule: String
    var createdAt = Date.now

    var defaults: PageDefaults {
        PageDefaults(template: PaperTemplate(rawValue: templateRaw) ?? .narrowRuled,
                     paperColor: PaperColor(rawValue: paperColorRaw) ?? .white,
                     pageSize: PageSize(rawValue: pageSizeRaw) ?? .a4)
    }
}

@MainActor
enum OwlNotebookTemplates {
    private static let key = "owlNotebookTemplates.v1"
    static let lastUsedKey = "owlLastNotebookTemplateID"

    static var all: [OwlNotebookTemplate] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([OwlNotebookTemplate].self, from: data)) ?? []
    }

    private static func save(_ templates: [OwlNotebookTemplate]) {
        if let data = try? JSONEncoder().encode(templates) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    @discardableResult
    static func saveFrom(document: NotebookDocument, name: String) -> OwlNotebookTemplate {
        let manifest = document.manifest
        let layers = OwlLayers.layers(notebook: document.id)
        let template = OwlNotebookTemplate(
            name: name,
            templateRaw: manifest.defaults.templateRaw,
            paperColorRaw: manifest.defaults.paperColorRaw,
            pageSizeRaw: manifest.defaults.pageSizeRaw,
            coverStyleRaw: manifest.cover.styleRaw,
            clothRaw: manifest.cover.clothRaw,
            inksRaw: manifest.cover.inksRaw,
            layerNames: layers.map(\.name),
            layerMaster: layers.map(\.isMaster),
            dateRule: manifest.library.isJournal ? "journal" : "none")
        save(all + [template])
        return template
    }

    /// Editing a template bumps its version; notebooks made from earlier
    /// versions keep the values they were frozen with.
    static func rename(_ id: UUID, to name: String) {
        var templates = all
        guard let index = templates.firstIndex(where: { $0.id == id }) else { return }
        templates[index].name = name
        templates[index].version += 1
        save(templates)
    }

    static func remove(_ id: UUID) { save(all.filter { $0.id != id }) }

    static var lastUsed: OwlNotebookTemplate? {
        guard let raw = UserDefaults.standard.string(forKey: lastUsedKey),
              let id = UUID(uuidString: raw) else { return nil }
        return all.first { $0.id == id }
    }

    /// Creates a notebook from the frozen template: defaults and cover
    /// copied, layers recreated under fresh IDs, the template's name and
    /// version stamped into the manifest so its origin stays known.
    static func create(from template: OwlNotebookTemplate, title: String,
                       folder: FolderRecord?, in store: LibraryStore) async throws -> UUID {
        let id = UUID()
        let cover = CoverSpec(styleRaw: template.coverStyleRaw, clothRaw: template.clothRaw,
                              inksRaw: template.inksRaw, seed: UInt32(truncatingIfNeeded: id.hashValue))
        let made = try await store.createNotebook(id: id, title: title, cover: cover,
                                                  defaults: template.defaults, folder: folder)
        let layers = zip(template.layerNames, template.layerMaster).map {
            OwlLayer(name: $0.0, isMaster: $0.1)
        }
        if !layers.isEmpty { OwlLayers.save(layers, notebook: made) }
        store.update(made) { manifest in
            manifest.extra["owlTemplateName"] = .string(template.name)
            manifest.extra["owlTemplateVersion"] = .number(Double(template.version))
            if template.dateRule == "journal" { manifest.library.isJournal = true }
        }
        UserDefaults.standard.set(template.id.uuidString, forKey: lastUsedKey)
        return made
    }
}

// MARK: - B04 文档属性页

/// The document property page (B04): name, tags, cover, default page,
/// dates, size, read-only, lock, sharing state and place in one place —
/// reached from the title. 只读 / 访问锁 / 文件保护 are three different
/// switches and say so; a locked notebook's preview stays covered and
/// search returns only its title (existing behaviour, stated here).
struct OwlDocumentPropertiesView: View {
    @ObservedObject var document: NotebookDocument
    @ObservedObject var session: EditorSession
    @EnvironmentObject private var store: LibraryStore
    @LegacyOptionalObject(\.legacyAppModel) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var readOnly = false
    @State private var placeName = ""
    @State private var coordinate: CLLocationCoordinate2D?
    @State private var templateName = ""
    @State private var notice: String?

    private var manifest: NotebookManifest { document.manifest }

    private func changeReadOnly(_ on: Bool) {
        guard !document.fileReadOnly else { return }
        if on && document.recorder?.isRecording == true {
            notice = "请先完成录音，再打开只读。"
            return
        }
        readOnly = on
        OwlUserReadOnly.set(on, for: document.id)
        document.updateLibraryState { state in
            state.extra[OwlUserReadOnly.manifestKey] = on ? .bool(true) : nil
        }
        notice = on ? "已设为只读。暂停撤销与重做，关闭只读后可以继续。" : "只读已关，可以正常编辑。"
    }

    private var shareStateText: String {
        guard let sync = app?.sync else { return "未共享（本机文档）" }
        if sync.isShareRevoked(document.id) { return "共享已收回（本地保留）" }
        return sync.shareKind(for: document.id)?.title ?? "未共享（本机文档）"
    }

    var body: some View {
        NavigationStack {
            Form {
                OwlDocumentSourceSection(document: document)
                Section("文档") {
                    LabeledContent("名称", value: document.title)
                    LabeledContent("页数", value: "\(document.pages.count)")
                    LabeledContent("默认页", value: "第 \(manifest.library.currentPage + 1) 页")
                    LabeledContent("创建", value: manifest.createdAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("修改", value: manifest.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                    if let record = store.record(document.id) {
                        LabeledContent("体积", value: OwlNotebookSize.name(OwlNotebookSize.bytes(of: record, root: store.root)))
                    }
                    LabeledContent("标签", value: manifest.library.tags.isEmpty ? "无" : manifest.library.tags.joined(separator: "、"))
                    LabeledContent("目录", value: folderName)
                    if let name = manifest.extra["owlTemplateName"]?.stringValue {
                        LabeledContent("来自模板", value: "\(name) v\(Int(manifest.extra["owlTemplateVersion"]?.doubleValue ?? 1))（已冻结）")
                    }
                }
                Section("结构概览") {
                    LabeledContent("子页面", value: "\(document.pages.filter { $0.owlParentID != nil }.count) 页")
                    LabeledContent("书签", value: "\(document.pages.filter { $0.bookmark != nil }.count) 个")
                    LabeledContent("图层", value: manifest.extra["owlLayers"] == nil ? "默认图层" : "已自定义图层")
                    LabeledContent("日程", value: "在页面管理的日程入口查看")
                }
                Section {
                    Toggle("只读", isOn: Binding(get: { readOnly }, set: changeReadOnly))
                        .disabled(document.fileReadOnly)
                        .accessibilityIdentifier("properties.readOnly")
                    if document.recorder?.isRecording == true {
                        Text("请先完成录音，再打开只读。").font(.footnote).foregroundStyle(Color.textSecondary)
                    }
                    Text(readOnly
                         ? "只读中：拖入图片、改名、批量移动都会被拒绝并说明原因，修订号不变。关掉即可恢复编辑。"
                         : "只读只挡修改，不挡打开和阅读；它和访问锁（打开要验证）、新版文件保护（旧版不能改）是三回事。")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                    LabeledContent("访问锁", value: manifest.library.isLocked ? "已锁（后台预览遮正文，搜索只返标题）" : "未锁")
                    LabeledContent("文件保护", value: document.fileReadOnly ? "新版文件，本版只读" : "正常")
                    LabeledContent("共享状态", value: shareStateText)
                    if let sync = app?.sync {
                        LabeledContent("同步状态", value: sync.itemStatus(document.id).state.title)
                    }
                } header: {
                    Text("权限")
                }
                Section {
                    OwlMapPickerView(coordinate: $coordinate)
                        .frame(height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    TextField("地点名（可选）", text: $placeName)
                    HStack {
                        Button("保存位置") { savePlace() }
                            .disabled(coordinate == nil)
                        Spacer()
                        Button("清空位置", role: .destructive) {
                            OwlGeoStore.clear(document.id)
                            coordinate = nil
                            placeName = ""
                            notice = "位置已清空，地图上不再显示这本。"
                        }
                        .disabled(OwlGeoStore.place(for: document.id) == nil && coordinate == nil)
                    }
                    Text("点地图落针。位置只存在本机，分享和导出不带位置。")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                } header: {
                    Text("地理位置")
                }
                Section {
                    HStack {
                        TextField("模板名", text: $templateName)
                        Button("存为模板") {
                            let name = templateName.trimmingCharacters(in: .whitespaces)
                            guard !name.isEmpty else { return }
                            _ = OwlNotebookTemplates.saveFrom(document: document, name: name)
                            templateName = ""
                            notice = "已存为笔记本模板「\(name)」（含样纸、默认层、封面与日期规则，建本时冻结版本）。"
                        }
                        .disabled(templateName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: {
                    Text("笔记本模板")
                }
                if let notice {
                    Section { Text(notice).font(.footnote).foregroundStyle(Color.ink) }
                }
            }
            .navigationTitle("文档属性")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
            .onAppear {
                readOnly = OwlUserReadOnly.isOn(document.id)
                if let place = OwlGeoStore.place(for: document.id) {
                    coordinate = place.coordinate
                    placeName = place.name
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .owlUserReadOnlyDidChange)) { _ in
                readOnly = OwlUserReadOnly.isOn(document.id)
            }
        }
        .accessibilityIdentifier("properties.page")
    }

    private var folderName: String {
        guard let folderID = manifest.library.folderID else { return "根目录" }
        return store.folderTree().path(of: folderID)
    }

    private func savePlace() {
        guard let coordinate else { return }
        OwlGeoStore.set(OwlGeoPlace(notebookID: document.id,
                                    latitude: coordinate.latitude,
                                    longitude: coordinate.longitude,
                                    name: placeName.trimmingCharacters(in: .whitespaces)))
        notice = "位置已保存，库的地图视图里能看到这本。"
    }
}
