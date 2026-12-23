import Foundation

/// J05/J09 媒体能力：按来源 + 会话状态动态计算，UI 只按实测能力点亮按钮；
/// 能力变化立即同步按钮与说明。失败文案按 J09 原文，不临场编。
enum OwlMediaCapability: String, Sendable, CaseIterable {
    case play, pause, readTime, seek, capture, floating, fullscreen, subtitles
    var title: String {
        switch self {
        case .play: return "播放"
        case .pause: return "暂停"
        case .readTime: return "读播放时间"
        case .seek: return "跳转到时间点"
        case .capture: return "截帧"
        case .floating: return "浮窗播放"
        case .fullscreen: return "全屏播放"
        case .subtitles: return "字幕"
        }
    }
}

struct OwlMediaCapabilities: Sendable, Equatable {
    var granted: Set<OwlMediaCapability> = []
    /// 每个未点亮能力的原因（中文），按钮禁用时直接显示。
    var reasons: [OwlMediaCapability: String] = [:]

    static let none = OwlMediaCapabilities()
    func contains(_ capability: OwlMediaCapability) -> Bool { granted.contains(capability) }
    func disabledReason(for capability: OwlMediaCapability) -> String {
        reasons[capability] ?? "当前视频不能\(capability.title)"
    }
}

enum OwlMediaSourceKind: Sendable, Equatable {
    case localFile, bilibili, youtube, webPage
}

/// 一次会话的实测状态：能力只由这些事实推导，不按网址猜（J09）。
struct OwlMediaSessionState: Sendable {
    var kind: OwlMediaSourceKind
    var isOnline = true
    /// 播放器接口已就绪（YouTube IFrame ready / 本地 AVPlayerItem readyToPlay）。
    var playerReady = false
    /// 本地文件已完成复制到本机（离线可用取决于已完成的本地复制）。
    var localCopyComplete = false
    /// 本地格式探测：可解码 / 受保护或无法解码。
    var decodable = true
    var hasSubtitleTrack = false
    /// B 站官方播放器是否回传进度（无回传只能手工输入时间）。
    var progressCallback = false
    /// YouTube 嵌入错误码：101/150 未允许嵌入，153 配置错误。
    var embedErrorCode: Int?
}

enum OwlMediaCapabilityEngine {
    /// J09 文案原文，集中一处，界面与测试共用。
    enum Copy {
        static let cannotCapture = "这段视频无法截帧，可保留时间点"
        static let enterShownTime = "请输入播放器里显示的时间"
        static let chooseSubtitlesInPlayer = "请在平台播放器中选择字幕"
        static let embedNotAllowed = "发布者未允许嵌入，打开原站"
        static let offlineSaved = "笔记已保存在本机，联网后可重试"
        static let manualTimeOnly = "这个页面只能保存地址和手工输入的时间"
    }

    static func capabilities(for state: OwlMediaSessionState) -> OwlMediaCapabilities {
        var granted: Set<OwlMediaCapability> = []
        var reasons: [OwlMediaCapability: String] = [:]
        func deny(_ capability: OwlMediaCapability, _ reason: String) {
            granted.remove(capability)
            reasons[capability] = reason
        }

        if !state.isOnline, state.kind != .localFile, !state.localCopyComplete {
            for capability in OwlMediaCapability.allCases { deny(capability, Copy.offlineSaved) }
            return OwlMediaCapabilities(granted: granted, reasons: reasons)
        }

        switch state.kind {
        case .localFile:
            granted.formUnion([.play, .pause, .floating, .fullscreen])
            if state.playerReady {
                granted.formUnion([.readTime, .seek])
            } else {
                deny(.readTime, "视频还没准备好")
                deny(.seek, "视频还没准备好")
            }
            if state.decodable, state.playerReady {
                granted.insert(.capture)
            } else {
                deny(.capture, Copy.cannotCapture)
            }
            if state.hasSubtitleTrack {
                granted.insert(.subtitles)
            } else {
                deny(.subtitles, "这段视频没有字幕轨道")
            }
        case .bilibili:
            // 官方播放器 + 分集 + 起始秒；无进度回传时读秒/截帧不点亮，
            // 时间点走手工输入并标明（J09），不保存黑图。
            granted.formUnion([.play, .pause, .floating, .fullscreen, .seek])
            if state.progressCallback, state.playerReady {
                granted.insert(.readTime)
            } else {
                deny(.readTime, Copy.enterShownTime)
            }
            // Native AVPlayer, the watch page and the public embed all have
            // a capture path. A verified clock authorises an attempt only.
            if state.progressCallback && state.playerReady && state.decodable {
                granted.insert(.capture)
            } else {
                deny(.capture, Copy.cannotCapture)
            }
            deny(.subtitles, Copy.chooseSubtitlesInPlayer)
        case .youtube:
            if let code = state.embedErrorCode {
                let reason = (code == 101 || code == 150) ? Copy.embedNotAllowed
                    : "播放器配置有误（\(code)），已保留链接"
                for capability in OwlMediaCapability.allCases { deny(capability, reason) }
                return OwlMediaCapabilities(granted: granted, reasons: reasons)
            }
            granted.formUnion([.play, .pause, .floating, .fullscreen])
            if state.playerReady {
                granted.formUnion([.readTime, .seek])
            } else {
                deny(.readTime, "播放器还没准备好")
                deny(.seek, "播放器还没准备好")
            }
            if state.playerReady && state.decodable {
                granted.insert(.capture)
            } else {
                deny(.capture, Copy.cannotCapture)
            }
            if state.hasSubtitleTrack {
                granted.insert(.subtitles)
            } else {
                deny(.subtitles, Copy.chooseSubtitlesInPlayer)
            }
        case .webPage:
            for capability in OwlMediaCapability.allCases { deny(capability, Copy.manualTimeOnly) }
        }
        return OwlMediaCapabilities(granted: granted, reasons: reasons)
    }
}

/// 时间点来源（J09）：自动读取或手工输入必须标明，chip 与导出都带这个标记。
enum OwlTimeAnchorOrigin: String, Sendable, Codable {
    case player   // 自动读取
    case manual   // 手工输入
    var label: String { self == .player ? "自动" : "手工" }
    var accessibilityLabel: String { self == .player ? "自动读取的时间点" : "手工输入的时间点" }
}

/// J09 超时与重入：加载 12 秒、定位 5 秒；只保留一次用户触发的重试；
/// 取消先废弃请求代号，旧播放器回调不能覆盖新视频。
@MainActor
final class OwlMediaRequestGate {
    static let loadTimeoutSeconds: TimeInterval = 12
    static let seekTimeoutSeconds: TimeInterval = 5

    private(set) var generation = 0
    private(set) var userRetriesUsed = 0
    private(set) var inFlight = false

    /// 开始一次加载/定位，返回代号；回调回来先 `accept` 核对。
    func begin() -> Int {
        generation += 1
        inFlight = true
        return generation
    }

    /// 取消：先废弃代号，之后旧回调一律不接受。
    func cancel() {
        generation += 1
        inFlight = false
    }

    /// 换视频：新代号 + 重置重试额度，旧标题/状态回调被挡下。
    func switchMedia() {
        generation += 1
        inFlight = false
        userRetriesUsed = 0
    }

    func accept(_ token: Int) -> Bool { token == generation && inFlight }

    func finish(_ token: Int) {
        if token == generation { inFlight = false }
    }

    /// 一次用户触发的重试额度；自动重试不走这里（禁止循环尝试加载）。
    func claimUserRetry() -> Bool {
        guard userRetriesUsed < 1 else { return false }
        userRetriesUsed += 1
        return true
    }
}

enum OwlMediaActionResult: Sendable, Equatable {
    case success
    case unauthorized
    case unsupported(String)
    case timeout
    case staleResource
}

/// J05 MediaAdapter 接口：每个动作返回成功/未授权/不支持/超时/失效资源，
/// 不抛裸错误给 UI。现有 OwlVideoPlayback 按此协议适配即可接线。
protocol OwlMediaAdapter: AnyObject {
    var capabilities: OwlMediaCapabilities { get }
    func load() async -> OwlMediaActionResult
    func readTimeMs() async -> Int?
    func seek(toMs: Int) async -> OwlMediaActionResult
    func play() async -> OwlMediaActionResult
    func pause() async -> OwlMediaActionResult
    /// 截帧：不能获取帧时返回 unsupported，调用方不得保存黑图（J09）。
    func captureFrame() async -> OwlMediaActionResult
    func dispose()
}

/// Capabilities copy on failure paths (J): export/media failures say the
/// same actionable thing the player buttons say, instead of a bare
/// system error. Unrelated errors keep their own message.
enum OwlMediaFailureCopy {
    static func message(for error: Error, fallback: String) -> String {
        let text = error.localizedDescription
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                 NSURLErrorTimedOut, NSURLErrorCannotConnectToHost:
                return OwlMediaCapabilityEngine.Copy.offlineSaved
            default:
                break
            }
        }
        let lowered = text.lowercased()
        if lowered.contains("embed") || text.contains("嵌入") {
            return OwlMediaCapabilityEngine.Copy.embedNotAllowed
        }
        if text.contains("截帧") || lowered.contains("capture") || lowered.contains("snapshot") {
            return OwlMediaCapabilityEngine.Copy.cannotCapture
        }
        if text.contains("字幕") || lowered.contains("subtitle") || lowered.contains("caption") {
            return OwlMediaCapabilityEngine.Copy.chooseSubtitlesInPlayer
        }
        if text.contains("媒体") || text.contains("视频") || lowered.contains("media")
            || lowered.contains("video") || lowered.contains("asset") {
            return fallback + "。" + OwlMediaCapabilityEngine.Copy.manualTimeOnly
        }
        return text.isEmpty ? fallback : text
    }
}
