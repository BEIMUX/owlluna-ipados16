import UIKit
import PencilKit

/// Reads a scratching-out from the points of one stroke, and which earlier strokes it scratches out. Pure geometry,
/// so it can be tested without a canvas.
enum ScribbleRecognizer {
    /// How many turns a scribble needs, how many times its own diagonal it has to travel, and how much of an earlier
    /// stroke has to lie under it.
    struct Thresholds: Equatable {
        var reversals: Int
        var density: CGFloat
        var cover: Double

        static let standard = Thresholds(reversals: 5, density: 4, cover: 0.5)
    }

    static let reach: CGFloat = 6

    /// A stroke that goes back and forth along its own length, again and again.
    static func isZigzag(_ points: [CGPoint], _ thresholds: Thresholds = .standard) -> Bool {
        guard points.count >= 8 else { return false }
        let box = ShapeRecognizer.bounds(of: points)
        let diagonal = hypot(box.width, box.height)
        guard diagonal >= 20, ShapeRecognizer.length(of: points) >= thresholds.density * diagonal else { return false }
        return reversals(points) >= thresholds.reversals
    }

    /// Turns back along the stroke's longer direction. A turn counts once the stroke has come back by a good part
    /// of its whole length, so the loops of a spring and the humps of an "m" don't.
    static func reversals(_ points: [CGPoint]) -> Int {
        guard points.count >= 3 else { return 0 }
        let (mean, angle) = ShapeRecognizer.principalAxis(of: points)
        let along = points.map { ($0.x - mean.x) * cos(angle) + ($0.y - mean.y) * sin(angle) }
        guard let least = along.min(), let most = along.max() else { return 0 }
        let step = max(0.35 * (most - least), 8)
        var low = along[0], high = along[0], heading = 0, turns = 0
        for value in along {
            switch heading {
            case 0:
                low = min(low, value)
                high = max(high, value)
                if value - low >= step { heading = 1; high = value } else if high - value >= step { heading = -1; low = value }
            case 1:
                if value > high { high = value } else if high - value >= step { heading = -1; low = value; turns += 1 }
            default:
                if value < low { low = value } else if value - low >= step { heading = 1; high = value; turns += 1 }
            }
        }
        return turns
    }

    /// The places in `strokes` of the ones the scribble scratches out; none if it is not a scribble or lies on bare paper.
    /// Shading is left alone: an earlier zigzag under this one, or an outline this one is filling in.
    static func erased(by scribble: [CGPoint], from strokes: [[CGPoint]], _ thresholds: Thresholds = .standard) -> [Int] {
        guard isZigzag(scribble, thresholds) else { return [] }
        return covered(by: scribble, in: strokes, thresholds)
    }

    /// Whether an earlier stroke is shading is read the standard way whatever the setting.
    static func covered(by scribble: [CGPoint], in strokes: [[CGPoint]], _ thresholds: Thresholds = .standard) -> [Int] {
        let hull = InkVectors.convexHull(scribble)
        let box = ShapeRecognizer.bounds(of: scribble).insetBy(dx: -reach, dy: -reach)
        func isUnder(_ point: CGPoint) -> Bool {
            guard box.contains(point) else { return false }
            if InkLasso.contains(hull, point) { return true }
            return zip(scribble, scribble.dropFirst()).contains { ShapeRecognizer.distance(point, toSegment: $0, $1) <= reach }
        }
        return strokes.indices.filter { index in
            let points = strokes[index]
            guard !points.isEmpty, Double(points.count(where: isUnder)) >= thresholds.cover * Double(points.count), !isZigzag(points) else { return false }
            guard LoopRecognizer.outline(points) != nil else { return true }
            return Double(scribble.count(where: { InkLasso.contains(points, $0) })) < 0.7 * Double(scribble.count)
        }
    }
}

/// Reads a closed loop, the kind drawn round something, from the points of one stroke.
enum LoopRecognizer {
    /// The stroke as an outline, if its ends meet and it goes round some room.
    static func outline(_ points: [CGPoint]) -> [CGPoint]? {
        guard points.count >= 8, let first = points.first, let last = points.last else { return nil }
        let box = ShapeRecognizer.bounds(of: points)
        let diagonal = hypot(box.width, box.height)
        guard diagonal >= 24, ShapeRecognizer.distance(first, last) <= max(0.3 * diagonal, 20) else { return nil }
        var twice: CGFloat = 0, previous = last
        for point in points {
            twice += previous.x * point.y - point.x * previous.y
            previous = point
        }
        guard abs(twice) / 2 >= 0.3 * box.width * box.height else { return nil }
        // Once round, or a little more: a scribble that ends where it began is not a loop.
        guard ShapeRecognizer.length(of: points) <= 3 * (box.width + box.height) else { return nil }
        return points
    }
}

/// Scribble to erase and circle and hold to select: the two recognisers applied to PencilKit strokes.
enum PencilGestures {
    static var scribbleErases: Bool { UserDefaults.standard.bool(forKey: SettingsKey.scribbleErases, default: false) }
    static var circleSelects: Bool { UserDefaults.standard.bool(forKey: SettingsKey.circleSelects, default: true) }

    /// `-fakePencilGestures` lets a UI test, which can only drag in straight lines, stand in for both gestures:
    /// any stroke counts as a zigzag, and a straight stroke that was held is the diagonal of a box.
    static var isScripted: Bool {
        #if DEBUG
        return LaunchOptions.arguments.contains("-fakePencilGestures")
        #else
        return false
        #endif
    }

    /// `-fakePencilSqueeze` lets a UI test, which has no Pencil to squeeze, tap the page with two fingers instead.
    static var squeezeIsScripted: Bool {
        #if DEBUG
        return LaunchOptions.arguments.contains("-fakePencilSqueeze")
        #else
        return false
        #endif
    }

    /// Pens write; the marker, watercolour and crayon shade, and shading goes back and forth over ink all the time.
    static func writes(_ tool: PKTool) -> Bool {
        guard let ink = (tool as? PKInkingTool)?.inkType else { return false }
        return ![.marker, .watercolor, .crayon].contains(OwlInkKind(ink))
    }

    /// The stroke's way in page points, sampled every `spacing` page points
    /// however its path is scaled (a fine pen's path is recorded larger).
    static func points(of stroke: PKStroke, spacing: CGFloat = 4) -> [CGPoint] {
        stroke.path.interpolatedPoints(by: .distance(spacing / stroke.owlTransformScale)).map { $0.location.applying(stroke.transform) }
    }

    /// The drawing without the strokes `scribble` scratches out, or nil if it is ordinary writing.
    static func erasing(_ scribble: PKStroke, from drawing: PKDrawing,
                        _ thresholds: ScribbleRecognizer.Thresholds = .standard) -> (drawing: PKDrawing, count: Int)? {
        let path = points(of: scribble)
        guard isScripted || ScribbleRecognizer.isZigzag(path, thresholds) else { return nil }
        let box = ShapeRecognizer.bounds(of: path).insetBy(dx: -ScribbleRecognizer.reach, dy: -ScribbleRecognizer.reach)
        let near = drawing.strokes.indices.filter { drawing.strokes[$0].renderBounds.intersects(box) }
        let hit = Set(ScribbleRecognizer.covered(by: path, in: near.map { points(of: drawing.strokes[$0]) }, thresholds).map { near[$0] })
        guard !hit.isEmpty else { return nil }
        return (drawing.removingStrokes(at: hit), hit.count)
    }

    /// The outline `stroke` draws, in the page's points, if it is a loop with ink of `drawing` inside it.
    static func outline(of stroke: PKStroke, roundInkIn drawing: PKDrawing) -> [CGPoint]? {
        let path = points(of: stroke)
        let scripted = isScripted ? InkLasso.outline(from: path) : []
        guard let outline = LoopRecognizer.outline(path) ?? (scripted.count == 4 ? scripted : nil),
              !InkLasso.strokes(in: drawing, inside: outline).isEmpty else { return nil }
        return outline
    }

    /// A held loop round ink that straightens into three or four sides is a box or triangle to keep, not a selection:
    /// a loop round words hardly ever comes out with so few corners. Round ones still select.
    static func keepsFigure(_ shape: SnappedShape?) -> Bool {
        guard case .polygon(let corners)? = shape else { return false }
        return corners.count <= 4
    }
}

/// What a double-tap or a squeeze of the Pencil, or a tap of fingers on the pages, does.
enum GestureAction: String, CaseIterable, Identifiable {
    case system, off, eraser, temporaryEraser, undo, redo, selectInk, toggleTools, palette, zoomWindow, fitPage
    var id: String { rawValue }

    /// The Pencil can follow the system's own setting; fingers have none to follow, and can be turned off instead.
    static let pencilChoices = allCases.filter { $0 != .off }
    static let fingerChoices = allCases.filter { $0 != .system }

    var displayName: String {
        switch self {
        case .system: String(localized: "System Setting")
        case .off: String(localized: "Off")
        case .eraser: String(localized: "Switch to Eraser")
        case .temporaryEraser: String(localized: "Temporary Eraser")
        case .undo: String(localized: "Undo")
        case .redo: String(localized: "Redo")
        case .selectInk: String(localized: "Select Ink")
        case .fitPage: "适配内容 / 整页回正"
        case .toggleTools: String(localized: "Show or Hide Tools")
        case .palette: String(localized: "Tool Palette at the Pencil")
        case .zoomWindow: String(localized: "Zoom Window")
        }
    }

    var fingerName: String { self == .palette ? String(localized: "Tool Palette Where Tapped") : displayName }

    static func setting(_ key: String, default value: GestureAction = .system, defaults: UserDefaults = .standard) -> GestureAction {
        defaults.string(forKey: key).flatMap(GestureAction.init(rawValue:)) ?? value
    }
}

/// The taps of fingers on the pages that run an action chosen in Settings.
enum FingerTap: CaseIterable {
    case doubleTap, twoFingers, twoFingerDoubleTap, threeFingers

    var key: String {
        switch self {
        case .doubleTap: SettingsKey.fingerDoubleTap
        case .twoFingers: SettingsKey.twoFingerTap
        case .twoFingerDoubleTap: SettingsKey.twoFingerDoubleTap
        case .threeFingers: SettingsKey.threeFingerTap
        }
    }

    var initial: GestureAction {
        switch self {
        case .doubleTap: .fitPage
        case .twoFingers: .undo
        case .twoFingerDoubleTap: .fitPage
        case .threeFingers: .redo
        }
    }

    var taps: Int { (self == .doubleTap || self == .twoFingerDoubleTap) ? 2 : 1 }
    var touches: Int {
        switch self {
        case .doubleTap: 1
        case .twoFingers, .twoFingerDoubleTap: 2
        case .threeFingers: 3
        }
    }

    func action(_ defaults: UserDefaults = .standard) -> GestureAction { .setting(key, default: initial, defaults: defaults) }
}

/// Remembers which tools were in hand, so a tap of the Pencil can go back to the one before, or from the eraser to
/// what was in use before it.
struct PencilToolMemory<Tool: Equatable> {
    private(set) var current: Tool?
    private(set) var previous: Tool?
    private var isEraser = false
    private var beforeEraser: Tool?

    mutating func select(_ tool: Tool, isEraser: Bool) {
        guard tool != current else { return }
        if isEraser, !self.isEraser { beforeEraser = current }
        previous = current
        current = tool
        self.isEraser = isEraser
    }

    /// Where the eraser switch goes: to the eraser, or from it to the tool that was in use before.
    func eraserSwitch(eraser: Tool?) -> Tool? {
        isEraser ? beforeEraser ?? previous : eraser
    }
}


/// C08 decisions the page stack asks before acting on a held loop or a
/// scribble. Pure functions, so the rule is testable without a canvas.
enum OwlLoopDecision {
    /// A held closed loop: if selectable objects sit inside it, it
    /// selects （圈选优先）; the same outline over empty paper is a shape
    /// to recognise （空区识形）. The old rule guessed from corner count;
    /// this one looks at what is actually inside.
    enum Outcome: Equatable { case select, recogniseShape, keep }
    static func decide(selectableInside: Int, recognised: SnappedShape?) -> Outcome {
        if selectableInside > 0 { return .select }
        if recognised != nil { return .recogniseShape }
        return .keep
    }

    /// How many of `boxes` (selectable objects / ink bounds) lie inside
    /// the loop outline, centre-in-polygon.
    static func selectableCount(inside outline: [CGPoint], boxes: [CGRect]) -> Int {
        boxes.filter { box in
            OwlPolygon.contains(CGPoint(x: box.midX, y: box.midY), in: outline)
        }.count
    }
}

enum OwlPolygon {
    static func contains(_ point: CGPoint, in polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var previous = polygon[polygon.count - 1]
        for current in polygon {
            if (current.y > point.y) != (previous.y > point.y) {
                let crossX = current.x + (point.y - current.y)
                    / (previous.y - current.y) * (previous.x - current.x)
                if point.x < crossX { inside.toggle() }
            }
            previous = current
        }
        return inside
    }
}

/// 划删 (C08): off by default; at least three horizontal passes before
/// anything is deleted — two passes delete nothing, and the third asks
/// (the caller shows the prompt; `promptNote` carries it).
enum OwlScribbleRule {
    static let minimumPasses = 3
    static let promptNote = Notification.Name("owlluna.scribble.prompt")

    /// Horizontal passes in the path: direction reversals along the
    /// principal axis, counted as full back-and-forth sweeps.
    static func horizontalPasses(_ points: [CGPoint]) -> Int {
        let turns = ScribbleRecognizer.reversals(points)
        return turns / 2 + (turns % 2 == 0 ? 0 : 1)
    }

    enum Outcome: Equatable { case keep, promptThenErase }
    static func decide(points: [CGPoint], enabled: Bool) -> Outcome {
        guard enabled, ScribbleRecognizer.isZigzag(points),
              horizontalPasses(points) >= minimumPasses else { return .keep }
        return .promptThenErase
    }
}

/// 笔触链接 (C08): off by default. When on, a stroke that ends on a
/// link's box follows it; the hit test is here, following the link is
/// the page stack's (it owns navigation).
enum OwlStrokeLink {
    static let key = "owlStrokeLinkEnabled"
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    /// The link box a stroke end lands on, if links are on.
    static func hit(end: CGPoint, linkBoxes: [(id: UUID, box: CGRect)]) -> UUID? {
        guard isEnabled else { return nil }
        return linkBoxes.first { $0.box.insetBy(dx: -6, dy: -6).contains(end) }?.id
    }
}
