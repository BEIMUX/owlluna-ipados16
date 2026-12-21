import Foundation
import CoreGraphics

/// J03 触摸分发与手势冲突表的统一实现：一次触摸序列只有一个最终写入者，
/// 优先级 系统 > 控件 > 输入设备 > 双指 > 播放 > 取消。
/// 阈值集中在此，Verification 的阈值测试直接读这些常量核对，
/// 各手势实现（画布/视频/面板）接线时引用同一份，不再各写数字。
enum OwlGestureThresholds {
    /// 控件移动超过 8 pt 后取消短按。
    static let tapCancelDistance: CGFloat = 8
    /// 界面空白长按 320 ms 开始拖窗。
    static let chromeLongPressMs = 320
    /// 画布长按 450 ms 开菜单。
    static let canvasLongPressMs = 450
    /// 播放画面移动超过 10 pt 后才判锁轴。
    static let playbackPanDistance: CGFloat = 10
    /// 主轴位移大于另一轴 1.4 倍时锁轴。
    static let axisLockRatio: CGFloat = 1.4
    /// 横滑全宽预览 ±90 秒，抬手定位。
    static let fullWidthSeekSeconds: Double = 90
    /// 竖滑全高调整 0 至 1（亮度/音量）。
    static let fullHeightRange: ClosedRange<Double> = 0...1
}

enum OwlGestureOwner: Sendable, Equatable {
    case system            // 系统边缘/键盘候选/权限弹框
    case closeTemporary    // 弹窗外部首击只关闭临时层，不继续传成删除/跳转
    case control           // 最上方可交互面板/按钮/滑条/进度/插入点/选择柄
    case dragWindow        // 界面空白长按拖窗
    case canvasMenu        // 画布长按开菜单
    case pen               // 笔落下交给活动笔/橡皮
    case fingerDraw        // 开启手写指绘时单指画
    case panCanvas         // 默认单指平移
    case pinchViewport     // 双指缩放视口
    case pinchSelection    // 双指都在选框内且开启选区缩放时操作对象
    case playbackSeek      // 播放横滑
    case playbackBrightness
    case playbackVolume
    case ignored           // 掌触/预测点/笔尖画时多余触摸
    case cancelled
}

/// 一次触摸序列的事实输入；仲裁只看这些，不回读视图层级。
struct OwlTouchFacts: Sendable {
    var systemEdgeOrDialog = false
    /// 触点是否落在最上层弹窗的可见区域内；弹窗不可见区域不拦截（J03）。
    var insideTopPanelVisibleRect = false
    var temporaryLayerOpen = false
    var hitsControl = false
    var isPencil = false
    var pencilAlreadyDrawing = false
    var isPredictedTouch = false
    var fingerDrawingEnabled = false
    var touchCount = 1
    var bothTouchesInsideSelection = false
    var selectionPinchEnabled = false
    var onPlaybackSurface = false
    var playbackControlsVisible = false
    var playbackFullscreen = false
    /// 触点在播放画面左半（亮度）还是右半（音量）。
    var playbackTouchOnRightHalf = false
    var translation: CGSize = .zero
    var heldMs = 0
    var onChromeBlank = false
    var onCanvas = false
    var cancelled = false
}

enum OwlGestureArbiter {
    /// 冲突表判定。顺序即 J03 的 1–6 级；返回唯一写入者。
    static func owner(for facts: OwlTouchFacts) -> OwlGestureOwner {
        // 6 取消优先于一切后续写入：释放捕获、预览和高亮。
        if facts.cancelled { return .cancelled }
        // 1 系统
        if facts.systemEdgeOrDialog { return .system }
        // 1 弹窗：只在自身可见区域截获；外部首击只关闭临时层，
        // 同一击不继续传成删除或跳转。无隐形拦截层。
        if facts.temporaryLayerOpen, !facts.insideTopPanelVisibleRect, !facts.isPencil {
            return .closeTemporary
        }
        // 3 预测点不入库；笔尖正在画时忽略掌触（手指触摸）。
        if facts.isPredictedTouch { return .ignored }
        if facts.pencilAlreadyDrawing, !facts.isPencil { return .ignored }
        // 2 控件
        if facts.hitsControl || facts.insideTopPanelVisibleRect { return .control }
        // 4 双指：开始时两点都在已选框内且开启选区缩放才操作对象，
        // 否则操作视口；归属锁定直到全部抬起（由调用方持有首判结果）。
        if facts.touchCount >= 2 {
            if facts.bothTouchesInsideSelection, facts.selectionPinchEnabled {
                return .pinchSelection
            }
            return .pinchViewport
        }
        // 5 播放：控件可见（或全屏）时画面手势才生效，隐藏时拖动移窗。
        if facts.onPlaybackSurface, facts.playbackControlsVisible || facts.playbackFullscreen {
            return playbackOwner(translation: facts.translation,
                                 onRightHalf: facts.playbackTouchOnRightHalf)
        }
        // 3 输入设备
        if facts.isPencil { return .pen }
        // 2 长按：界面空白 320 ms 拖窗，画布 450 ms 开菜单。
        if facts.onChromeBlank, facts.heldMs >= OwlGestureThresholds.chromeLongPressMs,
           !movedBeyondTap(facts.translation) {
            return .dragWindow
        }
        if facts.onCanvas, facts.heldMs >= OwlGestureThresholds.canvasLongPressMs,
           !movedBeyondTap(facts.translation) {
            return .canvasMenu
        }
        if facts.fingerDrawingEnabled, facts.onCanvas { return .fingerDraw }
        return .panCanvas
    }

    /// 移动超过 8 pt 后取消短按。
    static func movedBeyondTap(_ translation: CGSize) -> Bool {
        hypot(translation.width, translation.height) > OwlGestureThresholds.tapCancelDistance
    }

    /// 播放锁轴：移动超过 10 pt 后，主轴大于另一轴 1.4 倍才锁；
    /// 未达阈值返回 control（等待判定，不抢手势）。
    static func playbackOwner(translation: CGSize, onRightHalf: Bool) -> OwlGestureOwner {
        let dx = abs(translation.width), dy = abs(translation.height)
        guard max(dx, dy) > OwlGestureThresholds.playbackPanDistance else { return .control }
        // 横滑必须主轴压过另一轴 1.4 倍才锁；未压过按竖滑走，
        // 与现有视频手势一致，避免斜滑误触定位。
        if dx > dy * OwlGestureThresholds.axisLockRatio { return .playbackSeek }
        return onRightHalf ? .playbackVolume : .playbackBrightness
    }

    /// 横滑定位预览：全宽 = ±90 秒，钳在 [0, duration]（无时长只钳下限）。
    static func seekPreview(startSeconds: Double, dx: CGFloat, width: CGFloat,
                            durationSeconds: Double?) -> Double {
        guard width > 0 else { return startSeconds }
        let delta = Double(dx / width) * OwlGestureThresholds.fullWidthSeekSeconds
        let target = startSeconds + delta
        if let durationSeconds { return min(max(0, target), durationSeconds) }
        return max(0, target)
    }

    /// 竖滑全高 0–1：上滑增大。
    static func verticalValue(start: Double, dy: CGFloat, height: CGFloat) -> Double {
        guard height > 0 else { return start }
        return min(1, max(0, start - Double(dy / height)))
    }
}

/// 亮度恢复（J03 第 5 级）：手势开始记录原亮度，退出播放器恢复；
/// 右侧只改本播放器音量，不动系统音量（由调用方保证）。
@MainActor
final class OwlBrightnessRestore {
    private(set) var recorded: Double?
    func record(_ brightness: Double) {
        if recorded == nil { recorded = brightness }
    }
    /// 退出时取回要恢复的值并清记录；没记录过返回 nil（不动亮度）。
    func takeRestoreValue() -> Double? {
        defer { recorded = nil }
        return recorded
    }
}

/// 弹窗命中区（J03「弹窗不应在看不见的区域留下拦截层」）：
/// 只有可见矩形截获触摸，矩形外首击关闭临时层且不穿透。
struct OwlPanelHitArea: Sendable, Equatable {
    var visibleRect: CGRect
    func intercepts(_ point: CGPoint) -> Bool { visibleRect.contains(point) }
    func outsideTapAction(_ point: CGPoint) -> OwlGestureOwner? {
        intercepts(point) ? nil : .closeTemporary
    }
}
