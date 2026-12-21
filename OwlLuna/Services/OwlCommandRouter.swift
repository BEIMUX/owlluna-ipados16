import Foundation

/// J05 命令路由：快捷格、菜单、键盘、辅助操作共用同一 CommandID 注册表。
/// 路由先跑 canExecute（给出中文禁用原因），再分派；未知 ID 跳过并报告，
/// 不静默吞掉。纯 Foundation，可在 Verification 里单独编译测试。
struct OwlCommandID: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    var rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }
    var description: String { rawValue }

    // A04 目录七类分组下的稳定 ID；新增命令只往这里加，不改旧 ID 拼写。
    static let undo = OwlCommandID("undo")
    static let redo = OwlCommandID("redo")
    static let layers = OwlCommandID("layers")
    static let penCollections = OwlCommandID("penCollections")
    static let lasso = OwlCommandID("lasso")
    static let eraser = OwlCommandID("eraser")
    static let text = OwlCommandID("text")
    static let insertImage = OwlCommandID("insertImage")
    static let insertTable = OwlCommandID("insertTable")
    static let insertSymbol = OwlCommandID("insertSymbol")
    static let video = OwlCommandID("video")
    static let recordTime = OwlCommandID("recordTime")
    static let screenshot = OwlCommandID("screenshot")
    static let deleteSelection = OwlCommandID("deleteSelection")
    static let copySelection = OwlCommandID("copySelection")
    static let paste = OwlCommandID("paste")
    static let share = OwlCommandID("share")
    static let exportPDF = OwlCommandID("exportPDF")
    static let pageSettings = OwlCommandID("pageSettings")
    static let bookmarks = OwlCommandID("bookmarks")
    static let search = OwlCommandID("search")
    static let zoomWindow = OwlCommandID("zoomWindow")
}

enum OwlCommandCategory: String, Sendable, CaseIterable {
    case undo, view, writing, selection, drawing, media, document
    /// A04 目录分组中文名。
    var title: String {
        switch self {
        case .undo: return "撤销"
        case .view: return "视图"
        case .writing: return "书写"
        case .selection: return "选择"
        case .drawing: return "绘制"
        case .media: return "媒体"
        case .document: return "文档"
        }
    }
}

/// canExecute 看的上下文快照：调用方在分派前填，路由不回读界面状态。
struct OwlCommandContext: Sendable {
    var isReadOnly = false
    var selectionCount = 0
    var activeLayerWritable = true
    var activeLayerName = ""
    var canUndo = false
    var canRedo = false
    var clipboardHasContent = false
    var mediaCapabilities = OwlMediaCapabilities.none
    var isOnline = true
}

struct OwlCommandSpec: Sendable {
    var id: OwlCommandID
    /// J02 无障碍中文名：按钮朗读名与禁用原因都从这里取，不在各处另写。
    var title: String
    var category: OwlCommandCategory
    /// 只读文档里是否仍可用（视图/导出类）。
    var allowedWhenReadOnly = false
    var needsSelection = false
    var needsWritableLayer = false
    /// 需要的媒体能力；nil 表示与媒体无关。能力未点亮时按钮禁用并说明（J09）。
    var mediaNeed: OwlMediaCapability?
}

enum OwlCommandOutcome: Sendable, Equatable {
    case performed
    /// canExecute 未过：中文原因，可直接给用户看（J02 禁用原因）。
    case disabled(reason: String)
    /// 注册表里没有这个 ID：跳过并报告，布局里残留的失效格位走这条。
    case unknown(OwlCommandID)
    /// 需要用户先做选择（选页、选目标等），由调用方接下一步。
    case needsChoice(String)
    case failed(String)
}

@MainActor
final class OwlCommandRouter {
    private(set) var specs: [OwlCommandID: OwlCommandSpec] = [:]
    private var handlers: [OwlCommandID: (OwlCommandContext) -> OwlCommandOutcome] = [:]
    /// 被跳过的失效 ID 记录，供设置页/诊断报告（A04「失效 ID 跳过并报告」）。
    private(set) var skippedUnknown: [OwlCommandID] = []

    init(registerBuiltins: Bool = true) {
        if registerBuiltins { for spec in Self.builtinSpecs { register(spec) } }
    }

    func register(_ spec: OwlCommandSpec) { specs[spec.id] = spec }

    func on(_ id: OwlCommandID, handler: @escaping (OwlCommandContext) -> OwlCommandOutcome) {
        handlers[id] = handler
    }

    /// 目录：按 A04 七类分组、组内按注册表顺序。快捷格/菜单/键盘都从这里取，
    /// 不再各写一份清单。
    func catalog() -> [(category: OwlCommandCategory, commands: [OwlCommandSpec])] {
        OwlCommandCategory.allCases.map { category in
            (category, Self.builtinSpecs.filter { $0.category == category }
                .compactMap { specs[$0.id] }
                + specs.values.filter { $0.category == category && !Self.builtinIDs.contains($0.id) }
                    .sorted { $0.id.rawValue < $1.id.rawValue })
        }
    }

    /// 先 canExecute 再分派。返回 nil 原因表示可执行。
    func disabledReason(_ id: OwlCommandID, context: OwlCommandContext) -> String? {
        guard let spec = specs[id] else { return "这个功能不存在" }
        if context.isReadOnly, !spec.allowedWhenReadOnly {
            return "这本笔记是只读的，不能\(spec.title)"
        }
        if spec.needsSelection, context.selectionCount == 0 {
            return "先选中内容，再\(spec.title)"
        }
        if spec.needsWritableLayer, !context.activeLayerWritable {
            let name = context.activeLayerName.isEmpty ? "当前图层" : "图层「\(context.activeLayerName)」"
            return "\(name)已锁定或隐藏，先选一个可写的图层"
        }
        if id == .undo, !context.canUndo { return "没有可撤销的操作" }
        if id == .redo, !context.canRedo { return "没有可重做的操作" }
        if id == .paste, !context.clipboardHasContent { return "剪贴板是空的" }
        if let need = spec.mediaNeed, !context.mediaCapabilities.contains(need) {
            return context.mediaCapabilities.disabledReason(for: need)
        }
        return nil
    }

    func canExecute(_ id: OwlCommandID, context: OwlCommandContext) -> Bool {
        specs[id] != nil && disabledReason(id, context: context) == nil
    }

    @discardableResult
    func dispatch(_ id: OwlCommandID, context: OwlCommandContext) -> OwlCommandOutcome {
        guard specs[id] != nil else {
            if !skippedUnknown.contains(id) { skippedUnknown.append(id) }
            return .unknown(id)
        }
        if let reason = disabledReason(id, context: context) {
            return .disabled(reason: reason)
        }
        guard let handler = handlers[id] else {
            return .failed("「\(specs[id]?.title ?? id.rawValue)」还没有接上")
        }
        return handler(context)
    }

    /// 校验一份持久化的快捷格布局：失效 ID 跳过并报告，其余保持原序（A04）。
    func validateLayout(_ ids: [OwlCommandID]) -> (kept: [OwlCommandID], skipped: [OwlCommandID]) {
        var kept: [OwlCommandID] = [], skipped: [OwlCommandID] = []
        for id in ids {
            if specs[id] != nil { kept.append(id) } else { skipped.append(id) }
        }
        for id in skipped where !skippedUnknown.contains(id) { skippedUnknown.append(id) }
        return (kept, skipped)
    }

    static let builtinIDs: Set<OwlCommandID> = Set(builtinSpecs.map(\.id))

    static let builtinSpecs: [OwlCommandSpec] = [
        .init(id: .undo, title: "撤销", category: .undo),
        .init(id: .redo, title: "重做", category: .undo),
        .init(id: .layers, title: "图层", category: .view, allowedWhenReadOnly: true),
        .init(id: .bookmarks, title: "书签", category: .view, allowedWhenReadOnly: true),
        .init(id: .search, title: "查找", category: .view, allowedWhenReadOnly: true),
        .init(id: .zoomWindow, title: "放大书写窗", category: .view, allowedWhenReadOnly: true),
        .init(id: .penCollections, title: "笔集合", category: .writing),
        .init(id: .eraser, title: "橡皮", category: .writing, needsWritableLayer: true),
        .init(id: .text, title: "文字", category: .writing, needsWritableLayer: true),
        .init(id: .lasso, title: "套索选择", category: .selection, allowedWhenReadOnly: true),
        .init(id: .copySelection, title: "复制所选", category: .selection,
              allowedWhenReadOnly: true, needsSelection: true),
        .init(id: .deleteSelection, title: "删除所选", category: .selection, needsSelection: true),
        .init(id: .paste, title: "粘贴", category: .selection, needsWritableLayer: true),
        .init(id: .insertImage, title: "插入图片", category: .drawing, needsWritableLayer: true),
        .init(id: .insertTable, title: "插入表格", category: .drawing, needsWritableLayer: true),
        .init(id: .insertSymbol, title: "插入符号", category: .drawing, needsWritableLayer: true),
        .init(id: .video, title: "视频", category: .media, allowedWhenReadOnly: true),
        .init(id: .recordTime, title: "记时间点", category: .media, mediaNeed: .readTime),
        .init(id: .screenshot, title: "截图到页面", category: .media,
              needsWritableLayer: true, mediaNeed: .capture),
        .init(id: .pageSettings, title: "页面设置", category: .document),
        .init(id: .share, title: "分享", category: .document, allowedWhenReadOnly: true),
        .init(id: .exportPDF, title: "导出 PDF", category: .document, allowedWhenReadOnly: true),
    ]
}
