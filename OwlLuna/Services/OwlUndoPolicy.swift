import Foundation

/// J04 交互状态与撤销边界的统一实现：提交粒度、历史上限、临时工具返回栈、
/// 面板唯一实例、单发声、会话状态机。各功能组接线时用这里的类型，
/// 不再各写一套粒度规则。

// MARK: 提交粒度

/// 一次可见操作何时真正修改文档（J04 编辑提交）。
enum OwlCommitGranularity: Sendable {
    case stroke            // 书写按一笔
    case continuousTouch   // 擦除按一次连续接触
    case drag              // 多选变换按一次拖动
    case package           // 组合粘贴按整包
    case textCompletion    // 文字按一次完成
    case propertyRelease   // 属性滑动松手提交一条
    case never             // 取消/缩放视图/展开面板不进文档撤销栈
}

/// 属性滑条（透明度/线宽等）：滑动中只预览，松手提交一条撤销。
/// 解决「图片烘焙/透明度双步、表格样式与内容分开」一类双步撤销：
/// 一次拖动无论经过多少中间值，只产生一个 commit。
@MainActor
final class OwlPropertyScrub<Value: Equatable> {
    private(set) var startValue: Value?
    private(set) var previewValue: Value?
    var isScrubbing: Bool { startValue != nil }

    func begin(_ value: Value) {
        startValue = value
        previewValue = value
    }

    /// 滑动中：只更新预览，不写文档、不进撤销栈。
    func update(_ value: Value) {
        guard isScrubbing else { return }
        previewValue = value
    }

    /// 松手：值变了才返回一条提交（from→to）；没变返回 nil，不产生空撤销步。
    func end() -> (from: Value, to: Value)? {
        defer { startValue = nil; previewValue = nil }
        guard let start = startValue, let end = previewValue, start != end else { return nil }
        return (start, end)
    }

    /// 取消：预览作废，文档保持原值。
    func cancel() -> Value? {
        defer { startValue = nil; previewValue = nil }
        return startValue
    }
}

// MARK: 历史上限

/// J04 历史：建议内存上限 100 步或 64 MB；撤销后新编辑清重做。
/// 图层/符号/书签这类存文档外的操作也进同一套栈语义（明确的侧栈），
/// 不再「改了不能撤销」。
@MainActor
final class OwlUndoStack<Entry> {
    static var maxSteps: Int { 100 }
    static var maxBytes: Int { 64 * 1024 * 1024 }

    struct Step {
        var label: String
        var entry: Entry
        var byteEstimate: Int
    }

    private(set) var undoSteps: [Step] = []
    private(set) var redoSteps: [Step] = []
    var canUndo: Bool { !undoSteps.isEmpty }
    var canRedo: Bool { !redoSteps.isEmpty }
    var undoLabel: String? { undoSteps.last?.label }
    var totalBytes: Int {
        undoSteps.reduce(0) { sum, step in
            let result = sum.addingReportingOverflow(step.byteEstimate)
            return result.overflow ? Int.max : result.partialValue
        }
    }

    /// 新编辑：清重做，超上限从最旧一端裁（较早历史可落盘，裁掉前回调）。
    var onEvict: ((Step) -> Void)?

    func record(label: String, entry: Entry, byteEstimate: Int = 0) {
        redoSteps.removeAll()
        undoSteps.append(Step(label: label, entry: entry, byteEstimate: max(0, byteEstimate)))
        while undoSteps.count > Self.maxSteps || totalBytes > Self.maxBytes {
            guard undoSteps.count > 1 else { break }
            // Optional chaining skips evaluation of arguments when there
            // is no observer. The stack must shrink in either case.
            let removed = undoSteps.removeFirst()
            onEvict?(removed)
        }
    }

    func undo() -> Step? {
        guard let step = undoSteps.popLast() else { return nil }
        redoSteps.append(step)
        return step
    }

    func redo() -> Step? {
        guard let step = redoSteps.popLast() else { return nil }
        undoSteps.append(step)
        return step
    }

    func clear() {
        undoSteps.removeAll()
        redoSteps.removeAll()
    }
}

/// 侧栈的归属：图层、符号库、书签各自明确一栈，撤销按钮按最近操作时间
/// 在文档栈与侧栈间选（调用方比较 `lastRecordedAt`）。
enum OwlSideUndoDomain: String, Sendable, CaseIterable {
    case layers, symbols, bookmarks
    var title: String {
        switch self {
        case .layers: return "图层"
        case .symbols: return "符号库"
        case .bookmarks: return "书签"
        }
    }
}

// MARK: 临时工具返回栈

/// J04 工具：活动工具只有一个；临时橡皮/抓图把返回工具压栈，结束时恢复。
/// 打开工具设置不能把活动工具换为「空」——`setActive` 拒绝 nil 语义由类型保证。
@MainActor
final class OwlTemporaryToolStack<Tool: Equatable> {
    private(set) var active: Tool
    private var returnStack: [Tool] = []
    var depth: Int { returnStack.count }

    init(active: Tool) { self.active = active }

    func setActive(_ tool: Tool) {
        returnStack.removeAll()
        active = tool
    }

    /// 进入临时工具：当前工具压栈。
    func pushTemporary(_ tool: Tool) {
        guard tool != active else { return }
        returnStack.append(active)
        active = tool
    }

    /// 结束临时工具：恢复压栈的返回工具；栈空则保持当前。
    @discardableResult
    func popTemporary() -> Tool {
        if let back = returnStack.popLast() { active = back }
        return active
    }

    /// 切本/取消时整栈复位到指定工具，不留悬空返回目标。
    func reset(to tool: Tool) {
        returnStack.removeAll()
        active = tool
    }
}

// MARK: 面板唯一实例

/// J04 面板：集合、播放、文字可同时存在，各持唯一实例 ID；
/// 同类面板再开是唤起已有实例，不是叠第二份。收起后解除观察者/定时器
/// 由 `onClose` 回调统一执行。
@MainActor
final class OwlPanelRegistry {
    enum Kind: String, Sendable, CaseIterable {
        case penCollections, player, text, layers, symbols, table, editMenu
    }

    private var open: [Kind: UUID] = [:]
    var onClose: ((Kind, UUID) -> Void)?

    /// 打开（或唤起）某类面板，返回其唯一实例 ID 与是否新建。
    func openPanel(_ kind: Kind) -> (id: UUID, isNew: Bool) {
        if let existing = open[kind] { return (existing, false) }
        let id = UUID()
        open[kind] = id
        return (id, true)
    }

    func isOpen(_ kind: Kind) -> Bool { open[kind] != nil }
    func instanceID(_ kind: Kind) -> UUID? { open[kind] }

    func closePanel(_ kind: Kind) {
        guard let id = open.removeValue(forKey: kind) else { return }
        onClose?(kind, id)
    }

    func closeAll() {
        for kind in Array(open.keys) { closePanel(kind) }
    }
}

// MARK: 单发声

/// J04 不变量：一个场景同一时刻只有一个发声播放器。
/// 新播放请求先停旧的（录音与视频不再同时发声，F04）。
@MainActor
final class OwlSingleVoiceArbiter {
    enum Source: String, Sendable {
        case video, recording, replay
        var title: String {
            switch self {
            case .video: return "视频"
            case .recording: return "录音"
            case .replay: return "回放"
            }
        }
    }

    private(set) var sounding: Source?
    /// 被顶掉的一方在这里收到暂停指令。
    var onPreempt: ((Source) -> Void)?

    func requestVoice(_ source: Source) {
        if let current = sounding, current != source {
            onPreempt?(current)
        }
        sounding = source
    }

    func releaseVoice(_ source: Source) {
        if sounding == source { sounding = nil }
    }
}

// MARK: 会话状态机

/// J04 会话：库 → 打开中 → 可编辑/只读 → 保存中 → 已落盘。
enum OwlDocumentSessionState: Sendable, Equatable {
    case library, opening, editable, readOnly, saving, saved

    func canTransition(to next: OwlDocumentSessionState) -> Bool {
        switch (self, next) {
        case (.library, .opening),
             (.opening, .editable), (.opening, .readOnly), (.opening, .library),
             (.editable, .saving), (.editable, .library), (.editable, .readOnly),
             (.readOnly, .library), (.readOnly, .editable),
             (.saving, .saved), (.saving, .editable),
             (.saved, .editable), (.saved, .saving), (.saved, .library):
            return true
        default:
            return self == next
        }
    }
}
