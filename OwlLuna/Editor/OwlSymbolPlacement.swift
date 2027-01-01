import UIKit
import PencilKit

enum OwlSymbolPacks {
    static let shared = OwlSymbolArchive(directory: StorageRoot.live.url.appendingPathComponent("Symbols"))
}

struct OwlSymbolStamp: Identifiable {
    let id = UUID()
    let pack: OwlSymbolPack
    let continuous: Bool
    let includeMovie: Bool
}

extension OwlSymbolLayout {
    /// Search in page space. The stamp stays upright even when its host rotates.
    static func fittedBox(_ item: PageItem, at point: CGPoint, bounds: CGRect) -> CGRect? {
        guard let shape = item.shape, !bounds.isEmpty else { return nil }
        var transform = CGAffineTransform(translationX: item.center.x, y: item.center.y)
            .rotated(by: item.rotation).translatedBy(x: -item.size.width / 2, y: -item.size.height / 2)
        guard let path = shape.outline(in: item.size).copy(using: &transform),
              path.contains(point, using: .evenOdd) else { return nil }
        let origin = path.contains(item.center, using: .evenOdd) ? item.center : point
        let region = path.normalized(using: .evenOdd)
        let box = path.boundingBoxOfPath
        var lower: CGFloat = 0
        var upper = min(box.width / bounds.width, box.height / bounds.height)
        for _ in 0..<12 {
            let scale = (lower + upper) / 2
            let w = scale * bounds.width, h = scale * bounds.height
            let rect = CGRect(x: origin.x - w / 2, y: origin.y - h / 2, width: w, height: h)
            if CGPath(rect: rect, transform: nil).subtracting(region).isEmpty { lower = scale }
            else { upper = scale }
        }
        let w = bounds.width * lower * 0.9, h = bounds.height * lower * 0.9
        guard w >= 1, h >= 1 else { return nil }
        return CGRect(x: origin.x - w / 2, y: origin.y - h / 2, width: w, height: h)
    }

    func place(_ item: PageItem, group: UUID?) -> PageItem {
        var copy = item
        copy.center = map(item.center)
        copy.size = CGSize(width: item.size.width * scale, height: item.size.height * scale)
        copy.owlGroupID = group
        if var box = item.text {
            if box.face == .fraunces, UIFont(name: "Fraunces", size: 12) == nil {
                copy.raw["owlOrigFace"] = .string(box.face.rawValue)
                box.face = .serif
            }
            box.fontSize = max(TextBox.fontSizes.lowerBound, box.fontSize * scale)
            copy.content = .text(box)
        }
        if var shape = item.shape {
            shape.strokeWidth *= scale
            shape.cornerRadius *= scale
            shape.profile.corners = shape.profile.corners.mapValues { $0 * Double(scale) }
            copy.content = .shape(shape)
        }
        if var line = item.connector {
            line.freeStart = map(line.freeStart)
            line.freeEnd = map(line.freeEnd)
            line.waypoints = line.waypoints.map { CGPoint(x: $0.x, y: $0.y * scale) }
            line.labelOffset *= scale
            line.width *= scale
            copy.content = .connector(line)
        }
        return copy
    }
}

extension OwlSymbolPack {
    static func snapshot(items: [PageItem], ink: PKDrawing?, notebook: UUID, folder: URL) throws -> Self {
        let resize = UserDefaults.standard.object(forKey: "owlSymbolResize") as? Bool ?? true
        let clip = try OwlClip.snapshot(items: items, ink: ink, notebook: notebook, folder: folder,
                                        resizeImages: resize)
        guard clip.thumbnailPNG != nil else { throw OwlDocumentError("无法生成符号预览，请调整选区") }
        return Self(name: clip.name, itemJSONs: clip.itemJSON,
                    assets: (clip.resources ?? [:]).mapValues { $0.base64EncodedString() },
                    inkBase64: clip.inkData?.base64EncodedString(), thumbnailPNG: clip.thumbnailPNG, notebook: notebook)
    }

    /// Only invoked on explicit consent. A reference-only symbol can play
    /// the original in its own notebook without exporting the movie.
    func embeddingMovies(in folder: URL) throws -> Self {
        let clip = try selection(includeMovie: false)
        let items = try clip.decodeSelection().0
        var remaining = OwlClipStore.maximumBytes - (clip.inkData?.count ?? 0)
        for json in itemJSONs { remaining -= json.utf8.count }
        for data in (clip.resources ?? [:]).values { remaining -= data.count }
        var result = self
        for name in Set(items.compactMap(\.localVideoFile)) {
            let ext = (name as NSString).pathExtension.lowercased()
            guard ["mp4", "m4v", "mov"].contains(ext), let url = OwlClipStore.asset(name, in: folder),
                  result.assets[name] == nil, let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 0 else { throw OwlDocumentError("视频文件不可用，请改为仅保留引用") }
            guard size <= remaining else { throw OwlDocumentError("符号超过 32 MB，请改为仅保留视频引用") }
            let bytes = try Data(contentsOf: url)
            guard bytes.count == size else { throw OwlClipFailure.invalid }
            result.assets[name] = bytes.base64EncodedString()
            remaining -= size
        }
        return result
    }

    func selection(includeMovie: Bool) throws -> OwlClip {
        var available = OwlClipStore.maximumBytes
        for json in itemJSONs { available -= json.utf8.count }
        guard available >= 0 else { throw OwlClipFailure.tooLarge }
        func bytes(_ value: String) throws -> Data {
            guard value.utf8.count <= ((available + 2) / 3) * 4 else { throw OwlClipFailure.tooLarge }
            guard let data = Data(base64Encoded: value), !data.isEmpty else { throw OwlClipFailure.invalid }
            available -= data.count
            guard available >= 0 else { throw OwlClipFailure.tooLarge }
            return data
        }
        let ink = try inkBase64.map(bytes)
        var clip = OwlClip(id: id, name: name, itemJSON: itemJSONs, thumbnailPNG: thumbnailPNG,
                           savedAt: createdAt, version: 1, notebook: notebook, inkData: ink)
        let items = try clip.decodeSelection().0
        let images = Set(items.compactMap(\.assetFile))
        let movies = Set(items.compactMap(\.localVideoFile))
        guard images.isDisjoint(with: movies) else { throw OwlClipFailure.invalid }
        var files = [String: Data]()
        for file in images.union(movies) {
            guard OwlClipStore.simpleName(file) else { throw OwlClipFailure.invalid }
            if let value = assets[file], images.contains(file) || includeMovie {
                files[file] = try bytes(value)
            } else if images.contains(file) {
                throw OwlDocumentError("符号缺少图片，未放置")
            }
        }
        clip.resources = files
        return clip
    }
}

extension EditorSession {
    func owlSymbolDraft() async throws -> OwlSymbolPack {
        let (items, ink) = try owlSelectedContent()
        let id = document.id, folder = document.package.assetsDirectory
        return try await Task.detached(priority: .userInitiated) {
            try OwlSymbolPack.snapshot(items: items, ink: ink, notebook: id, folder: folder)
        }.value
    }

    func owlSaveSymbol(_ draft: OwlSymbolPack, name: String, setID: UUID?, includeMovie: Bool) async throws {
        let folder = document.package.assetsDirectory
        guard !document.isSetAside, draft.notebook == document.id,
              !document.manifest.library.isLocked || NotebookLock.shared.isUnlocked(document.id)
        else { throw OwlClipFailure.destination }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let pack = try await Task.detached(priority: .userInitiated) {
            var pack = includeMovie ? try draft.embeddingMovies(in: folder) : draft
            pack.name = title.isEmpty ? "我的符号" : title
            pack.id = UUID()
            pack.createdAt = .now
            try OwlSymbolPacks.shared.edit { $0.insert(pack, at: 0) }
            return pack
        }.value
        if let setID { OwlSymbolSets.assign(symbolID: pack.id, to: setID) }
        owlNotice("「\(pack.name)」已存入符号库")
    }

    func owlPlaceStamp(_ stamp: OwlSymbolStamp, at target: OwlClipDrop) {
        guard owlSymbolStamp?.id == stamp.id else { return }
        if !stamp.continuous { owlSymbolStamp = nil }
        document.perform { [self] in
            do {
                let clip = try await Task.detached(priority: .userInitiated) {
                    try stamp.pack.selection(includeMovie: stamp.includeMovie)
                }.value
                _ = try await owlPlaceClip(clip, at: target, includeMovie: stamp.includeMovie, asSymbol: true)
            } catch { owlNotice("放置失败（" + error.localizedDescription + "）") }
        }
    }
}
