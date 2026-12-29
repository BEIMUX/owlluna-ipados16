import SwiftUI
import PencilKit
import CoreImage
import Vision
import PhotosUI
import PDFKit

/// Panels the Edit Menu / favourites bar ask the editor chrome to open anchored
/// (PanelChrome on Color.board), never as a full-page sheet.
enum OwlPanelRequest: String, Identifiable, Equatable {
    case editMenu, imageEdit, scanCorrect, symbols, table, pageStyle, layers
    case goPage, addLink, comment, size, opacity, align, filter, options
    case saveSymbol, migratePage, pdfLink, favoritesEdit, typeFilter
    case events, shapeStyle, connectorStyle, connectTo
    var id: String { rawValue }
}

extension PageItem {
    /// Locked by the Edit Menu: arrange operations refuse it until unlocked.
    var owlLocked: Bool {
        get { raw["owlLocked"]?.boolValue == true }
        set { raw["owlLocked"] = newValue ? .bool(true) : nil }
    }

    /// Group membership (ZoomNotes Group): picking one member picks them all.
    var owlGroupID: UUID? {
        get { raw["owlGroup"]?.uuidValue }
        set { raw["owlGroup"] = newValue.map { .string($0.uuidString) } }
    }

    /// The comment written on this object; its bubble is a text item beside it,
    /// so the words ride along in exports (HTML included) as ordinary text.
    var owlComment: String {
        get { raw["owlComment"]?.stringValue ?? "" }
        set { raw["owlComment"] = newValue.isEmpty ? nil : .string(newValue) }
    }

    /// Earlier versions baked image opacity into the PNG. Never apply
    /// that legacy value a second time. New adjustments keep the original.
    var owlOpacity: Double {
        get {
            let key = assetFile == nil ? "owlOpacity" : "owlImageOpacity"
            return min(max(raw[key]?.doubleValue ?? 1, 0), 1)
        }
        set {
            let key = assetFile == nil ? "owlOpacity" : "owlImageOpacity"
            raw[key] = newValue >= 1 ? nil : .number(min(max(newValue, 0), 1))
        }
    }

    var owlImageScale: CGSize {
        CGSize(width: raw["owlMirrorX"]?.boolValue == true ? -1 : 1,
               height: raw["owlMirrorY"]?.boolValue == true ? -1 : 1)
    }

    mutating func owlReflect(horizontal: Bool) {
        rotation = -rotation
        guard assetFile != nil else { return }
        let key = horizontal ? "owlMirrorX" : "owlMirrorY"
        raw[key] = raw[key]?.boolValue == true ? nil : .bool(true)
    }

    mutating func owlScaleContent(_ factors: CGSize) {
        guard factors.width != 1 || factors.height != 1 else { return }
        size = CGSize(width: max(size.width * factors.width, PageItem.minimumSide),
                      height: max(size.height * factors.height, PageItem.minimumSide))
        if case .text(var box) = content {
            box.fontSize = min(max(box.fontSize * factors.height, TextBox.fontSizes.lowerBound),
                               TextBox.fontSizes.upperBound)
            content = .text(box)
            self = fittedToText()
        }
    }

    /// The kind name type filtering and the Edit Menu group by.
    var owlKindKey: String {
        if isLocalVideo { return "video" }
        // D01 kinds are finer than the storage kinds: a video screenshot
        // and its time chip, and a recording marker, filter separately
        // from an ordinary picture/link.
        if source == OwlVideoItemPairs.markSource {
            if assetFile != nil { return "screenshot" }
            if link?.owlVideoID != nil { return "timecard" }
        }
        if link?.owlRecordingLink == true || attachedLink?.owlRecordingLink == true { return "recording" }
        if link?.owlVideoLink == true || attachedLink?.owlVideoLink == true { return "video" }
        switch content {
        case .image: return "image"
        case .sticker: return "sticker"
        case .text: return "text"
        case .link: return isPDFLink ? "pdfLink" : "link"
        case .table: return "table"
        case .subpage: return "subpage"
        case .tape: return "tape"
        case .shape: return "shape"
        case .connector: return "connector"
        case .unknown: return "unknown"
        }
    }

    var owlKindName: String {
        switch owlKindKey {
        case "image": return String(localized: "图片")
        case "video": return String(localized: "视频")
        case "sticker": return String(localized: "贴纸")
        case "text": return String(localized: "文字")
        case "link": return String(localized: "链接")
        case "pdfLink": return String(localized: "PDF 链接")
        case "table": return String(localized: "表格")
        case "subpage": return String(localized: "子页面")
        case "tape": return String(localized: "学习胶带")
        case "shape": return String(localized: "形状")
        case "connector": return String(localized: "连接线")
        case "screenshot": return String(localized: "截图")
        case "timecard": return String(localized: "时间卡")
        case "recording": return String(localized: "录音")
        default: return String(localized: "对象")
        }
    }

    /// The box the item occupies on the page, rotation allowed for.
    var owlBounds: CGRect {
        let c = abs(cos(rotation)), s = abs(sin(rotation))
        let w = size.width * c + size.height * s
        let h = size.width * s + size.height * c
        return CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
    }
}

/// The kinds type filtering offers, in menu order.
enum OwlItemKind {
    static let all: [(key: String, name: String, symbol: String)] = [
        ("ink", "手写笔迹", "pencil.tip"),
        ("image", String(localized: "图片"), "photo"),
        ("text", String(localized: "文字"), "character.textbox"),
        ("link", String(localized: "链接"), "link"),
        ("pdfLink", String(localized: "PDF 链接"), "doc.richtext"),
        ("table", String(localized: "表格"), "tablecells"),
        ("sticker", String(localized: "贴纸"), "seal"),
        ("video", String(localized: "视频"), "film"),
        ("subpage", String(localized: "子页面"), "doc.on.doc"),
        ("tape", String(localized: "学习胶带"), "rectangle.dashed"),
        ("shape", String(localized: "形状"), "pentagon"),
        ("connector", String(localized: "连接线"), "arrow.up.right"),
        ("screenshot", String(localized: "截图"), "camera"),
        ("timecard", String(localized: "时间卡"), "clock"),
        ("recording", String(localized: "录音"), "mic"),
    ]
}

extension EditorSession {
    // MARK: The Edit Menu's working set

    /// What the Edit Menu acts on: the multi pick when there is one, else the
    /// single selection widened to its whole group.
    func owlTargets() -> (pageID: UUID, items: [PageItem])? {
        if owlHasLasso {
            guard owlSelectionPages.count == 1, owlLassoObjects.count == 1, let (pageID, ids) = owlLassoObjects.first,
                  let page = document.pages.first(where: { $0.id == pageID }) else { return nil }
            let layers = OwlLayers.layers(forPage: page, notebook: document.id)
            let items = page.items.filter {
                ids.contains($0.id) && !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)
            }
            guard items.count == ids.count, !items.isEmpty else { return nil }
            return (pageID, items)
        }
        if let pageID = owlMultiPageID, !owlMultiIDs.isEmpty,
           let page = document.pages.first(where: { $0.id == pageID }) {
            let items = page.items.filter { owlMultiIDs.contains($0.id) }
            let layers = OwlLayers.layers(forPage: page, notebook: document.id)
            guard items.count == owlMultiIDs.count, items.allSatisfy({
                !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)
            }) else { return nil }
            return (pageID, items)
        }
        guard owlMultiIDs.isEmpty, let selection, let page = document.pages.first(where: { $0.id == selection.pageID }),
              let item = page.items.first(where: { $0.id == selection.itemID }) else { return nil }
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        guard !OwlLayerLogic.isProtected(tagged: item.raw["layer"]?.stringValue, in: layers) else { return nil }
        if let group = item.owlGroupID {
            let members = page.items.filter { $0.owlGroupID == group }
            guard members.allSatisfy({ !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers) }) else { return nil }
            if members.count > 1 { return (selection.pageID, members) }
        }
        return (selection.pageID, [item])
    }

    var owlSingleTarget: ItemSelection? {
        guard owlHasLasso else { return selection }
        guard let (pageID, items) = owlTargets(), items.count == 1, let item = items.first else { return nil }
        return ItemSelection(pageID: pageID, itemID: item.id)
    }

    var owlTargetCount: Int { owlTargets()?.items.count ?? 0 }

    func owlNotice(_ text: String) {
        owlEditNotice = text
        LegacyAccessibility.Announcement(text).post()
    }

    /// One undo step over the working set. Locked members are left alone unless
    /// `includingLocked` (unlocking itself).
    @discardableResult
    func owlMutateTargets(_ actionName: String, includingLocked: Bool = false, geometry: Bool = false,
                          _ change: (inout [PageItem], Set<UUID>) -> Void) -> Bool {
        guard !document.isReadOnly, let (pageID, targets) = owlTargets(),
              let index = document.index(of: pageID) else { return false }
        guard inkSelectionCount == 0 else {
            owlNotice("「\(actionName)」只适用于页面对象，请先筛选对象。原选区已保留")
            return false
        }
        let layers = OwlLayers.layers(forPage: document.pages[index], notebook: document.id)
        let ids = Set(targets.map(\.id))
        guard !ids.isEmpty, targets.allSatisfy({
            (includingLocked || !$0.owlLocked) && !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)
        }) else {
            owlNotice(String(localized: "对象已锁定，先解锁"))
            return false
        }
        let before = document.pages[index].items
        let pairs = geometry ? OwlVideoItemPairs(before) : nil
        if let pairs {
            let group = pairs.expanded(ids)
            guard before.allSatisfy({ !group.contains($0.id) || (!$0.owlLocked &&
                !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)) }) else {
                owlNotice("关联的截图或时间卡不可编辑，原位置已保留")
                return false
            }
        }
        document.updateItems(onPage: pageID, actionName: actionName) { items in
            change(&items, ids)
            pairs?.reconcileGeometry(&items, before: before, selected: ids)
        }
        canvas?.refreshItemViews()
        return true
    }

    /// Keep the multi pick (and the canvas selection) pointing at what is left.
    func owlReselect(pageID: UUID, ids: Set<UUID>, preferred: UUID? = nil) {
        guard let page = document.pages.first(where: { $0.id == pageID }) else { return }
        let live = page.items.filter { ids.contains($0.id) }.map(\.id)
        let anchor = preferred.flatMap { live.contains($0) ? $0 : nil } ?? live.first
        let next = OwlEditorSelection.items(on: pageID, ids: Set(live), preferred: anchor)
        // Finish transforms and release held ink before publishing the replacement.
        if owlHasLasso { canvas?.clearInkSelection() }
        commitSelection(next)
        canvas?.select(next.focus)
    }

    func owlClearMulti() {
        guard !owlMultiIDs.isEmpty, let focus = selection else { return }
        commitSelection(.items(on: focus.pageID, ids: [focus.itemID], preferred: focus.itemID))
    }

    // MARK: Selection itself

    func owlSelectAll() { owlSelectPage(invert: false) }
    func owlToggleSelection() { owlSelectPage(invert: true) }

    private func owlSelectPage(invert: Bool) {
        guard owlSelectionPages.count <= 1 else {
            owlNotice("选区跨越多页，请分页面操作。原选区已保留")
            return
        }
        let target = owlTargets()
        guard let id = owlSelectionPages.first ?? target?.pageID ?? shownPage?.id else { return }
        let prior = owlLassoObjects[id] ?? Set(target?.items.map(\.id) ?? [])
        canvas?.selectPageContents(pageID: id, invert: invert, previous: prior)
    }

    /// Filter the pick down to one kind (or pick that kind afresh on this page).
    func owlFilterSelection(kind: String?) {
        guard let kind else {
            owlTypeFilter.removeAll()
            owlNotice("已恢复全部类型，当前选区不变")
            return
        }
        if kind == "ink" {
            if inkSelectionCount > 0 {
                canvas?.keepOnlySelectedInk()
                owlTypeFilter = [kind]
                owlNotice("已保留选区中的 \(inkSelectionCount) 笔手写")
            } else if owlHasLasso || owlTargets() != nil {
                owlNotice("所选内容中没有手写笔迹，原选区已保留")
            } else if let id = shownPage?.id {
                let previous = owlTypeFilter
                owlTypeFilter = [kind]
                canvas?.selectPageContents(pageID: id, invert: false, previous: [])
                if inkSelectionCount == 0 { owlTypeFilter = previous }
            }
            return
        }
        let pool: [PageItem]
        let pageID: UUID
        if let selected = owlTargets() {
            pageID = selected.pageID
            pool = selected.items
        } else if owlHasLasso {
            owlNotice(owlLassoObjects.isEmpty ? "当前选区只有笔迹，未更改选区" : "请在同一页筛选，原选区已保留")
            return
        } else if let page = shownPage {
            pageID = page.id
            pool = page.items
        } else { return }
        guard let index = document.index(of: pageID) else { return }
        let layers = OwlLayers.layers(forPage: document.pages[index], notebook: document.id)
        let current = OwlLayers.currentID(notebook: document.id, layers: layers, page: document.pages[index])
        let items = pool.filter {
            $0.owlKindKey == kind && $0.content != .unknown && (owlSelectLocked || !$0.owlLocked)
                && !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)
                && (!owlSelectCurrentLayerOnly || OwlLayerLogic.resolve(tagged: $0.raw["layer"]?.stringValue, in: layers)?.id == current)
        }
        if items.isEmpty {
            owlNotice(String(localized: "没有这类对象"))
            return
        }
        owlTypeFilter = [kind]
        owlReselect(pageID: pageID, ids: Set(items.map(\.id)))
        owlNotice(String(localized: "已选中 \(items.count) 个对象"))
    }

    /// Selected storage size (ZoomNotes Selection): the stored bytes of the pick.
    func owlStorageSize() {
        let items = owlTargets()?.items ?? []
        guard (owlLassoObjects.isEmpty || !items.isEmpty), !items.isEmpty || inkSelectionCount > 0 else {
            owlNotice("请在同一页选择要统计的内容")
            return
        }
        let ink = canvas?.selectedInkByPage() ?? []
        guard ink.reduce(0, { $0 + $1.ink.strokes.count }) == inkSelectionCount else {
            owlNotice("部分笔迹尚未载入，请稍后重试")
            return
        }
        var bytes = ink.reduce(0) { $0 + $1.ink.dataRepresentation().count }
        var files = Set<String>()
        for item in items {
            bytes += (try? item.json.serialized(pretty: false).count) ?? 0
            if let file = item.assetFile, files.insert(file).inserted {
                let url = document.package.assetURL(file)
                bytes += (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? Int) ?? 0
            }
        }
        let text = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        owlNotice("笔迹、对象数据和关联图片约占 \(text)，不含音视频文件")
    }

    // MARK: Clipboard: cut / copy / paste family

    static var owlClipboardType: String { "com.owlluna.pageitems" }

    /// Copies the working set: as objects for this app, as a picture for others.
    /// Copy the same unit that delete removes, even when the user tapped
    /// just the screenshot or just its time label. Keep single-image tools
    /// independent of this expansion.
    func owlTransferTargets() -> (pageID: UUID, items: [PageItem])? {
        guard let (pageID, selected) = owlTargets(),
              let page = document.pages.first(where: { $0.id == pageID }) else { return nil }
        let pairs = OwlVideoItemPairs(page.items)
        let ids = pairs.expanded(Set(selected.map(\.id)))
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let items = page.items.filter { ids.contains($0.id) }
        guard items.count == ids.count, Set(items.map(\.id)) == ids,
              items.allSatisfy({ !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers) })
        else { return nil }
        return (pageID, items.map { pairs.retargeted($0) })
    }

    func owlCopyTargets(asImage: Bool = false) {
        if inkSelectionCount > 0 && owlLassoObjects.isEmpty {
            guard asImage else { canvas?.copyInkSelection(); return }
            let pieces = canvas?.selectedInkByPage() ?? []
            guard pieces.count == 1, let ink = pieces.first?.ink, ink.strokes.count == inkSelectionCount else {
                owlNotice("跨页笔迹请分页面拷贝为图片")
                return
            }
            let bounds = ink.bounds.insetBy(dx: -1, dy: -1)
            guard bounds.width.isFinite, bounds.height.isFinite, !bounds.isEmpty else {
                owlNotice("无法生成笔迹图片")
                return
            }
            let scale = min(2, 2400 / max(bounds.width, bounds.height))
            UIPasteboard.general.image = ink.image(from: bounds, scale: scale)
            owlNotice("已拷贝笔迹图片")
            return
        }
        _ = owlWriteSelection(asImage: asImage)
    }

    // Keep ink and items in the same payload, in page coordinates. Never
    // publish one half of a cross-page selection as a successful copy.
    private func owlWriteSelection(asImage: Bool) -> Bool {
        guard let (pageID, items) = owlTransferTargets(), OwlClipboard.payloadIsSound(items) else {
            owlNotice(owlHasLasso ? "无法完整复制，请在同一页重新选择" : "请先选择对象")
            return false
        }
        var ink: PKDrawing?
        if inkSelectionCount > 0 {
            let pieces = canvas?.selectedInkByPage() ?? []
            guard pieces.count == 1, let piece = pieces.first, piece.pageID == pageID,
                  piece.ink.strokes.count == inkSelectionCount else {
                owlNotice("跨页混合选区请分页面拷贝，原内容已保留")
                return false
            }
            ink = piece.ink
        }
        let bounds = items.map(\.owlBounds).reduce(ink?.bounds ?? CGRect.null) { $0.union($1) }
        let picture = Self.owlRender(items: items, bounds: bounds, assets: document.package.assetsDirectory, ink: ink)
        if asImage {
            guard let picture else { owlNotice("无法生成图片"); return false }
            UIPasteboard.general.image = picture
            owlNotice("已拷贝为图片")
            return true
        }
        let texts = items.compactMap { item in
            (try? item.json.serialized(pretty: false)).map { String(decoding: $0, as: UTF8.self) }
        }
        guard texts.count == items.count else { return false }
        var payload: [String: Any] = ["version": 1, "items": texts]
        if let ink {
            let data = ink.dataRepresentation()
            guard let check = try? PKDrawing(data: data), check.strokes.count == ink.strokes.count else { return false }
            payload["ink"] = data.base64EncodedString()
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return false }
        var board: [String: Any] = [Self.owlClipboardType: data]
        if let png = picture?.pngData() { board["public.png"] = png }
        if let text = items.compactMap({ $0.text?.string }).joined(separator: "\n").nilIfEmpty {
            board["public.utf8-plain-text"] = text
        }
        UIPasteboard.general.setItems([board])
        guard UIPasteboard.general.data(forPasteboardType: Self.owlClipboardType) == data else { return false }
        owlRememberCopy(items, ink: ink)
        owlNotice("已拷贝 \(items.count) 个对象、\(inkSelectionCount) 笔")
        return true
    }

    func owlCutTargets() {
        guard !document.isReadOnly else { return }
        if inkSelectionCount > 0 && owlLassoObjects.isEmpty { canvas?.cutInkSelection(); return }
        guard let (_, items) = owlTransferTargets(), items.allSatisfy({ !$0.owlLocked }),
              owlWriteSelection(asImage: false) else {
            owlNotice("剪切未完成，请检查选区是否跨页或包含锁定对象。原内容已保留")
            return
        }
        owlDeleteTargets()
    }

    func owlSaveTargetsToClipLibrary() { owlRecordClip(history: false) }

    /// Grab (ZoomNotes Grab image): the picked region, ink included, as a picture
    /// on the clipboard, ready to paste as image here or anywhere.
    func owlGrabTargets() {
        guard let (pageID, items) = owlTargets(),
              let page = document.pages.first(where: { $0.id == pageID }) else { return }
        let bounds = items.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
            .intersection(CGRect(origin: .zero, size: page.size))
        guard !bounds.isNull, bounds.width > 1, bounds.height > 1 else { return }
        let assets = document.package.assetsDirectory
        document.perform {
            let ink = await self.document.ink(pageID)
            let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                let width = min(page.size.width * 2, 2400)
                let whole = PageRenderer.image(of: page, ink: ink, assets: assets, width: width, scale: 1)
                let factor = width / max(page.size.width, 1)
                let crop = CGRect(x: bounds.minX * factor, y: bounds.minY * factor,
                                  width: bounds.width * factor, height: bounds.height * factor)
                guard let cg = whole.cgImage?.cropping(to: crop) else { return nil }
                return UIImage(cgImage: cg)
            }.value
            if let image {
                UIPasteboard.general.image = image
                self.owlNotice(String(localized: "已抓图到剪贴板，可粘贴为图片"))
            }
        }
    }

    private func owlClipboardPayload() -> (items: [PageItem], ink: PKDrawing?)? {
        guard let data = UIPasteboard.general.data(forPasteboardType: Self.owlClipboardType),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["version"] == nil || object["version"] as? Int == 1,
              let texts = object["items"] as? [String], !texts.isEmpty else { return nil }
        let parsed: [PageItem] = texts.compactMap { text in
            (try? JSONValue.parse(Data(text.utf8))).flatMap(PageItem.init(json:))
        }
        guard parsed.count == texts.count, Set(parsed.map(\.id)).count == parsed.count else { return nil }
        guard let raw = object["ink"] else { return (parsed, nil) }
        guard let base64 = raw as? String, let bytes = Data(base64Encoded: base64),
              let ink = try? PKDrawing(data: bytes), !ink.strokes.isEmpty else { return nil }
        return (parsed, ink)
    }

    var owlHasObjectClipboard: Bool { UIPasteboard.general.contains(pasteboardTypes: [Self.owlClipboardType]) }

    var owlCanPaste: Bool {
        // Empty system clipboard never implicitly inserts the newest saved clip.
        UIPasteboard.general.contains(pasteboardTypes: [Self.owlClipboardType])
            || UIPasteboard.general.hasImages || UIPasteboard.general.hasStrings
            || canvas?.canPasteInk == true
    }

    /// Paste / paste in place / paste as replacement. Objects from this app land
    /// as objects; a picture or words from elsewhere land as a picture / text box.
    func owlPaste(inPlace: Bool = false, replacing: Bool = false, at drop: OwlClipDrop? = nil) {
        guard !document.isReadOnly else { return }
        let payload = owlClipboardPayload()
        if owlHasObjectClipboard && payload == nil { owlNotice("无法读取剪贴板中的完整选区"); return }
        let pasted = payload?.items ?? []
        let inkOnly = (replacing || inPlace) && payload == nil && InkClipboard.hasInk
        let incomingInk = inkOnly ? InkClipboard.ink() : payload?.ink
        if inkOnly && incomingInk == nil { owlNotice("无法读取剪贴板笔迹，原内容已保留"); return }
        let page: NotebookPage
        let replaced: Set<UUID>
        let centre: CGPoint
        var keptInk: [PKStroke]?
        if replacing {
            let target: (pageID: UUID, items: [PageItem])
            if owlHasLasso, owlSelectionPages.count != 1 {
                owlNotice("跨页选区请分页面替换，原内容已保留")
                return
            }
            if inkSelectionCount > 0, owlLassoObjects.isEmpty, let id = owlInkPageIDs.first {
                target = (id, [])
            } else if let objects = owlTransferTargets() {
                target = objects
            } else {
                owlNotice("请选择同一页上的可编辑内容，原选区已保留")
                return
            }
            guard let source = document.pages.first(where: { $0.id == target.pageID }) else {
                owlNotice("原页面已变化，未替换")
                return
            }
            let layers = OwlLayers.layers(forPage: source, notebook: document.id)
            guard target.items.allSatisfy({ !$0.owlLocked &&
                !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)
            }) else {
                owlNotice("选区含锁定或受保护对象，未替换")
                return
            }
            guard (inkOnly || OwlClipboard.payloadIsSound(pasted)), pasted.allSatisfy({ item in
                guard item.content != .unknown else { return false }
                return [item.assetFile, item.localVideoFile].compactMap { $0 }.allSatisfy { file in
                    guard !file.isEmpty, file != ".", file != "..", !file.contains("/") else { return false }
                    let path = document.package.assetURL(file).path(percentEncoded: false)
                    var directory: ObjCBool = false
                    return FileManager.default.fileExists(atPath: path, isDirectory: &directory)
                        && !directory.boolValue && FileManager.default.isReadableFile(atPath: path)
                }
            }) else {
                owlNotice("替换需要可读取的笔迹或笔记对象，原选区已保留")
                return
            }
            var bounds = target.items.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
            if inkSelectionCount > 0 {
                guard let indices = canvas?.selectedStrokeIndicesForReplacement(pageID: source.id),
                      let drawing = document.loadedInk(source.id),
                      let parts = InkLasso.replacementParts(drawing, selected: indices,
                          tags: OwlLayers.inkLayerMap(of: source), layers: layers) else {
                    owlNotice("笔迹正在编辑、已变化或受保护，未替换")
                    return
                }
                keptInk = parts.kept
                bounds = bounds.union(parts.bounds)
            }
            page = source
            replaced = Set(target.items.map(\.id))
            centre = CGPoint(x: bounds.midX, y: bounds.midY)
        } else if let drop {
            guard let i = document.index(of: drop.pageID) else { owlNotice("原页已移除"); return }
            page = document.pages[i]
            replaced = []
            centre = drop.point
        } else {
            guard let current = shownPage else { return }
            page = current
            replaced = []
            centre = canvas?.visibleCenter(ofPage: currentPage)
                ?? CGPoint(x: current.size.width / 2, y: current.size.height / 2)
        }
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let active = OwlLayers.currentID(notebook: document.id, layers: layers, page: page)
        guard let layer = layers.first(where: { $0.id == active }),
              OwlLayerLogic.isWritable(layer), layer.showsOn(pageID: page.id),
              !layer.isMaster || (incomingInk == nil && !InkClipboard.hasInk) else {
            owlNotice("请先切换到本页可编辑的图层，笔迹不能粘贴到母版")
            return
        }
        if !replacing && !inPlace && pasted.isEmpty && InkClipboard.hasInk {
            if canvas?.pasteInk(at: nil) != true { owlNotice("本页还不能粘贴笔迹") }
            return
        }
        if pasted.isEmpty && incomingInk == nil {
            if let image = UIPasteboard.general.image {
                document.perform { try? await self.addPicture(image) }
            } else if let text = UIPasteboard.general.string, !text.isEmpty {
                var box = TextBox(string: text)
                box.fontSize = 17
                addItem(.text(box), size: CGSize(width: 280, height: box.height(width: 280)),
                        actionName: String(localized: "粘贴"))
            } else {
                owlNotice(String(localized: "剪贴板里没有可粘贴的内容"))
            }
            return
        }
        let action = replacing ? String(localized: "粘贴替换") : String(localized: "粘贴")
        _ = owlPasteItems(pasted, ink: incomingInk, on: page, layerID: active, centre: centre,
                          actionName: action, inPlace: inPlace && !replacing, replaced: replaced, keptInk: keptInk)
    }

    /// Library, history and system paste share geometry, pair and undo rules.
    func owlPasteItems(_ pasted: [PageItem], ink incomingInk: PKDrawing?, on page: NotebookPage,
                       layerID active: UUID, centre: CGPoint, actionName action: String,
                       inPlace: Bool = false, replaced: Set<UUID> = [], keptInk: [PKStroke]? = nil) -> Bool {
        guard !document.isReadOnly, !document.isSetAside, Set(pasted.map(\.id)).count == pasted.count,
              !pasted.isEmpty || incomingInk?.strokes.isEmpty == false else { return false }
        let anchor = pasted.map(\.owlBounds).reduce(incomingInk?.bounds ?? CGRect.null) { $0.union($1) }
        guard anchor.midX.isFinite, anchor.midY.isFinite, centre.x.isFinite, centre.y.isFinite else {
            owlNotice("无法确定粘贴位置，原内容已保留")
            return false
        }
        let shift = inPlace ? CGSize.zero
            : CGSize(width: centre.x - anchor.midX, height: centre.y - anchor.midY)
        var groupMap: [UUID: UUID] = [:]
        var ids: [UUID: UUID] = [:]
        for item in pasted { ids[item.id] = UUID() }
        let copies: [PageItem] = pasted.map { item in
            var copy = item
            copy.id = ids[item.id] ?? UUID()
            if let shot = item.raw["owlVideoShotID"]?.uuidValue {
                copy.raw["owlVideoShotID"] = ids[shot].map { .string($0.uuidString) }
            }
            copy.center = CGPoint(x: item.center.x + shift.width, y: item.center.y + shift.height)
            copy.owlLocked = false
            if let group = item.owlGroupID {
                if groupMap[group] == nil { groupMap[group] = UUID() }
                copy.owlGroupID = groupMap[group]
            }
            copy.raw["layer"] = .string(active.uuidString)
            if let binding = item.owlCellBinding {
                copy.owlCellBinding = ids[binding.tableID].map { ($0, binding.row, binding.col, binding.dx, binding.dy) }
            }
            if var chart = item.owlChart, let table = chart.sourceTableID {
                chart.sourceTableID = ids[table]
                if chart.sourceTableID == nil { chart.sourceCellIDs = [] }
                copy.owlChart = chart
            }
            return OwlConnectorLayout.retargeted(copy, copyIDs: ids, offset: shift)
        }
        if incomingInk != nil || keptInk != nil {
            guard let before = document.loadedInk(page.id) else { owlNotice("请等页面载入后再粘贴"); return false }
            let base = keptInk ?? before.strokes
            let moved = incomingInk?.transformed(using: CGAffineTransform(translationX: shift.width, y: shift.height))
            let added = InkLasso.independentCopies(moved?.strokes ?? [], avoiding: before.strokes)
            guard added.count == (incomingInk?.strokes.count ?? 0), !added.isEmpty || !copies.isEmpty else {
                owlNotice("剪贴板内容不完整，未替换")
                return false
            }
            let joined = PKDrawing(strokes: base + added)
            let next = page.items.filter { !replaced.contains($0.id) } + copies
            let changedItems = replaced.isEmpty && copies.isEmpty ? [:] : [page.id: next]
            guard document.updateLasso(ink: [page.id: joined], items: changedItems, actionName: action) else {
                owlNotice("混合粘贴失败，原内容已保留")
                return false
            }
            if !added.isEmpty {
                canvas?.selectPastedLasso(pageID: page.id, ids: Set(copies.map(\.id)),
                                          strokes: base.count..<joined.strokes.count)
                canvas?.refreshItemViews()
                return true
            }
        } else {
            document.updateItems(onPage: page.id, actionName: action) { items in
                items.removeAll { replaced.contains($0.id) }
                items += copies
            }
        }
        canvas?.clearInkSelection()
        owlReselect(pageID: page.id, ids: Set(copies.map(\.id)))
        canvas?.refreshItemViews()
        return true
    }

    /// Paste as image: whatever is on the clipboard lands as one picture.
    func owlPasteAsImage() {
        guard !document.isReadOnly else { return }
        if let image = UIPasteboard.general.image {
            document.perform { try? await self.addPicture(image) }
            return
        }
        let items = owlClipboardPayload()?.items ?? []
        guard !items.isEmpty, let page = shownPage else {
            owlNotice(String(localized: "剪贴板里没有可粘贴为图片的内容"))
            return
        }
        let bounds = items.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
        let assets = document.package.assetsDirectory
        let image = Self.owlRender(items: items, bounds: bounds, assets: assets)
        guard let image else { return }
        _ = page
        document.perform { try? await self.addPicture(image) }
    }

    // MARK: Duplicate / delete / order

    func owlDuplicateTargets() {
        if owlHasLasso { canvas?.duplicateInkSelection(); return }
        guard let (pageID, targets) = owlTransferTargets(),
              let page = document.pages.first(where: { $0.id == pageID }) else {
            owlNotice(String(localized: "先选中对象再复制"))
            return
        }
        let unlocked = targets
        guard !document.isReadOnly, !unlocked.isEmpty, unlocked.allSatisfy({ !$0.owlLocked }) else { owlNotice(String(localized: "对象已锁定，先解锁")); return }
        var groupMap: [UUID: UUID] = [:]
        var copyIDs: [UUID: UUID] = [:]
        for item in unlocked { copyIDs[item.id] = UUID() }
        // One offset for the whole group preserves relative positions near an edge.
        let offset = CGSize(width: max(0, min(24, page.size.width - (unlocked.map { $0.center.x }.max() ?? 0))),
                            height: max(0, min(24, page.size.height - (unlocked.map { $0.center.y }.max() ?? 0))))
        let copies: [PageItem] = unlocked.map { item in
            // D03: duplicate keeps the video time label jumpable; a pair
            // copied together re-pairs to the copied screenshot.
            var copy = OwlClipboard.duplicate(item)
            copy.id = copyIDs[item.id] ?? copy.id
            copy.center = CGPoint(x: item.center.x + offset.width, y: item.center.y + offset.height)
            if let group = item.owlGroupID {
                if groupMap[group] == nil { groupMap[group] = UUID() }
                copy.owlGroupID = groupMap[group]
            }
            if let shot = copy.raw["owlVideoShotID"]?.uuidValue,
               let remapped = copyIDs[shot] {
                copy.raw["owlVideoShotID"] = .string(remapped.uuidString)
            }
            // Connectors copied with their objects join the copies (E01).
            copy = OwlConnectorLayout.retargeted(copy, copyIDs: copyIDs, offset: offset)
            return copy
        }
        document.updateItems(onPage: pageID, actionName: String(localized: "Duplicate")) { $0 += copies }
        owlReselect(pageID: pageID, ids: Set(copies.map(\.id)))
        canvas?.refreshItemViews()
    }

    /// 原位副本 (D03): same place, new identity, video label kept.
    func owlDuplicateInPlaceTargets() {
        if owlHasLasso { canvas?.duplicateLassoInPlace(); return }
        guard let (pageID, targets) = owlTransferTargets() else {
            owlNotice(String(localized: "先选中对象再复制"))
            return
        }
        let unlocked = targets
        guard !document.isReadOnly, !unlocked.isEmpty, unlocked.allSatisfy({ !$0.owlLocked }) else { owlNotice(String(localized: "对象已锁定，先解锁")); return }
        var groupMap: [UUID: UUID] = [:]
        var copyIDs: [UUID: UUID] = [:]
        for item in unlocked { copyIDs[item.id] = UUID() }
        let copies: [PageItem] = unlocked.map { item in
            var copy = OwlClipboard.duplicate(item)
            copy.id = copyIDs[item.id] ?? copy.id
            if let group = item.owlGroupID {
                if groupMap[group] == nil { groupMap[group] = UUID() }
                copy.owlGroupID = groupMap[group]
            }
            if let shot = copy.raw["owlVideoShotID"]?.uuidValue,
               let remapped = copyIDs[shot] {
                copy.raw["owlVideoShotID"] = .string(remapped.uuidString)
            }
            return OwlConnectorLayout.retargeted(copy, copyIDs: copyIDs, offset: .zero)
        }
        document.updateItems(onPage: pageID, actionName: String(localized: "原位副本")) { $0 += copies }
        owlReselect(pageID: pageID, ids: Set(copies.map(\.id)))
        canvas?.refreshItemViews()
    }

    // MARK: D04 object operations (更多菜单）

    /// Numeric crop (F02): unit-square crop on the selected image.
    func owlApplyCrop(_ crop: CGRect?) {
        guard let (pageID, targets) = owlTargets(),
              let image = targets.first(where: { $0.assetFile != nil }) else { return }
        document.updateItems(onPage: pageID, actionName: String(localized: "数值裁切")) { items in
            for index in items.indices where items[index].id == image.id {
                items[index].crop = crop
            }
        }
        canvas?.refreshItemViews()
    }

    /// 保存切片并继续 (F02 onSaveAndContinue, menu side): the current
    /// crop becomes its own slice beside the original; the original and
    /// its crop stay, so the next slice can be taken straight away.
    /// Each slice is its own undo step.
    func owlSaveCropSlice(crop: CGRect?) {
        guard let (pageID, targets) = owlTargets(),
              let image = targets.first(where: { $0.assetFile != nil }) else {
            owlNotice(String(localized: "先选中一张图片"))
            return
        }
        var slice = OwlClipboard.duplicate(image)
        slice.crop = crop ?? image.crop
        let shown = slice.crop ?? PageItem.wholePicture
        slice.size = CGSize(width: max(image.size.width * shown.width, 24),
                            height: max(image.size.height * shown.height, 24))
        slice.center = CGPoint(x: image.center.x + image.size.width / 2 + slice.size.width / 2 + 16,
                               y: image.center.y)
        document.updateItems(onPage: pageID, actionName: String(localized: "保存裁切切片")) { $0.append(slice) }
        canvas?.refreshItemViews()
        owlNotice(String(localized: "切片已保存到原图右侧，可继续裁下一块"))
    }

    /// 几何拆边： each selected shape becomes one connector per edge.
    func owlSplitTargetsIntoEdges() {
        guard let (pageID, targets) = owlTargets() else { return }
        let shapes = targets.filter { !$0.owlLocked && $0.shape != nil }
        guard !shapes.isEmpty else {
            owlNotice(String(localized: "先选中一个形状再拆边"))
            return
        }
        let ids = Set(shapes.map(\.id))
        let edges = shapes.flatMap { OwlObjectOps.splitIntoEdges($0) }
        guard !edges.isEmpty else {
            owlNotice(String(localized: "这个形状拆不出边"))
            return
        }
        document.updateItems(onPage: pageID, actionName: String(localized: "拆边")) { items in
            items.removeAll { ids.contains($0.id) }
            items += edges
        }
        owlReselect(pageID: pageID, ids: Set(edges.map(\.id)))
        canvas?.refreshItemViews()
        owlNotice(String(localized: "已拆成 \(edges.count) 条边，可逐条移动或删除"))
    }

    /// 绕页中轴镜像 (D04), distinct from flipping in place.
    func owlMirrorTargetsAboutPageAxis(verticalAxis: Bool) {
        guard let (pageID, targets) = owlTargets(),
              let page = document.pages.first(where: { $0.id == pageID }) else { return }
        let ids = Set(targets.filter { !$0.owlLocked }.map(\.id))
        guard !ids.isEmpty else { owlNotice(String(localized: "对象已锁定，先解锁")); return }
        document.updateItems(onPage: pageID,
                             actionName: verticalAxis ? String(localized: "绕页竖轴镜像")
                                                      : String(localized: "绕页横轴镜像")) { items in
            for index in items.indices where ids.contains(items[index].id) {
                items[index] = OwlObjectOps.mirrored(items[index], pageSize: page.size,
                                                     verticalAxis: verticalAxis)
            }
        }
        canvas?.refreshItemViews()
    }

    /// 微移一显示像素 (D04): the step follows display scale and zoom.
    func owlNudgeTargetsOnePixel(dx: Int, dy: Int) {
        guard let step = canvas?.displayPixelInPage else { return }
        owlNudgeTargets(dx: CGFloat(dx) * step, dy: CGFloat(dy) * step)
    }

    /// 文本转个人手写训练 (D04).
    func owlTrainHandwritingFromTargets() {
        let texts = (owlTargets()?.items ?? []).compactMap { $0.text?.string }
        let count = texts.reduce(0) { $0 + OwlHandwritingTraining.train(from: $1) }
        owlNotice(count > 0
            ? String(localized: "已把 \(count) 行加入个人手写训练（共 \(OwlHandwritingTraining.samples.count) 条，只存本机）")
            : String(localized: "先选中文字框再转手写训练"))
    }

    func owlDeleteTargets() {
        if owlHasLasso { canvas?.deleteInkSelection(); return }
        guard let (pageID, targets) = owlTargets() else {
            owlNotice(String(localized: "先选中对象再删除"))
            return
        }
        guard !document.isReadOnly, let index = document.index(of: pageID) else { return }
        let page = document.pages[index], items = page.items
        let removed = OwlVideoItemPairs(items).expanded(Set(targets.map(\.id)))
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        guard items.allSatisfy({ !removed.contains($0.id) || (!$0.owlLocked &&
            !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)) }) else {
            owlNotice("选区或关联的截图、时间卡已锁定，未删除")
            return
        }
        owlClearMulti()
        canvas?.select(nil)
        document.updateItems(onPage: pageID, actionName: String(localized: "Delete")) { items in
            items.removeAll { removed.contains($0.id) }
        }
        canvas?.refreshItemViews()
    }

    /// Move to front / back / one step, keeping the pick's own order.
    func owlOrderTargets(_ move: OwlOrderMove) {
        guard let target = owlTargets(), let i = document.index(of: target.pageID) else { return }
        let orderLayers = OwlLayers.layers(forPage: document.pages[i], notebook: document.id)
        owlMutateTargets(String(localized: "调整顺序")) { items, ids in
            switch move {
            case .front:
                let picked = items.filter { ids.contains($0.id) }
                items.removeAll { ids.contains($0.id) }
                items += picked
            case .back:
                let picked = items.filter { ids.contains($0.id) }
                items.removeAll { ids.contains($0.id) }
                items = picked + items
            case .forward, .backward:
                let step = move == .forward ? 1 : -1
                let order = step > 0 ? Array(items.indices.reversed()) : Array(items.indices)
                for index in order where ids.contains(items[index].id) {
                    let target = index + step
                    guard items.indices.contains(target), !ids.contains(items[target].id) else { continue }
                    // D04 跨层排序禁止： swapping past another layer's
                    // object is refused; 移到图层 is the way to change layer.
                    let mine = OwlLayerLogic.resolve(tagged: items[index].raw["layer"]?.stringValue, in: orderLayers)?.id
                    let theirs = OwlLayerLogic.resolve(tagged: items[target].raw["layer"]?.stringValue, in: orderLayers)?.id
                    if let refusal = OwlObjectOps.reorderRefusal(itemLayer: mine,
                                                                 neighbourLayer: theirs) {
                        owlNotice(refusal)
                        continue
                    }
                    items.swapAt(index, target)
                }
            }
        }
    }

    // MARK: Group / lock

    func owlGroupTargets() {
        guard let (_, targets) = owlTargets(), targets.count > 1 else {
            owlNotice(String(localized: "先选中两个以上对象再成组（全选或按类型过滤）"))
            return
        }
        let group = UUID()
        owlMutateTargets(String(localized: "成组")) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                items[index].owlGroupID = group
            }
        }
        owlNotice(String(localized: "已成组，选中其中一个即选中整组"))
    }

    func owlUngroupTargets() {
        owlMutateTargets(String(localized: "取消组")) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                items[index].owlGroupID = nil
            }
        }
    }

    func owlSetLocked(_ locked: Bool) {
        owlMutateTargets(locked ? String(localized: "锁定") : String(localized: "解锁"),
                         includingLocked: true) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                items[index].owlLocked = locked
            }
        }
        if locked { owlClearMulti() }
    }

    func owlUnlockAll() {
        guard let page = shownPage else { return }
        document.updateItems(onPage: page.id, actionName: String(localized: "解锁所有")) { items in
            for index in items.indices { items[index].owlLocked = false }
        }
        canvas?.refreshItemViews()
        owlNotice(String(localized: "本页对象已全部解锁"))
    }

    // MARK: Transform: flip / rotate / nudge / align / distribute / size

    func owlFlipTargets(horizontal: Bool) {
        if owlHasLasso { canvas?.mirrorLasso(horizontal: horizontal); return }
        guard let (_, targets) = owlTargets() else { return }
        let bounds = targets.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
        owlMutateTargets(horizontal ? "水平翻转" : "垂直翻转", geometry: true) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                if horizontal { items[index].center.x = 2 * bounds.midX - items[index].center.x }
                else { items[index].center.y = 2 * bounds.midY - items[index].center.y }
                items[index].owlReflect(horizontal: horizontal)
            }
        }
    }

    func owlRotateTargets(degrees: CGFloat) {
        let radians = degrees * .pi / 180
        if owlHasLasso { canvas?.rotateLasso(radians: radians); return }
        owlMutateTargets(String(localized: "旋转"), geometry: true) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                items[index].rotation += radians
            }
        }
    }

    func owlSetRotation(degrees: CGFloat) {
        owlMutateTargets(String(localized: "旋转"), geometry: true) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                items[index].rotation = degrees * .pi / 180
            }
        }
    }

    /// Nudge 1 pixel (ZoomNotes Transform), or further with a bigger step.
    func owlNudgeTargets(dx: CGFloat, dy: CGFloat) {
        if owlHasLasso { canvas?.nudgeLasso(dx: dx, dy: dy); return }
        owlMutateTargets(String(localized: "微移"), geometry: true) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                items[index].center.x += dx
                items[index].center.y += dy
            }
        }
    }

    enum OwlAlign { case left, centreH, right, top, centreV, bottom }

    func owlAlignTargets(_ align: OwlAlign) {
        guard let (_, targets) = owlTargets(), targets.count > 1 else {
            owlNotice(String(localized: "对齐需要选中两个以上对象"))
            return
        }
        let bounds = targets.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
        owlMutateTargets(String(localized: "对齐"), geometry: true) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                let box = items[index].owlBounds
                switch align {
                case .left: items[index].center.x += bounds.minX - box.minX
                case .centreH: items[index].center.x += bounds.midX - box.midX
                case .right: items[index].center.x += bounds.maxX - box.maxX
                case .top: items[index].center.y += bounds.minY - box.minY
                case .centreV: items[index].center.y += bounds.midY - box.midY
                case .bottom: items[index].center.y += bounds.maxY - box.maxY
                }
            }
        }
    }

    /// 等距分布 (D04): the first and last objects stay exactly where
    /// they are and the *net gaps* between neighbours come out equal —
    /// not the centres, which leaves unequal gaps whenever the objects
    /// differ in size. With the span from the first object's near edge
    /// to the last object's far edge fixed:
    ///     gap = (span - sum of sizes) / (count - 1)
    /// and each object is laid after the previous one plus that gap, so
    /// the last object's far edge lands back on the span's end. A locked
    /// or layer-protected object cannot move, so it is left out of the
    /// reckoning entirely rather than silently breaking the equality.
    /// One undo step through `owlMutateTargets`, as before.
    func owlDistributeTargets(horizontal: Bool) {
        guard let target = owlTargets(), let index = document.index(of: target.pageID) else { return }
        let layers = OwlLayers.layers(forPage: document.pages[index], notebook: document.id)
        let movable = target.items.filter {
            !$0.owlLocked && !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers)
        }
        guard movable.count > 2 else {
            owlNotice(String(localized: "分布需要选中三个以上未锁定对象"))
            return
        }
        let sorted = movable.sorted { horizontal ? $0.center.x < $1.center.x : $0.center.y < $1.center.y }
        guard let first = sorted.first, let last = sorted.last else { return }
        func near(_ item: PageItem) -> CGFloat { horizontal ? item.owlBounds.minX : item.owlBounds.minY }
        func far(_ item: PageItem) -> CGFloat { horizontal ? item.owlBounds.maxX : item.owlBounds.maxY }
        func size(_ item: PageItem) -> CGFloat { horizontal ? item.owlBounds.width : item.owlBounds.height }
        let span = far(last) - near(first)
        let gap = (span - sorted.reduce(0) { $0 + size($1) }) / CGFloat(sorted.count - 1)
        var places: [UUID: CGFloat] = [:]
        var cursor = near(first)
        for item in sorted {
            // Shift the centre by however far its near edge must move;
            // the first shift is 0 and the last lands on its own place.
            let shift = cursor - near(item)
            places[item.id] = (horizontal ? item.center.x : item.center.y) + shift
            cursor += size(item) + gap
        }
        owlMutateTargets(horizontal ? String(localized: "水平分布") : String(localized: "垂直分布"), geometry: true) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                guard let place = places[items[index].id] else { continue }
                if horizontal { items[index].center.x = place } else { items[index].center.y = place }
            }
        }
    }

    /// Align as grid (ZoomNotes Align): rows of near-square count, evenly spaced.
    func owlGridTargets() {
        guard let (_, targets) = owlTargets(), targets.count > 1 else { return }
        let bounds = targets.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
        let columns = max(1, Int(ceil(sqrt(Double(targets.count)))))
        let rows = Int(ceil(Double(targets.count) / Double(columns)))
        let cellW = bounds.width / CGFloat(columns), cellH = bounds.height / CGFloat(rows)
        var places: [UUID: CGPoint] = [:]
        for (index, item) in targets.enumerated() {
            places[item.id] = CGPoint(x: bounds.minX + cellW * (CGFloat(index % columns) + 0.5),
                                      y: bounds.minY + cellH * (CGFloat(index / columns) + 0.5))
        }
        owlMutateTargets(String(localized: "网格对齐"), geometry: true) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                if let place = places[items[index].id] { items[index].center = place }
            }
        }
    }

    /// Size by numbers (ZoomNotes Size): the pick's box becomes width × height,
    /// each member scaling about the box centre; aspect can be locked.
    var owlSelectionSize: CGSize? {
        if owlHasLasso { return canvas?.lassoSize }
        guard let (_, items) = owlTargets() else { return nil }
        return items.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }.size
    }

    func owlResizeTargets(width: CGFloat?, height: CGFloat?, lockAspect: Bool,
                          last: OwlSelectionGeometry.Axis = .width) {
        guard let size = owlSelectionSize,
              let factors = OwlSelectionGeometry.factors(from: size, width: width, height: height,
                                                         locked: lockAspect, last: last) else {
            owlNotice("尺寸无效或超出缩放范围，未改变选区")
            return
        }
        if owlHasLasso { canvas?.scaleLasso(factors); return }
        guard let (_, targets) = owlTargets() else { return }
        let bounds = targets.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
        owlMutateTargets("尺寸更改", geometry: true) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                let old = items[index].center
                items[index].center = CGPoint(x: bounds.midX + (old.x - bounds.midX) * factors.width,
                                              y: bounds.midY + (old.y - bounds.midY) * factors.height)
                items[index].owlScaleContent(factors)
            }
        }
    }

    // MARK: Layers

    /// Objects and lasso-caught ink alike (see `EditorSession.setSelectedLayer`).
    func owlMoveTargetsToLayer(_ layerID: UUID) {
        _ = setSelectedLayer(layerID)
    }

    func owlMoveTargetsToCurrentLayer() {
        if let layer = owlCurrentLayer { owlMoveTargetsToLayer(layer.id) }
    }

    /// Duplicate current layer / flatten unlocked layers (ZoomNotes Layers).
    func owlDuplicateCurrentLayer() {
        guard let page = shownPage else { return }
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let current = OwlLayers.currentID(notebook: document.id, layers: layers, page: page)
        guard !document.isReadOnly, layers.contains(where: { $0.id == current && $0.acceptsPageEdits }) else {
            owlNotice("请先选择可见、未锁定的普通图层")
            return
        }
        guard page.inkHash == nil || document.loadedInk(page.id) != nil else {
            owlNotice("请等当前页笔迹载入后再复制图层")
            return
        }
        let source = page.items.filter {
            OwlLayerLogic.resolve(tagged: $0.raw["layer"]?.stringValue, in: layers)?.id == current
        }
        let ink = document.loadedInk(page.id)
        let map = OwlLayers.inkLayerMap(of: page)
        let sourceStrokes = ink?.strokes.filter {
            OwlLayerLogic.resolve(tagged: map[OwlLayers.strokeKey($0)], in: layers)?.id == current
        } ?? []
        guard !source.isEmpty || !sourceStrokes.isEmpty else {
            owlNotice(String(localized: "当前图层在本页没有内容")); return
        }
        var copy = OwlLayer(name: (layers.first { $0.id == current }?.name ?? "图层") + " 副本")
        copy.opacity = layers.first { $0.id == current }?.opacity ?? 1
        guard document.duplicateLayer(copy, on: page.id, source: source, strokes: sourceStrokes) else {
            owlNotice("图层内容发生变化，未复制")
            return
        }
        canvas?.refreshItemViews()
        owlNotice(String(localized: "已复制当前图层（\(source.count) 个对象、\(sourceStrokes.count) 笔墨迹）"))
    }

    func owlFlattenUnlockedLayers() {
        guard let page = shownPage, !document.isReadOnly else { return }
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let current = OwlLayers.currentID(notebook: document.id, layers: layers, page: page)
        guard layers.contains(where: { $0.id == current && $0.acceptsPageEdits }) else {
            owlNotice(String(localized: "请先选中可见、未锁定的普通图层"))
            return
        }
        guard let ink = document.loadedInk(page.id) else {
            owlNotice(String(localized: "墨迹仍在加载，请稍后重试"))
            return
        }
        let map = OwlLayers.inkLayerMap(of: page)
        let keys = ink.strokes.map(OwlLayers.strokeKey).filter { key in
            guard let layer = OwlLayerLogic.resolve(tagged: map[key], in: layers) else { return false }
            return layer.acceptsPageEdits && layer.id != current
        }
        let allowed = PageItem.owlPageEditIDs(page.items, layers: layers)
        let moving = Set(page.items.filter {
            allowed.contains($0.id) &&
            OwlLayerLogic.resolve(tagged: $0.raw["layer"]?.stringValue, in: layers)?.id != current
        }.map(\.id))
        guard !keys.isEmpty || !moving.isEmpty else {
            owlNotice(String(localized: "本页没有可合并的内容"))
            return
        }
        let name = String(localized: "合并未锁定图层")
        document.undoManager.beginUndoGrouping()
        if !moving.isEmpty {
            document.updateItems(onPage: page.id, actionName: name) { items in
                for index in items.indices where moving.contains(items[index].id) {
                    items[index].raw["layer"] = .string(current.uuidString)
                }
            }
        }
        if !keys.isEmpty {
            document.setInkLayer(keysByPage: [page.id: keys], to: current, actionName: name)
        }
        document.undoManager.endUndoGrouping()
        canvas?.refreshItemViews()
        owlNotice(String(localized: "本页可编辑的内容已合并到当前层"))
    }
}

enum OwlOrderMove { case front, back, forward, backward }

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension OwlLayer {
    var acceptsPageEdits: Bool { visible && !locked && !isMaster }
}

extension PageItem {
    /// Never sever a screenshot pair or group when one member is protected.
    static func owlPageEditIDs(_ items: [PageItem], layers: [OwlLayer], hiddenOnly: Bool = false) -> Set<UUID> {
        let pairs = OwlVideoItemPairs(items)
        var blocked = Set<UUID>()
        var groups: [UUID: [UUID]] = [:]
        var members: [UUID: UUID] = [:]
        var ids = Set<UUID>()
        for item in items {
            if let group = item.owlGroupID {
                groups[group, default: []].append(item.id)
                members[item.id] = group
            }
            guard ids.insert(item.id).inserted, item.content != .unknown, !item.isPDFLink, !item.owlLocked,
                  let layer = OwlLayerLogic.resolve(tagged: item.raw["layer"]?.stringValue, in: layers),
                  !layer.locked, !layer.isMaster, layer.visible != hiddenOnly else {
                blocked.insert(item.id)
                continue
            }
        }
        var pending = Array(blocked)
        while let id = pending.popLast() {
            if let peer = pairs.companion(of: id), blocked.insert(peer).inserted { pending.append(peer) }
            if let group = members[id], let children = groups.removeValue(forKey: group) {
                for child in children where blocked.insert(child).inserted { pending.append(child) }
            }
        }
        return ids.subtracting(blocked)
    }
}
