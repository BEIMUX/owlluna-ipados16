import SwiftUI

/// Corner resize for the floating video window: a visible bracket
/// handle with a large hot zone at each corner of the video area.
/// Dragging scales the width (height follows at 16:9 through the
/// panel layout); the opposite edge stays anchored, so left corners
/// move the origin and top corners move it vertically.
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
}

struct OwlVideoCornerHandle: View {
    let corner: OwlVideoCorner

    var body: some View {
        bracket
            .frame(width: 40, height: 40)
            .contentShape(Rectangle())
            .accessibilityLabel(corner.accessibilityLabel)
    }

    /// An L bracket hugging the corner, readable over bright video.
    private var bracket: some View {
        Canvas { context, size in
            let inset: CGFloat = 5
            let arm: CGFloat = 15
            let x0 = corner.isLeft ? inset : size.width - inset
            let x1 = corner.isLeft ? inset + arm : size.width - inset - arm
            let y0 = corner.isTop ? inset : size.height - inset
            let y1 = corner.isTop ? inset + arm : size.height - inset - arm
            var path = Path()
            path.move(to: CGPoint(x: x1, y: y0))
            path.addLine(to: CGPoint(x: x0, y: y0))
            path.addLine(to: CGPoint(x: x0, y: y1))
            context.stroke(path, with: .color(.black.opacity(0.55)),
                           style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: .color(.white.opacity(0.95)),
                           style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
    }
}
