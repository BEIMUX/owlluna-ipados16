import SwiftUI
import UIKit
import WebKit
import MapKit

/// F01 插入照片/视频/扫描件: the source menu and the placement
/// rules shared by every source. EditorView's add menu presents
/// `OwlMediaInsertMenu` (添加照片 and 添加视频 side by side, then
/// 拍照/扫描/文件/网页/地图/剪贴板); placement itself lives here so
/// every source freezes the page, fits 70% of the viewport and
/// lands at the menu centre or the long-press touch point.
enum OwlMediaInsert {
    enum Failure: LocalizedError {
        case pageGone, readOnly, layerLocked, unreadable
        var errorDescription: String? {
            switch self {
            case .pageGone: "插入时的页面已不在笔记里，没有静默放到别的页。"
            case .readOnly: "这本笔记只读，不能插入。"
            case .layerLocked: "当前图层已锁定或隐藏，请先选可写图层。"
            case .unreadable: "这个文件读不了。"
            }
        }
    }

    /// Oversized media scales down to 70% of the visible paper,
    /// aspect kept; smaller media keeps its natural size.
    static func fit70(natural: CGSize, visible: CGRect) -> CGSize {
        guard natural.width > 0, natural.height > 0 else { return .zero }
        let cap = CGSize(width: max(visible.width * 0.7, 24),
                         height: max(visible.height * 0.7, 24))
        let scale = min(1, cap.width / natural.width,
                        cap.height / natural.height)
        return CGSize(width: (natural.width * scale).rounded(),
                      height: (natural.height * scale).rounded())
    }

    /// Insert an image on the frozen page. A thumbnail lands first
    /// so the page answers immediately; the decoded original then
    /// replaces the file in the same undo run. `point` is the
    /// long-press touch point; nil centres in the visible paper.
    @discardableResult
    @MainActor
    static func insertImage(_ image: UIImage, document: NotebookDocument,
                            pageID: UUID, point: CGPoint?,
                            visible: CGRect,
                            source: [String: JSONValue] = [:],
                            actionName: String = "插入图片") async throws -> UUID {
        guard !document.isReadOnly else { throw Failure.readOnly }
        guard document.index(of: pageID) != nil else { throw Failure.pageGone }
        guard let initialLayer = document.writableLayer(on: pageID) else {
            throw Failure.layerLocked
        }
        let run = UUID()
        let thumb = try await Task.detached(priority: .userInitiated) {
            try PhotoImport.picture(image, longSide: 480)
        }.value
        let thumbFile = try await document.package.writeAsset(
            thumb.data, ext: thumb.ext)
        guard document.writableLayer(on: pageID)?.id == initialLayer.id else {
            try? FileManager.default.removeItem(at: document.package.assetURL(thumbFile))
            throw Failure.layerLocked
        }
        let natural = CGSize(width: image.size.width * image.scale,
                             height: image.size.height * image.scale)
        // Page points: treat the visible paper as the reference and
        // cap at 70% of it; a small image keeps a readable size.
        let size = fit70(natural: CGSize(
            width: max(natural.width / 2, 120),
            height: max(natural.height / 2, 90)), visible: visible)
        let centre = point ?? CGPoint(x: visible.midX, y: visible.midY)
        var item = PageItem(content: .image(file: thumbFile),
                            center: centre, size: size)
        item.raw["layer"] = .string(initialLayer.id.uuidString)
        if !source.isEmpty { item.raw["owlMediaSource"] = .object(source) }
        let itemID = item.id
        document.updateItems(onPage: pageID, actionName: actionName,
                             run: run) { $0.append(item) }
        // Background-decode the original and swap it in, same run:
        // one undo still removes the whole insertion.
        let original = try await Task.detached(priority: .userInitiated) {
            try PhotoImport.picture(image, longSide: 2400)
        }.value
        let file = try await document.package.writeAsset(
            original.data, ext: original.ext)
        guard document.index(of: pageID) != nil else { return itemID }
        document.updateItems(onPage: pageID, actionName: actionName,
                             run: run) { items in
            if let index = items.firstIndex(where: { $0.id == itemID }) {
                items[index].content = .image(file: file)
            }
        }
        return itemID
    }

    /// Clipboard source: image first, then a web address (kept as a
    /// link card with its source), then plain text as a text box.
    @MainActor
    static func insertClipboard(document: NotebookDocument, pageID: UUID,
                                point: CGPoint?, visible: CGRect) async throws {
        let board = UIPasteboard.general
        if let image = board.image {
            try await insertImage(image, document: document, pageID: pageID,
                                  point: point, visible: visible,
                                  source: ["kind": .string("clipboard")],
                                  actionName: "从剪贴板插入图片")
            return
        }
        if let text = board.string?.trimmingCharacters(
            in: .whitespacesAndNewlines), !text.isEmpty {
            guard document.index(of: pageID) != nil else {
                throw Failure.pageGone
            }
            let centre = point ?? CGPoint(x: visible.midX, y: visible.midY)
            let item: PageItem
            if let url = WebAddress.url(from: text), !text.contains(" ") {
                item = PageItem(
                    content: .link(PageLink(.web(url), label: WebAddress.display(url))),
                    center: centre,
                    size: PageLinkArt.compactSize(for: WebAddress.display(url)))
            } else {
                let box = TextBox(string: String(text.prefix(4000)))
                item = PageItem(content: .text(box), center: centre,
                                size: CGSize(width: 280, height: 80))
            }
            var placed = item
            guard let layer = document.writableLayer(on: pageID) else { throw Failure.layerLocked }
            placed.raw["layer"] = .string(layer.id.uuidString)
            placed.raw["owlMediaSource"] = .object(["kind": .string("clipboard")])
            document.updateItems(onPage: pageID, actionName: "从剪贴板插入") {
                $0.append(placed)
            }
            return
        }
        throw Failure.unreadable
    }

    // MARK: Web / map snapshots (source + framing kept for updates)

    /// Snapshot a web page; the stored image shows offline, and the
    /// source URL + viewport ride along for 更新来源.
    @MainActor
    static func webSnapshot(url: URL, size: CGSize = CGSize(width: 900, height: 640)) async throws -> UIImage {
        let view = WKWebView(frame: CGRect(origin: .zero, size: size))
        view.load(URLRequest(url: url))
        // Wait for the load to settle, bounded.
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(250))
            if !view.isLoading { break }
        }
        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = true
        return try await view.takeSnapshot(configuration: config)
    }

    @MainActor
    static func insertWebSnapshot(url: URL, document: NotebookDocument,
                                  pageID: UUID, point: CGPoint?,
                                  visible: CGRect) async throws {
        let image = try await webSnapshot(url: url)
        try await insertImage(image, document: document, pageID: pageID,
                              point: point, visible: visible,
                              source: ["kind": .string("web"),
                                       "url": .string(url.absoluteString),
                                       "width": .number(900),
                                       "height": .number(640)],
                              actionName: "插入网页快照")
    }

    @MainActor
    static func mapSnapshot(center: CLLocationCoordinate2D,
                            span: MKCoordinateSpan,
                            size: CGSize = CGSize(width: 900, height: 640)) async throws -> UIImage {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: center, span: span)
        options.size = size
        options.scale = 2
        let snapshot = try await MKMapSnapshotter(options: options).start()
        return snapshot.image
    }

    @MainActor
    static func insertMapSnapshot(center: CLLocationCoordinate2D,
                                  span: MKCoordinateSpan,
                                  document: NotebookDocument, pageID: UUID,
                                  point: CGPoint?,
                                  visible: CGRect) async throws {
        let image = try await mapSnapshot(center: center, span: span)
        try await insertImage(image, document: document, pageID: pageID,
                              point: point, visible: visible,
                              source: ["kind": .string("map"),
                                       "lat": .number(center.latitude),
                                       "lon": .number(center.longitude),
                                       "latDelta": .number(span.latitudeDelta),
                                       "lonDelta": .number(span.longitudeDelta)],
                              actionName: "插入地图快照")
    }

    /// The update-source preview: old and new side by side, replace
    /// only on confirm (copy-on-write: a new asset file, other
    /// placements of the old image untouched).
    @MainActor
    static func replaceImage(itemID: UUID, pageID: UUID,
                             document: NotebookDocument,
                             with image: UIImage) async throws {
        let stored = try await Task.detached(priority: .userInitiated) {
            try PhotoImport.picture(image, longSide: 2400)
        }.value
        let file = try await document.package.writeAsset(
            stored.data, ext: stored.ext)
        guard document.index(of: pageID) != nil else { throw Failure.pageGone }
        document.updateItems(onPage: pageID, actionName: "更新来源图片") { items in
            if let index = items.firstIndex(where: { $0.id == itemID }) {
                items[index].content = .image(file: file)
            }
        }
    }
}

/// F01 source menu: 添加照片 / 添加视频 side by side at the top,
/// then the remaining sources. Callbacks keep EditorView in charge
/// of its pickers; this view only presents the choices.
struct OwlMediaInsertMenu: View {
    var addPhoto: () -> Void
    var addVideo: () -> Void
    var takePhoto: () -> Void
    var scan: () -> Void
    var file: () -> Void
    var web: () -> Void
    var map: () -> Void
    var clipboard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                sourceButton("添加照片", "photo", action: addPhoto)
                sourceButton("添加视频", "film", action: addVideo)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            Divider()
            row("导入文件…", "folder", action: file)
                .accessibilityIdentifier("editor.insert.file")
                .accessibilityHint("选择 PDF、Office 文档、Markdown、表格、图片或视频")
            row("拍照", "camera", action: takePhoto)
            row("扫描（落到当前页）", "doc.viewfinder", action: scan)
            row("网页快照…", "globe", action: web)
            row("地图快照…", "map", action: map)
            row("剪贴板", "doc.on.clipboard", action: clipboard)
        }
        .frame(width: 300)
    }

    private func sourceButton(_ title: String, _ icon: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.callout.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Color.board, in: RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ title: String, _ icon: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.callout)
                .frame(maxWidth: .infinity, minHeight: 44,
                       alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
    }
}

/// F01 拒绝相机后改选: explain the use, then offer file/photo
/// alternatives instead of a dead-end settings error.
struct OwlCameraDeniedView: View {
    var chooseFile: () -> Void
    var choosePhoto: () -> Void
    var openSettings: () -> Void
    var cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("相机权限未开启").font(.headline)
            Text("拍照只用来把纸面内容放进当前笔记页，照片只存在这本笔记里。不开相机也可以改选文件或相册照片，落点和大小规则一样。")
                .font(.callout).foregroundStyle(.secondary)
            Button(action: chooseFile) {
                Label("改选文件…", systemImage: "folder")
            }
            Button(action: choosePhoto) {
                Label("改选相册照片…", systemImage: "photo")
            }
            Button(action: openSettings) {
                Label("去系统设置开启相机", systemImage: "gear")
            }
            Button("取消", role: .cancel, action: cancel)
        }
        .padding(16)
        .frame(width: 320)
    }
}

/// 更新来源差异预览: old vs new, confirm replaces, cancel keeps.
struct OwlSourceUpdatePreview: View {
    let old: UIImage
    let new: UIImage
    var confirm: () -> Void
    var cancel: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("来源已更新").font(.headline)
            HStack(alignment: .top, spacing: 12) {
                figure(old, label: "现在页面上的")
                figure(new, label: "新抓取的")
            }
            HStack {
                Button("保留旧图", role: .cancel, action: cancel)
                Spacer()
                Button("换成新图", action: confirm)
                    .fontWeight(.semibold)
            }
        }
        .padding(16)
        .frame(width: 520)
    }

    private func figure(_ image: UIImage, label: String) -> some View {
        VStack(spacing: 6) {
            Image(uiImage: image)
                .resizable().scaledToFit()
                .frame(maxWidth: 240, maxHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}
