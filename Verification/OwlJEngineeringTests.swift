import Foundation
import CoreGraphics
#if canImport(Darwin)
import Darwin
#endif

/// J02–J09 工程层测试：命令路由、媒体能力、修订校验、撤销粒度、
/// 手势冲突表阈值、追加日志回放/故障注入、图块缓存与时延百分位。
/// 本地无 swiftc 时由 Verification/j_engineering_tests.py 镜像同一断言。
@main struct OwlJEngineeringTests {
    @MainActor static func main() async {
        testCommandRouter()
        testMediaCapabilities()
        await testDocumentStore()
        testUndoPolicy()
        testGestureArbiter()
        testOperationLog()
        testPerformance()
        print("PASS: J engineering (router/media/store/undo/gesture/log/perf)")
    }

    @MainActor static func testCommandRouter() {
        let router = OwlCommandRouter()
        var context = OwlCommandContext()
        // 只读：删除禁用并给中文原因，分享可用。
        context.isReadOnly = true
        context.selectionCount = 1
        precondition(router.disabledReason(.deleteSelection, context: context)?.contains("只读") == true)
        precondition(router.canExecute(.share, context: context))
        // 无选择：复制禁用。
        context.isReadOnly = false
        context.selectionCount = 0
        precondition(router.disabledReason(.copySelection, context: context) != nil)
        // 图层锁定：插入禁用且点名图层（不静默换层）。
        context.activeLayerWritable = false
        context.activeLayerName = "背景"
        precondition(router.disabledReason(.insertImage, context: context)?.contains("背景") == true)
        context.activeLayerWritable = true
        // 媒体能力未点亮：记时间点禁用并说明。
        precondition(router.disabledReason(.recordTime, context: context) != nil)
        context.mediaCapabilities = OwlMediaCapabilityEngine.capabilities(
            for: OwlMediaSessionState(kind: .localFile, playerReady: true))
        precondition(router.canExecute(.recordTime, context: context))
        // 未知 ID 跳过并报告；布局校验保序去失效。
        let bogus = OwlCommandID("bogusCommand")
        precondition(router.dispatch(bogus, context: context) == .unknown(bogus))
        let layout = router.validateLayout([.undo, bogus, .layers])
        precondition(layout.kept == [.undo, .layers] && layout.skipped == [bogus])
        // 分派走 canExecute：无 handler 时明确失败，不假成功。
        if case .failed = router.dispatch(.layers, context: context) {} else {
            preconditionFailure("unwired command must fail loudly")
        }
        router.on(.layers) { _ in .performed }
        precondition(router.dispatch(.layers, context: context) == .performed)
        // 目录七类齐全。
        precondition(router.catalog().count == 7)
    }

    @MainActor static func testMediaCapabilities() {
        // B 站无进度回传：读秒不点亮，文案为 J09 原文；截帧不点亮。
        let bili = OwlMediaCapabilityEngine.capabilities(
            for: OwlMediaSessionState(kind: .bilibili, playerReady: true))
        precondition(!bili.contains(.readTime))
        precondition(bili.disabledReason(for: .readTime) == "请输入播放器里显示的时间")
        precondition(!bili.contains(.capture))
        precondition(bili.disabledReason(for: .subtitles) == "请在平台播放器中选择字幕")
        var measured = OwlMediaSessionState(kind: .bilibili, playerReady: true, progressCallback: true)
        let still = OwlMediaCapabilityEngine.capabilities(for: measured)
        precondition(still.contains(.capture) && still.contains(.readTime))
        measured.decodable = false
        precondition(!OwlMediaCapabilityEngine.capabilities(for: measured).contains(.capture))
        measured.decodable = true
        measured.playerReady = false
        precondition(!OwlMediaCapabilityEngine.capabilities(for: measured).contains(.capture))
        // YouTube 101/150 与 153。
        var yt = OwlMediaSessionState(kind: .youtube, playerReady: true)
        yt.embedErrorCode = 150
        let blocked = OwlMediaCapabilityEngine.capabilities(for: yt)
        precondition(blocked.granted.isEmpty)
        precondition(blocked.disabledReason(for: .play) == "发布者未允许嵌入，打开原站")
        yt.embedErrorCode = nil
        let ready = OwlMediaCapabilityEngine.capabilities(for: yt)
        precondition(ready.contains(.readTime) && ready.contains(.seek) && ready.contains(.capture))
        yt.decodable = false
        precondition(!OwlMediaCapabilityEngine.capabilities(for: yt).contains(.capture))
        // 本地受保护：可保留时间点，不能截帧。
        var local = OwlMediaSessionState(kind: .localFile, playerReady: true)
        local.decodable = false
        let localCaps = OwlMediaCapabilityEngine.capabilities(for: local)
        precondition(localCaps.contains(.readTime) && !localCaps.contains(.capture))
        precondition(localCaps.disabledReason(for: .capture) == "这段视频无法截帧，可保留时间点")
        // 断网外链：全部不点亮，文案说明笔记已保存在本机。
        var offline = OwlMediaSessionState(kind: .youtube, playerReady: true)
        offline.isOnline = false
        let offlineCaps = OwlMediaCapabilityEngine.capabilities(for: offline)
        precondition(offlineCaps.granted.isEmpty)
        precondition(offlineCaps.disabledReason(for: .play) == "笔记已保存在本机，联网后可重试")
        // 超时与单次重试、旧回调不覆盖。
        precondition(OwlMediaRequestGate.loadTimeoutSeconds == 12)
        precondition(OwlMediaRequestGate.seekTimeoutSeconds == 5)
        let gate = OwlMediaRequestGate()
        let old = gate.begin()
        gate.switchMedia()
        precondition(!gate.accept(old), "old callback must not cover new media")
        let fresh = gate.begin()
        precondition(gate.accept(fresh))
        precondition(gate.claimUserRetry())
        precondition(!gate.claimUserRetry(), "only one user retry")
        gate.cancel()
        precondition(!gate.accept(fresh))
        // 时间点自动/手工标记。
        precondition(OwlTimeAnchorOrigin.player.label == "自动")
        precondition(OwlTimeAnchorOrigin.manual.label == "手工")
    }

    @MainActor static func testDocumentStore() async {
        let store = OwlDocumentStore(documentID: UUID())
        let change = try! await store.apply(label: "一笔", dirtyPageIDs: [], expectedRevision: 0)
        precondition(change.revision == 1)
        do {
            _ = try await store.apply(label: "旧修订", dirtyPageIDs: [], expectedRevision: 0)
            preconditionFailure("stale revision must be rejected")
        } catch OwlDocumentStoreError.revisionMismatch(let expected, let current) {
            precondition(expected == 0 && current == 1)
        } catch { preconditionFailure("wrong error") }
        // 保存回调只确认快照版本：确认旧版后仍未保存。
        _ = try! await store.apply(label: "又一笔", dirtyPageIDs: [], expectedRevision: 1)
        await store.confirmSaved(snapshotRevision: 1)
        let dirtyAfterOldSave = await store.hasUnsavedChanges
        precondition(dirtyAfterOldSave)
        await store.confirmSaved(snapshotRevision: 2)
        let dirtyAfterCurrentSave = await store.hasUnsavedChanges
        precondition(!dirtyAfterCurrentSave)
        // 后台核对：文档/修订/请求号三者。
        let gate = OwlBackgroundGate()
        let doc = UUID()
        let ticket = gate.issue(documentID: doc, revision: 2)
        precondition(gate.accept(ticket, currentDocumentID: doc, currentRevision: 2))
        precondition(!gate.accept(ticket, currentDocumentID: doc, currentRevision: 3))
        precondition(!gate.accept(ticket, currentDocumentID: UUID(), currentRevision: 2))
        gate.invalidateAll()
        precondition(!gate.accept(ticket, currentDocumentID: doc, currentRevision: 2))
    }

    @MainActor static func testUndoPolicy() {
        // 属性滑动：多中间值只提交一条；没变不提交；取消回原值。
        let scrub = OwlPropertyScrub<Double>()
        scrub.begin(0.2)
        scrub.update(0.5); scrub.update(0.9); scrub.update(0.36)
        let commit = scrub.end()
        precondition(commit?.from == 0.2 && commit?.to == 0.36)
        scrub.begin(0.36); scrub.update(0.36)
        precondition(scrub.end() == nil)
        scrub.begin(0.36); scrub.update(0.8)
        precondition(scrub.cancel() == 0.36)
        // 历史上限 100 步、新编辑清重做。
        let stack = OwlUndoStack<Int>()
        for i in 0..<130 { stack.record(label: "步\(i)", entry: i) }
        precondition(stack.undoSteps.count == 100)
        precondition(stack.undoSteps.first?.entry == 30)
        let large = OwlUndoStack<Int>()
        var evicted: [Int] = []
        large.onEvict = { evicted.append($0.entry) }
        large.record(label: "大图", entry: 1, byteEstimate: Int.max)
        large.record(label: "新笔", entry: 2, byteEstimate: 4)
        precondition(evicted == [1] && large.totalBytes == 4)
        precondition(stack.undo()?.entry == 129)
        precondition(stack.canRedo)
        stack.record(label: "新编辑", entry: 999)
        precondition(!stack.canRedo)
        // 临时工具返回栈。
        let tools = OwlTemporaryToolStack<String>(active: "pen")
        tools.pushTemporary("eraser")
        precondition(tools.active == "eraser")
        precondition(tools.popTemporary() == "pen")
        // 面板唯一实例。
        let panels = OwlPanelRegistry()
        let first = panels.openPanel(.player)
        let again = panels.openPanel(.player)
        precondition(first.id == again.id && !again.isNew)
        precondition(panels.openPanel(.text).isNew)
        // 单发声：新请求顶掉旧的。
        let voice = OwlSingleVoiceArbiter()
        var preempted: [OwlSingleVoiceArbiter.Source] = []
        voice.onPreempt = { preempted.append($0) }
        voice.requestVoice(.video)
        voice.requestVoice(.recording)
        precondition(preempted == [.video] && voice.sounding == .recording)
        // 会话状态机。
        precondition(OwlDocumentSessionState.library.canTransition(to: .opening))
        precondition(!OwlDocumentSessionState.library.canTransition(to: .editable))
    }

    @MainActor static func testGestureArbiter() {
        typealias T = OwlGestureThresholds
        precondition(T.tapCancelDistance == 8)
        precondition(T.chromeLongPressMs == 320)
        precondition(T.canvasLongPressMs == 450)
        precondition(T.axisLockRatio == 1.4)
        precondition(T.fullWidthSeekSeconds == 90)
        // 弹窗外部首击只关闭临时层，不穿透。
        var facts = OwlTouchFacts()
        facts.temporaryLayerOpen = true
        facts.insideTopPanelVisibleRect = false
        facts.onCanvas = true
        precondition(OwlGestureArbiter.owner(for: facts) == .closeTemporary)
        facts.insideTopPanelVisibleRect = true
        precondition(OwlGestureArbiter.owner(for: facts) == .control)
        // 无隐形拦截：命中区只有可见矩形。
        let hit = OwlPanelHitArea(visibleRect: CGRect(x: 0, y: 100, width: 320, height: 200))
        precondition(hit.intercepts(CGPoint(x: 10, y: 150)))
        precondition(!hit.intercepts(CGPoint(x: 10, y: 50)))
        // 笔优先于画布长按；预测点不入库；笔在画时掌触忽略。
        facts = OwlTouchFacts()
        facts.isPencil = true; facts.onCanvas = true; facts.heldMs = 600
        precondition(OwlGestureArbiter.owner(for: facts) == .pen)
        facts.isPredictedTouch = true
        precondition(OwlGestureArbiter.owner(for: facts) == .ignored)
        facts = OwlTouchFacts()
        facts.pencilAlreadyDrawing = true; facts.onCanvas = true
        precondition(OwlGestureArbiter.owner(for: facts) == .ignored)
        // 长按阈值：界面空白 320 拖窗，画布 450 开菜单，移动超 8pt 取消。
        facts = OwlTouchFacts()
        facts.onChromeBlank = true; facts.heldMs = 319
        precondition(OwlGestureArbiter.owner(for: facts) != .dragWindow)
        facts.heldMs = 320
        precondition(OwlGestureArbiter.owner(for: facts) == .dragWindow)
        facts = OwlTouchFacts()
        facts.onCanvas = true; facts.heldMs = 450
        precondition(OwlGestureArbiter.owner(for: facts) == .canvasMenu)
        facts.translation = CGSize(width: 9, height: 0)
        precondition(OwlGestureArbiter.owner(for: facts) != .canvasMenu)
        // 双指：都在选框内且开启才操作对象。
        facts = OwlTouchFacts()
        facts.touchCount = 2; facts.bothTouchesInsideSelection = true
        precondition(OwlGestureArbiter.owner(for: facts) == .pinchViewport)
        facts.selectionPinchEnabled = true
        precondition(OwlGestureArbiter.owner(for: facts) == .pinchSelection)
        // 播放锁轴 1.4 与 ±90 秒。
        precondition(OwlGestureArbiter.playbackOwner(
            translation: CGSize(width: 30, height: 25), onRightHalf: false) == .playbackBrightness)
        precondition(OwlGestureArbiter.playbackOwner(
            translation: CGSize(width: 36, height: 25), onRightHalf: false) == .playbackSeek)
        precondition(OwlGestureArbiter.playbackOwner(
            translation: CGSize(width: 5, height: 40), onRightHalf: true) == .playbackVolume)
        precondition(OwlGestureArbiter.seekPreview(
            startSeconds: 100, dx: 400, width: 400, durationSeconds: nil) == 190)
        precondition(OwlGestureArbiter.seekPreview(
            startSeconds: 100, dx: -400, width: 400, durationSeconds: nil) == 10)
        // 亮度恢复。
        let brightness = OwlBrightnessRestore()
        brightness.record(0.8)
        brightness.record(0.3)
        precondition(brightness.takeRestoreValue() == 0.8)
        precondition(brightness.takeRestoreValue() == nil)
    }

    @MainActor static func testOperationLog() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("owl-j-log-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("ops.jsonl")
        let log = OwlOperationLog(fileURL: url)
        _ = try! log.append(kind: "stroke", payload: "{}")
        _ = try! log.append(kind: "stroke", payload: "{}")
        // 日志未完整注入：半行进隔离区，已确认两条完好。
        log.faultHook = { $0 == .duringLogAppend }
        do {
            _ = try log.append(kind: "stroke", payload: "{}")
            preconditionFailure("fault must throw")
        } catch { /* expected */ }
        log.faultHook = nil
        let read = OwlOperationLog.readEntries(at: url)
        precondition(read.entries.map(\.seq) == [1, 2])
        precondition(read.quarantined.count == 1)
        // 回放：忽略已包含序号、同序号只出现一次。
        let dup = read.entries + [read.entries[1],
                                   OwlLogEntry(seq: 3, kind: "x", payload: "{}", atMs: 0)]
        precondition(OwlOperationLog.replay(entries: dup, afterSeq: 1).map(\.seq) == [2, 3])
        // 只读目录：明确失败，不假成功。
        let roDir = dir.appendingPathComponent("ro")
        try! FileManager.default.createDirectory(at: roDir, withIntermediateDirectories: true)
        try! FileManager.default.setAttributes([.posixPermissions: 0o500],
                                               ofItemAtPath: roDir.path)
        let roLog = OwlOperationLog(fileURL: roDir.appendingPathComponent("ops.jsonl"))
        do {
            _ = try roLog.append(kind: "x", payload: "{}")
            // root 运行可能无视权限位；非 root 必须抛错。
            if getuid() != 0 { preconditionFailure("read-only must throw") }
        } catch let failure as OwlStorageFailure {
            precondition(failure.userMessage.contains("没保存上"))
        } catch { preconditionFailure("wrong error type") }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                               ofItemAtPath: roDir.path)
    }

    @MainActor static func testPerformance() {
        precondition(OwlPerformanceBudget.tilePixels == 512)
        precondition(OwlPerformanceBudget.benchmark.pdfPages == 100)
        precondition(OwlPerformanceBudget.benchmark.strokesOnCurrentPage == 5000)
        precondition(OwlPerformanceBudget.benchmark.photos == 20)
        // 图块键：页/层修订/倍率级/位置；可见区+一圈。
        let page = UUID()
        let keys = OwlTileKey.visibleAndRing(
            pageID: page, layerRevision: 3, zoomLevel: 2,
            visibleRect: CGRect(x: 0, y: 0, width: 512, height: 512), tilePageSize: 512)
        precondition(keys.count == 16)
        precondition(keys.allSatisfy { $0.layerRevision == 3 && $0.zoomLevel == 2 })
        // LRU 字节预算与层修订失效。
        let cache = OwlTileCache<String>(byteBudget: 100)
        let k1 = OwlTileKey(pageID: page, layerRevision: 1, zoomLevel: 0, tileX: 0, tileY: 0)
        let k2 = OwlTileKey(pageID: page, layerRevision: 2, zoomLevel: 0, tileX: 1, tileY: 0)
        cache.insert("a", bytes: 60, for: k1)
        cache.insert("b", bytes: 60, for: k2)
        precondition(cache.value(for: k1) == nil, "LRU evicts oldest over budget")
        cache.invalidate(pageID: page, beforeLayerRevision: 3)
        precondition(cache.count == 0)
        // 脏区并集扩展描边半径。
        let dirty = OwlDirtyRegion.union(old: CGRect(x: 0, y: 0, width: 10, height: 10),
                                         new: CGRect(x: 20, y: 0, width: 10, height: 10),
                                         strokeRadius: 2)
        precondition(dirty == CGRect(x: -2, y: -2, width: 34, height: 14))
        // 时延百分位与样本门槛。
        var recorder = OwlLatencyRecorder()
        for i in 1...100 { recorder.record(Double(i)) }
        precondition(abs((recorder.p95 ?? 0) - 95.05) < 0.001)
        if case .overBudget = recorder.verdict(budgetMs: 16.7) {} else {
            preconditionFailure("p95 95ms must be over 16.7ms budget")
        }
        var few = OwlLatencyRecorder()
        few.record(1)
        if case .insufficientSamples = few.verdict(budgetMs: 16.7) {} else {
            preconditionFailure("few samples must not conclude")
        }
    }
}
