import SwiftUI
import UIKit

private struct OwlSymbolPreview: View {
    let pack: OwlSymbolPack
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let data = pack.thumbnailPNG, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 124).background(Color.paper)
            }
            Text("\(pack.objectCount) 个对象\(pack.hasInk ? "和笔迹" : "") · \(pack.assets.count) 个资源文件")
            ForEach(Array(Set(pack.externalLinks)).sorted(), id: \.self) { url in
                Text(verbatim: url).textSelection(.enabled)
            }
            if pack.hasLocalVideo {
                Text("只保留引用时，原笔记内可使用原视频，其他笔记显示封面。")
            }
            Text("录音、时间卡和页面链接只在原笔记内有效。")
        }
        .font(.footnote).foregroundStyle(Color.textSecondary)
        .padding(Space.x2).background(Color.well, in: RoundedRectangle.plate)
    }
}

/// What is shown in the preview is the immutable snapshot that gets saved.
struct OwlSymbolSaveView: View {
    @ObservedObject var session: EditorSession
    let didSave: () -> Void
    @State private var name = ""
    @State private var setID: UUID?
    @State private var draft: OwlSymbolPack?
    @State private var includeMovie = false
    @State private var saving = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            if let draft {
                OwlSymbolPreview(pack: draft)
                if draft.hasLocalVideo {
                    Toggle("复制视频到符号库（符号上限 32 MB）", isOn: $includeMovie)
                        .font(.footnote)
                }
                OwlSymbolSetPicker(selected: $setID)
                HStack {
                    TextField("符号名称", text: $name).textFieldStyle(.roundedBorder)
                    Button(saving ? "正在保存…" : "存为符号") {
                        saving = true
                        Task { @MainActor in
                            defer { saving = false }
                            do {
                                try await session.owlSaveSymbol(draft, name: name, setID: setID, includeMovie: includeMovie)
                                name = ""
                                problem = nil
                                didSave()
                            } catch { problem = error.localizedDescription }
                        }
                    }
                    .buttonStyle(.owlLuna(.primary, compact: true))
                    .accessibilityIdentifier("editor.symbols.save")
                }
            } else if problem == nil {
                ProgressView("正在预览选区…")
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(Color.ink) }
        }
        .disabled(saving)
        .task {
            do { draft = try await session.owlSymbolDraft() }
            catch { problem = error.localizedDescription }
        }
    }
}

struct OwlSymbolShelf: View {
    @ObservedObject var session: EditorSession
    let search: String
    let sets: [OwlSymbolSets.Set_]
    let refresh: Int
    /// Build 51 4A: Select mode is owned by the panel's bottom bar
    /// (`+ | ≡ | Select`, ZoomNotes 9.5.0 p.82); the shelf renders the
    /// checkmarks and the batch actions for the chosen symbols.
    var selecting: Binding<Bool> = .constant(false)
    @State private var packs: [OwlSymbolPack] = []
    @State private var membership = [String: String]()
    @State private var group: UUID?
    @State private var favoritesOnly = false
    @AppStorage("owlSymbolContinuous") private var continuous = false
    @AppStorage("owlSymbolList") private var singleColumn = false
    @AppStorage("owlSymbolFoldersFirst") private var foldersFirst = true
    @AppStorage("owlSymbolShapeFit") private var fitShapes = false
    @AppStorage("owlSymbolAutoScale") private var autoScale = true
    @AppStorage("owlImageLongSide") private var resolution = 2048
    @AppStorage("owlSymbolResize") private var resize = true
    @State private var preview: UUID?
    @State private var renaming: UUID?
    @State private var draftName = ""
    @State private var removing: OwlSymbolPack?
    @State private var problem: String?
    @State private var busy = false
    @State private var chosen: Set<UUID> = []
    @State private var confirmingBatchDelete = false
    @State private var exportFile: OwlSymbolExportFile?

    private func groupID(_ id: UUID) -> UUID? {
        membership[id.uuidString].flatMap(UUID.init(uuidString:))
    }

    private var folders: some View {
        VStack(alignment: .leading) {
            if let group {
                Button {
                    self.group = sets.first(where: { $0.id == group })?.parentID
                } label: { Label("上一级", systemImage: "arrow.turn.up.left") }
            }
            ForEach(sets) { folder in
                if search.isEmpty ? folder.parentID == group : folder.name.localizedCaseInsensitiveContains(search) {
                    Button { group = folder.id } label: {
                        Label(search.isEmpty ? folder.name : OwlSymbolSets.title(folder.id, in: sets),
                              systemImage: "folder").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                }
            }
        }
    }

    private var options: some View {
        DisclosureGroup("符号选项") {
            Toggle("文件夹排在前面", isOn: $foldersFirst)
            Toggle("列表显示", isOn: $singleColumn)
            Toggle("自动缩放到可见范围", isOn: $autoScale)
            Toggle("放入形状时自动适配", isOn: $fitShapes)
            Toggle("保存符号时缩小大图", isOn: $resize)
            if resize {
                Stepper("图片最长边 \(resolution) 像素", value: $resolution, in: 512...4096, step: 256)
            }
        }.font(.subheadline)
    }

    private var shown: [OwlSymbolPack] {
        packs.filter { pack in
            (!favoritesOnly || pack.favorite == true) &&
            (group == nil || groupID(pack.id) == group) &&
            (search.isEmpty || pack.name.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack {
                Menu {
                    Button("全部符号集") { group = nil }
                    ForEach(sets) { set in Button(OwlSymbolSets.title(set.id, in: sets)) { group = set.id } }
                } label: {
                    Label(sets.first(where: { $0.id == group })?.name ?? "全部符号集", systemImage: "folder")
                        .lineLimit(1)
                }
                Spacer()
                Button { favoritesOnly.toggle() } label: {
                    Image(systemName: favoritesOnly ? "star.fill" : "star").frame(width: 42, height: 42)
                }
                .accessibilityLabel(favoritesOnly ? "显示全部符号" : "只看收藏")
                Toggle("持续放置", isOn: $continuous).fixedSize()
            }
            .font(.subheadline)
            if let problem { OwlEUI.note(problem) }
            options
            if foldersFirst { folders }
            let entries = shown
            if entries.isEmpty {
                OwlEUI.note(packs.isEmpty ? "选中对象或套索笔迹后，可在此保存符号。" : "没有符合条件的符号。")
            } else {
                OwlEUI.note("点按后在纸上选位置，或长按缩略图拖到纸上。删除符号不影响已放置的副本。")
                let sections = Dictionary(grouping: entries) { groupID($0.id) }
                // ZoomNotes Symbols (9.5.0 p.82): two-column preview cards.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.x3), count: singleColumn ? 1 : 2),
                          alignment: .leading, spacing: Space.x3) {
                    ForEach(entries) { pack in
                        row(pack, peers: sections[groupID(pack.id)] ?? [])
                    }
                }
                if selecting.wrappedValue { batchBar(entries) }
            }
            if !foldersFirst { folders }
        }
        .disabled(busy)
        .task(id: refresh) {
            do {
                let result = try await Task.detached { try OwlSymbolPacks.shared.read() }.value
                guard !Task.isCancelled else { return }
                packs = result
                membership = OwlSymbolSets.membership()
                problem = nil
                group = nil
                favoritesOnly = false
            } catch { problem = "读取符号库失败，原文件已保留" }
        }
        .legacyOnChange(of: sets) { _, new in
            membership = OwlSymbolSets.membership()
            if !new.contains(where: { $0.id == group }) { group = nil }
        }
        .notice("符号改名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            OwlField("名称", text: $draftName)
            OwlAction("取消", role: .cancel) {}
            OwlAction("保存") {
                if let renaming { update(renaming, .rename(draftName)) }
            }.disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .notice("从符号库删除？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            if let pack = removing {
                OwlAction("删除", role: .destructive) { update(pack.id, .remove) }
                OwlAction("取消", role: .cancel) {}
                OwlMessage("已放置的「\(pack.name)」会保留。")
            }
        }
    }

    @ViewBuilder
    private func row(_ pack: OwlSymbolPack, peers: [OwlSymbolPack]) -> some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                OwlStampSurface(session: session, pack: pack, thumbnail: true) { target in
                    if selecting.wrappedValue {
                        if chosen.contains(pack.id) { chosen.remove(pack.id) } else { chosen.insert(pack.id) }
                    } else {
                        start(pack, target: target, includeMovie: false)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 118, maxHeight: 118)
                .background(Color.paper, in: RoundedRectangle(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(
                        chosen.contains(pack.id) ? Color.mustard : Color.hairline,
                        lineWidth: chosen.contains(pack.id) ? 2.5 : 1)
                }
                .accessibilityHidden(true)

                if selecting.wrappedValue {
                    Image(systemName: chosen.contains(pack.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(chosen.contains(pack.id) ? Color.accentColor : Color.ink)
                        .padding(6)
                        .allowsHitTesting(false)
                } else {
                    HStack(spacing: 2) {
                        Button { update(pack.id, .favorite) } label: {
                            Image(systemName: pack.favorite == true ? "star.fill" : "star")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(pack.favorite == true ? Color.mustard : Color.textSecondary)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(pack.favorite == true ? "取消收藏" : "收藏")

                        Menu {
                            Button(preview == pack.id ? "收起详情" : "详情与外链") { preview = preview == pack.id ? nil : pack.id }
                            if pack.containsMovieBytes {
                                Button("连同视频放置") { start(pack, target: nil, includeMovie: true) }
                            }
                            Button("改名…") { draftName = pack.name; renaming = pack.id }
                            Menu("移至符号集") {
                                Button("未分组") { move(pack.id, to: nil) }
                                ForEach(sets) { set in Button(OwlSymbolSets.title(set.id, in: sets)) { move(pack.id, to: set.id) } }
                            }
                            if let i = peers.firstIndex(where: { $0.id == pack.id }) {
                                if i > 0 { Button("前移") { update(pack.id, .swap(peers[i - 1].id)) } }
                                if i + 1 < peers.count { Button("后移") { update(pack.id, .swap(peers[i + 1].id)) } }
                            }
                            Divider()
                            Button("删除", role: .destructive) { removing = pack }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.textSecondary)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(Text("管理符号 \(pack.name)"))
                    }
                    .padding(3)
                    .background(Color.board.opacity(0.86), in: Capsule())
                    .padding(4)
                }
            }

            Button {
                if selecting.wrappedValue {
                    if chosen.contains(pack.id) { chosen.remove(pack.id) } else { chosen.insert(pack.id) }
                } else {
                    start(pack, target: nil, includeMovie: false)
                }
            } label: {
                VStack(spacing: 2) {
                    Text(pack.name)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                        .multilineTextAlignment(.center)
                    Text(pack.createdAt, format: .dateTime.year().month().day().hour().minute())
                        .font(.system(size: 10))
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(selecting.wrappedValue ? "选择符号 \(pack.name)" : "放置符号 \(pack.name)"))
            .accessibilityAddTraits(chosen.contains(pack.id) ? .isSelected : [])

            if preview == pack.id { OwlSymbolPreview(pack: pack) }
        }
        .padding(6)
        .background(Color.well.opacity(0.42), in: RoundedRectangle.plate)
        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
    }

    /// Batch actions for Select mode (ZoomNotes Edit: Delete / Export /
    /// Archive / Place selected symbols, 9.5.0 p.82). Archive here is the
    /// exported JSON pack file, which re-imports as the same symbols.
    @ViewBuilder
    private func batchBar(_ entries: [OwlSymbolPack]) -> some View {
        let picked = entries.filter { chosen.contains($0.id) }
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("已选 \(picked.count) 个符号").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            HStack(spacing: Space.x2) {
                Button("放置所选") { placeSelected(picked) }
                    .disabled(picked.isEmpty || session.document.isReadOnly)
                Button("导出/归档") { exportSelected(picked) }
                    .disabled(picked.isEmpty)
                Button("收藏所选") { picked.forEach { if $0.favorite != true { update($0.id, .favorite) } } }
                    .disabled(picked.isEmpty)
                Button("删除所选", role: .destructive) { confirmingBatchDelete = true }
                    .disabled(picked.isEmpty)
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
            .frame(minHeight: 44)
        }
        .padding(Space.x3)
        .background(Color.well, in: RoundedRectangle.plate)
        .notice("删除所选 \(picked.count) 个符号？", isPresented: $confirmingBatchDelete) {
            OwlAction("删除", role: .destructive) {
                picked.forEach { update($0.id, .remove) }
                chosen.removeAll()
            }
            OwlAction("取消", role: .cancel) {}
            OwlMessage("已放置到页面上的副本会保留。")
        }
        .sheet(item: $exportFile) { file in
            ShareSheet(items: [file.url]).presentationCornerRadius(Radius.sheet).appModels()
        }
    }

    private func placeSelected(_ picked: [OwlSymbolPack]) {
        guard let centre = session.owlClipCentre() else {
            problem = "请先打开可编辑的页面"; return
        }
        // Place each chosen symbol at the view centre in turn; the stamp
        // overlay stays for the last one so it can still be nudged.
        for pack in picked.dropLast() {
            let stamp = OwlSymbolStamp(pack: pack, continuous: false, includeMovie: false)
            session.owlSymbolStamp = stamp
            session.owlPlaceStamp(stamp, at: centre)
        }
        if let last = picked.last { start(last, target: centre, includeMovie: false) }
        chosen.removeAll()
        selecting.wrappedValue = false
    }

    private func exportSelected(_ picked: [OwlSymbolPack]) {
        do {
            let data = try JSONEncoder().encode(picked)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("OwlLuna-符号归档-\(picked.count)个.json")
            try data.write(to: url, options: .atomic)
            exportFile = OwlSymbolExportFile(url: url)
        } catch { problem = "导出失败（" + error.localizedDescription + "）" }
    }

    private func start(_ pack: OwlSymbolPack, target: OwlClipDrop?, includeMovie: Bool) {
        guard !session.document.isReadOnly else { problem = "当前笔记只读"; return }
        let stamp = OwlSymbolStamp(pack: pack, continuous: continuous, includeMovie: includeMovie)
        session.owlPanelRequest = nil
        session.owlSymbolStamp = stamp
        if let target { session.owlPlaceStamp(stamp, at: target) }
    }

    private func move(_ id: UUID, to setID: UUID?) {
        OwlSymbolSets.assign(symbolID: id, to: setID)
        membership = OwlSymbolSets.membership()
    }

    private func update(_ id: UUID, _ change: OwlSymbolArchive.Change) {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                packs = try await Task.detached { try OwlSymbolPacks.shared.update(id, change) }.value
                if case .remove = change { move(id, to: nil) }
                problem = nil
            } catch { problem = "未能修改符号库（" + error.localizedDescription + "）" }
        }
    }
}

struct OwlStampOverlay: View {
    @ObservedObject var session: EditorSession
    let stamp: OwlSymbolStamp

    var body: some View {
        ZStack(alignment: .bottom) {
            OwlStampSurface(session: session, pack: stamp.pack, thumbnail: false) { target in
                if let target { session.owlPlaceStamp(stamp, at: target) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
            HStack {
                Text(stamp.continuous ? "点按或拖动，连续放置" : "点按或拖动，选择位置")
                    .font(.footnote).lineLimit(2)
                Button("放在中心") {
                    if let target = session.owlClipCentre() { session.owlPlaceStamp(stamp, at: target) }
                }
                Button("完成") { session.owlSymbolStamp = nil }
                    .buttonStyle(.owlLuna(.primary, compact: true))
            }
            .padding(Space.x2)
            .background(Color.board, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .padding(.bottom, Space.x4)
        }
    }
}

/// Only the thumbnail and the explicit placement overlay receive these
/// recognizers. The normal canvas and its Pencil gestures are untouched.
private struct OwlStampSurface: UIViewRepresentable {
    let session: EditorSession
    let pack: OwlSymbolPack
    let thumbnail: Bool
    let drop: (OwlClipDrop?) -> Void

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isUserInteractionEnabled = true
        view.contentMode = .scaleAspectFit
        let press = UILongPressGestureRecognizer(target: view, action: #selector(Surface.moveStamp(_:)))
        press.minimumPressDuration = thumbnail ? 0.34 : 0
        press.numberOfTouchesRequired = 1
        let stylus = UserDefaults.standard.bool(forKey: ZNPencilQuickKeys.useInSymbol, default: true)
        if !stylus { press.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)] }
        view.addGestureRecognizer(press)
        if thumbnail {
            let tap = UITapGestureRecognizer(target: view, action: #selector(Surface.pick))
            if !stylus { tap.allowedTouchTypes = press.allowedTouchTypes }
            tap.require(toFail: press)
            view.addGestureRecognizer(tap)
        }
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.session = session
        view.drop = drop
        if view.packID != pack.id {
            view.packID = pack.id
            view.preview = pack.thumbnailPNG.flatMap { UIImage(data: $0) } ?? UIImage(systemName: "seal")
            view.image = thumbnail ? view.preview : nil
        }
    }

    static func dismantleUIView(_ view: Surface, coordinator: ()) { view.clear() }

    final class Surface: UIImageView {
        weak var session: EditorSession?
        var drop: ((OwlClipDrop?) -> Void)?
        var packID: UUID?
        var preview: UIImage?
        private let ghost = UIImageView()
        private let pin = UIView()

        func clear() {
            ghost.removeFromSuperview()
            pin.removeFromSuperview()
        }

        @objc func pick() { drop?(nil) }

        @objc func moveStamp(_ gesture: UILongPressGestureRecognizer) {
            guard let window, let stack = session?.canvas as? PageStackController else { clear(); return }
            let point = gesture.location(in: window)
            let target = stack.symbolDrop(at: point, in: window)
            switch gesture.state {
            case .began, .changed:
                if ghost.superview == nil {
                    ghost.image = preview
                    ghost.contentMode = .scaleAspectFit
                    ghost.bounds.size = CGSize(width: 112, height: 88)
                    ghost.isUserInteractionEnabled = false
                    pin.isUserInteractionEnabled = false
                    pin.bounds.size = CGSize(width: 10, height: 10)
                    pin.layer.cornerRadius = 5
                    window.addSubview(ghost)
                    window.addSubview(pin)
                }
                ghost.alpha = target == nil ? 0.25 : 0.82
                ghost.center = CGPoint(x: point.x, y: max(50, point.y - 64))
                pin.backgroundColor = target == nil ? .systemRed : tintColor
                pin.center = point
            case .ended:
                clear()
                if let target { drop?(target) }
                else { session?.owlNotice("请将符号放到当前笔记的页面上") }
            default: clear()
            }
        }
    }
}


struct OwlSymbolExportFile: Identifiable {
    let url: URL
    var id: String { url.path }
}
