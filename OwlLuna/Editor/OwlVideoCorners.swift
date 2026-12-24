import SwiftUI

/// Corner resize for the floating video window: an invisible hot
/// zone at each corner of the video area (no bracket is drawn; the
/// user asked for no visible corner frames). Dragging scales the
/// width (height follows at 16:9 through the panel layout); the
/// opposite edge stays anchored, so left corners move the origin
/// and top corners move it vertically.
enum OwlVideoCorner: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    var isTop: Bool { self == .topLeft || self == .topRight }

    var alignment: Alignment {
        switch self {
        case .topLeft: return .topLeading
        case .topRight: return .topTrailing
        case .bottomLeft: return .bottomLeading
        case .bottomRight: return .bottomTrailing
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .topLeft: return "拖动左上角缩放视频浮窗"
        case .topRight: return "拖动右上角缩放视频浮窗"
        case .bottomLeft: return "拖动左下角缩放视频浮窗"
        case .bottomRight: return "拖动右下角缩放视频浮窗"
        }
    }

    /// Width and panel origin for a corner drag. `videoHeight` maps a
    /// width to the layout's actual video height (16:9, capped by the
    /// container), so top-corner anchoring uses real heights.
    static func resize(corner: OwlVideoCorner, translation: CGSize,
                       startWidth: CGFloat, startOrigin: CGPoint,
                       chromeHeight: CGFloat, container: CGSize,
                       videoHeight: (CGFloat) -> CGFloat) -> (width: CGFloat, origin: CGPoint) {
        let minimum = min(286, container.width)
        var maximum = min(920, container.width)
        // The anchored edge must stay inside the container.
        maximum = min(maximum, corner.isLeft
            ? startOrigin.x + startWidth
            : container.width - startOrigin.x)
        let proposed = corner.isLeft
            ? startWidth - translation.width
            : startWidth + translation.width
        let width = min(max(proposed, minimum), max(minimum, maximum))
        let heightDelta = videoHeight(width) - videoHeight(startWidth)
        var origin = startOrigin
        if corner.isLeft { origin.x = startOrigin.x + (startWidth - width) }
        if corner.isTop { origin.y = startOrigin.y - heightDelta }
        origin.x = min(max(0, origin.x), max(0, container.width - width))
        origin.y = min(max(0, origin.y),
                       max(0, container.height - chromeHeight - videoHeight(width)))
        return (width, origin)
    }
    /// Whether a point inside the video surface belongs to one of the four
    /// corner resize hot zones, so the picture pan/tap driver never steals it (#5).
    static func contains(_ point: CGPoint, in size: CGSize) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        let side: CGFloat = min(44, min(size.width, size.height) * 0.35)
        let nearLeft = point.x <= side
        let nearRight = point.x >= size.width - side
        let nearTop = point.y <= side
        let nearBottom = point.y >= size.height - side
        return (nearLeft || nearRight) && (nearTop || nearBottom)
    }
}

struct OwlVideoCornerHandle: View {
    let corner: OwlVideoCorner

    var body: some View {
        // Touch zone only: nothing is drawn over the picture, neither
        // at rest nor while dragging. Color.clear plus an explicit
        // content shape keeps the full 40x40 corner draggable over WKWebView.
        Color.clear
            .background(Color.black.opacity(0.001))
            .frame(width: 40, height: 40)
            .contentShape(Rectangle())
            .accessibilityLabel(corner.accessibilityLabel)
    }
}
