import Foundation
import CoreGraphics

/// 选区变换设置 (D02): independent switches, persisted. Line width and
/// font size following a scale, rotation snapping, pinch-scales-selection
/// (default off — two fingers zoom the view), and centre vs diagonal
/// anchoring for corner handles.
enum OwlSelectionSettings {
    enum Anchor: String, CaseIterable, Identifiable {
        case diagonal, centre
        var id: String { rawValue }
        var displayName: String { self == .diagonal ? "对角锚定" : "中心缩放" }
    }

    private static func flag(_ key: String, default fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    /// 缩放时线宽跟随： off keeps a 1.2pt line at 1.2pt when scaled ×2.
    static var lineWidthFollows: Bool {
        get { flag("owlSelection.lineWidthFollows", default: true) }
        set { UserDefaults.standard.set(newValue, forKey: "owlSelection.lineWidthFollows") }
    }
    /// 缩放时字号跟随.
    static var fontSizeFollows: Bool {
        get { flag("owlSelection.fontSizeFollows", default: true) }
        set { UserDefaults.standard.set(newValue, forKey: "owlSelection.fontSizeFollows") }
    }
    /// 旋转吸附 (15° steps near the step).
    static var rotationSnaps: Bool {
        get { flag("owlSelection.rotationSnaps", default: true) }
        set { UserDefaults.standard.set(newValue, forKey: "owlSelection.rotationSnaps") }
    }
    /// 双指缩放所选： default off; when on, both fingers must start
    /// inside the box or the pinch zooms the canvas instead.
    static var pinchScalesSelection: Bool {
        get { flag("owlSelection.pinchScales", default: false) }
        set { UserDefaults.standard.set(newValue, forKey: "owlSelection.pinchScales") }
    }
    static var anchor: Anchor {
        get { Anchor(rawValue: UserDefaults.standard.string(forKey: "owlSelection.anchor") ?? "") ?? .diagonal }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "owlSelection.anchor") }
    }

    /// The line width after scaling by `factor`.
    static func scaledLineWidth(_ width: CGFloat, factor: CGFloat) -> CGFloat {
        lineWidthFollows ? width * factor : width
    }
    /// The font size after scaling by `factor`.
    static func scaledFontSize(_ size: CGFloat, factor: CGFloat) -> CGFloat {
        fontSizeFollows ? size * factor : size
    }
    /// Whether a two-finger pinch scales the selection: enabled, and
    /// both touches started inside the box. One in, one out zooms the
    /// canvas (returns false).
    static func pinchScales(touchesInside: [Bool]) -> Bool {
        pinchScalesSelection && touchesInside.count == 2 && touchesInside.allSatisfy { $0 }
    }
    /// Rotation with snapping honoured: snapped to 15° when close and
    /// the switch is on, free otherwise.
    static func rotation(_ angle: CGFloat) -> CGFloat {
        guard rotationSnaps else { return angle }
        let step = CGFloat.pi / 12
        let snapped = (angle / step).rounded() * step
        return abs(snapped - angle) <= 4 * .pi / 180 ? snapped : angle
    }
}

/// 组双击进组内 (D02) and 混合锁定计数： the request the selection view
/// posts; the page stack enters the group / shows the counts.
/// Wiring: PageStack observes `OwlGroupEnterRequest.note`.
enum OwlGroupEnterRequest {
    static let note = Notification.Name("owlluna.group.enter")
    static let groupIDKey = "groupID"
    static func post(groupID: UUID?) {
        NotificationCenter.default.post(name: note, object: nil,
                                        userInfo: groupID.map { [groupIDKey: $0] })
    }
}

/// How many of a mixed selection can move and how many are locked and
/// will be skipped (D02 混合锁定显示可移动/略过数）.
struct OwlLockCounts: Equatable {
    var movable: Int
    var skipped: Int
    var summary: String { "可移动 \(movable) · 锁定略过 \(skipped)" }

    static func count(locked: [Bool]) -> OwlLockCounts {
        OwlLockCounts(movable: locked.filter { !$0 }.count,
                      skipped: locked.filter { $0 }.count)
    }
}
