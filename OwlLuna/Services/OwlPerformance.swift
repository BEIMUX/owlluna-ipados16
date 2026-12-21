import Foundation
import CoreGraphics

/// J07 几何、渲染与性能预算的工程载体：512 图块缓存键与 LRU、
/// 脏区并集、时延记录与百分位、预算判定、基准样本规格。
/// 数值是规格建议目标，未经真机实测不宣称达成——记录工具负责
/// 把「测了多少、p95 多少、机型/温度/空间」如实记下来。

enum OwlPerformanceBudget {
    static let tilePixels = 512
    /// 60 Hz 下第 95 百分位帧耗时 ≤ 16.7 ms。
    static let frameP95Ms: Double = 16.7
    /// 落笔到首个可见像素 ≤ 50 ms。
    static let inkToPixelMs: Double = 50
    /// 面板按下到反馈 ≤ 100 ms。
    static let panelFeedbackMs: Double = 100
    /// 本地热切页 ≤ 300 ms。
    static let hotPageSwitchMs: Double = 300
    /// 每项至少 100 次，冷启动另记。
    static let leastSamples = 100
    /// 连续开关面板 500 次后常驻内存较稳定基线增加不超过 15%。
    static let panelToggleCount = 500
    static let memoryGrowthLimit = 0.15

    /// 基准负载：100 页 PDF、当前页 5000 笔、20 张压缩照片、一段 1080p 本地视频。
    struct BenchmarkSample: Sendable, Equatable {
        var pdfPages = 100
        var strokesOnCurrentPage = 5000
        var photos = 20
        var videoHeight = 1080
        /// 压力样本再增至 500 页。
        var stressPDFPages = 500
    }
    static let benchmark = BenchmarkSample()
}

/// 图块缓存键：按页、层修订、倍率级与位置键控（J07）。
struct OwlTileKey: Hashable, Sendable {
    var pageID: UUID
    var layerRevision: Int
    /// 倍率级（离散档位，避免连续缩放把缓存打爆）。
    var zoomLevel: Int
    var tileX: Int
    var tileY: Int

    static func zoomLevel(forScale scale: CGFloat) -> Int {
        guard scale > 0, scale.isFinite else { return 0 }
        return Int((log2(Double(scale)) * 2).rounded())
    }

    /// 可见区及邻近一圈的图块键（优先预取范围）。
    static func visibleAndRing(pageID: UUID, layerRevision: Int, zoomLevel: Int,
                               visibleRect: CGRect, tilePageSize: CGFloat) -> [OwlTileKey] {
        guard tilePageSize > 0 else { return [] }
        let minX = Int(floor(visibleRect.minX / tilePageSize)) - 1
        let maxX = Int(floor(visibleRect.maxX / tilePageSize)) + 1
        let minY = Int(floor(visibleRect.minY / tilePageSize)) - 1
        let maxY = Int(floor(visibleRect.maxY / tilePageSize)) + 1
        var keys: [OwlTileKey] = []
        for x in minX...maxX {
            for y in minY...maxY {
                keys.append(OwlTileKey(pageID: pageID, layerRevision: layerRevision,
                                       zoomLevel: zoomLevel, tileX: x, tileY: y))
            }
        }
        return keys
    }
}

/// 图块 LRU：按字节预算淘汰最旧；内存告警先丢离屏图与解码缓存，
/// 不删未落盘数据（本缓存只存可重建的图块）。
final class OwlTileCache<Value> {
    private var store: [OwlTileKey: (value: Value, bytes: Int, stamp: Int)] = [:]
    private var clock = 0
    let byteBudget: Int
    private(set) var totalBytes = 0

    init(byteBudget: Int) { self.byteBudget = max(0, byteBudget) }

    func value(for key: OwlTileKey) -> Value? {
        guard var hit = store[key] else { return nil }
        clock += 1
        hit.stamp = clock
        store[key] = hit
        return hit.value
    }

    func insert(_ value: Value, bytes: Int, for key: OwlTileKey) {
        clock += 1
        if let old = store[key] { totalBytes -= old.bytes }
        store[key] = (value, max(0, bytes), clock)
        totalBytes += max(0, bytes)
        while totalBytes > byteBudget, let victim = store.min(by: { $0.value.stamp < $1.value.stamp }) {
            totalBytes -= victim.value.bytes
            store.removeValue(forKey: victim.key)
        }
    }

    /// 某页某层修订之前的图块全部失效（改对象后旧图块不许再用）。
    func invalidate(pageID: UUID, beforeLayerRevision revision: Int) {
        for (key, entry) in store where key.pageID == pageID && key.layerRevision < revision {
            totalBytes -= entry.bytes
            store.removeValue(forKey: key)
        }
    }

    /// 内存告警：只丢可重建缓存。
    func handleMemoryWarning() {
        store.removeAll()
        totalBytes = 0
    }

    var count: Int { store.count }
}

enum OwlDirtyRegion {
    /// 改对象用新旧外框并集扩展描边半径（J07）。
    static func union(old: CGRect, new: CGRect, strokeRadius: CGFloat) -> CGRect {
        old.union(new).insetBy(dx: -max(0, strokeRadius), dy: -max(0, strokeRadius))
    }
}

/// 时延记录：事件与提交点打时间标记；每项至少 100 次才下结论。
struct OwlLatencyRecorder: Sendable {
    private(set) var samplesMs: [Double] = []

    mutating func record(_ ms: Double) {
        if ms.isFinite, ms >= 0 { samplesMs.append(ms) }
    }

    mutating func record(from start: Date, to end: Date = Date()) {
        record(end.timeIntervalSince(start) * 1000)
    }

    var count: Int { samplesMs.count }

    func percentile(_ fraction: Double) -> Double? {
        guard !samplesMs.isEmpty else { return nil }
        let sorted = samplesMs.sorted()
        let rank = min(max(fraction, 0), 1) * Double(sorted.count - 1)
        let lower = Int(floor(rank)), upper = Int(ceil(rank))
        if lower == upper { return sorted[lower] }
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (rank - Double(lower))
    }

    var p95: Double? { percentile(0.95) }
    var median: Double? { percentile(0.5) }

    enum Verdict: Sendable, Equatable {
        case withinBudget(p95: Double)
        case overBudget(p95: Double, budget: Double)
        /// 样本不足 100 次：不下结论，记待测。
        case insufficientSamples(Int)
    }

    func verdict(budgetMs: Double) -> Verdict {
        guard count >= OwlPerformanceBudget.leastSamples, let p95 else {
            return .insufficientSamples(count)
        }
        return p95 <= budgetMs ? .withinBudget(p95: p95)
                               : .overBudget(p95: p95, budget: budgetMs)
    }
}

/// 一次性能测量的完整记录（J07 压力样本另记页复杂度/机型/温度/空间/刷新率）。
struct OwlPerformanceRecord: Sendable, Codable {
    var metric: String
    var deviceModel: String
    var systemVersion: String
    var build: String
    var sampleVersion: String
    var pageComplexity: String
    var thermalState: String
    var freeDiskMB: Int
    var refreshHz: Int
    var samplesMs: [Double]
    var coldStartMs: Double?
    var memoryBaselineMB: Double?
    var memoryAfterMB: Double?

    /// 500 次开关面板后内存增长是否在 15% 内；数据不全返回 nil（待测）。
    var memoryGrowthWithinBudget: Bool? {
        guard let baseline = memoryBaselineMB, let after = memoryAfterMB, baseline > 0
        else { return nil }
        return (after - baseline) / baseline <= OwlPerformanceBudget.memoryGrowthLimit
    }
}
