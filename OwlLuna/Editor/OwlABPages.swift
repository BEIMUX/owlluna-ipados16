import SwiftUI
import PencilKit

// MARK: - B05 页面剪切 / 粘贴到前后 / 跨本整页搬运

/// Pages cut or copied in the page manager, with their ink, waiting to
/// be pasted before/after a page here or carried whole into another
/// notebook (B05). Links inside the carried set are rewritten to the
/// copies on paste, exactly as duplicate does.
@MainActor
final class OwlPageClipboard: ObservableObject {
    static let shared = OwlPageClipboard()
    @Published private(set) var pages: [NotebookPage] = []
    @Published private(set) var sourceNotebookID: UUID?
    private var ink: [UUID: PKDrawing] = [:]
    var isEmpty: Bool { pages.isEmpty }
    var count: Int { pages.count }

    func copy(_ pages: [NotebookPage], ink: [UUID: PKDrawing], from notebook: UUID) {
        self.pages = pages
        self.ink = ink
        sourceNotebookID = notebook
    }

    func clear() {
        pages = []
        ink = [:]
        sourceNotebookID = nil
    }

    /// Fresh copies of the held pages (new IDs, internal links
    /// rewritten) with their ink, ready to insert anywhere.
    func materialise() -> (pages: [NotebookPage], ink: [UUID: PKDrawing]) {
        let pageMap = Dictionary(uniqueKeysWithValues: pages.map { ($0.id, UUID()) })
        var copies: [NotebookPage] = []
        var inked: [UUID: PKDrawing] = [:]
        for page in pages {
            var copy = page.duplicated(pageMap: pageMap, notebookID: sourceNotebookID)
            copy.day = page.day
            copy.bookmark = page.bookmark
            copy.inkHash = nil
            copies.append(copy)
            if let drawing = ink[page.id], !drawing.strokes.isEmpty {
                inked[copy.id] = drawing
            }
        }
        return (copies, inked)
    }
}

extension EditorSession {
    /// Copies the ticked pages (with ink) to the page clipboard.
    func copyPagesToClipboard(_ ids: [UUID]) async {
        let chosen = document.pages.filter { ids.contains($0.id) }
        var ink: [UUID: PKDrawing] = [:]
        for page in chosen { ink[page.id] = await document.ink(page.id) }
        OwlPageClipboard.shared.copy(chosen, ink: ink, from: document.id)
    }

    /// 剪切： copy, then remove — one undo step brings them back here,
    /// and paste can still land them before/after any page.
    func cutPagesToClipboard(_ ids: [UUID]) async {
        await copyPagesToClipboard(ids)
        document.removePages(ids, actionName: String(localized: "剪切页面"))
    }

    /// 粘贴到所选页之前 / 之后.
    @discardableResult
    func pastePages(before: Bool, at index: Int) -> Bool {
        guard !document.isReadOnly, !OwlPageClipboard.shared.isEmpty else { return false }
        let (copies, ink) = OwlPageClipboard.shared.materialise()
        document.insertPages(copies, at: before ? index : index + 1, ink: ink,
                             actionName: String(localized: "粘贴页面"))
        return true
    }

    /// 跨本整页搬运： the ticked pages move whole into another notebook
    /// (assets copied across, links inside the set rewritten), then
    /// leave this one. The target is opened through the registry so an
    /// open editor there shows them arrive.
    func movePages(_ ids: [UUID], toNotebook targetID: UUID, store: LibraryStore) async -> String? {
        guard !document.isReadOnly else { return "这本只读，不能搬出页面。" }
        guard targetID != document.id else { return "目标就是这本本身。" }
        guard let record = store.record(targetID), store.takesPages(record), !record.isLocked,
              !OwlUserReadOnly.isOn(targetID) else {
            return "目标笔记本不能接收页面（已删、只读或新版文件）。"
        }
        await copyPagesToClipboard(ids)
        do {
            let target = try await DocumentRegistry.shared.open(targetID, root: store.root, scene: nil) { _ in }
            // Carry the asset files the pages stand on.
            let sourceAssets = document.package.assetsDirectory
            let targetAssets = target.package.assetsDirectory
            try FileManager.default.createDirectory(at: targetAssets, withIntermediateDirectories: true)
            for page in OwlPageClipboard.shared.pages {
                var files: [String] = []
                if let file = page.background.assetFile { files.append(file) }
                files += page.items.compactMap(\.assetFile)
                for file in files {
                    let from = sourceAssets.appending(path: file)
                    let to = targetAssets.appending(path: file)
                    if FileManager.default.fileExists(atPath: from.path(percentEncoded: false)),
                       !FileManager.default.fileExists(atPath: to.path(percentEncoded: false)) {
                        try FileManager.default.copyItem(at: from, to: to)
                    }
                }
            }
            let (copies, ink) = OwlPageClipboard.shared.materialise()
            target.insertPages(copies, at: target.pages.count, ink: ink,
                               actionName: String(localized: "搬入页面"))
            _ = await target.flush(attempts: 1)
            document.removePages(ids, actionName: String(localized: "搬出页面"))
            OwlPageClipboard.shared.clear()
            return nil
        } catch {
            return "搬运失败：\(error.localizedDescription)。页面还在这本里。"
        }
    }

    /// 旋转页： the sheet turns 90° and its objects turn with it, as one
    /// undo step. Direction of travel and content rotation stay
    /// separate: this is the content one.
    func rotatePage(_ pageID: UUID, clockwise: Bool = true) {
        guard !document.isReadOnly,
              let page = document.pages.first(where: { $0.id == pageID }) else { return }
        let old = page.size
        var turned = page
        turned.size = CGSize(width: old.height, height: old.width)
        turned.items = page.items.map { item in
            var item = item
            item.center = clockwise
                ? CGPoint(x: old.height - item.center.y, y: item.center.x)
                : CGPoint(x: item.center.y, y: old.width - item.center.x)
            item.rotation += clockwise ? .pi / 2 : -.pi / 2
            return item
        }
        document.replacePage(turned)
    }

    /// 存纸样： this page, rendered, becomes a reusable paper template.
    func savePageAsPaper(_ pageID: UUID, name: String, store: LibraryStore) async -> String? {
        guard let page = document.pages.first(where: { $0.id == pageID }) else { return "页面不存在。" }
        let ink = await document.ink(pageID)
        let image = PageRenderer.image(of: page, ink: ink,
                                       assets: document.package.assetsDirectory, width: 1200)
        guard let data = image.pngData() else { return "纸样渲染失败。" }
        do {
            _ = try PaperShelf.add(image: data, name: name, to: store.root)
            return nil
        } catch {
            return "存纸样失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - B06 纸外指示 / 回到纸面 / 移到相邻页 / 缩放与对页

/// Objects standing outside the paper (B06): counted, listed by edge,
/// and reachable — the indicator points at the edge they lie past.
enum OwlOffPaper {
    enum Edge: String, CaseIterable {
        case left = "左", right = "右", top = "上", bottom = "下"
    }

    static func objects(on page: NotebookPage) -> [(item: PageItem, edge: Edge)] {
        page.items.compactMap { item in
            let frame = CGRect(x: item.center.x - item.size.width / 2,
                               y: item.center.y - item.size.height / 2,
                               width: item.size.width, height: item.size.height)
            if frame.maxX <= 0 { return (item, .left) }
            if frame.minX >= page.size.width { return (item, .right) }
            if frame.maxY <= 0 { return (item, .top) }
            if frame.minY >= page.size.height { return (item, .bottom) }
            return nil
        }
    }

    static func summary(on page: NotebookPage) -> String? {
        let found = objects(on: page)
        guard !found.isEmpty else { return nil }
        let byEdge = Dictionary(grouping: found, by: \.edge)
            .map { "\($0.key.rawValue)侧 \($0.value.count) 个" }
            .sorted().joined(separator: "、")
        return "纸外内容：\(byEdge)。点指示可定位，导出默认只含纸内，扩展边界时全部可见。"
    }
}

/// The edge indicator for off-paper content: a chip on the side the
/// content lies past; tapping selects the first such object so it can
/// be moved back or to a neighbouring page.
struct OwlOffPaperIndicator: View {
    @ObservedObject var session: EditorSession

    var body: some View {
        if let page = session.shownPage, let summary = OwlOffPaper.summary(on: page) {
            Button {
                if let first = OwlOffPaper.objects(on: page).first {
                    session.canvas?.select(ItemSelection(pageID: page.id, itemID: first.item.id))
                }
            } label: {
                Label(summary, systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.caption.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.x3).padding(.vertical, Space.x2)
            .background(Color.board, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.hairline) }
            .accessibilityIdentifier("editor.offPaper.indicator")
        }
    }
}

extension EditorSession {
    /// 回到纸面： reset only the viewport to the page — content, zoom
    /// history and selection are untouched.
    func backToPaper() {
        guard let page = shownPage else { return }
        let place = EditorPlace(pageID: page.id,
                                point: CGPoint(x: page.size.width / 2, y: page.size.height / 2),
                                share: CGPoint(x: 0.5, y: 0.5),
                                zoom: 1)
        canvas?.restore(place: place)
    }

    /// 移到相邻页： the selected object moves whole to the previous or
    /// next page, keeping its place on the sheet.
    @discardableResult
    func moveSelectionToAdjacentPage(forward: Bool) -> Bool {
        guard !document.isReadOnly, let selection,
              let from = document.index(of: selection.pageID) else { return false }
        let to = from + (forward ? 1 : -1)
        guard document.pages.indices.contains(to),
              let item = document.pages[from].items.first(where: { $0.id == selection.itemID })
        else { return false }
        let targetID = document.pages[to].id
        document.updateItems(onPage: selection.pageID,
                             actionName: String(localized: "移到相邻页")) { items in
            items.removeAll { $0.id == item.id }
        }
        document.updateItems(onPage: targetID,
                             actionName: String(localized: "移到相邻页")) { items in
            items.append(item)
        }
        canvas?.select(ItemSelection(pageID: targetID, itemID: item.id))
        go(to: to)
        return true
    }
}

/// Zoom bounds and spread pairing (B06). The canvas clamps pinch zoom
/// through these numbers; spreads pair pages with the cover alone.
enum OwlReadingFlow {
    static let minimumZoom: CGFloat = 0.05   // 5%
    static let maximumZoom: CGFloat = 64     // 6400%

    static func clampedZoom(_ zoom: CGFloat) -> CGFloat {
        min(max(zoom, minimumZoom), maximumZoom)
    }

    /// Page indices grouped for spread reading: cover single, then
    /// pairs; without cover-single, plain pairs from the first page.
    static func spreads(pageCount: Int, coverSingle: Bool) -> [[Int]] {
        guard pageCount > 0 else { return [] }
        var result: [[Int]] = []
        var index = 0
        if coverSingle {
            result.append([0])
            index = 1
        }
        while index < pageCount {
            if index + 1 < pageCount {
                result.append([index, index + 1])
                index += 2
            } else {
                result.append([index])
                index += 1
            }
        }
        return result
    }
}
