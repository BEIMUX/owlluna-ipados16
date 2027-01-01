import UIKit
import ImageIO
import PencilKit

extension OwlClip {
    /// Capture editable items, one drawing and one copy per image. Local
    /// movies, audio and time marks remain notebook references, never a
    /// silent copy of an entire recording into a device-wide history.
    static func snapshot(items: [PageItem], ink: PKDrawing?, notebook: UUID, folder: URL,
                         resizeImages: Bool = false) throws -> OwlClip {
        guard !items.isEmpty || ink?.strokes.isEmpty == false,
              Set(items.map(\.id)).count == items.count,
              items.isEmpty || OwlClipboard.payloadIsSound(items) else { throw OwlClipFailure.invalid }
        let inkData = ink?.dataRepresentation()
        if let inkData {
            guard let check = try? PKDrawing(data: inkData), check.strokes.count == ink?.strokes.count,
                  !check.strokes.isEmpty else { throw OwlClipFailure.invalid }
        }
        var available = OwlClipStore.maximumBytes - (inkData?.count ?? 0)
        var images = [String: Data]()
        var entries = [String]()
        for item in items {
            guard item.content != .unknown else { throw OwlClipFailure.invalid }
            let json = try item.json.serialized(pretty: false)
            available -= json.count
            guard available >= 0 else { throw OwlClipFailure.tooLarge }
            entries.append(String(decoding: json, as: UTF8.self))
            if let name = item.assetFile, images[name] == nil {
                guard let url = OwlClipStore.asset(name, in: folder),
                      let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                    throw OwlDocumentError("图片缺失，未保存不完整剪辑")
                }
                let bytes: Data
                if resizeImages, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                   CGImageSourceGetCount(source) == 1,
                   let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
                   let width = info[kCGImagePropertyPixelWidth] as? Int,
                   let height = info[kCGImagePropertyPixelHeight] as? Int,
                   max(width, height) > Int(PhotoImport.limit) {
                    bytes = try PhotoImport.picture(PhotoImport.decoded(url)).data
                } else {
                    guard size <= available else { throw OwlClipFailure.tooLarge }
                    bytes = try Data(contentsOf: url)
                    guard bytes.count == size else { throw OwlClipFailure.invalid }
                }
                guard bytes.count <= available else { throw OwlClipFailure.tooLarge }
                guard UIImage(data: bytes) != nil else { throw OwlClipFailure.invalid }
                available -= bytes.count
                images[name] = bytes
            }
        }
        let bounds = items.map(\.owlBounds).reduce(ink?.bounds ?? .null) { $0.union($1) }
        let thumbnail = EditorSession.owlRender(items: items, bounds: bounds.insetBy(dx: -1, dy: -1),
                                                assets: folder, ink: ink, maximumPixels: 256)
        let name = items.isEmpty ? "笔迹 \(ink?.strokes.count ?? 0) 笔"
            : "\(items.count) 个对象" + (ink == nil ? "" : "和笔迹")
        return OwlClip(name: name, itemJSON: entries, thumbnailPNG: thumbnail?.pngData(),
                       version: 1, notebook: notebook, inkData: inkData, resources: images)
    }

    func decodeSelection() throws -> ([PageItem], PKDrawing?) {
        let items = try itemJSON.map { json -> PageItem in
            guard let value = try? JSONValue.parse(Data(json.utf8)), let item = PageItem(json: value),
                  item.content != .unknown else { throw OwlClipFailure.invalid }
            return item
        }
        let ink = try inkData.map { try PKDrawing(data: $0) }
        guard Set(items.map(\.id)).count == items.count, ink?.strokes.isEmpty != true,
              !items.isEmpty || ink != nil else { throw OwlClipFailure.invalid }
        return (items, ink)
    }
}

extension EditorSession {
    func owlClipCentre() -> OwlClipDrop? {
        guard let page = shownPage, !document.isReadOnly else { return nil }
        let centre = canvas?.visibleCenter(ofPage: currentPage)
            ?? CGPoint(x: page.size.width / 2, y: page.size.height / 2)
        return OwlClipDrop(pageID: page.id, point: centre)
    }

    func owlSelectedContent() throws -> (items: [PageItem], ink: PKDrawing?) {
        let items: [PageItem]
        let pageID: UUID
        if inkSelectionCount > 0, owlLassoObjects.isEmpty, let id = owlInkPageIDs.first {
            items = []
            pageID = id
        } else if let selection = owlTransferTargets() {
            items = selection.items
            pageID = selection.pageID
        } else {
            throw OwlDocumentError("请在同一页选中可用的对象或笔迹")
        }
        var ink: PKDrawing?
        if inkSelectionCount > 0 {
            let pieces = canvas?.selectedInkByPage() ?? []
            guard pieces.count == 1, let piece = pieces.first, piece.pageID == pageID,
                  piece.ink.strokes.count == inkSelectionCount else {
                throw OwlDocumentError("请分页面保存，未截取部分选区")
            }
            ink = piece.ink
        }
        return (items, ink)
    }

    func owlRecordClip(history: Bool = true) {
        let items: [PageItem], ink: PKDrawing?
        do { (items, ink) = try owlSelectedContent() }
        catch { owlNotice(error.localizedDescription); return }
        owlNotice("正在保存剪辑…")
        OwlClipLibrary.shared.save(items: items, ink: ink, history: history, session: self, automatic: false)
    }

    func owlRememberCopy(_ items: [PageItem], ink: PKDrawing?) {
        guard !document.manifest.library.isLocked, !document.isSetAside else { return }
        OwlClipLibrary.shared.save(items: items, ink: ink, history: true, session: self, automatic: true)
    }

    func owlPasteClip(_ id: UUID, at target: OwlClipDrop, includeMovie: Bool) {
        document.perform { [self] in
            do {
                let clip = try await OwlClipLibrary.shared.fetch(id)
                let partial = try await owlPlaceClip(clip, at: target, includeMovie: includeMovie)
                owlNotice(partial ? "已粘贴，可用内容已保留。部分媒体或页面引用在此笔记中不可用" : "已粘贴「\(clip.name)」")
            } catch { owlNotice("粘贴失败（" + error.localizedDescription + "）") }
        }
    }

    /// Only fresh, uncommitted image copies can be removed on failure.
    /// A same-notebook reference may have gone away while the clip was saved.
    func owlPlaceClip(_ clip: OwlClip, at target: OwlClipDrop, includeMovie: Bool = false,
                      asSymbol: Bool = false) async throws -> Bool {
        let package = document.package
        // Old symbols have no notebook ID. Do not resolve their movie or
        // page references against an unrelated notebook by filename.
        let same = clip.notebook == document.id || (!asSymbol && clip.notebook == nil)
        let pageID = target.pageID
        @MainActor func writable() -> Bool {
            !document.isReadOnly && !document.isSetAside && document.index(of: pageID) != nil &&
                (!document.manifest.library.isLocked || NotebookLock.shared.isUnlocked(document.id))
        }
        guard writable() else { throw OwlClipFailure.destination }
        let (decoded, originalInk) = try await Task.detached(priority: .userInitiated) {
            try clip.decodeSelection()
        }.value
        var ink = originalInk
        if ink != nil { _ = await document.ink(pageID) }
        var staged = [String]()
        defer { for file in staged { try? FileManager.default.removeItem(at: package.assetURL(file)) } }
        var files = [String: String]()
        for file in Set(decoded.compactMap(\.assetFile)) {
            guard OwlClipStore.simpleName(file) else { throw OwlClipFailure.invalid }
            let existing = OwlClipStore.asset(file, in: package.assetsDirectory)
            if let bytes = clip.resources?[file] {
                guard bytes.count <= OwlClipStore.maximumBytes, UIImage(data: bytes) != nil else { throw OwlClipFailure.invalid }
                let reuse = await Task.detached(priority: .userInitiated) {
                    existing.map { (try? Data(contentsOf: $0)) == bytes } ?? false
                }.value
                if reuse { files[file] = file; continue }
                var ext = (file as NSString).pathExtension.lowercased()
                if bytes.starts(with: [137,80,78,71,13,10,26,10]) { ext = "png" }
                if bytes.starts(with: [255,216,255]) { ext = "jpg" }
                let imageTypes = ["jpg", "jpeg", "png", "gif", "heic", "tif", "tiff", "webp"]
                let name = try await package.writeAsset(bytes, ext: imageTypes.contains(ext) ? ext : "img")
                staged.append(name)
                files[file] = name
            } else if same, existing != nil {
                files[file] = file
            } else if clip.version != nil {
                throw OwlClipFailure.invalid
            }
        }
        // Some legacy E04 entries actually contain the movie. Never write
        // a legacy filename into another notebook or overwrite a collision.
        var movies = [String: String]()
        if includeMovie, asSymbol || clip.version == nil {
            for file in Set(decoded.compactMap(\.localVideoFile)) {
                guard let bytes = clip.resources?[file], !bytes.isEmpty else { continue }
                let ext = (file as NSString).pathExtension.lowercased()
                guard OwlClipStore.simpleName(file), ["mp4", "mov", "m4v"].contains(ext)
                else { throw OwlClipFailure.invalid }
                if let url = OwlClipStore.asset(file, in: package.assetsDirectory) {
                    let matches = await Task.detached(priority: .utility) {
                        (try? Data(contentsOf: url, options: .mappedIfSafe)) == bytes
                    }.value
                    if matches { movies[file] = file; continue }
                }
                let name = try await package.writeAsset(bytes, ext: ext)
                staged.append(name)
                movies[file] = name
            }
        }
        try Task.checkCancellation()
        guard writable(), let i = document.index(of: pageID) else { throw OwlClipFailure.destination }
        let page = document.pages[i]
        let layers = OwlLayers.layers(forPage: page, notebook: document.id)
        let active = OwlLayers.currentID(notebook: document.id, layers: layers, page: page)
        guard let layer = layers.first(where: { $0.id == active }), OwlLayerLogic.isWritable(layer),
              layer.showsOn(pageID: page.id), !layer.isMaster || ink == nil else { throw OwlClipFailure.destination }

        var partial = false
        let videos = document.manifest.owlVideoLibrary
        var items = decoded.map { item -> PageItem in
            var result = item
            func missing(_ label: String) -> PageItem {
                partial = true
                var replacement = PageItem(id: item.id, content: .text(TextBox(string: "资源缺失 · " + label)),
                                           center: item.center, size: item.size, rotation: item.rotation)
                replacement.owlGroupID = item.owlGroupID
                replacement.raw["owlMissingAsset"] = .string(label)
                return replacement
            }
            if let file = item.assetFile {
                guard let name = files[file] else { return missing(file) }
                result.content = .image(file: name)
            }
            if let file = item.localVideoFile {
                if let name = movies[file] {
                    result.localVideoFile = name
                    if !asSymbol || !same || name != file { result.localVideoSourceID = nil }
                } else if !same || clip.resources?[file] != nil || OwlClipStore.asset(file, in: package.assetsDirectory) == nil {
                    result.localVideoFile = nil
                    result.localVideoSourceID = nil
                    result.localVideoDuration = nil
                    result.localVideoTitle = nil
                    result.raw["owlMissingAsset"] = .string(file)
                    if clip.resources?[file] == nil { partial = true }
                }
            }
            if let id = item.subpageID, !same || document.index(of: id) == nil {
                return missing(item.subpageTitle.isEmpty ? "子页面" : item.subpageTitle)
            }
            if let link = item.tapLink {
                var valid = true
                if let id = link.owlVideoID {
                    valid = same && videos?.bookmarks.contains(where: { $0.id == id && videos?.source($0.sourceID) != nil }) == true
                } else if let id = link.owlRecordingID {
                    valid = same && document.manifest.recordings.contains { $0.id == id }
                } else if case .page(let id) = link.destination {
                    valid = same && document.index(of: id) != nil
                }
                if !valid {
                    if item.link != nil { return missing(link.label.isEmpty ? "原笔记链接" : link.label) }
                    result.attachedLink = nil
                    partial = true
                }
            }
            if !same, result.raw["owlTimeAnchors"] != nil {
                result.raw["owlTimeAnchors"] = nil
                partial = true
            }
            return result
        }
        var fitted = false
        var inShape = false
        if asSymbol {
            let visible = canvas?.visibleRect(ofPage: i) ?? CGRect(origin: .zero, size: page.size)
            let bounds = items.map(\.owlBounds).reduce(ink?.bounds ?? .null) { $0.union($1) }
            var fit: CGRect?
            if UserDefaults.standard.bool(forKey: "owlSymbolShapeFit") {
                for host in page.items.reversed() where host.shape != nil && !host.owlLocked {
                    guard LassoObjects.isSelectable(host, notebook: document.id, page: page) else { continue }
                    fit = OwlSymbolLayout.fittedBox(host, at: target.point, bounds: bounds)
                    if fit != nil { break }
                }
            }
            inShape = fit != nil
            let auto = UserDefaults.standard.object(forKey: "owlSymbolAutoScale") as? Bool ?? true
            guard let layout = OwlSymbolLayout(bounds: bounds, visible: visible, point: target.point,
                                              fit: fit, autoScale: auto)
            else { throw OwlClipFailure.destination }
            let group = items.count > 1 ? UUID() : nil
            items = items.map { layout.place($0, group: group) }
            ink = ink?.transformed(using: CGAffineTransform(a: layout.scale, b: 0, c: 0,
                                                            d: layout.scale, tx: layout.tx, ty: layout.ty))
            fitted = layout.scale < 1
        }
        guard owlPasteItems(items, ink: ink, on: page, layerID: active, centre: target.point,
                            actionName: asSymbol ? "放置符号" : "粘贴剪辑", inPlace: asSymbol)
        else { throw OwlClipFailure.invalid }
        staged.removeAll()
        if asSymbol {
            let hint = inShape ? "，已适配形状" : (fitted ? "，已等比缩小至可见区域" : "")
            owlNotice("已放置「\(clip.name)」" + hint
                      + (partial ? "，部分媒体或链接需回原笔记使用" : ""))
        }
        return partial
    }
}
