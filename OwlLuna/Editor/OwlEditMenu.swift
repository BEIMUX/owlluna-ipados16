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
            guard items.count == owlMultiIDs.count else { return nil }
            return (pageID, items)
        }
        guard owlMultiIDs.isEmpty, let selection, let page = document.pages.first(where: { $0.id == selection.pageID }),
              let item = page.items.first(where: { $0.id == selection.itemID }) else { return nil }
        if let group = item.owlGroupID {
            let members = page.items.filter { $0.owlGroupID == group }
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

// MARK: - Rendering the pick, and baking picture edits into files

extension EditorSession {
    /// The pick drawn on transparency, at twice page size.
    nonisolated static func owlRender(items: [PageItem], bounds: CGRect, assets: URL, ink: PKDrawing? = nil,
                                      maximumPixels: CGFloat = 2400) -> UIImage? {
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 1, bounds.height > 1 else { return nil }
        let scale = min(2, maximumPixels / max(bounds.width, bounds.height))
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let format = UIGraphicsImageRendererFormat(scale: 1, opaque: false)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            ctx.translateBy(x: -bounds.minX * scale, y: -bounds.minY * scale)
            ctx.scaleBy(x: scale, y: scale)
            // The context already maps page points into this crop. Keep
            // free connector ends, table anchors and centres in page space.
            PageItemRenderer.draw(items, pageSize: bounds.size, assets: assets, in: ctx, size: bounds.size)
            if let ink { ink.image(from: bounds, scale: scale).draw(in: bounds) }
            if items.contains(where: \.isOverInk) {
                PageItemRenderer.draw(items, pageSize: bounds.size, assets: assets, in: ctx, size: bounds.size, overInk: true)
            }
        }
    }

    func owlRenderTargets(_ done: @escaping (UIImage?) -> Void) {
        guard let (_, items) = owlTargets() else { done(nil); return }
        let bounds = items.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
        let assets = document.package.assetsDirectory
        Task.detached(priority: .userInitiated) {
            let image = Self.owlRender(items: items, bounds: bounds, assets: assets)
            await MainActor.run { done(image) }
        }
    }

    static func owlFlipped(_ image: UIImage, horizontal: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat(scale: image.scale, opaque: false)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            let ctx = context.cgContext
            if horizontal {
                ctx.translateBy(x: image.size.width, y: 0)
                ctx.scaleBy(x: -1, y: 1)
            } else {
                ctx.translateBy(x: 0, y: image.size.height)
                ctx.scaleBy(x: 1, y: -1)
            }
            image.draw(at: .zero)
        }
    }

    /// Rewrites a picture item's file through `change`, keeping its place and crop
    /// cleared (the new file already shows what was shown).
    func owlBakeImage(itemID: UUID, actionName: String = String(localized: "编辑图片"),
                      _ change: @escaping (UIImage) -> UIImage?) {
        guard let (pageID, items) = owlTargets(),
              let item = items.first(where: { $0.id == itemID }) ?? selectedItem,
              let file = item.assetFile, !item.owlLocked else { return }
        let url = document.package.assetURL(file)
        let crop = item.crop
        document.perform {
            let baked = await Task.detached(priority: .userInitiated) { () -> Data? in
                guard var image = UIImage(contentsOfFile: url.path(percentEncoded: false)) else { return nil }
                if let crop, let cg = image.cgImage,
                   let cut = cg.cropping(to: PageItemRenderer.pixels(of: crop, width: cg.width, height: cg.height)) {
                    image = UIImage(cgImage: cut, scale: image.scale, orientation: image.imageOrientation)
                }
                guard let changed = change(image) else { return nil }
                return changed.pngData()
            }.value
            guard let baked, let newFile = try? await self.document.package.writeAsset(baked, ext: "png") else {
                self.owlNotice(String(localized: "图片处理失败"))
                return
            }
            self.document.updateItems(onPage: pageID, actionName: actionName) { items in
                guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
                items[index].content = .image(file: newFile)
                items[index].crop = nil
            }
            self.canvas?.refreshItemViews()
        }
    }

    func owlBakeSelectedImage(actionName: String = String(localized: "编辑图片"),
                              _ change: @escaping (UIImage) -> UIImage?) {
        guard let item = selectedItem, item.assetFile != nil else {
            owlNotice(String(localized: "先选中一张图片"))
            return
        }
        owlBakeImage(itemID: item.id, actionName: actionName, change)
    }

    /// Merge to image / group to image / replace with image (ZoomNotes): the pick
    /// becomes one picture where it stood. Group-to-image keeps the group mark.
    func owlMergeTargetsToImage(grouped: Bool = false) {
        guard let (pageID, items) = owlTargets() else { return }
        let bounds = items.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
        let ids = Set(items.filter { !$0.owlLocked }.map(\.id))
        guard !ids.isEmpty else { owlNotice(String(localized: "对象已锁定，先解锁")); return }
        owlRenderTargets { image in
            guard let image, let data = image.pngData() else { return }
            self.document.perform {
                guard let file = try? await self.document.package.writeAsset(data, ext: "png") else { return }
                var picture = PageItem(content: .image(file: file),
                                       center: CGPoint(x: bounds.midX, y: bounds.midY), size: bounds.size)
                if grouped { picture.owlGroupID = UUID() }
                guard self.tagCurrentLayer(&picture, onPage: pageID) else {
                    try? FileManager.default.removeItem(at: self.document.package.assetURL(file))
                    return
                }
                self.document.updateItems(onPage: pageID, actionName: String(localized: "合并为图片")) { items in
                    items.removeAll { ids.contains($0.id) }
                    items.append(picture)
                }
                self.owlReselect(pageID: pageID, ids: [picture.id])
                self.canvas?.refreshItemViews()
            }
        }
    }

    /// Make shadow / extrusion image: the pick's silhouette offset behind itself.
    func owlShadowImage(extrusion: Bool) {
        guard let (pageID, items) = owlTargets() else { return }
        let bounds = items.map(\.owlBounds).reduce(CGRect.null) { $0.union($1) }
            .insetBy(dx: -24, dy: -24)
        owlRenderTargets { image in
            guard let image else { return }
            let format = UIGraphicsImageRendererFormat(scale: 1, opaque: false)
            let canvas = CGSize(width: image.size.width + 48, height: image.size.height + 48)
            let composed = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
                let ctx = context.cgContext
                let steps = extrusion ? 10 : 1
                for step in stride(from: steps, through: 1, by: -1) {
                    ctx.saveGState()
                    ctx.setShadow(offset: CGSize(width: step * 2, height: step * 2),
                                  blur: extrusion ? 1 : 8,
                                  color: UIColor.black.withAlphaComponent(extrusion ? 0.35 : 0.45).cgColor)
                    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                    image.draw(at: CGPoint(x: 24, y: 24))
                    ctx.endTransparencyLayer()
                    ctx.restoreGState()
                }
                image.draw(at: CGPoint(x: 24, y: 24))
            }
            guard let data = composed.pngData() else { return }
            self.document.perform {
                guard let file = try? await self.document.package.writeAsset(data, ext: "png") else { return }
                var picture = PageItem(content: .image(file: file),
                                       center: CGPoint(x: bounds.midX, y: bounds.midY), size: bounds.size)
                guard self.tagCurrentLayer(&picture, onPage: pageID) else {
                    try? FileManager.default.removeItem(at: self.document.package.assetURL(file))
                    return
                }
                self.document.updateItems(onPage: pageID,
                                          actionName: extrusion ? String(localized: "生成挤出图片") : String(localized: "生成投影图片")) {
                    $0.append(picture)
                }
                self.owlReselect(pageID: pageID, ids: [picture.id])
                self.canvas?.refreshItemViews()
            }
            _ = items
        }
    }

    /// Calculate length: the pick's outlines added up, in page points.
    func owlCalculateLength() {
        guard let (_, items) = owlTargets() else { return }
        let total = items.reduce(CGFloat(0)) { $0 + 2 * ($1.size.width + $1.size.height) }
        let text = String(format: "%.0f pt", total)
        UIPasteboard.general.string = text
        owlNotice(String(localized: "选中对象轮廓总长约 \(text)（已拷到剪贴板）"))
    }

    // MARK: Comment

    /// Adds or edits the comment on the selected object: a bubble text box beside
    /// it (so it shows on the page and in HTML export), tied to the object.
    func owlSetComment(_ text: String) {
        guard let selection = owlSingleTarget, let item = selectedItem else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        document.updateItems(onPage: selection.pageID, actionName: String(localized: "评论")) { items in
            guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
            items[index].owlComment = trimmed
            items.removeAll { $0.raw["owlCommentFor"]?.uuidValue == selection.itemID }
            guard !trimmed.isEmpty else { return }
            var box = TextBox(string: "💬 " + trimmed)
            box.fontSize = 14
            box.highlight = .yellow
            let width: CGFloat = 220
            var bubble = PageItem(content: .text(box),
                                  center: CGPoint(x: item.center.x + item.size.width / 2 + width / 2 + 12,
                                                  y: item.center.y - item.size.height / 2 + 20),
                                  size: CGSize(width: width, height: box.height(width: width)))
            bubble.raw["owlCommentFor"] = .string(selection.itemID.uuidString)
            bubble.raw["layer"] = items[index].raw["layer"]
            items.append(bubble)
        }
        canvas?.refreshItemViews()
    }

    // MARK: Symbols from the pick

    /// Overwrite symbol: the pick replaces a saved symbol's stored object.
    func owlOverwriteSymbol(_ symbolID: UUID) {
        guard let (_, items) = owlTargets(), items.count == 1,
              let data = try? items[0].json.serialized(pretty: false) else {
            owlNotice(String(localized: "覆盖符号需要只选中一个对象"))
            return
        }
        OwlSymbolSets.overwrite(symbolID: symbolID, itemJSON: String(decoding: data, as: UTF8.self))
        owlNotice(String(localized: "符号已更新"))
    }

    // MARK: Text and table operations

    func owlMergeSelectedText() {
        guard !document.isReadOnly, !document.isSetAside,
              let (pageID, items) = owlTargets(),
              let pageIndex = document.index(of: pageID) else { return }
        let layers = OwlLayers.layers(forPage: document.pages[pageIndex], notebook: document.id)
        let boxes = items.compactMap { item in item.text.map { (item, $0) } }
        guard boxes.count > 1 else { owlNotice(String(localized: "先选中两个以上文字框")); return }
        guard boxes.allSatisfy({ !$0.0.owlLocked && !OwlLayerLogic.isProtected(tagged: $0.0.raw["layer"]?.stringValue, in: layers) }) else {
            owlNotice(String(localized: "选中的文字框包含已锁定或受保护图层项，未合并"))
            return
        }
        let ids = Set(boxes.map { $0.0.id })
        var merged = boxes[0].1
        merged.string = boxes.map { $0.1.string }.joined(separator: "\n")
        let bounds = boxes.map { $0.0.owlBounds }.reduce(CGRect.null) { $0.union($1) }
        var item = boxes[0].0
        item.id = UUID()
        item.content = .text(merged)
        item.center = CGPoint(x: bounds.midX, y: bounds.midY)
        item.size = CGSize(width: bounds.width, height: merged.height(width: bounds.width))
        document.updateItems(onPage: pageID, actionName: String(localized: "合并文字")) { items in
            items.removeAll { ids.contains($0.id) }
            items.append(item)
        }
        owlReselect(pageID: pageID, ids: [item.id])
        canvas?.refreshItemViews()
    }

    /// Writing into cells turns Has text on, so the words show on the page.
    func owlTurnTableTextOn() {
        guard let selection = owlSingleTarget, let item = selectedItem, item.table != nil,
              !OwlTableStyle(item: item).hasText else { return }
        var style = OwlTableStyle(item: item)
        style.hasText = true
        updateSelectedTableStyle(style)
    }

    /// Numbers the pick holds: table cells (Has text on) and text boxes.
    private func owlSelectedNumbers() -> [Double] {
        guard let (_, items) = owlTargets() else { return [] }
        var numbers: [Double] = []
        for item in items {
            if let table = item.table, OwlTableStyle(item: item).hasText {
                numbers += table.cells.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            } else if let box = item.text {
                numbers += box.string.split(whereSeparator: { $0.isWhitespace || $0 == "," })
                    .compactMap { Double($0) }
            }
        }
        return numbers
    }

    func owlSumSelectedNumbers() {
        owlSumNumbersE()
    }

    /// Plot selected numbers: a chart object with axis, labels, palette
    /// and data binding; a pie refuses negative/all-zero data.
    func owlPlotSelectedNumbers(kind: String) {
        owlCreateChart(kind: OwlChartSpec.Kind(rawValue: kind) ?? .bar)
    }

    /// Number table cells: header row untouched; start/layout choices
    /// live in the E03 section of the Edit Menu.
    func owlNumberTableCells(dates: Bool) {
        owlNumberTableE(start: 1, dates: dates, startDate: .now,
                        byColumn: false, calendar: false)
    }

    /// Extract table text: each filled cell becomes a text box over the table.
    func owlExtractTableText() {
        guard let selection = owlSingleTarget, let item = selectedItem, let table = item.table else {
            owlNotice(String(localized: "先选中一张表格"))
            return
        }
        guard OwlTableStyle(item: item).hasText else {
            owlNotice(String(localized: "这张表关了「文字入表」，先在表格面板打开再提取"))
            return
        }
        let cellW = item.size.width / CGFloat(table.cols)
        let cellH = item.size.height / CGFloat(table.rows)
        var boxes: [PageItem] = []
        for row in 0..<table.rows {
            for col in 0..<table.cols {
                let text = table.cell(row: row, col: col)
                guard !text.isEmpty else { continue }
                var box = TextBox(string: text)
                box.fontSize = 14
                var placed = PageItem(content: .text(box),
                                      center: CGPoint(x: item.center.x - item.size.width / 2 + cellW * (CGFloat(col) + 0.5),
                                                      y: item.center.y - item.size.height / 2 + cellH * (CGFloat(row) + 0.5)),
                                      size: CGSize(width: cellW, height: box.height(width: cellW)))
                tagCurrentLayer(&placed)
                boxes.append(placed)
            }
        }
        guard !boxes.isEmpty else { owlNotice(String(localized: "表格里没有文字")); return }
        document.updateItems(onPage: selection.pageID, actionName: String(localized: "提取表格文字")) { $0 += boxes }
        owlReselect(pageID: selection.pageID, ids: Set(boxes.map(\.id)))
        canvas?.refreshItemViews()
    }

    /// Insert table text: text boxes overlapping the selected table move into its cells.
    func owlInsertTableText() {
        guard let (pageID, items) = owlTargets(),
              let tableItem = items.first(where: { $0.table != nil }),
              var table = tableItem.table,
              let page = document.pages.first(where: { $0.id == pageID }) else {
            owlNotice(String(localized: "先选中表格和要放入的文字"))
            return
        }
        let cellW = tableItem.size.width / CGFloat(table.cols)
        let cellH = tableItem.size.height / CGFloat(table.rows)
        var consumed: Set<UUID> = []
        for item in page.items where item.id != tableItem.id {
            guard let box = item.text, tableItem.owlBounds.contains(item.center) else { continue }
            let col = min(max(Int((item.center.x - (tableItem.center.x - tableItem.size.width / 2)) / cellW), 0), table.cols - 1)
            let row = min(max(Int((item.center.y - (tableItem.center.y - tableItem.size.height / 2)) / cellH), 0), table.rows - 1)
            let existing = table.cell(row: row, col: col)
            table.setCell(row: row, col: col, existing.isEmpty ? box.string : existing + "\n" + box.string)
            consumed.insert(item.id)
        }
        guard !consumed.isEmpty else { owlNotice(String(localized: "表格上没有重叠的文字框")); return }
        owlTurnTableTextOn()
        let filled = table
        document.updateItems(onPage: pageID, actionName: String(localized: "文字入表")) { items in
            items.removeAll { consumed.contains($0.id) }
            if let index = items.firstIndex(where: { $0.id == tableItem.id }) {
                items[index].content = .table(filled)
            }
        }
        owlReselect(pageID: pageID, ids: [tableItem.id])
        canvas?.refreshItemViews()
    }

    // MARK: Style: use style of selected / apply style to selected

    /// Use style of selected: the pen in hand takes the selected text's colour
    /// and a width from its type size (ZoomNotes Style).
    func owlUseStyleOfSelected() {
        guard let item = selectedItem, let box = item.text else {
            owlNotice(String(localized: "选中文字框后可取它的样式到当前笔"))
            return
        }
        let toolbox = Toolbox.shared
        guard let pen = toolbox.pen else {
            owlNotice(String(localized: "先拿起一支笔"))
            return
        }
        let rgb: (CGFloat, CGFloat, CGFloat) = switch box.tint {
        case .ink: (0.11, 0.13, 0.19)
        case .slate: (0.43, 0.45, 0.49)
        case .brown: (0.48, 0.32, 0.19)
        case .tomato: (0.85, 0.25, 0.18)
        case .orange: (0.85, 0.42, 0.08)
        case .mustard: (0.66, 0.48, 0.04)
        case .moss: (0.30, 0.55, 0.30)
        case .teal: (0.08, 0.48, 0.47)
        case .cobalt: (0.15, 0.35, 0.85)
        case .sky: (0.18, 0.50, 0.72)
        case .plum: (0.50, 0.25, 0.55)
        case .pink: (0.76, 0.26, 0.49)
        }
        let colour = UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        toolbox.changePen(pen.id) { preset in
            preset.setTint(ToolPreset.bytes(of: colour))
            preset.width = min(max(Double(box.fontSize) / 6, 0.5), 24)
        }
        owlNotice(String(localized: "当前笔已取用选中文字的样式"))
    }

    /// Apply style to selected: the pen's colour (nearest text tint) and width
    /// land on the selected text / table line colour.
    func owlApplyStyleToSelected() {
        guard let pen = Toolbox.shared.pen else {
            owlNotice(String(localized: "先拿起一支笔"))
            return
        }
        let colour = ToolPreset.uiColor(pen.tint)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        colour.getRed(&r, green: &g, blue: &b, alpha: &a)
        let tints: [(TextBox.Tint, (CGFloat, CGFloat, CGFloat))] = [
            (.ink, (0.11, 0.13, 0.19)), (.slate, (0.43, 0.45, 0.49)),
            (.brown, (0.48, 0.32, 0.19)), (.tomato, (0.85, 0.25, 0.18)),
            (.orange, (0.85, 0.42, 0.08)), (.mustard, (0.66, 0.48, 0.04)),
            (.moss, (0.30, 0.55, 0.30)), (.teal, (0.08, 0.48, 0.47)),
            (.cobalt, (0.15, 0.35, 0.85)), (.sky, (0.18, 0.50, 0.72)),
            (.plum, (0.50, 0.25, 0.55)), (.pink, (0.76, 0.26, 0.49)),
        ]
        let nearest = tints.min {
            pow($0.1.0 - r, 2) + pow($0.1.1 - g, 2) + pow($0.1.2 - b, 2)
                < pow($1.1.0 - r, 2) + pow($1.1.1 - g, 2) + pow($1.1.2 - b, 2)
        }?.0 ?? .ink
        owlMutateTargets(String(localized: "应用当前样式")) { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                if case .text(var box) = items[index].content {
                    box.tint = nearest
                    box.fontSize = min(max(CGFloat(pen.width) * 6, TextBox.fontSizes.lowerBound),
                                       TextBox.fontSizes.upperBound)
                    items[index].content = .text(box)
                    items[index] = items[index].fittedToText()
                } else if items[index].table != nil {
                    items[index].raw["owlTableLine"] = .string(String(format: "%08X", pen.tint))
                }
            }
        }
    }

    // MARK: Page operations

    /// Clear page: everything not locked (directly or by layer) goes.
    func owlClearPage() {
        guard let page = shownPage, !document.isReadOnly else { return }
        // Never schedule a destructive edit after loading: the user could
        // switch pages or start writing between the request and completion.
        guard let ink = document.loadedInk(page.id) else {
            owlNotice(String(localized: "墨迹仍在加载，请稍后重试"))
            return
        }
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let map = OwlLayers.inkLayerMap(of: page)
        let allowed = PageItem.owlPageEditIDs(page.items, layers: layers)
        let kept = ink.strokes.filter {
            OwlLayerLogic.resolve(tagged: map[OwlLayers.strokeKey($0)], in: layers)?.acceptsPageEdits != true
        }
        let remaining = page.items.filter { !allowed.contains($0.id) }
        guard !allowed.isEmpty || kept.count < ink.strokes.count else {
            owlNotice(String(localized: "本页没有可清除的内容"))
            return
        }
        owlClearMulti()
        canvas?.select(nil)
        canvas?.clearInkSelection()
        guard document.updateLasso(
            ink: kept.count == ink.strokes.count ? [:] : [page.id: PKDrawing(strokes: kept)],
            items: allowed.isEmpty ? [:] : [page.id: remaining],
            actionName: String(localized: "清空本页")
        ) else { return }
        canvas?.refreshItemViews()
        owlNotice(kept.isEmpty && remaining.isEmpty
            ? String(localized: "本页已清空（对象与墨迹，可撤销）")
            : String(localized: "已清除可编辑内容，其余内容保留"))
    }

    func owlResetHidden() {
        guard let page = shownPage, !document.isReadOnly else { return }
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let current = OwlLayers.currentID(notebook: document.id, layers: layers, page: page)
        guard layers.contains(where: { $0.id == current && $0.acceptsPageEdits }) else {
            owlNotice(String(localized: "请先选中可见、未锁定的普通图层"))
            return
        }
        let ids = PageItem.owlPageEditIDs(page.items, layers: layers, hiddenOnly: true)
        guard !ids.isEmpty else {
            owlNotice(String(localized: "本页没有可恢复的隐藏对象"))
            return
        }
        document.updateItems(onPage: page.id, actionName: String(localized: "恢复隐藏对象")) { items in
            for index in items.indices where ids.contains(items[index].id) {
                items[index].raw["layer"] = .string(current.uuidString)
            }
        }
        canvas?.refreshItemViews()
        owlNotice(String(localized: "已恢复 \(ids.count) 个隐藏对象"))
    }

    /// Copy properties to pages: this page's paper lands on every template page.
    func owlCopyPagePropertiesToAll() {
        guard let page = shownPage, let template = page.template else {
            owlNotice(String(localized: "当前页不是模板页，无法复制页面属性"))
            return
        }
        guard !document.isReadOnly, !page.isBoard else { return }
        document.undoManager.beginUndoGrouping()
        defer { document.undoManager.endUndoGrouping() }
        for target in document.pages where target.id != page.id && !target.isBoard && target.template != nil {
            document.setPaper(template: template, color: page.paperColor, forPage: target.id)
            document.setPageSize(page.size, forPage: target.id)
            for key in NotebookDocument.owlStyleKeys {
                document.setPageStyleValue(page.extra[key], key: key, forPage: target.id)
            }
        }
        owlNotice(String(localized: "页面属性已复制到全部模板页"))
    }

    private func transferableSelection() -> (Int, [PageItem])? {
        guard !document.isReadOnly, inkSelectionCount == 0,
              let (id, items) = owlTargets(), let index = document.index(of: id) else {
            owlNotice("迁移需要同页的页面对象。请先筛选对象，笔迹和原选区已保留")
            return nil
        }
        let page = document.pages[index]
        guard let (_, moving) = owlTransferTargets(), moving.count >= items.count else {
            owlNotice("包含受保护的关联对象，未迁移")
            return nil
        }
        guard !moving.contains(where: { if case .subpage = $0.content { return true }; return false }) else {
            owlNotice("请在页面栏调整子页层级，以免出现循环引用")
            return nil
        }
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        guard moving.allSatisfy({ !$0.owlLocked && !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers) }) else {
            owlNotice("选区或关联对象已锁定，未迁移")
            return nil
        }
        return (index, moving)
    }

    func owlMigrateTargets(toPage pageID: UUID) {
        guard let (source, moving) = transferableSelection(),
              let destination = document.index(of: pageID), source != destination else { return }
        let page = document.pages[source]
        let ids = Set(moving.map(\.id))
        let target = document.pages[destination].items
        let layers = OwlLayers.layers(forPage: document.pages[destination], notebook: document.id)
        guard moving.allSatisfy({ !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: layers) }) else {
            owlNotice("目标页的对应图层不可写，未迁移")
            return
        }
        guard target.allSatisfy({ !ids.contains($0.id) }) else { owlNotice("目标页已包含相同对象，未迁移"); return }
        guard document.updateLasso(ink: [:], items: [
            page.id: page.items.filter { !ids.contains($0.id) }, pageID: target + moving
        ], actionName: "迁移到另一页") else { owlNotice("页面已变化，未迁移"); return }
        canvas?.clearInkSelection()
        owlClearMulti()
        canvas?.select(nil)
        go(to: destination)
        canvas?.refreshItemViews()
    }

    /// Import other pages: another page's objects copy onto this (board) page.
    func owlImportPageItems(fromPage pageID: UUID) {
        guard let page = shownPage, let source = document.pages.first(where: { $0.id == pageID }) else { return }
        let copies = source.items.map { item -> PageItem in
            var item = item
            item.id = UUID()
            item.center = CGPoint(x: item.center.x + 40, y: item.center.y + 40)
            return item
        }
        guard !copies.isEmpty else { owlNotice(String(localized: "那一页没有对象")); return }
        document.updateItems(onPage: page.id, actionName: String(localized: "导入其他页内容")) { $0 += copies }
        owlReselect(pageID: page.id, ids: Set(copies.map(\.id)))
        canvas?.refreshItemViews()
    }

    /// Create page / bookmark / heading index: a column of links on this page.
    func owlCreateIndex(kind: String) {
        guard let page = shownPage, !document.isReadOnly else { return }
        var entries: [(String, UUID)] = []
        switch kind {
        case "bookmark":
            for (index, target) in document.pages.enumerated() where target.bookmark != nil {
                entries.append((target.bookmarkTitle(number: index + 1), target.id))
            }
        case "heading":
            for target in document.pages {
                for item in target.items where item.text?.isBold == true {
                    if let text = item.text?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                       !text.isEmpty {
                        entries.append((String(text.prefix(40)), target.id))
                    }
                }
            }
        default:
            entries = document.pages.enumerated().map { (String(localized: "第 \($0.offset + 1) 页"), $0.element.id) }
        }
        guard !entries.isEmpty else {
            owlNotice(String(localized: "没有可生成索引的内容"))
            return
        }
        let centre = canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2)
        var links: [PageItem] = []
        for (index, entry) in entries.prefix(60).enumerated() {
            var link = PageItem(content: .link(PageLink(target: entry.1, label: entry.0)),
                                center: CGPoint(x: centre.x, y: centre.y + CGFloat(index) * 44),
                                size: CGSize(width: 260, height: 36))
            guard tagCurrentLayer(&link, onPage: page.id) else { return }
            links.append(link)
        }
        document.updateItems(onPage: page.id, actionName: String(localized: "生成索引")) { $0 += links }
        owlReselect(pageID: page.id, ids: Set(links.map(\.id)))
        canvas?.refreshItemViews()
    }

    /// Add tabbed pages: a sub-page preview, the tabbed page of this app.
    func owlAddTabbedPage() {
        addSubpage(title: String(localized: "标签页"))
    }

    /// Goto date: the planner page for today, when the notebook has one.
    func owlGoToToday() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: .now)
        if let index = document.pages.firstIndex(where: { $0.day == today }) {
            go(to: index)
        } else {
            owlNotice(String(localized: "本笔记本没有今天的日期页"))
        }
    }

    // MARK: Ink-level page operations

    /// Highlight to back: marker strokes go behind the rest of this page's ink.
    func owlHighlightToBack() {
        guard let page = shownPage else { return }
        document.perform {
            let ink = await self.document.ink(page.id)
            let markers = ink.strokes.filter { $0.ink.inkType == .marker }
            guard !markers.isEmpty, markers.count < ink.strokes.count else {
                self.owlNotice(String(localized: "本页没有荧光笔笔迹"))
                return
            }
            let rest = ink.strokes.filter { $0.ink.inkType != .marker }
            _ = self.document.updateInk([page.id: PKDrawing(strokes: markers + rest)],
                                        actionName: String(localized: "荧光笔置底"))
            self.owlNotice(String(localized: "荧光笔已移到最底层"))
        }
    }

    /// Reset pencil ink pressure: pencil strokes redrawn at even force.
    func owlResetPencilPressure() {
        guard let page = shownPage else { return }
        document.perform {
            let ink = await self.document.ink(page.id)
            var changed = false
            let strokes = ink.strokes.map { stroke -> PKStroke in
                guard stroke.ink.inkType == .pencil else { return stroke }
                changed = true
                let points = stroke.path.map { point in
                    PKStrokePoint(location: point.location, timeOffset: point.timeOffset,
                                  size: point.size, opacity: point.opacity, force: 1,
                                  azimuth: point.azimuth, altitude: point.altitude)
                }
                return PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: points, creationDate: .now),
                                transform: stroke.transform, mask: stroke.mask, randomSeed: stroke.randomSeed)
            }
            guard changed else {
                self.owlNotice(String(localized: "本页没有铅笔笔迹"))
                return
            }
            _ = self.document.updateInk([page.id: PKDrawing(strokes: strokes)],
                                        actionName: String(localized: "重置铅笔压感"))
            self.owlNotice(String(localized: "铅笔压感已重置"))
        }
    }

    // MARK: Picture operations (ZoomNotes Image class)

    func owlSetOpacity(_ opacity: Double) {
        guard opacity.isFinite else { return }
        guard inkSelectionCount == 0, owlTargets() != nil else {
            owlNotice("对象透明度只适用于页面对象，请先筛选对象")
            return
        }
        owlMutateTargets("透明度") { items, ids in
            for index in items.indices where ids.contains(items[index].id) {
                items[index].owlOpacity = opacity
            }
        }
    }

    /// Trim edges: transparent borders come off the picture file.
    func owlTrimImageEdges() {
        owlBakeSelectedImage(actionName: String(localized: "裁掉透明边")) { image in
            guard let cg = image.cgImage else { return nil }
            let width = cg.width, height = cg.height
            guard width > 2, height > 2,
                  let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
            let bytesPerRow = cg.bytesPerRow
            let bytesPerPixel = max(cg.bitsPerPixel / 8, 1)
            let alphaOffset = cg.alphaInfo == .premultipliedFirst || cg.alphaInfo == .first ? 0 : bytesPerPixel - 1
            func opaque(_ x: Int, _ y: Int) -> Bool {
                bytes[y * bytesPerRow + x * bytesPerPixel + alphaOffset] > 8
            }
            var minX = width, minY = height, maxX = -1, maxY = -1
            for y in 0..<height {
                for x in 0..<width where opaque(x, y) {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            guard maxX >= minX, maxY >= minY,
                  let cut = cg.cropping(to: CGRect(x: minX, y: minY,
                                                    width: maxX - minX + 1, height: maxY - minY + 1))
            else { return nil }
            return UIImage(cgImage: cut, scale: image.scale, orientation: image.imageOrientation)
        }
    }

    /// Reduce image resolution / compress: the file shrinks to fit its place.
    func owlReduceImageResolution(compressOnly: Bool = false) {
        guard let item = selectedItem, item.assetFile != nil else {
            owlNotice(String(localized: "先选中一张图片"))
            return
        }
        let longest = compressOnly ? CGFloat.greatestFiniteMagnitude : max(item.size.width, item.size.height) * 2
        owlBakeImage(itemID: item.id,
                     actionName: compressOnly ? String(localized: "压缩图片") : String(localized: "降低图片分辨率")) { image in
            let scale = min(1, longest / max(image.size.width, image.size.height))
            guard scale < 1 else { return image }
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat(scale: 1, opaque: false)
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }

    /// Compress images: every picture in the notebook re-encoded smaller.
    func owlCompressAllImages() {
        var files: Set<String> = []
        for page in document.pages {
            for item in page.items {
                if let file = item.assetFile, !item.isLocalVideo { files.insert(file) }
            }
        }
        guard !files.isEmpty else { owlNotice(String(localized: "笔记本里没有图片")); return }
        let assets = document.package.assetsDirectory
        document.perform {
            var saved = 0
            for file in files {
                let url = assets.appending(path: file)
                guard let image = UIImage(contentsOfFile: url.path(percentEncoded: false)),
                      let jpeg = image.jpegData(compressionQuality: 0.72) else { continue }
                let before = (try? Data(contentsOf: url).count) ?? 0
                if jpeg.count < before, (try? jpeg.write(to: url, options: .atomic)) != nil {
                    saved += before - jpeg.count
                }
            }
            self.canvas?.refreshItemViews()
            self.owlNotice(String(localized: "图片已压缩，省下 \(ByteCountFormatter.string(fromByteCount: Int64(saved), countStyle: .file))"))
        }
    }

    /// Recognise text (OCR) on the selected picture: words land as a text box.
    func owlRecogniseImageText() {
        guard let item = selectedItem, let file = item.assetFile else {
            owlNotice(String(localized: "先选中一张图片"))
            return
        }
        let url = document.package.assetURL(file)
        document.perform {
            let text = await Task.detached(priority: .userInitiated) { () -> String? in
                guard let image = UIImage(contentsOfFile: url.path(percentEncoded: false)),
                      let cg = image.cgImage else { return nil }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["zh-Hans", "en-US"]
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                try? handler.perform([request])
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                return lines.isEmpty ? nil : lines.joined(separator: "\n")
            }.value
            guard let text else {
                self.owlNotice(String(localized: "图片里没认出文字"))
                return
            }
            UIPasteboard.general.string = text
            var box = TextBox(string: text)
            box.fontSize = 15
            self.addItem(.text(box), size: CGSize(width: 300, height: box.height(width: 300)),
                         actionName: String(localized: "识别图片文字"))
            self.owlNotice(String(localized: "已识别文字并放上页面（也拷到了剪贴板）"))
        }
    }

    /// Create / clear page background image: the page's objects flatten into one
    /// picture at the back, or that picture comes off again.
    func owlPageBackgroundImage(create: Bool) {
        guard let page = shownPage, !document.isReadOnly else { return }
        if !create {
            document.updateItems(onPage: page.id, actionName: String(localized: "清除页面背景图")) { items in
                items.removeAll { $0.raw["owlPageBackground"]?.boolValue == true }
            }
            canvas?.refreshItemViews()
            return
        }
        let definitions = OwlLayers.layers(forPage: page, notebook: document.id)
        let items = page.items.filter { !$0.owlLocked && !OwlLayerLogic.isProtected(tagged: $0.raw["layer"]?.stringValue, in: definitions) }
        guard !items.isEmpty else { owlNotice(String(localized: "本页没有可压平的对象")); return }
        let bounds = CGRect(origin: .zero, size: page.size)
        let assets = document.package.assetsDirectory
        Task.detached(priority: .userInitiated) {
            let image = Self.owlRender(items: items, bounds: bounds, assets: assets)
            await MainActor.run {
                guard let image, let data = image.pngData() else { return }
                self.document.perform {
                    guard let file = try? await self.document.package.writeAsset(data, ext: "png") else { return }
                    var background = PageItem(content: .image(file: file),
                                              center: CGPoint(x: bounds.midX, y: bounds.midY), size: bounds.size)
                    background.raw["owlPageBackground"] = .bool(true)
                    background.owlLocked = true
                    let ids = Set(items.map(\.id))
                    self.document.updateItems(onPage: page.id, actionName: String(localized: "生成页面背景图")) { items in
                        items.removeAll { ids.contains($0.id) }
                        items.insert(background, at: 0)
                    }
                    self.owlClearMulti()
                    self.canvas?.select(nil)
                    self.canvas?.refreshItemViews()
                }
            }
        }
    }

    /// Update web image: a picture that came from the web reloads from its address.
    func owlUpdateWebImage() {
        guard let item = selectedItem, item.assetFile != nil,
              let source = item.raw["owlWebSource"]?.stringValue,
              let url = URL(string: source) else {
            owlNotice(String(localized: "这张图片没有记录网络来源"))
            return
        }
        document.perform {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data) else {
                self.owlNotice(String(localized: "网络图片更新失败"))
                return
            }
            self.owlBakeImage(itemID: item.id, actionName: String(localized: "更新网络图片")) { _ in image }
        }
    }

    /// Correct scan / distort image: four corners, perspective straightened.
    func owlPerspectiveCorrect(corners: [CGPoint]) {
        guard corners.count == 4 else { return }
        owlBakeSelectedImage(actionName: String(localized: "扫描校正")) { image in
            guard let ci = CIImage(image: image) else { return nil }
            let extent = ci.extent
            func point(_ unit: CGPoint) -> CIVector {
                CIVector(x: unit.x * extent.width, y: (1 - unit.y) * extent.height)
            }
            let filter = CIFilter(name: "CIPerspectiveCorrection", parameters: [
                kCIInputImageKey: ci,
                "inputTopLeft": point(corners[0]),
                "inputTopRight": point(corners[1]),
                "inputBottomRight": point(corners[2]),
                "inputBottomLeft": point(corners[3]),
            ])
            guard let output = filter?.outputImage,
                  let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
            return UIImage(cgImage: cg)
        }
    }
}

// MARK: - Edit Menu panel (anchored, Build19 style)

/// The full Edit Menu: Cut/Copy/Paste up top, then every category from
/// ZoomNotes' Other list that this app's objects support. Every function is
/// a compact grid cell (icon + small label, four across) under its category,
/// so the whole menu is a short scroll instead of one tall row per function
/// with a long empty run after it. No function is dropped and every tap
/// does exactly what its old row did.
struct OwlEditMenuPanel: View {
    @ObservedObject var session: EditorSession
    var close: () -> Void
    var body: some View {
        OwlEditMenuContent(session: session, close: close, targets: session.owlTargets()?.items ?? [])
    }
}

private struct OwlEditMenuContent: View {
    let session: EditorSession
    var close: () -> Void
    let targets: [PageItem]
    @State private var notice: String?
    // Wiring presentations (F02/F03/G02/D03): panels the menu opens
    // itself, so no EditorView panel-request case is needed.
    @State private var maskTarget: OwlMaskTarget?
    @State private var grabState: OwlGrabState?
    @State private var recognitionImage: OwlImageBox?
    @State private var shareState: OwlShareBox?
    @State private var lookupWord: OwlWordBox?
    @State private var showingClipLibrary = false
    @State private var showingGapPanel = false
    @State private var longPressKind: OwlLongPressKind?
    @State private var query = ""
    @State private var category: SectionID?

    init(session: EditorSession, close: @escaping () -> Void, targets: [PageItem]) {
        self.session = session
        self.close = close
        self.targets = targets
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Space.x2), count: 4)

    private var hasTargets: Bool { !targets.isEmpty }
    private var hasSelection: Bool { hasTargets || session.owlHasLasso }
    private var selectionTitle: String {
        var counts: [String] = []
        let objects = max(targets.count, session.lassoObjectCount)
        if objects > 0 { counts.append("\(objects) 个对象") }
        if session.inkSelectionCount > 0 { counts.append("\(session.inkSelectionCount) 笔") }
        return counts.isEmpty ? "编辑菜单" : "编辑菜单 · 已选 " + counts.joined(separator: "、")
    }
    private var hasImage: Bool { targets.contains { $0.assetFile != nil } }
    private var hasTable: Bool { targets.contains { $0.table != nil } }
    private var hasText: Bool { targets.contains { $0.text != nil } }
    private var anyLocked: Bool { targets.contains { $0.owlLocked } }
    private var grouped: Bool { targets.contains { $0.owlGroupID != nil } }

    // Build each grid separately on iPadOS 16. Avoid one very large nested
    // result-builder value and keep offscreen groups out of initial layout.
    private enum SectionID: CaseIterable, Hashable {
        case mainRow, eHubSection, selectionSection, operationsSection, moreObjectSection, textSection, propertiesSection, pageSection, styleSection, orderSection, transformSection, layersGroupLockSection, tableSection, imageSection, filterSizeAlignSection, indexSection
    }

    private func sectionTitle(_ id: SectionID) -> String {
        switch id {
        case .mainRow: "常用"
        case .eHubSection: "对象"
        case .selectionSection: "选择"
        case .operationsSection: "操作"
        case .moreObjectSection: "更多"
        case .textSection: "文字"
        case .propertiesSection: "属性"
        case .pageSection: "页面"
        case .styleSection: "样式"
        case .orderSection: "顺序"
        case .transformSection: "变换"
        case .layersGroupLockSection: "图层"
        case .tableSection: "表格"
        case .imageSection: "图片"
        case .filterSizeAlignSection: "对齐"
        case .indexSection: "索引"
        }
    }

    /// 逐命令全文检索索引：每分类实际命令名（与各 section 内 row 文案同步维护），
    /// 搜索命中命令名即显示其所属分类（用户 2026-12-24 顺手项）。
    private func sectionCommands(_ id: SectionID) -> [String] {
        switch id {
        case .mainRow: return ["剪切", "拷贝", "粘贴", "删除"]
        case .eHubSection: return ["对象", "图层", "链接"]
        case .selectionSection: return ["全选本页内容", "反选", "按类型过滤", "估算选区大小", "选择选项"]
        case .operationsSection: return ["原位粘贴", "粘贴为图片", "粘贴替换", "拷贝为图片", "抓图", "原位副本", "存入剪辑库", "剪辑库", "长按菜单", "复制", "保存为素材", "符号", "评论", "添加链接", "合并选中文字", "替换为图片", "投影", "挤出", "轮廓长度", "迁移到另一页", "移到新子页面"]
        case .moreObjectSection: return ["几何拆边", "镜像", "文本转手写训练", "清空手写训练", "微移"]
        case .textSection: return ["选字", "插入空隙", "识别本页文字", "拷贝选字", "朗读", "查词", "高亮", "下划线", "删除线", "评论", "加链接"]
        case .propertiesSection: return ["视频时间", "编辑图片", "编辑表格", "符号库", "页面样式", "图层", "PDF 链接目标"]
        case .pageSection: return ["定位页", "Go Page", "跳到今天", "清空本页", "复制页面属性", "加标签页", "子页面", "恢复隐藏对象", "导入其他页内容"]
        case .styleSection: return ["使用所选样式", "应用当前样式", "荧光笔移到最底层", "重置铅笔压感", "透明度"]
        case .orderSection: return ["移到最前", "移到最后", "前移一层", "后移一层"]
        case .transformSection: return ["水平翻转", "垂直翻转", "旋转", "尺寸更改", "微移"]
        case .layersGroupLockSection: return ["移到当前图层", "复制当前图层", "合并未锁定图层", "成组", "取消组", "组为图片", "锁定", "解锁", "解锁所有"]
        case .tableSection: return ["单元格编号", "单元格填日期", "求和", "柱状图", "折线图", "饼图", "提取表格文字", "文字入表"]
        case .imageSection: return ["编辑图片", "裁剪", "扫描校正", "透视", "裁掉透明边", "降低图片分辨率", "合并为图片", "蒙版", "识别图片文字", "OCR", "更新网络图片", "页面背景图", "压缩全文档图片"]
        case .filterSizeAlignSection: return ["对齐", "水平分布", "垂直分布", "网格对齐"]
        case .indexSection: return ["生成自动目录", "生成页面网格", "生成书签网格"]
        }
    }

    private var visibleSections: [SectionID] {
        SectionID.allCases.filter { id in
            (category == nil || category == id)
                && (query.isEmpty
                    || sectionTitle(id).localizedCaseInsensitiveContains(query)
                    || sectionCommands(id).contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.textSecondary)
                TextField("搜索编辑功能（命令或分类）", text: $query)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text("清除搜索"))
                }
            }
            .padding(.horizontal, 8).frame(minHeight: 44)
            .background(Color.well, in: RoundedRectangle.plate)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.x2) {
                    Button("全部") { category = nil }
                        .buttonStyle(.owlLuna(category == nil ? .primary : .secondary, compact: true))
                        .frame(minHeight: 44)
                    ForEach(SectionID.allCases, id: \.self) { id in
                        Button(sectionTitle(id)) { category = category == id ? nil : id }
                            .buttonStyle(.owlLuna(category == id ? .primary : .secondary, compact: true))
                            .frame(minHeight: 44)
                            .accessibilityAddTraits(category == id ? .isSelected : [])
                    }
                }
            }
            if visibleSections.isEmpty {
                Text("没有匹配的命令或分类。").font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
    }

    @inline(never)
    private func sectionView(_ id: SectionID) -> AnyView {
        switch id {
        case .mainRow: return AnyView(mainRow)
        case .eHubSection: return AnyView(eHubSection)
        case .selectionSection: return AnyView(selectionSection)
        case .operationsSection: return AnyView(operationsSection)
        case .moreObjectSection: return AnyView(moreObjectSection)
        case .textSection: return AnyView(textSection)
        case .propertiesSection: return AnyView(propertiesSection)
        case .pageSection: return AnyView(pageSection)
        case .styleSection: return AnyView(styleSection)
        case .orderSection: return AnyView(orderSection)
        case .transformSection: return AnyView(transformSection)
        case .layersGroupLockSection: return AnyView(layersGroupLockSection)
        case .tableSection: return hasTable ? AnyView(tableSection) : AnyView(EmptyView())
        case .imageSection: return hasImage ? AnyView(imageSection) : AnyView(EmptyView())
        case .filterSizeAlignSection: return AnyView(filterSizeAlignSection)
        case .indexSection: return AnyView(indexSection)
        }
    }

    // Keep each iPadOS 16 presentation chain small, including in Debug builds.
    @inline(never) private func menuBody() -> AnyView {
        AnyView(PanelChrome(fill: Color.board, done: close) {
            Text(selectionTitle).accessibilityIdentifier("editor.editMenu.title")
        } content: {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.x3) {
                    if let notice {
                        Text(notice)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.ink)
                            .padding(Space.x3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.well, in: RoundedRectangle.plate)
                    }
                    filterBar
                    ForEach(visibleSections, id: \.self) { id in
                        sectionView(id)
                    }
                }
                .padding(Space.x3)
            }
            // Identify only the scroll view. A modifier on PanelChrome
            // also labels its header children, hiding panel.done from UI tests.
            .accessibilityIdentifier("editor.editMenu.panel")
            // Wide enough for four readable cells; PanelPlacement clamps it
            // to the window and keeps its top below the docked top rows.
            .frame(idealWidth: 520, maxWidth: 520, maxHeight: 700)
        }
        .onReceive(session.$owlEditNotice) { value in
            if let value { notice = value }
        }
        )
    }

    @inline(never) private func mediaSheets() -> AnyView {
        AnyView(menuBody()
        .sheet(item: $maskTarget) { target in
            OwlImageMaskPanel(session: session, item: target.item, pageID: target.pageID,
                              close: { maskTarget = nil })
        }
        .fullScreenCover(item: $grabState) { grab in
            OwlGrabToolView(page: grab.page, ink: grab.ink,
                            assets: session.document.package.assetsDirectory,
                            onInsert: { image, rect, _ in
                                Task { @MainActor in
                                    do {
                                        _ = try await OwlGrab.insert(
                                            image, document: session.document,
                                            pageID: grab.page.id, sourcePageID: grab.page.id,
                                            sourceRect: rect)
                                        session.canvas?.refreshItemViews()
                                        notice = String(localized: "已插入抓图（保留来源页与时间锚点）")
                                        grabState = nil
                                    } catch {
                                        notice = OwlMediaFailureCopy.message(
                                            for: error, fallback: String(localized: "抓图插入失败"))
                                    }
                                }
                            },
                            onCopy: { image in
                                UIPasteboard.general.image = image
                                notice = String(localized: "抓图已拷贝")
                                grabState = nil
                            },
                            onShare: { image in
                                grabState = nil
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    guard !session.document.isSetAside else { return }
                                    shareState = OwlShareBox(items: [image])
                                }
                            },
                            onCancel: { grabState = nil })
        }
        .sheet(item: $recognitionImage) { box in
            OwlRecognitionPanel(image: box.image) { text in
                var textBox = TextBox(string: text)
                textBox.fontSize = 17
                session.addItem(.text(textBox),
                                size: CGSize(width: 320, height: textBox.height(width: 320)),
                                actionName: String(localized: "识别文字副本"))
                notice = String(localized: "已生成可编辑文字副本，原图保留")
                recognitionImage = nil
            }
        }
        )
    }

    var body: some View {
        mediaSheets()
        .sheet(item: $shareState) { box in ShareSheet(items: box.items) }
        .sheet(item: $lookupWord) { box in
            if let controller = OwlTextActions.lookup(TextSelection(text: box.word, lines: [])) {
                OwlControllerBox(controller: controller)
            } else {
                Text("没有可查的词").padding()
            }
        }
        .sheet(isPresented: $showingClipLibrary) {
            OwlClipLibraryView(session: session)
        }
        .sheet(isPresented: $showingGapPanel) {
            OwlInsertGapPanel(session: session, close: { showingGapPanel = false })
        }
        .sheet(item: $longPressKind) { kind in
            owlLongPressMenu(kind)
                .padding(Space.x3)
                .frame(idealWidth: 420, maxWidth: 460)
        }
        .onDisappear {
            maskTarget = nil
            grabState = nil
            recognitionImage = nil
            shareState = nil
            lookupWord = nil
            showingClipLibrary = false
            showingGapPanel = false
            longPressKind = nil
        }
    }

    @State private var showEHub = false

    private var eHubSection: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Button {
                showEHub.toggle()
            } label: {
                HStack(spacing: Space.x2) {
                    Image(systemName: "square.grid.2x2").frame(width: 22)
                    Text("对象 · 图层 · 链接").font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: showEHub ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Space.x2)
                .frame(minHeight: 44)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editor.editMenu.eHub")
            if showEHub {
                OwlEHubView(session: session)
            }
        }
    }

    private func handOff(_ request: OwlPanelRequest) {
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard !session.document.isSetAside else { return }
            session.owlPanelRequest = request
        }
    }

    private func act(_ action: () -> Void) {
        action()
        notice = session.owlEditNotice
    }

    private var mainRow: some View {
        HStack(spacing: Space.x2) {
            mainButton("剪切", "scissors") { act { session.owlCutTargets() }; close() }
            mainButton("拷贝", "doc.on.doc") { act { session.owlCopyTargets() } }
            mainButton("粘贴", "doc.on.clipboard") { act { session.owlPaste() } }
            mainButton("删除", "trash") { act { session.owlDeleteTargets() }; close() }
        }
    }

    private func mainButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.body)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(Color.ink)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(title == "粘贴" ? !session.owlCanPaste : !hasSelection)
        .opacity((title == "粘贴" ? !session.owlCanPaste : !hasSelection) ? 0.45 : 1)
    }

    private func section(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Text(title).metaStyle(.footnote).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: Space.x2) { rows() }
        }
    }

    /// One function, one grid cell: icon over a small label, in the same
    /// paper plate the main row uses. The full title stays the
    /// accessibility label even where the small label wraps to two lines.
    private func row(_ title: String, _ symbol: String, enabled: Bool = true,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.body).foregroundStyle(Color.ink)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(Color.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, Space.x1)
            .padding(.vertical, Space.x1)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(Text(title))
    }

    private var selectionSection: some View {
        section("选择") {
            row("全选本页内容", "checkmark.circle") { act { session.owlSelectAll() } }
            row("反选", "arrow.left.arrow.right.circle") { act { session.owlToggleSelection() } }
            row("按类型过滤…", "line.3.horizontal.decrease.circle") { handOff(.filter) }
            row("估算选区大小", "internaldrive", enabled: hasSelection) { act { session.owlStorageSize() } }
            row("选择选项…", "slider.horizontal.3") { handOff(.options) }
        }
    }

    private var operationsSection: some View {
        section("操作") {
            row("原位粘贴", "doc.on.clipboard", enabled: session.owlCanPaste) { act { session.owlPaste(inPlace: true) } }
            row("粘贴为图片", "photo.on.rectangle", enabled: session.owlCanPaste) { act { session.owlPasteAsImage() }; close() }
            row("粘贴替换", "arrow.triangle.2.circlepath", enabled: session.owlCanPaste && hasSelection) {
                act { session.owlPaste(replacing: true) }
            }
            row("拷贝为图片", "photo", enabled: hasSelection) { act { session.owlCopyTargets(asImage: true) } }
            row("抓图 Grab（选区转图片进剪贴板）", "camera.viewfinder", enabled: hasTargets) {
                act { session.owlGrabTargets() }
            }
            row("抓图工具（框选本页）", "viewfinder") { openGrabTool() }
            row("原位副本", "plus.square", enabled: hasSelection) { act { session.owlDuplicateInPlaceTargets() } }
            row("存入剪辑库", "film.stack", enabled: hasSelection) { act { session.owlSaveTargetsToClipLibrary() } }
            row("剪辑库…", "film") { showingClipLibrary = true }
            row("长按菜单（选中）", "hand.tap", enabled: hasTargets) { longPressKind = .selection }
            row("长按菜单（空白页）", "hand.tap.fill") { longPressKind = .blank }
            row("复制", "plus.square.on.square", enabled: hasSelection) { act { session.owlDuplicateTargets() } }
            row("保存为素材（符号）…", "seal", enabled: hasSelection) { handOff(.saveSymbol) }
            row("评论…", "text.bubble", enabled: session.owlSingleTarget != nil) { handOff(.comment) }
            row("添加链接…", "link", enabled: session.owlSingleTarget != nil) { handOff(.addLink) }
            row("合并选中文字", "text.append", enabled: hasText) { act { session.owlMergeSelectedText() } }
            row("替换为图片", "photo.badge.arrow.down", enabled: hasTargets) { act { session.owlMergeTargetsToImage() }; close() }
            row("生成投影图片", "shadow", enabled: hasTargets) { act { session.owlShadowImage(extrusion: false) }; close() }
            row("生成挤出图片", "cube", enabled: hasTargets) { act { session.owlShadowImage(extrusion: true) }; close() }
            row("计算轮廓长度", "ruler", enabled: hasTargets) { act { session.owlCalculateLength() } }
            row("迁移到另一页…", "arrow.right.doc.on.clipboard", enabled: hasTargets) { handOff(.migratePage) }
            row("移到新子页面", "doc.on.doc", enabled: hasSelection) { act { session.owlMoveSelectionToSubpage() }; close() }
        }
    }

    /// 更多 (D04): split into edges, mirror about the page axis,
    /// one-display-pixel nudge, handwriting training.
    private var moreObjectSection: some View {
        section("更多对象操作") {
            row("几何拆边", "scissors", enabled: targets.contains { $0.shape != nil }) {
                act { session.owlSplitTargetsIntoEdges() }
            }
            row("绕页竖轴镜像", "arrow.left.and.right", enabled: hasTargets) {
                act { session.owlMirrorTargetsAboutPageAxis(verticalAxis: true) }
            }
            row("绕页横轴镜像", "arrow.up.and.down", enabled: hasTargets) {
                act { session.owlMirrorTargetsAboutPageAxis(verticalAxis: false) }
            }
            row("文本转手写训练", "pencil.and.scribble", enabled: hasText) {
                act { session.owlTrainHandwritingFromTargets() }
            }
            row("清空手写训练", "eraser.line.dashed") {
                OwlHandwritingTraining.clear()
                notice = String(localized: "个人手写训练样本已清空")
            }
            HStack(spacing: Space.x2) {
                Text("微移一显示像素").font(.subheadline).foregroundStyle(Color.ink)
                Spacer()
                pixelButton("chevron.left", dx: -1, dy: 0)
                pixelButton("chevron.right", dx: 1, dy: 0)
                pixelButton("chevron.up", dx: 0, dy: -1)
                pixelButton("chevron.down", dx: 0, dy: 1)
            }
            .padding(.horizontal, Space.x3)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .gridCellColumns(4)
        }
    }

    private func pixelButton(_ symbol: String, dx: Int, dy: Int) -> some View {
        Button { act { session.owlNudgeTargetsOnePixel(dx: dx, dy: dy) } } label: {
            Image(systemName: symbol)
                .frame(width: 36, height: 36)
                .background(Color.well, in: RoundedRectangle.plate)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!hasSelection)
        .accessibilityLabel(Text("微移一显示像素"))
    }

    /// 选字与空隙 (G02). Copy/speak/lookup act on the selected words
    /// here; highlight/underline/strikethrough/comment/link need the
    /// selection's line rects, which live with the canvas, so they post
    /// OwlTextNoteRequest for PageStack to apply (see NotebookFind).
    private var textSection: some View {
        section("选字 · 空隙 · 识别") {
            row("选字（PDF）", "text.cursor") {
                close()
                session.enter(.selectingText)
            }
            row("插入空隙…", "arrow.up.and.down.text.horizontal") { showingGapPanel = true }
            row("识别本页文字…", "text.viewfinder") { openRecognition() }
            if let selected = session.selectedText, !selected.isEmpty {
                row("拷贝选字", "doc.on.doc") {
                    notice = OwlTextActions.copy(
                        TextSelection(text: selected, lines: []),
                        copyRestricted: owlCopyRestricted())
                }
                row("朗读选字", "speaker.wave.2") {
                    OwlTextActions.speak(TextSelection(text: selected, lines: []))
                }
                row("停止朗读", "speaker.slash") { OwlTextActions.stopSpeaking() }
                row("查词", "character.book.closed") { lookupWord = OwlWordBox(word: selected) }
                row("选字高亮", "highlighter") { postTextNote("highlight") }
                row("选字下划线", "underline") { postTextNote("underline") }
                row("选字删除线", "strikethrough") { postTextNote("strikethrough") }
                row("选字评论", "text.bubble") { postTextNote("comment") }
                row("选字加链接", "link") { postTextNote("link") }
            }
        }
    }

    /// Whether the shown page's source PDF forbids copying (G02).
    private func owlCopyRestricted() -> Bool {
        guard let page = session.shownPage,
              case .pdf(let file, _) = page.background,
              let document = PDFDocument(url: session.document.package.assetURL(file))
        else { return false }
        return PDFMarks.copyRestricted(document)
    }

    private func postTextNote(_ kind: String) {
        NotificationCenter.default.post(
            name: OwlTextNoteRequest.note, object: nil,
            userInfo: [OwlTextNoteRequest.kindKey: kind])
        notice = String(localized: "已把选字标注交给页面画布处理")
    }

    private func openGrabTool() {
        guard let page = session.shownPage else {
            notice = String(localized: "当前没有打开的页面")
            return
        }
        Task { @MainActor in
            let ink = await session.document.ink(page.id)
            grabState = OwlGrabState(page: page, ink: ink)
        }
    }

    private func openRecognition() {
        if let image = targets.first(where: { $0.assetFile != nil }),
           let file = image.assetFile,
           let loaded = UIImage(contentsOfFile:
               session.document.package.assetURL(file).path(percentEncoded: false)) {
            recognitionImage = OwlImageBox(image: loaded)
            return
        }
        guard let page = session.shownPage else {
            notice = String(localized: "当前没有打开的页面")
            return
        }
        Task { @MainActor in
            let ink = await session.document.ink(page.id)
            let rendered = PageRenderer.image(of: page, ink: ink,
                                              assets: session.document.package.assetsDirectory,
                                              width: page.size.width, scale: 1.5)
            recognitionImage = OwlImageBox(image: rendered)
        }
    }

    @ViewBuilder
    private func owlLongPressMenu(_ kind: OwlLongPressKind) -> some View {
        switch kind {
        case .selection:
            OwlSelectionLongPressMenu(
                cut: { act { session.owlCutTargets() }; longPressKind = nil },
                copy: { act { session.owlCopyTargets() }; longPressKind = nil },
                copyAsImage: { act { session.owlCopyTargets(asImage: true) }; longPressKind = nil },
                duplicateInPlace: { act { session.owlDuplicateInPlaceTargets() }; longPressKind = nil },
                saveToLibrary: { act { session.owlSaveTargetsToClipLibrary() }; longPressKind = nil },
                more: { longPressKind = nil })
        case .blank:
            OwlBlankLongPressMenu(
                canPaste: session.owlCanPaste,
                paste: { act { session.owlPaste() }; longPressKind = nil },
                insert: { longPressKind = nil; showingClipLibrary = true },
                newText: {
                    longPressKind = nil
                    close()
                    session.setTextPlacement(true)
                },
                pageActions: { longPressKind = nil })
        }
    }

    private var propertiesSection: some View {
        section("属性") {
            row("关联当前视频时间", "play.rectangle", enabled: hasSelection) {
                close()
                session.editVideoAnchors?(false)
            }
            row("解除全部视频时间关联", "link.badge.minus",
                enabled: targets.contains { $0.raw["owlTimeAnchors"] != nil }) {
                close()
                session.editVideoAnchors?(true)
            }
            row("编辑图片…", "photo.badge.gearshape", enabled: hasImage) { handOff(.imageEdit) }
            row("编辑表格…", "tablecells", enabled: hasTable) { handOff(.table) }
            row("符号库…", "face.smiling") { handOff(.symbols) }
            row("页面样式…", "doc.plaintext") { handOff(.pageStyle) }
            row("图层…", "square.3.layers.3d") { handOff(.layers) }
            row("PDF 链接目标…", "doc.richtext",
                enabled: targets.contains { $0.isPDFLink || $0.link != nil }) { handOff(.pdfLink) }
        }
    }

    private var pageSection: some View {
        section("页面") {
            row("定位页 Go Page…", "arrow.right.to.line") { handOff(.goPage) }
            row("跳到今天的日期页", "calendar") { act { session.owlGoToToday() }; close() }
            row("清空本页（未锁定）", "eraser") { act { session.owlClearPage() }; close() }
            row("复制页面属性到全部页", "doc.on.doc.fill") { act { session.owlCopyPagePropertiesToAll() } }
            row("加标签页（子页面）", "plus.rectangle.on.rectangle") { act { session.owlAddTabbedPage() }; close() }
            row("恢复隐藏对象", "eye") { act { session.owlResetHidden() } }
            row("导入其他页内容…", "square.and.arrow.down") { handOff(.migratePage) }
        }
    }

    private var styleSection: some View {
        section("样式") {
            row("使用所选样式（取到当前笔）", "eyedropper", enabled: hasText) { act { session.owlUseStyleOfSelected() } }
            row("应用当前样式到选中", "paintbrush", enabled: hasTargets) { act { session.owlApplyStyleToSelected() } }
            row("荧光笔移到最底层", "highlighter") { act { session.owlHighlightToBack() } }
            row("重置铅笔压感", "pencil.tip") { act { session.owlResetPencilPressure() } }
            row("透明度…", "circle.lefthalf.filled", enabled: hasTargets) { handOff(.opacity) }
        }
    }

    private var orderSection: some View {
        section("叠放顺序") {
            row("移到最前", "square.3.layers.3d.top.filled", enabled: hasTargets) { act { session.owlOrderTargets(.front) } }
            row("移到最后", "square.3.layers.3d.bottom.filled", enabled: hasTargets) { act { session.owlOrderTargets(.back) } }
            row("前移一层", "chevron.up.square", enabled: hasTargets) { act { session.owlOrderTargets(.forward) } }
            row("后移一层", "chevron.down.square", enabled: hasTargets) { act { session.owlOrderTargets(.backward) } }
        }
    }

    private var transformSection: some View {
        section("变换") {
            row("水平翻转", "arrow.left.and.right.righttriangle.left.righttriangle.right", enabled: hasSelection) {
                act { session.owlFlipTargets(horizontal: true) }
            }
            row("垂直翻转", "arrow.up.and.down.righttriangle.up.righttriangle.down", enabled: hasSelection) {
                act { session.owlFlipTargets(horizontal: false) }
            }
            row("旋转 90°", "rotate.right", enabled: hasSelection) { act { session.owlRotateTargets(degrees: 90) } }
            row("旋转 -90°", "rotate.left", enabled: hasSelection) { act { session.owlRotateTargets(degrees: -90) } }
            row("尺寸更改…", "arrow.up.left.and.arrow.down.right", enabled: hasSelection) { handOff(.size) }
            HStack(spacing: Space.x2) {
                Text("微移").font(.subheadline).foregroundStyle(Color.ink)
                Spacer()
                nudgeButton("chevron.left", dx: -1, dy: 0)
                nudgeButton("chevron.right", dx: 1, dy: 0)
                nudgeButton("chevron.up", dx: 0, dy: -1)
                nudgeButton("chevron.down", dx: 0, dy: 1)
            }
            .padding(.horizontal, Space.x3)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .gridCellColumns(4)
        }
    }

    private func nudgeButton(_ symbol: String, dx: CGFloat, dy: CGFloat) -> some View {
        Button { act { session.owlNudgeTargets(dx: dx, dy: dy) } } label: {
            Image(systemName: symbol)
                .frame(width: 36, height: 36)
                .background(Color.well, in: RoundedRectangle.plate)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!hasSelection)
        .accessibilityLabel(Text("微移"))
    }

    private var layersGroupLockSection: some View {
        section("图层 · 组 · 锁定") {
            row("移到当前图层", "square.3.layers.3d.down.forward", enabled: hasSelection) {
                act { session.owlMoveTargetsToCurrentLayer() }
            }
            row("复制当前图层", "plus.square.on.square") { act { session.owlDuplicateCurrentLayer() } }
            row("合并未锁定图层", "square.stack.3d.down.right") { act { session.owlFlattenUnlockedLayers() } }
            row("成组", "square.grid.2x2", enabled: targets.count > 1) { act { session.owlGroupTargets() } }
            row("取消组", "square.grid.2x2.fill", enabled: grouped) { act { session.owlUngroupTargets() } }
            row("组为图片", "photo.stack", enabled: targets.count > 1) {
                act { session.owlMergeTargetsToImage(grouped: true) }
                close()
            }
            row("锁定", "lock", enabled: hasTargets && !anyLocked) { act { session.owlSetLocked(true) } }
            row("解锁", "lock.open", enabled: anyLocked) { act { session.owlSetLocked(false) } }
            row("解锁所有", "lock.open.fill") { act { session.owlUnlockAll() } }
        }
    }

    private var tableSection: some View {
        section("表格") {
            row("给单元格编号", "number", enabled: hasTable) { act { session.owlNumberTableCells(dates: false) } }
            row("给单元格填日期", "calendar.badge.plus", enabled: hasTable) { act { session.owlNumberTableCells(dates: true) } }
            row("选中数字求和", "sum") { act { session.owlSumSelectedNumbers() } }
            row("选中数字作柱状图", "chart.bar") { act { session.owlPlotSelectedNumbers(kind: "bar") }; close() }
            row("选中数字作折线图", "chart.line.uptrend.xyaxis") { act { session.owlPlotSelectedNumbers(kind: "line") }; close() }
            row("选中数字作饼图", "chart.pie") { act { session.owlPlotSelectedNumbers(kind: "pie") }; close() }
            row("提取表格文字", "text.badge.minus", enabled: hasTable) { act { session.owlExtractTableText() } }
            row("文字入表", "text.badge.plus", enabled: hasTable) { act { session.owlInsertTableText() } }
        }
    }

    private var imageSection: some View {
        section("图片") {
            row("编辑图片（裁剪/边框/圆角…）", "crop") { handOff(.imageEdit) }
            row("扫描校正（四角透视）", "doc.viewfinder") { handOff(.scanCorrect) }
            row("裁掉透明边", "scissors") { act { session.owlTrimImageEdges() } }
            row("降低图片分辨率", "arrow.down.right.and.arrow.up.left") { act { session.owlReduceImageResolution() } }
            row("合并为图片", "photo.stack") { act { session.owlMergeTargetsToImage() }; close() }
            row("蒙版/校正…", "circle.lefthalf.filled") {
                if let (pageID, items) = session.owlTargets(),
                   let image = items.first(where: { $0.assetFile != nil }) {
                    maskTarget = OwlMaskTarget(item: image, pageID: pageID)
                } else {
                    notice = String(localized: "先选中一张图片")
                }
            }
            row("识别图片文字 OCR", "text.viewfinder") { act { session.owlRecogniseImageText() }; close() }
            row("识别文字（确认转副本）…", "text.viewfinder") { openRecognition() }
            row("更新网络图片", "arrow.clockwise") { act { session.owlUpdateWebImage() } }
            row("生成页面背景图", "photo.artframe") { act { session.owlPageBackgroundImage(create: true) }; close() }
            row("清除页面背景图", "photo.artframe.fill") { act { session.owlPageBackgroundImage(create: false) } }
            row("压缩全文档图片", "arrow.down.doc") { act { session.owlCompressAllImages() } }
        }
    }

    private var filterSizeAlignSection: some View {
        section("对齐 · 分布") {
            row("对齐…", "align.horizontal.left", enabled: targets.count > 1) { handOff(.align) }
            row("水平分布", "distribute.horizontal", enabled: targets.count > 2) {
                act { session.owlDistributeTargets(horizontal: true) }
            }
            row("垂直分布", "distribute.vertical", enabled: targets.count > 2) {
                act { session.owlDistributeTargets(horizontal: false) }
            }
            row("网格对齐", "grid", enabled: targets.count > 1) { act { session.owlGridTargets() } }
        }
    }

    private var indexSection: some View {
        section("索引") {
            row("生成自动目录", "list.number") { act { session.owlCreateDirectory(sources: ["page", "bookmark", "heading"], showPageNumbers: true, fontSize: 17) } }
            row("生成页面网格", "square.grid.3x3") { act { session.owlCreateGrid(kind: "page", columns: 3) } }
            row("生成书签网格", "bookmark") { act { session.owlCreateGrid(kind: "bookmark", columns: 3) } }
        }
    }
}

// MARK: - Edit Menu sub-panels

struct OwlEditSubPanel: View {
    @ObservedObject var session: EditorSession
    let request: OwlPanelRequest
    var close: () -> Void

    @State private var widthText = ""
    @State private var heightText = ""
    @State private var rotationText = ""
    @State private var lockAspect = true
    @State private var lastSizeAxis: OwlSelectionGeometry.Axis = .width
    @State private var opacity = 1.0
    @State private var commentText = ""
    @State private var pageText = ""
    @State private var linkLabel = ""
    @State private var linkURL = ""
    @State private var loaded = false

    private var title: String {
        switch request {
        case .size: return "尺寸更改"
        case .opacity: return "透明度"
        case .align: return "对齐"
        case .filter, .typeFilter: return "按类型过滤"
        case .options: return "选择选项"
        case .comment: return "评论"
        case .goPage: return "定位页"
        case .migratePage: return "迁移 / 导入页面"
        case .pdfLink: return "链接目标"
        case .saveSymbol: return "保存为素材"
        default: return "编辑"
        }
    }

    var body: some View {
        PanelChrome(fill: Color.board, done: close) {
            Text(title)
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x4) {
                    content
                }
                .padding(Space.x4)
            }
            .frame(width: 360)
            .frame(maxHeight: 560)
        }
        .onAppear(perform: load)
        .accessibilityIdentifier("editor.editMenu.sub.\(request.rawValue)")
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let (_, items) = session.owlTargets() {
            rotationText = OwlSelectionGeometry.display((items.first?.rotation ?? 0) * 180 / .pi)
            opacity = items.first?.owlOpacity ?? 1
        }
        if request == .size, let size = session.owlSelectionSize {
            widthText = OwlSelectionGeometry.display(size.width)
            heightText = OwlSelectionGeometry.display(size.height)
            if session.owlHasLasso { rotationText = "0" }
        }
        commentText = session.selectedItem?.owlComment ?? ""
        if let link = session.selectedItem?.link ?? session.selectedItem?.attachedLink {
            linkLabel = link.label
            if case .web(let url) = link.destination { linkURL = url.absoluteString }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch request {
        case .size: sizeContent
        case .opacity: opacityContent
        case .align: alignContent
        case .filter, .typeFilter: filterContent
        case .options: optionsContent
        case .comment: commentContent
        case .goPage: goPageContent
        case .migratePage: migrateContent
        case .pdfLink: pdfLinkContent
        case .saveSymbol: saveSymbolContent
        default: EmptyView()
        }
    }

    private func field(_ label: String, text: Binding<String>, keyboard: UIKeyboardType = .decimalPad) -> some View {
        HStack(spacing: Space.x3) {
            Text(label).foregroundStyle(Color.ink).frame(width: 72, alignment: .leading)
            TextField(label, text: text)
                .keyboardType(keyboard)
                .padding(.horizontal, Space.x3)
                .frame(minHeight: 42)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
        }
        .font(.subheadline)
    }

    private func applyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.owlLuna(.primary, compact: true))
            .frame(maxWidth: .infinity)
    }

    private var sizeContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            field("宽度 pt", text: Binding(get: { widthText }, set: { widthText = $0; lastSizeAxis = .width }))
            field("高度 pt", text: Binding(get: { heightText }, set: { heightText = $0; lastSizeAxis = .height }))
            Toggle("等比缩放", isOn: $lockAspect).foregroundStyle(Color.ink)
            applyButton("应用尺寸") {
                session.owlResizeTargets(width: OwlPenNumber.value(widthText, range: 0.001...100_000).map { CGFloat($0) },
                                         height: OwlPenNumber.value(heightText, range: 0.001...100_000).map { CGFloat($0) },
                                         lockAspect: lockAspect, last: lastSizeAxis)
                close()
            }
            Divider().overlay(Color.hairline)
            field(session.owlHasLasso ? "相对旋转 °" : "旋转 °", text: $rotationText, keyboard: .numbersAndPunctuation)
            applyButton("应用旋转角") {
                let text = rotationText.replacingOccurrences(of: ",", with: ".")
                guard let degrees = Double(text), degrees.isFinite else { session.owlNotice("请输入有效角度"); return }
                let angle = CGFloat(degrees.truncatingRemainder(dividingBy: 360))
                if session.owlHasLasso { session.owlRotateTargets(degrees: angle) }
                else { session.owlSetRotation(degrees: angle) }
                close()
            }
        }
    }

    private var opacityContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack {
                Text("不透明度").foregroundStyle(Color.ink)
                Spacer()
                Text(opacity.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().foregroundStyle(Color.textSecondary)
            }
            Slider(value: $opacity, in: 0.05...1)
            Text("透明度可反复调整，原图文件保持不变。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            applyButton("应用") {
                session.owlSetOpacity(opacity)
                close()
            }
        }
    }

    private var alignContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(spacing: Space.x2) {
                alignButton("左对齐", "align.horizontal.left") { session.owlAlignTargets(.left) }
                alignButton("水平居中", "align.horizontal.center") { session.owlAlignTargets(.centreH) }
                alignButton("右对齐", "align.horizontal.right") { session.owlAlignTargets(.right) }
            }
            HStack(spacing: Space.x2) {
                alignButton("顶对齐", "align.vertical.top") { session.owlAlignTargets(.top) }
                alignButton("垂直居中", "align.vertical.center") { session.owlAlignTargets(.centreV) }
                alignButton("底对齐", "align.vertical.bottom") { session.owlAlignTargets(.bottom) }
            }
            HStack(spacing: Space.x2) {
                alignButton("水平分布", "distribute.horizontal", enabled: session.owlTargetCount > 2) { session.owlDistributeTargets(horizontal: true) }
                alignButton("垂直分布", "distribute.vertical", enabled: session.owlTargetCount > 2) { session.owlDistributeTargets(horizontal: false) }
                alignButton("网格对齐", "grid") { session.owlGridTargets() }
            }
        }
    }

    private func alignButton(_ title: String, _ symbol: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button {
            action()
            close()
        } label: {
            VStack(spacing: Space.x1) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .foregroundStyle(Color.ink)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var filterContent: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("只选中这一类对象；之后套索也只选这一类（取消过滤恢复全部）。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            ForEach(OwlItemKind.all, id: \.key) { kind in
                Button {
                    session.owlFilterSelection(kind: kind.key)
                    close()
                } label: {
                    HStack(spacing: Space.x3) {
                        Image(systemName: kind.symbol).frame(width: 22)
                        Text(kind.name)
                        Spacer()
                        if session.owlTypeFilter == [kind.key] {
                            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        }
                    }
                    .foregroundStyle(Color.ink)
                    .font(.subheadline)
                    .padding(.horizontal, Space.x3)
                    .frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button("取消过滤（全部类型）") {
                session.owlFilterSelection(kind: nil)
                close()
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
        }
    }

    private var optionsContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Toggle("可选中锁定对象", isOn: $session.owlSelectLocked)
                .foregroundStyle(Color.ink)
            Toggle("只选当前层（套索）", isOn: $session.owlSelectCurrentLayerOnly)
                .foregroundStyle(Color.ink)
            Text("类型过滤：全选、过滤与套索只选勾选的类型；不勾选任何类型等于全部。套索设置里是反过来的「可选中种类」开关，改的是同一份过滤。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            ForEach(OwlItemKind.all, id: \.key) { kind in
                Toggle(kind.name, isOn: Binding(
                    get: { session.owlTypeFilter.contains(kind.key) },
                    set: { on in
                        if on { session.owlTypeFilter.insert(kind.key) }
                        else { session.owlTypeFilter.remove(kind.key) }
                    }))
                    .foregroundStyle(Color.ink)
                    .font(.subheadline)
            }
            Text("套索规则、形状（自由/矩形/拖扫）与加选/减选在笔栏的套索设置里。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
    }

    private var commentContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("评论会以气泡贴在对象旁，可再次打开编辑；导出 HTML 时随页面文字一起带出。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            TextEditor(text: $commentText)
                .frame(minHeight: 110)
                .padding(Space.x2)
                .background(Color.paper, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            applyButton("保存评论") {
                session.owlSetComment(commentText)
                close()
            }
            if !commentText.isEmpty {
                Button("删除评论", role: .destructive) {
                    session.owlSetComment("")
                    close()
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
            }
        }
    }

    private var goPageContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("共 \(session.document.pages.count) 页，当前第 \(session.currentPage + 1) 页。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            field("页码", text: $pageText, keyboard: .numberPad)
            applyButton("定位") {
                if let number = Int(pageText) { session.go(to: number - 1) }
                close()
            }
            HStack(spacing: Space.x2) {
                Button("第一页") { session.go(to: 0); close() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                Button("最后一页") { session.go(to: session.document.pages.count - 1); close() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
                Button("今天") { session.owlGoToToday(); close() }
                    .buttonStyle(.owlLuna(.secondary, compact: true))
            }
        }
    }

    private var migrateContent: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("点一页：把选中对象迁移过去（原位）；没有选中对象时把那一页的对象导入本页。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            ForEach(Array(session.document.pages.enumerated()), id: \.element.id) { index, page in
                Button {
                    if session.owlHasLasso || session.owlTargets() != nil {
                        session.owlMigrateTargets(toPage: page.id)
                    } else {
                        session.owlImportPageItems(fromPage: page.id)
                    }
                    close()
                } label: {
                    HStack {
                        Text("第 \(index + 1) 页").foregroundStyle(Color.ink)
                        if page.id == session.shownPage?.id {
                            Text("当前页").font(.caption).foregroundStyle(Color.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.textSecondary)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, Space.x3)
                    .frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(page.id == session.shownPage?.id && session.owlTargets() != nil)
            }
        }
    }

    private var pdfLinkContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("改选中链接（包括 PDF 链接）的名称与网址目标；页内目标在「添加链接」里重选。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            field("名称", text: $linkLabel, keyboard: .default)
            field("网址", text: $linkURL, keyboard: .URL)
            applyButton("保存目标") {
                guard let selection = session.owlSingleTarget else { close(); return }
                session.document.updateItems(onPage: selection.pageID,
                                             actionName: String(localized: "编辑链接目标")) { items in
                    guard let index = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
                    if var link = items[index].link {
                        link.label = linkLabel.trimmingCharacters(in: .whitespaces)
                        if let url = WebAddress.url(from: linkURL) {
                            link.destination = .web(url)
                        }
                        items[index].content = .link(link)
                    } else if var link = items[index].attachedLink {
                        link.label = linkLabel.trimmingCharacters(in: .whitespaces)
                        if let url = WebAddress.url(from: linkURL) {
                            link.destination = .web(url)
                        }
                        items[index].attachedLink = link
                    }
                }
                session.canvas?.refreshItemViews()
                close()
            }
        }
    }

    private var saveSymbolContent: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            OwlSymbolSaveView(session: session, didSave: close)
            if let first = OwlSymbolLibrary.saved().first {
                Button("覆盖最近的符号「\(first.name)」") {
                    session.owlOverwriteSymbol(first.id)
                    close()
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
            }
        }
    }
}

// MARK: - Image editing panel
/// Edit image (ZoomNotes Image Editing), anchored in Build19 style: crop is the
/// canvas's own, the rest bake into a fresh picture file so they show everywhere.
struct OwlImageEditPanel: View {
    @ObservedObject var session: EditorSession
    var close: () -> Void
    var openScanCorrect: () -> Void

    @State private var opacity = 1.0
    @State private var borderWidth = 0.0
    @State private var cornerRadius = 0.0
    @State private var hue = 0.0
    @State private var widthText = ""
    @State private var heightText = ""
    @State private var lockAspect = true
    @State private var lastSizeAxis: OwlSelectionGeometry.Axis = .width
    @State private var replacing: PhotosPickerItem?
    @State private var loaded = false
    @State private var cropX = "0"
    @State private var cropY = "0"
    @State private var cropW = "100"
    @State private var cropH = "100"
    @State private var cropNotice: String?

    var body: some View {
        PanelChrome(fill: Color.board, done: close) {
            Text("编辑图片")
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x4) {
                    if let item = session.selectedItem, item.assetFile != nil {
                        preview(item)
                        actions
                        cropFields(item)
                        sliders
                        sizeFields(item)
                    } else {
                        Text("先选中一张图片。")
                            .font(.subheadline).foregroundStyle(Color.textSecondary)
                    }
                }
                .padding(Space.x4)
            }
            .frame(width: 380)
            .frame(maxHeight: 620)
        }
        .onAppear(perform: load)
        .legacyOnChange(of: replacing) { _, picked in
            guard let picked else { return }
            Task {
                if let data = try? await picked.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    session.owlBakeSelectedImage(actionName: String(localized: "替换图片")) { _ in image }
                }
                replacing = nil
                close()
            }
        }
        .accessibilityIdentifier("editor.imageEdit.panel")
    }

    private func load() {
        guard !loaded, let item = session.selectedItem else { return }
        loaded = true
        opacity = item.owlOpacity
        let crop = item.crop ?? PageItem.wholePicture
        cropX = String(Int((crop.minX * 100).rounded()))
        cropY = String(Int((crop.minY * 100).rounded()))
        cropW = String(Int((crop.width * 100).rounded()))
        cropH = String(Int((crop.height * 100).rounded()))
        widthText = String(Int(item.size.width.rounded()))
        heightText = String(Int(item.size.height.rounded()))
    }

    private func preview(_ item: PageItem) -> some View {
        Group {
            if let file = item.assetFile,
               let image = UIImage(contentsOfFile: session.document.package.assetURL(file).path(percentEncoded: false)) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 180)
                    .frame(maxWidth: .infinity)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            }
        }
    }

    private var actions: some View {
        VStack(spacing: Space.x2) {
            HStack(spacing: Space.x2) {
                actionButton("裁剪", "crop") {
                    close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        session.canvas?.beginCrop()
                    }
                }
                actionButton("扫描校正", "doc.viewfinder") { openScanCorrect() }
                actionButton("黑白", "circle.lefthalf.filled") {
                    session.owlBakeSelectedImage(actionName: String(localized: "黑白")) { image in
                        Self.filtered(image, name: "CIPhotoEffectMono")
                    }
                }
            }
            HStack(spacing: Space.x2) {
                actionButton("旋转 90°", "rotate.right") { session.owlRotateTargets(degrees: 90) }
                actionButton("水平翻转", "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                    session.owlFlipTargets(horizontal: true)
                }
                actionButton("垂直翻转", "arrow.up.and.down.righttriangle.up.righttriangle.down") {
                    session.owlFlipTargets(horizontal: false)
                }
            }
            HStack(spacing: Space.x2) {
                PhotosPicker(selection: $replacing, matching: .images) {
                    Label("替换图片", systemImage: "photo.badge.arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(Color.ink)
                        .background(Color.paper, in: RoundedRectangle.plate)
                        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                }
                actionButton("白底变透明", "wand.and.stars") {
                    session.owlBakeSelectedImage(actionName: String(localized: "透明度填充")) { image in
                        Self.whiteToTransparent(image)
                    }
                }
                actionButton("投影", "shadow") {
                    session.owlShadowImage(extrusion: false)
                    close()
                }
            }
        }
    }

    private func actionButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Space.x1) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .foregroundStyle(Color.ink)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 数值裁切 + 保存切片并继续 (F02): percent of the picture, applied
    /// without leaving the panel; a slice lands beside the original and
    /// the panel stays open for the next one.
    private func cropFields(_ item: PageItem) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("数值裁切（占图片 %）").font(.subheadline.weight(.semibold))
            HStack(spacing: Space.x2) {
                cropField("左", $cropX)
                cropField("上", $cropY)
                cropField("宽", $cropW)
                cropField("高", $cropH)
            }
            HStack(spacing: Space.x2) {
                Button("应用裁切") {
                    session.owlApplyCrop(parsedCrop())
                    cropNotice = String(localized: "裁切已应用")
                }
                .buttonStyle(.owlLuna(.secondary))
                Button("保存切片并继续") {
                    session.owlSaveCropSlice(crop: parsedCrop())
                    cropNotice = session.owlEditNotice
                }
                .buttonStyle(.owlLuna(.primary))
                Button("恢复全图") {
                    cropX = "0"; cropY = "0"; cropW = "100"; cropH = "100"
                    session.owlApplyCrop(nil)
                    cropNotice = String(localized: "已恢复全图")
                }
                .buttonStyle(.owlLuna(.secondary))
            }
            if let cropNotice {
                Text(cropNotice).font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
    }

    private func cropField(_ label: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Color.textSecondary)
            TextField(label, text: text)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func parsedCrop() -> CGRect? {
        func value(_ text: String, fallback: Double) -> CGFloat {
            CGFloat(Double(text) ?? fallback) / 100
        }
        let rect = CGRect(x: value(cropX, fallback: 0), y: value(cropY, fallback: 0),
                          width: value(cropW, fallback: 100), height: value(cropH, fallback: 100))
            .intersection(PageItem.wholePicture)
        guard !rect.isNull, rect.width > 0.01, rect.height > 0.01 else { return nil }
        return PageItem.isWhole(rect) ? nil : rect
    }

    private var sliders: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            sliderRow("不透明度", value: $opacity, range: 0.05...1,
                      text: opacity.formatted(.percent.precision(.fractionLength(0)))) {
                session.owlSetOpacity(opacity)
            }
            sliderRow("边框", value: $borderWidth, range: 0...24,
                      text: "\(Int(borderWidth)) pt") {
                let width = borderWidth
                session.owlBakeSelectedImage(actionName: String(localized: "图片边框")) { image in
                    Self.bordered(image, width: CGFloat(width))
                }
            }
            sliderRow("圆角", value: $cornerRadius, range: 0...80,
                      text: "\(Int(cornerRadius)) pt") {
                let radius = cornerRadius
                session.owlBakeSelectedImage(actionName: String(localized: "图片圆角")) { image in
                    Self.rounded(image, radius: CGFloat(radius))
                }
            }
            sliderRow("色相", value: $hue, range: -180...180,
                      text: "\(Int(hue))°") {
                let angle = hue
                session.owlBakeSelectedImage(actionName: String(localized: "色相")) { image in
                    guard let ci = CIImage(image: image) else { return nil }
                    let filter = CIFilter(name: "CIHueAdjust", parameters: [
                        kCIInputImageKey: ci, kCIInputAngleKey: angle * .pi / 180,
                    ])
                    guard let output = filter?.outputImage,
                          let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
                    return UIImage(cgImage: cg)
                }
            }
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                           text: String, apply: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            HStack {
                Text(title).foregroundStyle(Color.ink)
                Spacer()
                Text(text).monospacedDigit().foregroundStyle(Color.textSecondary)
                Button("应用", action: apply)
                    .buttonStyle(.owlLuna(.secondary, compact: true))
            }
            .font(.subheadline)
            Slider(value: value, in: range)
        }
        .padding(Space.x3)
        .background(Color.paper, in: RoundedRectangle.plate)
        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
    }

    private func sizeFields(_ item: PageItem) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(spacing: Space.x2) {
                TextField("宽 pt", text: Binding(get: { widthText }, set: { widthText = $0; lastSizeAxis = .width }))
                    .keyboardType(.decimalPad)
                    .padding(.horizontal, Space.x3).frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                Text("×").foregroundStyle(Color.textSecondary)
                TextField("高 pt", text: Binding(get: { heightText }, set: { heightText = $0; lastSizeAxis = .height }))
                    .keyboardType(.decimalPad)
                    .padding(.horizontal, Space.x3).frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            }
            Toggle("等比", isOn: $lockAspect).foregroundStyle(Color.ink).font(.subheadline)
            Button("应用尺寸") {
                session.owlResizeTargets(width: OwlPenNumber.value(widthText, range: 0.001...100_000).map { CGFloat($0) },
                                         height: OwlPenNumber.value(heightText, range: 0.001...100_000).map { CGFloat($0) },
                                         lockAspect: lockAspect, last: lastSizeAxis)
                close()
            }
            .buttonStyle(.owlLuna(.primary, compact: true))
            .frame(maxWidth: .infinity)
            Text("当前 \(Int(item.size.width)) × \(Int(item.size.height)) pt，旋转 \(Int((item.rotation * 180 / .pi).rounded()))°")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
    }

    static func filtered(_ image: UIImage, name: String) -> UIImage? {
        guard let ci = CIImage(image: image),
              let filter = CIFilter(name: name, parameters: [kCIInputImageKey: ci]),
              let output = filter.outputImage,
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func bordered(_ image: UIImage, width: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat(scale: image.scale, opaque: false)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            image.draw(at: .zero)
            let ctx = context.cgContext
            ctx.setStrokeColor(UIColor(red: 0.11, green: 0.13, blue: 0.19, alpha: 1).cgColor)
            ctx.setLineWidth(width)
            ctx.stroke(CGRect(origin: .zero, size: image.size).insetBy(dx: width / 2, dy: width / 2))
        }
    }

    static func rounded(_ image: UIImage, radius: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat(scale: image.scale, opaque: false)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            let rect = CGRect(origin: .zero, size: image.size)
            UIBezierPath(roundedRect: rect, cornerRadius: radius).addClip()
            image.draw(at: .zero)
            _ = context
        }
    }

    /// Transparency fill: near-white becomes clear (tolerance fixed, ZoomNotes-style).
    static func whiteToTransparent(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width, height = cg.height
        let colourSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: colourSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for index in 0..<(width * height) {
            let offset = index * 4
            let r = Int(bytes[offset]), g = Int(bytes[offset + 1]), b = Int(bytes[offset + 2])
            if r > 235, g > 235, b > 235 {
                bytes[offset + 3] = 0
            }
        }
        guard let out = ctx.makeImage() else { return nil }
        return UIImage(cgImage: out, scale: image.scale, orientation: image.imageOrientation)
    }
}

// MARK: - Scan correction (four-corner perspective)

struct OwlScanCorrectPanel: View {
    @ObservedObject var session: EditorSession
    var close: () -> Void
    @State private var corners: [CGPoint] = [
        CGPoint(x: 0.06, y: 0.06), CGPoint(x: 0.94, y: 0.06),
        CGPoint(x: 0.94, y: 0.94), CGPoint(x: 0.06, y: 0.94),
    ]

    var body: some View {
        PanelChrome(fill: Color.board, done: close) {
            Text("扫描校正")
        } content: {
            VStack(alignment: .leading, spacing: Space.x3) {
                Text("把四个标记拖到扫描件的四角，校正会拉直透视变形。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
                if let item = session.selectedItem, let file = item.assetFile,
                   let image = UIImage(contentsOfFile: session.document.package.assetURL(file).path(percentEncoded: false)) {
                    GeometryReader { geo in
                        ZStack {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)
                            Path { path in
                                let points = corners.map {
                                    CGPoint(x: $0.x * geo.size.width, y: $0.y * geo.size.height)
                                }
                                path.move(to: points[0])
                                for point in points.dropFirst() { path.addLine(to: point) }
                                path.closeSubpath()
                            }
                            .stroke(Color.accentColor, lineWidth: 2)
                            ForEach(corners.indices, id: \.self) { index in
                                Circle()
                                    .fill(Color.paper)
                                    .overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 2) }
                                    .frame(width: 28, height: 28)
                                    .position(x: corners[index].x * geo.size.width,
                                              y: corners[index].y * geo.size.height)
                                    .gesture(DragGesture().onChanged { value in
                                        corners[index] = CGPoint(
                                            x: min(max(value.location.x / max(geo.size.width, 1), 0), 1),
                                            y: min(max(value.location.y / max(geo.size.height, 1), 0), 1))
                                    })
                                    .accessibilityLabel(Text("校正角 \(index + 1)"))
                            }
                        }
                    }
                    .frame(height: 340)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    HStack(spacing: Space.x2) {
                        Button("重置四角") {
                            corners = [CGPoint(x: 0.06, y: 0.06), CGPoint(x: 0.94, y: 0.06),
                                       CGPoint(x: 0.94, y: 0.94), CGPoint(x: 0.06, y: 0.94)]
                        }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                        Button("应用校正") {
                            session.owlPerspectiveCorrect(corners: corners)
                            close()
                        }
                        .buttonStyle(.owlLuna(.primary, compact: true))
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    Text("先选中一张图片。")
                        .font(.subheadline).foregroundStyle(Color.textSecondary)
                }
            }
            .padding(Space.x4)
            .frame(width: 400)
        }
        .accessibilityIdentifier("editor.scanCorrect.panel")
    }
}


// MARK: - Wiring presentation boxes (F02/F03/G02/D03)

struct OwlMaskTarget: Identifiable {
    let id = UUID()
    let item: PageItem
    let pageID: UUID
}

struct OwlGrabState: Identifiable {
    let id = UUID()
    let page: NotebookPage
    let ink: PKDrawing
}

struct OwlImageBox: Identifiable {
    let id = UUID()
    let image: UIImage
}

struct OwlShareBox: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct OwlWordBox: Identifiable {
    let id = UUID()
    let word: String
}

enum OwlLongPressKind: Identifiable {
    case selection, blank
    var id: String { self == .selection ? "selection" : "blank" }
}

/// Hosts a UIKit controller (dictionary lookup) in SwiftUI.
struct OwlControllerBox: UIViewControllerRepresentable {
    let controller: UIViewController
    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

/// Present the current session's clip picker, object long press and text
/// note actions even while the edit menu is closed.
struct OwlEditorWiringHost: View {
    @ObservedObject var session: EditorSession
    @State private var longPressKind: OwlLongPressKind?

    var body: some View {
        ZStack(alignment: .bottom) {
            if let longPressKind {
                VStack(alignment: .leading, spacing: Space.x2) {
                    HStack {
                        Text(longPressKind == .selection ? "对象" : "页面")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button("关闭") { self.longPressKind = nil }
                    }
                    menu(longPressKind)
                }
                .padding(Space.x3)
                .frame(maxWidth: 460)
                .background(Color.board, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                .padding(Space.x3)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(longPressKind != nil)
        .sheet(item: $session.owlClipDrop) { target in
            OwlClipLibraryView(session: session, drop: target)
        }
        .onReceive(NotificationCenter.default.publisher(for: OwlObjectLongPress.note)) { note in
            guard let origin = note.object as? EditorSession, origin === session else { return }
            if let itemID = note.userInfo?[OwlObjectLongPress.itemIDKey] as? UUID,
               let page = session.document.pages.first(where: { page in
                   page.hasItems && page.items.contains { $0.id == itemID }
               }) {
                session.owlReselect(pageID: page.id, ids: [itemID])
                longPressKind = .selection
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: OwlTextNoteRequest.note)) { note in
            let kind = note.userInfo?[OwlTextNoteRequest.kindKey] as? String ?? ""
            if let box = note.userInfo?[OwlTextNoteRequest.selectionKey] as? OwlTextSelectionBox,
               let pageID = note.userInfo?[OwlTextNoteRequest.pageIDKey] as? UUID {
                session.owlEditNotice = OwlTextNoteApply.apply(
                    kind: kind, selection: box.selection, pageID: pageID, session: session,
                    comment: note.userInfo?[OwlTextNoteRequest.commentKey] as? String ?? "")
            } else {
                // Kind only: the line rects stayed with the canvas.
                session.owlEditNotice = String(
                    localized: "选字标注需要页面画布提供选区行框；请在选字栏里点标注，或等画布接上通知")
            }
        }
    }

    @ViewBuilder
    private func menu(_ kind: OwlLongPressKind) -> some View {
        switch kind {
        case .selection:
            OwlSelectionLongPressMenu(
                cut: { session.owlCutTargets(); longPressKind = nil },
                copy: { session.owlCopyTargets(); longPressKind = nil },
                copyAsImage: { session.owlCopyTargets(asImage: true); longPressKind = nil },
                duplicateInPlace: { session.owlDuplicateInPlaceTargets(); longPressKind = nil },
                saveToLibrary: { session.owlSaveTargetsToClipLibrary(); longPressKind = nil },
                more: {
                    longPressKind = nil
                    session.owlPanelRequest = .editMenu
                })
        case .blank:
            OwlBlankLongPressMenu(
                canPaste: session.owlCanPaste,
                paste: { session.owlPaste(); longPressKind = nil },
                insert: { longPressKind = nil; session.owlClipDrop = session.owlClipCentre() },
                newText: { longPressKind = nil; session.setTextPlacement(true) },
                pageActions: {
                    longPressKind = nil
                    session.owlPanelRequest = .editMenu
                })
        }
    }
}

private extension OwlLayer {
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
