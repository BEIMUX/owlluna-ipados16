import Foundation
import CoreGraphics

/// J06 对象模型与关系约束：raw 关系逐步类型化。
/// 原则：新字段只加不改旧键；未知键原样保留（未来版本不被覆盖）；
/// 类型化访问器读写同一 raw 字典，老版本读到未知键会保留。
/// 这里补齐 Link/Bookmark/TimeAnchor/Table/Image 的规格字段与反向引用表。

// MARK: Link 补齐字段（hitPath / viewRect / fallback）

/// Link(id, sourceID, hitPath, targetKind, targetID, viewRect, fallback) 的
/// 附加字段，存在 owlLink 对象里，与既有 target/notebook/url 并列。
struct OwlLinkSpec: Sendable, Equatable {
    /// 命中路径（页点多边形）；nil 用对象包围框。
    var hitPath: [CGPoint]?
    /// 跳转后要对准的视图矩形（页点）。
    var viewRect: CGRect?
    /// 目标缺失时的回退说明（显示给用户，不静默失败）。
    var fallback: String?

    init(hitPath: [CGPoint]? = nil, viewRect: CGRect? = nil, fallback: String? = nil) {
        self.hitPath = hitPath
        self.viewRect = viewRect
        self.fallback = fallback
    }
}

extension PageItem {
    var owlLinkSpec: OwlLinkSpec {
        get {
            let object = raw["owlLink"]?.objectValue ?? [:]
            var spec = OwlLinkSpec()
            if let points = object["hitPath"]?.arrayValue {
                let parsed = points.compactMap { pair -> CGPoint? in
                    guard let xy = pair.arrayValue, xy.count == 2,
                          let x = xy[0].doubleValue, let y = xy[1].doubleValue,
                          x.isFinite, y.isFinite else { return nil }
                    return CGPoint(x: x, y: y)
                }
                spec.hitPath = parsed.count >= 3 ? parsed : nil
            }
            if let rect = object["viewRect"]?.arrayValue, rect.count == 4 {
                let values = rect.compactMap(\.doubleValue)
                if values.count == 4, values.allSatisfy(\.isFinite) {
                    spec.viewRect = CGRect(x: values[0], y: values[1],
                                           width: values[2], height: values[3])
                }
            }
            spec.fallback = object["fallback"]?.stringValue
            return spec
        }
        set {
            var object = raw["owlLink"]?.objectValue ?? [:]
            object["hitPath"] = newValue.hitPath.map { points in
                .array(points.map { .array([.number(Double($0.x)), .number(Double($0.y))]) })
            }
            object["viewRect"] = newValue.viewRect.map { rect in
                .array([rect.minX, rect.minY, rect.width, rect.height].map { .number(Double($0)) })
            }
            object["fallback"] = newValue.fallback.map(JSONValue.string)
            raw["owlLink"] = object.isEmpty ? nil : .object(object)
        }
    }
}

// MARK: Bookmark 补齐字段（layers / holdMs / transitionMs）

/// Bookmark(id, pageID, view, layers, holdMs, transitionMs)。
struct OwlBookmarkSpec: Sendable, Equatable, Identifiable {
    var id: UUID
    var pageID: UUID
    /// 视图：缩放 + 中心（页点）。
    var zoom: Double
    var centerX: Double
    var centerY: Double
    /// 跳转时要恢复的图层可见集；nil 表示不动图层。
    var visibleLayerIDs: [UUID]?
    /// 停留/过渡毫秒（影片通道用）。
    var holdMs: Int?
    var transitionMs: Int?

    var json: JSONValue {
        var object: [String: JSONValue] = [
            "id": .string(id.uuidString),
            "page": .string(pageID.uuidString),
            "zoom": .number(zoom),
            "cx": .number(centerX),
            "cy": .number(centerY),
        ]
        object["layers"] = visibleLayerIDs.map { .array($0.map { .string($0.uuidString) }) }
        object["holdMs"] = holdMs.map { .number(Double($0)) }
        object["transitionMs"] = transitionMs.map { .number(Double($0)) }
        return .object(object)
    }

    init?(json: JSONValue) {
        guard let object = json.objectValue,
              let id = object["id"]?.uuidValue,
              let pageID = object["page"]?.uuidValue else { return nil }
        self.id = id
        self.pageID = pageID
        zoom = object["zoom"]?.doubleValue ?? 1
        centerX = object["cx"]?.doubleValue ?? 0
        centerY = object["cy"]?.doubleValue ?? 0
        visibleLayerIDs = object["layers"]?.arrayValue?.compactMap(\.uuidValue)
        holdMs = object["holdMs"]?.intValue
        transitionMs = object["transitionMs"]?.intValue
    }

    init(id: UUID = UUID(), pageID: UUID, zoom: Double = 1,
         centerX: Double = 0, centerY: Double = 0,
         visibleLayerIDs: [UUID]? = nil, holdMs: Int? = nil, transitionMs: Int? = nil) {
        self.id = id
        self.pageID = pageID
        self.zoom = zoom
        self.centerX = centerX
        self.centerY = centerY
        self.visibleLayerIDs = visibleLayerIDs
        self.holdMs = holdMs
        self.transitionMs = transitionMs
    }
}

// MARK: TimeAnchor 补齐字段（frameMs / origin / captionRef）

/// TimeAnchor(id, mediaID, tMs, origin, frameMs, ownerID, captionRef)。
/// tMs 是点击时刻（整数毫秒），frameMs 是实际截到的帧时刻，
/// origin 标自动/手工（J09）。J09 示例：tMs 73420、frameMs 73433。
struct OwlTimeAnchor: Sendable, Equatable, Identifiable {
    var id: UUID
    var mediaID: UUID
    var tMs: Int
    var origin: OwlTimeAnchorOrigin
    var frameMs: Int?
    /// 截图对象 ID（owner）；复制截图生成新锚点仍引用同一 mediaID。
    var ownerID: UUID?
    var captionRef: String?

    var json: JSONValue {
        var object: [String: JSONValue] = [
            "id": .string(id.uuidString),
            "media": .string(mediaID.uuidString),
            "tMs": .number(Double(tMs)),
            "origin": .string(origin.rawValue),
        ]
        object["frameMs"] = frameMs.map { .number(Double($0)) }
        object["owner"] = ownerID.map { .string($0.uuidString) }
        object["caption"] = captionRef.map(JSONValue.string)
        return .object(object)
    }

    init?(json: JSONValue) {
        guard let object = json.objectValue,
              let id = object["id"]?.uuidValue,
              let mediaID = object["media"]?.uuidValue,
              let tMs = object["tMs"]?.intValue else { return nil }
        self.id = id
        self.mediaID = mediaID
        self.tMs = tMs
        origin = object["origin"]?.stringValue.flatMap(OwlTimeAnchorOrigin.init(rawValue:)) ?? .player
        frameMs = object["frameMs"]?.intValue
        ownerID = object["owner"]?.uuidValue
        captionRef = object["caption"]?.stringValue
    }

    init(id: UUID = UUID(), mediaID: UUID, tMs: Int, origin: OwlTimeAnchorOrigin = .player,
         frameMs: Int? = nil, ownerID: UUID? = nil, captionRef: String? = nil) {
        self.id = id
        self.mediaID = mediaID
        self.tMs = tMs
        self.origin = origin
        self.frameMs = frameMs
        self.ownerID = ownerID
        self.captionRef = captionRef
    }

    /// 复制截图：新锚点、新 owner，仍引用同一媒体（J09 示例记录）。
    func copiedForNewOwner(_ newOwnerID: UUID) -> OwlTimeAnchor {
        var copy = self
        copy.id = UUID()
        copy.ownerID = newOwnerID
        return copy
    }
}

// MARK: Table 单元格稳定 ID / Image 蒙版与校正矩阵

extension OwlTable {
    /// 行列各有 ID：存 raw 的 owlTableRowIDs/owlTableColIDs 时用它们，
    /// 没有时按位置派生稳定 ID（同一表格同一格永远同 ID，迁移不漂移）。
    func cellID(tableID: UUID, row: Int, col: Int,
                rowIDs: [UUID]? = nil, colIDs: [UUID]? = nil) -> String {
        let rowPart = rowIDs.flatMap { $0.indices.contains(row) ? $0[row].uuidString : nil }
            ?? "r\(row)"
        let colPart = colIDs.flatMap { $0.indices.contains(col) ? $0[col].uuidString : nil }
            ?? "c\(col)"
        return "\(tableID.uuidString)/\(rowPart)/\(colPart)"
    }
}

extension PageItem {
    /// Image 蒙版资源引用（J06 Image 存原资源、裁切、蒙版及校正矩阵）。
    var owlMaskFile: String? {
        get { raw["owlMaskFile"]?.stringValue }
        set { raw["owlMaskFile"] = newValue.map(JSONValue.string) }
    }

    /// 透视/校正矩阵（3×3，行优先 9 个数）；nil 为恒等。
    var owlCorrectionMatrix: [Double]? {
        get {
            guard let values = raw["owlCorrection"]?.arrayValue?.compactMap(\.doubleValue),
                  values.count == 9, values.allSatisfy(\.isFinite) else { return nil }
            return values
        }
        set {
            raw["owlCorrection"] = newValue.flatMap { values in
                values.count == 9 && values.allSatisfy(\.isFinite)
                    ? .array(values.map(JSONValue.number)) : nil
            }
        }
    }

    /// 父对象 ID（父子变换只乘一次）；组 ID 已有 owlGroupID。
    var owlParentItemID: UUID? {
        get { raw["owlParentItem"]?.uuidValue }
        set { raw["owlParentItem"] = newValue.map { .string($0.uuidString) } }
    }

    /// 图层归属（raw["layer"] 的类型化读法；写入仍走既有图层代码）。
    var owlLayerKey: String? { raw["layer"]?.stringValue }
}

// MARK: 反向引用表与迁移校验

/// 反向引用表：target → 引用它的 source 列表。改目标/删目标时同步查表，
/// 不再全量扫描或不查（J06）。构建是一次扫描，查询 O(1)。
struct OwlReverseReferenceIndex: Sendable {
    /// 被引用的页 ID → 引用它的对象 ID。
    private(set) var pageReferrers: [UUID: [UUID]] = [:]
    /// 被引用的对象 ID（评论指向/截图配对/父对象）→ 引用者。
    private(set) var itemReferrers: [UUID: [UUID]] = [:]
    /// 悬空引用：目标不存在的引用（source, target 描述）。
    private(set) var dangling: [(source: UUID, target: String)] = []

    static func build(pages: [(pageID: UUID, items: [PageItem])]) -> OwlReverseReferenceIndex {
        var index = OwlReverseReferenceIndex()
        let pageIDs = Set(pages.map(\.pageID))
        let itemIDs = Set(pages.flatMap { $0.items.map(\.id) })
        for (_, items) in pages {
            for item in items {
                if let target = item.tapLink?.target {
                    index.pageReferrers[target, default: []].append(item.id)
                    if !pageIDs.contains(target) {
                        index.dangling.append((item.id, "页 \(target.uuidString)"))
                    }
                }
                if let subpage = item.subpageID {
                    index.pageReferrers[subpage, default: []].append(item.id)
                    if !pageIDs.contains(subpage) {
                        index.dangling.append((item.id, "子页面 \(subpage.uuidString)"))
                    }
                }
                for referenced in [item.raw["owlCommentFor"]?.uuidValue,
                                   item.owlVideoShotID,
                                   item.owlParentItemID].compactMap({ $0 }) {
                    index.itemReferrers[referenced, default: []].append(item.id)
                    if !itemIDs.contains(referenced) {
                        index.dangling.append((item.id, "对象 \(referenced.uuidString)"))
                    }
                }
            }
        }
        return index
    }

    func referrers(ofPage pageID: UUID) -> [UUID] { pageReferrers[pageID] ?? [] }
    func referrers(ofItem itemID: UUID) -> [UUID] { itemReferrers[itemID] ?? [] }
}

/// 迁移/打开时的模型校验报告：重复 ID、悬空引用、类型不对的 raw 键、
/// 未知键计数（保留不删）。校验只报告不改数据，修复由调用方决定。
struct OwlModelValidationReport: Sendable {
    var duplicateItemIDs: [UUID] = []
    var danglingReferences: [String] = []
    var mistypedKeys: [String] = []
    var unknownKeyCount = 0
    var isClean: Bool {
        duplicateItemIDs.isEmpty && danglingReferences.isEmpty && mistypedKeys.isEmpty
    }
}

enum OwlModelValidator {
    /// 已知 raw 键及其期望类型；不在表里的键算未知键，保留计数。
    static let knownKeys: [String: String] = [
        "layer": "string", "owlGroup": "uuid", "owlLocked": "bool",
        "owlOpacity": "number", "owlLink": "object", "owlComment": "string",
        "owlCommentFor": "uuid", "owlVideoShotID": "uuid", "crop": "array",
        "owlMaskFile": "string", "owlCorrection": "array", "owlParentItem": "uuid",
        "owlTextMinH": "number", "source": "string",
        "owlLocalVideoFile": "string", "owlLocalVideoSourceID": "uuid",
        "owlLocalVideoTitle": "string", "owlLocalVideoDuration": "number",
    ]

    static func validate(pages: [(pageID: UUID, items: [PageItem])]) -> OwlModelValidationReport {
        var report = OwlModelValidationReport()
        var seen: Set<UUID> = []
        for (_, items) in pages {
            for item in items {
                if !seen.insert(item.id).inserted { report.duplicateItemIDs.append(item.id) }
                for (key, value) in item.raw {
                    guard let expected = knownKeys[key] else {
                        // 结构键（id/x/y/kind…）不算未知关系键。
                        if !structuralKeys.contains(key) { report.unknownKeyCount += 1 }
                        continue
                    }
                    if !matches(value, expected: expected) {
                        report.mistypedKeys.append("\(item.id.uuidString) 的 \(key) 应为 \(expected)")
                    }
                }
            }
        }
        let index = OwlReverseReferenceIndex.build(pages: pages)
        report.danglingReferences = index.dangling.map {
            "\($0.source.uuidString) 指向不存在的\($0.target)"
        }
        return report
    }

    private static let structuralKeys: Set<String> = [
        "id", "x", "y", "w", "h", "r", "kind", "file", "name", "text", "fs",
        "bold", "color", "align", "face", "italic", "underline", "list",
        "highlight", "checked", "checkedText", "label", "url", "notebook",
        "page", "target", "rows", "cols", "cells", "header", "tint", "fit",
    ]

    private static func matches(_ value: JSONValue, expected: String) -> Bool {
        switch expected {
        case "string": return value.stringValue != nil
        case "uuid": return value.uuidValue != nil
        case "bool": return value.boolValue != nil
        case "number": return value.doubleValue != nil
        case "array": return value.arrayValue != nil
        case "object": return value.objectValue != nil
        default: return true
        }
    }
}
