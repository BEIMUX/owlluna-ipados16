import Combine
import UIKit
import PencilKit

/// Semantic cases shared by the original ink artwork and algorithms. Never touch a new OS's imported
/// PencilKit constants on an older system: availability checks on equality alone are easily missed in switches.
enum OwlInkKind: Equatable {
    case pen, pencil, marker, monoline, fountainPen, watercolor, crayon, other

    init(_ ink: PKInkingTool.InkType) {
        if ink == .pen { self = .pen; return }
        if ink == .pencil { self = .pencil; return }
        if ink == .marker { self = .marker; return }
        if #available(iOS 17.0, *) {
            if ink == .monoline { self = .monoline; return }
            if ink == .fountainPen { self = .fountainPen; return }
            if ink == .watercolor { self = .watercolor; return }
            if ink == .crayon { self = .crayon; return }
        }
        self = .other
    }
}

/// The eight pen kinds of the spec (C01), self-drawn so every one of them
/// works on iPadOS 16.6, where PencilKit only offers pen/pencil/marker.
/// A custom kind is stored in `ToolPreset.ink` as "owl.<rawValue>"; the
/// canvas records the stroke in clear ink over a native base ink (so the
/// highlighter still lies under the writing and even-colour wash still
/// sees marker strokes), `FineInk` shows the live line, and
/// `ToolPreset.fineLanded` reshapes each landed point's size and opacity
/// for the kind — constant for drafting, direction-led for the chisel and
/// the nib, grainy for the pencil, a translucent wash for watercolour.
/// Legacy PencilKit kinds keep their native feel untouched.
enum OwlPenKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case drafting, felt, chisel, highlighter, gel, nib, pencil, watercolor
    var id: String { rawValue }

    var storedName: String { "owl." + rawValue }

    init?(storedName: String) {
        guard storedName.hasPrefix("owl.") else { return nil }
        self.init(rawValue: String(storedName.dropFirst(4)))
    }

    /// The native ink the stroke is recorded and landed with.
    var baseInk: PKInkingTool.InkType {
        switch self {
        case .highlighter: .marker
        case .pencil, .watercolor: .pencil
        case .drafting, .felt, .chisel, .gel, .nib: .pen
        }
    }

    var displayName: String {
        switch self {
        case .drafting: "制图笔"
        case .felt: "毡尖笔"
        case .chisel: "斜尖笔"
        case .highlighter: "荧光笔"
        case .gel: "中性笔"
        case .nib: "笔尖笔"
        case .pencil: "铅笔"
        case .watercolor: "水彩笔"
        }
    }

    var symbol: String {
        switch self {
        case .drafting: "pencil.line"
        case .felt: "paintbrush.pointed"
        case .chisel: "paintbrush"
        case .highlighter: "highlighter"
        case .gel: "pencil.tip"
        case .nib: "signature"
        case .pencil: "pencil"
        case .watercolor: "drop"
        }
    }

    var defaultWidth: Double {
        switch self {
        case .drafting: 1.2
        case .felt: 3.5
        case .chisel: 6
        case .highlighter: 20
        case .gel: 2.2
        case .nib: 2.7
        case .pencil: 2.7
        case .watercolor: 12
        }
    }

    var defaultOpacity: Double {
        switch self {
        case .highlighter: 0.55
        case .watercolor: 0.5
        case .pencil: 0.85
        default: 1
        }
    }

    /// How strongly the live ribbon and the landed points lay the colour,
    /// as a share of the pen's opacity.
    var alphaShare: CGFloat {
        switch self {
        case .drafting, .gel, .nib: 1
        case .felt: 0.92
        case .chisel: 0.95
        case .highlighter: 0.62
        case .pencil: 0.72
        case .watercolor: 0.5
        }
    }

    /// The breadth factor at one sample, relative to the set width.
    /// `force` is the Pencil's force (1 is an ordinary writing touch, 0 a
    /// finger), `direction` the way of travel in radians, `azimuth` and
    /// `altitude` the Pencil's own angles, `speed` page points a second.
    /// The live ribbon (`FineInk`) and the landed stroke
    /// (`ToolPreset.fineLanded`) both read this, so the line does not
    /// change character when the pen lifts.
    func breadthFactor(force: CGFloat, direction: CGFloat?, azimuth: CGFloat,
                       altitude: CGFloat, speed: CGFloat) -> CGFloat {
        let pressure = force > 0 ? min(max(force, 0), 2.5) : 1
        let swell = 0.38 + 0.62 * pow(pressure, 0.7)
        let fast = min(max(speed / 900, 0), 1)
        let factor: CGFloat = switch self {
        case .drafting, .highlighter:
            1
        case .gel:
            (0.92 + 0.1 * min(pressure, 1.6)) * (1 - 0.12 * fast)
        case .felt:
            0.72 + 0.5 * pow(pressure, 0.8)
        case .chisel:
            // A nib cut at a fixed 45°: broad across the cut, hairline along it.
            direction.map { 0.22 + 0.95 * abs(sin($0 - .pi / 4)) } ?? 0.8
        case .nib:
            swell * (direction.map { 0.3 + 0.75 * abs(sin($0 - azimuth)) } ?? 1) * (1 - 0.2 * fast)
        case .pencil:
            swell * (1 + max(0, 0.65 - altitude) * 0.9)
        case .watercolor:
            0.9 + 0.35 * pow(pressure, 0.6)
        }
        return min(max(factor, 0.08), 2.4)
    }

    /// The legacy PencilKit kind this one stands in for, and back: a pen
    /// saved on a newer system (monoline, fountain pen, crayon, reed,
    /// watercolour) is still usable on 16.6 as its nearest self-drawn kind
    /// instead of vanishing from the tray.
    static func legacy(rawValue: String) -> OwlPenKind? {
        switch rawValue {
        case PKInkingTool.InkType.pen.rawValue: .gel
        case PKInkingTool.InkType.pencil.rawValue: .pencil
        case PKInkingTool.InkType.marker.rawValue: .highlighter
        default:
            if rawValue.contains("monoline") { .drafting }
            else if rawValue.contains("fountain") { .nib }
            else if rawValue.contains("crayon") { .felt }
            else if rawValue.contains("reed") { .chisel }
            else if rawValue.contains("watercolor") { .watercolor }
            else { nil }
        }
    }
}

/// One pen kind's own parameters, remembered per pen so switching kind and
/// back restores exactly what that kind was last set to (C01).
struct OwlPenKindParams: Codable, Hashable, Sendable {
    var width: Double
    var color: UInt32
    var opacity: Double
}

/// A pen, pencil or marker in the tool tray: its kind, its colour and its width.
struct ToolPreset: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    /// PencilKit's own name for the kind of ink, so a kind this build doesn't know is kept and left out.
    var ink: String
    /// Red, green, blue and alpha, a byte each, as the ink is on light paper.
    var color: UInt32
    var width: Double
    /// The typed opacity is kept at full precision; the packed alpha still supports older archives.
    private var exactOpacity: Double?
    /// Each of the eight kinds' own width/colour/opacity for this pen,
    /// keyed by `OwlPenKind.rawValue`. Absent in older archives.
    var kindParams: [String: OwlPenKindParams]?

    init(id: UUID = UUID(), ink: PKInkingTool.InkType, color: UInt32, width: Double) {
        self.id = id
        self.ink = ink.rawValue
        self.color = color
        self.width = width
    }

    init(id: UUID = UUID(), kind: OwlPenKind, color: UInt32, width: Double? = nil) {
        self.id = id
        self.ink = kind.storedName
        self.color = color
        self.width = width ?? kind.defaultWidth
        self.opacity = kind.defaultOpacity
    }

    /// The self-drawn kind, if this pen is one of the eight; a legacy
    /// PencilKit pen has none and keeps its native feel.
    var penKind: OwlPenKind? { OwlPenKind(storedName: ink) }

    /// The kind the eight-kind roll shows as chosen: the self-drawn kind,
    /// or the nearest one for a legacy pen.
    var shownKind: OwlPenKind { penKind ?? OwlPenKind.legacy(rawValue: ink) ?? .gel }

    /// Switches kind, remembering the outgoing kind's parameters and
    /// restoring the incoming kind's own (its defaults the first time).
    /// Existing strokes are untouched; only this pen changes.
    mutating func switchKind(to kind: OwlPenKind) {
        var params = kindParams ?? [:]
        params[shownKind.rawValue] = OwlPenKindParams(width: width, color: color, opacity: opacity)
        kindParams = params
        ink = kind.storedName
        if let saved = params[kind.rawValue] {
            width = saved.width
            color = saved.color
            opacity = saved.opacity
        } else {
            width = kind.defaultWidth
            opacity = kind.defaultOpacity
        }
    }

    /// A tool as it is on a canvas; nil for the eraser and the lasso.
    init?(_ tool: PKTool) {
        guard let inking = tool as? PKInkingTool else { return nil }
        self.init(ink: inking.inkType, color: Self.bytes(of: inking.color), width: inking.width)
    }

    /// A colour as it is on light paper, a byte each for red, green, blue and alpha.
    static func bytes(of color: UIColor) -> UInt32 {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ value: CGFloat) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return byte(red) << 24 | byte(green) << 16 | byte(blue) << 8 | byte(alpha)
    }

    var inkType: PKInkingTool.InkType? {
        if let kind = penKind { return kind.baseInk }
        if let type = PKInkingTool.InkType(rawValue: ink), Self.kinds.contains(type) { return type }
        // A kind from a newer system still writes here, as its base ink.
        return OwlPenKind.legacy(rawValue: ink)?.baseInk
    }

    /// The faintest a pen can be set: 0% is fully transparent (C02). The
    /// stroke is still stored and can be found again by lasso/object list;
    /// the panel says so when 0% is set.
    static let leastOpacity = 0.0

    /// The colour as the palette lists it, at full strength.
    var tint: UInt32 { color | 0xFF }

    /// How much of the paper the ink covers: the colour's last byte, from `leastOpacity` to 1.
    var opacity: Double {
        get { exactOpacity ?? Double(color & 0xFF) / 255 }
        set {
            guard newValue.isFinite else { return }
            let bounded = min(max(newValue, Self.leastOpacity), 1)
            exactOpacity = bounded
            color = color & 0xFFFF_FF00 | UInt32((bounded * 255).rounded())
        }
    }

    /// Another colour, as faint as the pen was.
    mutating func setTint(_ tint: UInt32) {
        color = tint & 0xFFFF_FF00 | color & 0xFF
    }

    /// "60%".
    var opacityName: String { opacity.formatted(.percent.precision(.fractionLength(exactOpacity == nil ? 0...0 : 0...3))) }

    var uiColor: UIColor { Self.uiColor(color).withAlphaComponent(opacity) }

    static func uiColor(_ color: UInt32) -> UIColor {
        UIColor(red: CGFloat(color >> 24 & 0xFF) / 255, green: CGFloat(color >> 16 & 0xFF) / 255,
                blue: CGFloat(color >> 8 & 0xFF) / 255, alpha: CGFloat(color & 0xFF) / 255)
    }

    /// The narrowest width a pen can be set to, every ink alike. The small end
    /// belongs to the user: no ink's floor is raised above this, however
    /// textured it is. A set width under PencilKit's native lower bound is a
    /// *fine* pen (see `isFine`): PencilKit itself only ever draws it at the
    /// native bound, in clear ink, while `FineInk` shows the live line at the
    /// set width and `fineLanded(_:)` stores the landed stroke as a similarity
    /// transform of the native one. The set width itself is never silently
    /// raised, and no landed point size is ever shrunk towards zero: a pen's
    /// nib is drawn `2 * (size - 2)` broad, so shrinking sizes by the width
    /// ratio drives the radius through zero and the line breaks into the dots
    /// seen wherever pressure pushed a point back over the threshold.
    /// 0 is the hairline (C02): the model stores 0, the screen draws at
    /// least one physical pixel, and export lays it at `hairlineExport`.
    static let leastWidth = 0.0
    static let greatestWidth = 80.0
    static let hairlineExport = 0.15

    static func minimumWidth(of ink: PKInkingTool.InkType) -> Double { leastWidth }

    /// The preset's continuous range: 0 (hairline) to 80 page points,
    /// every kind alike (C02). Entering 81 is refused with this range.
    static func widths(of ink: PKInkingTool.InkType) -> ClosedRange<Double> {
        leastWidth...greatestWidth
    }

    /// The width a stroke is actually drawn/exported at: a stored 0
    /// becomes the 0.15 pt hairline, anything else is itself.
    var exportWidth: Double { width == 0 ? Self.hairlineExport : width }
    var isHairline: Bool { width == 0 }

    /// The width the user set, kept inside `widths(of:)` and nothing more: no
    /// per-ink floor, no zoom floor. This is the width a landed stroke has.
    static func drawingWidth(_ width: Double, for ink: PKInkingTool.InkType, zoom: CGFloat = 1) -> CGFloat {
        let range = widths(of: ink)
        let stored = min(max(width.isFinite ? width : range.lowerBound, range.lowerBound), range.upperBound)
        // The hairline is drawn (and exported) at 0.15 pt while the model
        // keeps the stored 0.
        return CGFloat(stored == 0 ? hairlineExport : stored)
    }

    /// The width PencilKit draws a stroke of this ink at while it is being
    /// written: the set width, but not under the ink's native lower bound,
    /// which PencilKit enforces anyway.
    static func liveWidth(_ width: Double, for ink: PKInkingTool.InkType) -> CGFloat {
        max(drawingWidth(width, for: ink), ink.validWidthRange.lowerBound)
    }

    /// How much narrower than PencilKit's native floor this pen is set:
    /// `drawingWidth / liveWidth`, 1 at or above the floor.
    static func landedScale(_ width: Double, for ink: PKInkingTool.InkType) -> CGFloat {
        let live = liveWidth(width, for: ink)
        guard live > 0 else { return 1 }
        return min(1, drawingWidth(width, for: ink) / live)
    }

    var landedScale: CGFloat {
        guard let inkType else { return 1 }
        return Self.landedScale(width, for: inkType)
    }

    /// Whether the canvas takes this pen in clear ink and the fine-ink
    /// layer shows the line: a pen set finer than PencilKit will draw
    /// live, and the custom nibs that need a live ribbon
    /// (C01), whose landed points `fineLanded` reshapes for the kind.
    var isFine: Bool {
        if landedScale < 1 { return true }
        // Use one native renderer for textured pencils and markers at supported widths.
        guard let kind = penKind else { return false }
        return kind != .pencil && kind != .highlighter
    }

    /// The tool as a writing canvas takes it. A fine pen writes in clear ink
    /// at the native floor: PencilKit still records the whole stroke (path,
    /// pressure, tilt, timing, ruler), it just shows nothing, because the
    /// line the user sees is drawn at the set width by `FineInk` and the
    /// landed stroke is stored by `fineLanded(_:)`. Everywhere else (shape
    /// strip, previews) `tool` keeps the pen's own colour.
    var canvasTool: PKInkingTool? {
        guard let inkType else { return nil }
        guard isFine else { return tool }
        return PKInkingTool(inkType, color: .clear, width: Self.liveWidth(width, for: inkType))
    }

    /// The landed form of a stroke written with this fine pen: the very
    /// stroke PencilKit recorded at its native floor, similarity-transformed
    /// to the set width. Point locations are divided by the scale and the
    /// stroke's transform gains that scale, so every rendered point lands
    /// exactly where it was written while point sizes, spacing, texture
    /// density, opacity and pressure swell all scale together — the spacing
    /// to nib-size ratio that makes the native line continuous is preserved
    /// at any set width, for every ink, instead of the nib alone shrinking
    /// between unmoved points. The pen's colour, hidden live, is restored.
    /// A pen at or above the floor returns the stroke untouched.
    func fineLanded(_ stroke: PKStroke, live: [FineInkSample] = []) -> PKStroke {
        let scale = landedScale
        guard scale > 0, scale <= 1, let inkType, isFine else { return stroke }
        let recorded = Array(stroke.path)
        // The live ribbon already contains the pressure, speed and azimuth.
        // Only synthesize a profile for a shape or a missing touch stream.
        var along: [CGFloat] = []
        var travelled: CGFloat = 0
        for (index, point) in recorded.enumerated() {
            if index > 0 {
                let before = recorded[index - 1].location
                travelled += hypot(point.location.x - before.x, point.location.y - before.y)
            }
            along.append(travelled)
        }
        let diameters = FineInkSample.diameters(live, along: along)
        func reshaped(_ index: Int) -> (size: CGSize, opacity: CGFloat) {
            let point = recorded[index]
            guard let kind = penKind else {
                guard inkType == .pen, diameters.indices.contains(index) else { return (point.size, point.opacity) }
                let breadth = 2 + max(diameters[index] / scale, 0.001) / 2
                return (CGSize(width: breadth, height: breadth), point.opacity)
            }
            let diameter: CGFloat
            if diameters.indices.contains(index) {
                diameter = diameters[index]
            } else {
                let before = recorded[max(index - 1, 0)].location
                let dx = point.location.x - before.x, dy = point.location.y - before.y
                let length = hypot(dx, dy)
                let dt = index == 0 ? 0 : point.timeOffset - recorded[index - 1].timeOffset
                let factor = kind.breadthFactor(force: point.force, direction: length > 0.01 ? atan2(dy, dx) : nil,
                                                azimuth: point.azimuth, altitude: point.altitude,
                                                speed: dt > 0.001 ? length / CGFloat(dt) : 0)
                diameter = Self.drawingWidth(width, for: inkType) * factor
            }
            let native = max(diameter / scale, 0.001)
            // Invert the pen nib geometry used in ShapeSnap.drawnWidth.
            let breadth = inkType == .pen ? 2 + native / 2 : native
            let opacity: CGFloat
            switch kind {
            case .highlighter, .pencil: opacity = point.opacity
            case .watercolor: opacity = point.opacity * kind.alphaShare / OwlPenKind.pencil.alphaShare
            default: opacity = kind.alphaShare
            }
            return (CGSize(width: breadth, height: breadth), min(1, max(0, opacity)))
        }
        let points = recorded.enumerated().map { index, point -> PKStrokePoint in
            let location = CGPoint(x: point.location.x / scale, y: point.location.y / scale)
            let shaped = reshaped(index)
            #if OWL_SDK27
            if #available(iOS 27.0, *) {
                return PKStrokePoint(location: location, timeOffset: point.timeOffset, size: shaped.size,
                                     opacity: shaped.opacity, force: point.force, azimuth: point.azimuth,
                                     altitude: point.altitude, secondaryScale: point.secondaryScale,
                                     threshold: point.threshold, lateralJitter: point.lateralJitter)
            }
            #endif
            if #available(iOS 26.0, *) {
                return PKStrokePoint(location: location, timeOffset: point.timeOffset, size: shaped.size,
                                     opacity: shaped.opacity, force: point.force, azimuth: point.azimuth,
                                     altitude: point.altitude, secondaryScale: point.secondaryScale,
                                     threshold: point.threshold)
            }
            if #available(iOS 17.0, *) {
                return PKStrokePoint(location: location, timeOffset: point.timeOffset, size: shaped.size,
                                     opacity: shaped.opacity, force: point.force, azimuth: point.azimuth,
                                     altitude: point.altitude, secondaryScale: point.secondaryScale)
            }
            return PKStrokePoint(location: location, timeOffset: point.timeOffset, size: shaped.size,
                                 opacity: shaped.opacity, force: point.force, azimuth: point.azimuth,
                                 altitude: point.altitude)
        }
        var mask = stroke.mask
        if scale < 1, let original = stroke.mask, let copy = original.copy() as? UIBezierPath {
            copy.apply(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            mask = copy
        }
        let transform = CGAffineTransform(scaleX: scale, y: scale).concatenating(stroke.transform)
        return PKStroke(ink: PKInk(inkType, color: uiColor),
                        path: PKStrokePath(controlPoints: points, creationDate: stroke.path.creationDate),
                        transform: transform, mask: mask, randomSeed: stroke.randomSeed)
    }

    /// This pen with its width kept inside the selectable range; only a save
    /// under `leastWidth` (or over the broadest) is brought to the bound.
    var withDrawableWidth: ToolPreset {
        guard let inkType else { return self }
        var copy = self
        let range = Self.widths(of: inkType)
        copy.width = min(max(width.isFinite ? width : range.lowerBound, range.lowerBound), range.upperBound)
        return copy
    }

    var tool: PKInkingTool? { tool(zoom: 1) }

    /// The tool in the pen's own colour at PencilKit's native floor or the
    /// set width, whichever is broader. `zoom` no longer raises the floor:
    /// what is set is what is shown and what lands, at every zoom. Writing
    /// canvases take `canvasTool` instead.
    func tool(zoom: CGFloat) -> PKInkingTool? {
        guard let inkType else { return nil }
        return PKInkingTool(inkType, color: uiColor, width: Self.liveWidth(width, for: inkType))
    }

    var widthName: String {
        width == 0 ? "0" : width.formatted(.number.precision(.fractionLength(0...(width < 1 ? 3 : 2))))
    }

    /// Where the width lies in what this kind of ink allows, from 0 to 1.
    var widthFraction: Double {
        guard let range = inkType.map(Self.widths(of:)), range.upperBound > range.lowerBound else { return 0.5 }
        return min(max(((width.isFinite ? width : range.lowerBound) - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
    }

    /// The same tool, whichever one of them was saved.
    func isSameTool(as other: ToolPreset) -> Bool {
        ink == other.ink && color == other.color && abs(width - other.width) < (min(width, other.width) < 1 ? 0.001 : 0.15)
    }

    var kindName: String { penKind?.displayName ?? inkType.map(Self.name(of:)) ?? String(localized: "Pen") }

    var symbol: String { penKind?.symbol ?? inkType.map(Self.symbol(of:)) ?? "pencil.tip" }

    static func name(of ink: PKInkingTool.InkType) -> String {
        switch OwlInkKind(ink) {
        case .pen: String(localized: "Pen")
        case .pencil: String(localized: "Pencil")
        case .marker: String(localized: "Highlighter")
        case .monoline: String(localized: "Fineliner")
        case .fountainPen: String(localized: "Fountain Pen")
        case .watercolor: String(localized: "Watercolour")
        case .crayon: String(localized: "Crayon")
        default: String(localized: "Calligraphy Pen")
        }
    }

    static func symbol(of ink: PKInkingTool.InkType) -> String {
        switch OwlInkKind(ink) {
        case .pen: "pencil.tip"
        case .pencil: "pencil"
        case .marker: "highlighter"
        case .monoline: "pencil.line"
        case .watercolor: "paintbrush"
        case .crayon: "scribble"
        default: "paintbrush.pointed"
        }
    }

    /// The kinds of ink a pen can be given, in the order they are offered.
    static var kinds: [PKInkingTool.InkType] {
        if #available(iOS 17.0, *) {
            var kinds: [PKInkingTool.InkType] = [.pen, .monoline, .fountainPen, .pencil, .marker, .crayon, .watercolor]
            if #available(iOS 26, *) { kinds.insert(.reed, at: 3) }
            return kinds
        }
        return [.pen, .pencil, .marker]
    }

    /// The app's inks, and four tints for the highlighter.
    static let inks: [UInt32] = [0x1B22_30FF, 0x6E73_7CFF, 0x7A52_30FF, 0xC945_2FFF, 0xE07A_1FFF, 0xE8B0_23FF,
                                 0x2F8F_4EFF, 0x1F8A_8AFF, 0x2747_B8FF, 0x3D8F_D9FF, 0x7A3E_9DFF, 0xD957_8CFF]
    static let tints: [UInt32] = [0xFFD4_26FF, 0x7ED9_8BFF, 0xFF8F_B8FF, 0x7CC4_FFFF]

    /// The colours offered for a kind of ink: the highlighter's own tints come first for it, and last for the rest.
    static func palette(for ink: PKInkingTool.InkType?) -> [UInt32] {
        ink == .marker ? tints + inks : inks + tints
    }

    /// Where a width at `fraction` of the way lies for a kind of ink. The thin end has most of the travel, where
    /// writing is done.
    static func width(at fraction: Double, of ink: PKInkingTool.InkType) -> Double {
        let range = widths(of: ink), clamped = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        return range.lowerBound + (range.upperBound - range.lowerBound) * clamped * clamped
    }

    /// The reverse of `width(at:of:)`.
    var widthTravel: Double { widthFraction.squareRoot() }

    /// The colour in a word, as the page writes it where ink is `light`.
    func colorName(light: Bool = false) -> String { Self.colorName(color, light: light) }

    /// The palette's colours that share a hue with another have names of their own; the rest are named by hue. Where
    /// ink is `light`, on Chalkboard and on paper Dark Mode turns dark, PencilKit turns its lightness over, so a
    /// colour is named as it is written there: dark green comes out light green, and light blue dark blue.
    static func colorName(_ color: UInt32, light: Bool = false) -> String {
        if light, let name = lightName(color) { return name }
        switch color | 0xFF {
        case 0xE8B0_23FF: return String(localized: "Mustard")
        case 0x3D8F_D9FF: return String(localized: "Sky Blue")
        case 0x7A3E_9DFF: return String(localized: "Plum")
        case 0x7ED9_8BFF: return String(localized: "Light Green")
        case 0xFF8F_B8FF: return String(localized: "Light Pink")
        case 0x7CC4_FFFF: return String(localized: "Light Blue")
        default: break
        }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        let shown = light ? PKInkingTool.convertColor(uiColor(color), from: .light, to: .dark) : uiColor(color)
        shown.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        if brightness < 0.2 { return String(localized: "Black") }
        if saturation < 0.12 { return brightness > 0.9 ? String(localized: "White") : String(localized: "Grey") }
        switch hue * 360 {
        case ..<15, 345...: return String(localized: "Red")
        case ..<40: return brightness < 0.6 ? String(localized: "Brown") : String(localized: "Orange")
        case ..<65: return String(localized: "Yellow")
        case ..<165: return String(localized: "Green")
        case ..<195: return String(localized: "Teal")
        case ..<255: return String(localized: "Blue")
        case ..<290: return String(localized: "Purple")
        default: return String(localized: "Pink")
        }
    }

    /// The palette's colours that look like another colour once written light.
    private static func lightName(_ color: UInt32) -> String? {
        switch color | 0xFF {
        case 0x1B22_30FF: String(localized: "White")
        case 0x7A52_30FF: String(localized: "Light Brown")
        case 0x2F8F_4EFF: String(localized: "Light Green")
        case 0x7ED9_8BFF: String(localized: "Green")
        case 0xFF8F_B8FF: String(localized: "Dark Pink")
        case 0x7CC4_FFFF: String(localized: "Dark Blue")
        default: nil
        }
    }

    /// "Pen, Blue", with the colour as the page writes it.
    func name(light: Bool = false) -> String { String(localized: "\(kindName), \(colorName(light: light))") }
}

/// The pens in the tray as sync carries them between devices: the list, and when it was last changed.
struct SyncedPens: Sendable, Equatable {
    var presets: [ToolPreset]
    /// Nil for pens not changed since changes were stamped, which another device's changed pens win over.
    var changedAt: Date?

    /// Still the four pens a new tray starts with.
    var isAsItStarted: Bool {
        presets.count == ToolShelf.starters.count && zip(presets, ToolShelf.starters).allSatisfy { $0.isSameTool(as: $1) }
    }

    /// `first`, then the pens of `second` it lacks, as many as the tray has room for.
    static func merged(_ first: [ToolPreset], _ second: [ToolPreset]) -> [ToolPreset] {
        var result = first
        for pen in second where !result.contains(where: { $0.isSameTool(as: pen) }) {
            guard pen.inkType == nil || result.filter({ $0.inkType != nil }).count < ToolShelf.limit else { continue }
            result.append(pen)
        }
        return result
    }
}

/// The pens in the tool tray, the same in every notebook and window. Kept in the app's settings, and synced.
@MainActor
final class ToolShelf: ObservableObject {
    nonisolated static let limit = 8

    /// A new shelf starts with the app's own inks.
    nonisolated static let starters = [ToolPreset(ink: .pen, color: 0x1B22_30FF, width: 2.7), ToolPreset(ink: .pen, color: 0x2747_B8FF, width: 2.7),
                           ToolPreset(ink: .pen, color: 0xC945_2FFF, width: 2.7), ToolPreset(ink: .marker, color: 0xE8B0_23FF, width: 20)]

    @Published private(set) var presets: [ToolPreset]
    /// When the pens were last changed here, or on the device they came from.
    private(set) var changedAt: Date?
    private let defaults: UserDefaults?
    /// Called after a change made here, so a sync can follow it.
    var onChanged: (() -> Void)?

    /// Without `defaults` the shelf lasts as long as the app does.
    init(defaults: UserDefaults? = .standard) {
        var store = defaults
        #if DEBUG
        if LaunchOptions.arguments.contains("-freshToolPresets") { store = nil }
        #endif
        self.defaults = store
        presets = (store?.data(forKey: SettingsKey.toolPresets).flatMap { try? JSONDecoder().decode([ToolPreset].self, from: $0) } ?? Self.starters).map(\.withDrawableWidth)
        changedAt = store?.object(forKey: SettingsKey.toolPresetsChangedAt) as? Date
    }

    var synced: SyncedPens { SyncedPens(presets: presets, changedAt: changedAt) }

    /// Takes the pens another device changed. False when they were changed here since `since`, the stamp the sync
    /// read, or there is nothing usable among them: what is here then stays, and goes to the other device next time.
    @discardableResult
    func take(_ pens: SyncedPens, since: Date?) -> Bool {
        guard changedAt == since, pens.presets.contains(where: { $0.inkType != nil }) else { return false }
        presets = pens.presets.map(\.withDrawableWidth)
        changedAt = pens.changedAt
        write()
        return true
    }

    /// The tools this build can use; one of a kind it doesn't know stays saved and isn't shown.
    var usable: [ToolPreset] { presets.filter { $0.inkType != nil } }

    var isFull: Bool { usable.count >= Self.limit }

    func holds(_ tool: ToolPreset) -> Bool { presets.contains { $0.isSameTool(as: tool) } }

    @discardableResult
    func add(_ tool: ToolPreset) -> Bool {
        guard !isFull, !holds(tool), tool.inkType != nil else { return false }
        presets.append(tool)
        save()
        return true
    }

    /// Gives a pen another kind, colour or width, where it stands.
    func change(_ id: UUID, _ change: (inout ToolPreset) -> Void) {
        guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
        var changed = presets[index]
        change(&changed)
        changed.id = id
        changed = changed.withDrawableWidth
        guard changed != presets[index], changed.inkType != nil else { return }
        presets[index] = changed
        save()
    }

    func remove(_ id: UUID) {
        presets.removeAll { $0.id == id }
        save()
    }

    /// One place along among the tools that are shown.
    func move(_ id: UUID, by step: Int) {
        let shown = usable
        guard let from = shown.firstIndex(where: { $0.id == id }), shown.indices.contains(from + step),
              let source = presets.firstIndex(where: { $0.id == id }),
              let target = presets.firstIndex(where: { $0.id == shown[from + step].id }) else { return }
        presets.swapAt(source, target)
        save()
    }

    /// A tray needs something to write with: a shelf left with nothing usable gets the starters back.
    func restock() {
        guard usable.isEmpty else { return }
        presets += Self.freshStarters
        save()
    }

    /// Holds the tools a new shelf starts with, and nothing else.
    var isAsItStarted: Bool { synced.isAsItStarted }

    /// Back to the four tools a new shelf starts with; everything added or changed since goes.
    func reset() {
        presets = Self.freshStarters
        save()
    }

    private static var freshStarters: [ToolPreset] {
        starters.map { ToolPreset(ink: $0.inkType ?? .pen, color: $0.color, width: $0.width) }
    }

    private func save() {
        changedAt = .now
        write()
        onChanged?()
    }

    private func write() {
        guard let defaults, let data = try? JSONEncoder().encode(presets) else { return }
        defaults.set(data, forKey: SettingsKey.toolPresets)
        defaults.set(changedAt, forKey: SettingsKey.toolPresetsChangedAt)
    }
}

/// What is in hand: one of the pens on the shelf, the eraser or the lasso.
enum ToolChoice: Codable, Hashable, Sendable {
    case pen(UUID), eraser, lasso
}

/// The eraser takes whole strokes at a touch, or only the ink it passes over, as wide as it is set. It can be kept
/// to the highlighter's ink, so what is written under a highlight stays.
struct Eraser: Codable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case strokes, part
        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .strokes: String(localized: "Whole Strokes")
            case .part: String(localized: "Part of a Stroke")
            }
        }
    }

    var kind = Kind.strokes
    /// The maximum diameter under pressure (C06); the pair with
    /// `minimumWidth` and `gamma` gives d = min + (max-min) * p^gamma.
    var width = Double(PKEraserTool.EraserType.fixedWidthBitmap.defaultWidth)
    var highlighterOnly = false
    var usesPressure = true
    /// Smallest diameter at no pressure. 0.1 unless set as a pair.
    var minimumWidth = 0.1
    /// Pressure curve exponent; 1 is the straight line of the acceptance.
    var gamma = 1.0
    /// Only ink on the current layer is erased.
    var onlyCurrentLayer = false
    /// Lifting the pen puts the previous pen back in hand.
    var returnToPen = false
    /// No-pressure input (finger / plain stylus) sizes by speed instead:
    /// faster sweeps erase broader, within the same min/max pair.
    var speedMode = false

    /// The diameter at normalised pressure `p` (0...1), exactly the
    /// spec's formula: min 0.1, max 100.1, gamma 1 gives 0.1 / 50.1 /
    /// 100.1 at p 0 / 0.5 / 1.
    func diameter(pressure p: Double) -> Double {
        OwlPressureProfile.diameter(minimum: minimumWidth, maximum: width,
                                    gamma: gamma, pressure: p)
    }

    static var nativeWidths: ClosedRange<Double> {
        let range = PKEraserTool.EraserType.fixedWidthBitmap.validWidthRange
        return Double(range.lowerBound)...Double(range.upperBound)
    }

    var widths: ClosedRange<Double> { usesPressure ? 0.1...max(240, Self.nativeWidths.upperBound) : Self.nativeWidths }
    var pressureWidth: Double { min(max(width, widths.lowerBound), widths.upperBound) }

    var validated: Eraser {
        var result = self
        let limits = OwlPressureProfile.bounds(width: width, minimum: minimumWidth, gamma: gamma,
                                               ceiling: max(240, Self.nativeWidths.upperBound))
        result.minimumWidth = limits.minimum
        result.width = limits.width
        result.gamma = limits.gamma
        return result
    }

    var tool: PKEraserTool {
        switch kind {
        case .strokes: PKEraserTool(.vector)
        case .part: PKEraserTool(.fixedWidthBitmap, width: min(max(width, Self.nativeWidths.lowerBound), Self.nativeWidths.upperBound))
        }
    }
}

extension Eraser {
    /// An eraser saved by an older build says less about itself.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        if let kind = try values.decodeIfPresent(Kind.self, forKey: .kind) { self.kind = kind }
        if let width = try values.decodeIfPresent(Double.self, forKey: .width) { self.width = width }
        if let only = try values.decodeIfPresent(Bool.self, forKey: .highlighterOnly) { highlighterOnly = only }
        if let usesPressure = try values.decodeIfPresent(Bool.self, forKey: .usesPressure) { self.usesPressure = usesPressure }
        if let value = try values.decodeIfPresent(Double.self, forKey: .minimumWidth) { minimumWidth = value }
        if let value = try values.decodeIfPresent(Double.self, forKey: .gamma) { gamma = value }
        if let value = try values.decodeIfPresent(Bool.self, forKey: .onlyCurrentLayer) { onlyCurrentLayer = value }
        if let value = try values.decodeIfPresent(Bool.self, forKey: .returnToPen) { returnToPen = value }
        if let value = try values.decodeIfPresent(Bool.self, forKey: .speedMode) { speedMode = value }
    }
}

/// Something from the Add menu or the page's helpers that can be kept in the tray, beside the tools.
enum ToolExtra: String, Codable, CaseIterable, Identifiable, Sendable {
    case picture, text, sticker, link, tape, ruler, zoomWindow, typing, shapes
    case layers, penCollections, penColor, video
    case table, subpage, symbols
    case undo, redo, deleteSelection, pages, find, focusMode, exportNotebook, documentProperties, layerShortcut
    var id: String { rawValue }

    static let starters: [ToolExtra] = [.picture, .text, .layers]
    /// The Tools card's first run: helpers that stay on until they are turned off.
    static let helpers: [ToolExtra] = [.ruler, .shapes, .typing, .zoomWindow]
    /// Its second run: things put on the page.
    static let additions: [ToolExtra] = [.picture, .text, .sticker, .link, .tape, .table, .subpage, .symbols]

    /// The ruler, the shapes and Handwriting to Text change what the pen does while they are on.
    var changesThePen: Bool { self == .ruler || self == .shapes || self == .typing }

    var title: String {
        switch self {
        case .picture: String(localized: "Picture")
        case .text: String(localized: "Text Box")
        case .sticker: String(localized: "Sticker")
        case .link: String(localized: "Link")
        case .tape: String(localized: "Study Tape")
        case .ruler: String(localized: "Ruler")
        case .zoomWindow: String(localized: "Zoom Window")
        case .typing: String(localized: "Handwriting to Text")
        case .shapes: String(localized: "Shapes")
        case .layers: String(localized: "图层")
        case .penCollections: String(localized: "笔集合")
        case .penColor: String(localized: "笔颜色")
        case .video: String(localized: "视频")
        case .table: String(localized: "表格")
        case .subpage: String(localized: "子页面")
        case .undo: OwlCatalogueCommandID.undo.title
        case .redo: OwlCatalogueCommandID.redo.title
        case .deleteSelection: OwlCatalogueCommandID.deleteSelection.title
        case .pages: OwlCatalogueCommandID.pages.title
        case .find: OwlCatalogueCommandID.find.title
        case .focusMode: OwlCatalogueCommandID.focusMode.title
        case .exportNotebook: OwlCatalogueCommandID.exportNotebook.title
        case .documentProperties: OwlCatalogueCommandID.documentProperties.title
        case .layerShortcut: ToolExtra.layers.title
        case .symbols: String(localized: "符号库")
        }
    }

    var symbol: String {
        switch self {
        case .picture: "photo"
        case .text: "character.textbox"
        case .sticker: "seal"
        case .link: "link"
        case .tape: "rectangle.dashed"
        case .ruler: "ruler"
        case .zoomWindow: "plus.magnifyingglass"
        case .typing: "character.cursor.ibeam"
        case .shapes: "square.on.circle"
        case .layers: "square.3.layers.3d"
        case .penCollections: "pencil.tip.crop.circle"
        case .penColor: "paintpalette"
        case .video: "film"
        case .table: "tablecells"
        case .subpage: "doc.on.doc"
        case .undo: OwlCatalogueCommandID.undo.symbol
        case .redo: OwlCatalogueCommandID.redo.symbol
        case .deleteSelection: OwlCatalogueCommandID.deleteSelection.symbol
        case .pages: OwlCatalogueCommandID.pages.symbol
        case .find: OwlCatalogueCommandID.find.symbol
        case .focusMode: OwlCatalogueCommandID.focusMode.symbol
        case .exportNotebook: OwlCatalogueCommandID.exportNotebook.symbol
        case .documentProperties: OwlCatalogueCommandID.documentProperties.symbol
        case .layerShortcut: ToolExtra.layers.symbol
        case .symbols: "face.smiling"
        }
    }
}

/// The tools at the foot of the editor, the same in every notebook and window: the pens on the shelf, the eraser
/// and the lasso, which of them is in hand, and the shortcuts kept beside them.
@MainActor
final class Toolbox: ObservableObject {
    private var legacyChildObservations: [AnyCancellable] = []
    static let shared = Toolbox()
    /// Posted when the tool in hand or the ruler changes, so every open page takes it.
    static let didChange = Notification.Name("owlluna.toolbox.changed")

    private struct Saved: Codable {
        var choice: ToolChoice?
        var eraser: Eraser?
        var extras: [String]?
        var lastUsedPen: ToolPreset?
        var layersMovedToHeader: Bool?
        var shortcutOrder: [String]?
    }

    let shelf: ToolShelf
    @Published private(set) var choice: ToolChoice
    @Published private(set) var eraser: Eraser
    /// Membership and ordering are separate, so a hidden shortcut keeps its slot.
    @Published private(set) var extras: Set<ToolExtra>
    @Published private(set) var shortcutOrder: [ToolExtra]
    @Published var isRulerActive = false {
        didSet {
            guard isRulerActive != oldValue else { return }
            // The ruler and the shapes both take the drags on the page.
            if isRulerActive { shape = nil }
            post()
        }
    }
    /// While this is on, what a pen writes is read after a pause and set as typed text in its place. Like the ruler,
    /// it lasts as long as the app does.
    @Published var typesHandwriting = false {
        didSet { if typesHandwriting != oldValue { post() } }
    }
    /// What a drag on the page draws while the strip of shapes is out over the tray; nil while it is put away. Like
    /// the ruler, it lasts as long as the app does.
    @Published private(set) var shape: ShapeKind? {
        didSet { if shape != oldValue { post() } }
    }
    /// The shape the strip comes out with: the one last picked.
    private var lastShape = ShapeKind.circle
    /// Saved shortcuts a later build added, kept so that saving here doesn't lose them.
    private var unknownExtras: [String] = []
    private var memory = PencilToolMemory<ToolChoice>()
    /// The pen that was last in hand, for a new pen to be like while the eraser or the lasso is.
    private var lastPen: UUID?
    /// A snapshot from an actual committed ink stroke, not a pen that was just previewed or selected.
    private(set) var lastUsedPen: ToolPreset?
    private let defaults: UserDefaults?

    /// Without `defaults` the toolbox lasts as long as the app does.
    init(defaults: UserDefaults? = .standard) {
        var store = defaults
        #if DEBUG
        if LaunchOptions.arguments.contains("-freshToolPresets") { store = nil }
        #endif
        self.defaults = store
        shelf = ToolShelf(defaults: store)
        shelf.restock()
        let saved = store?.data(forKey: SettingsKey.toolbox).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        eraser = saved?.eraser?.validated ?? Eraser()
        var configured = saved?.extras.map { Set($0.compactMap(ToolExtra.init(rawValue:))) } ?? Set(ToolExtra.starters)
        if saved?.layersMovedToHeader != true { configured.insert(.layers) }
        #if DEBUG
        if LaunchOptions.arguments.contains("-showPenCollectionShortcutForTest") { configured.insert(.penCollections) }
        #endif
        extras = configured
        var ordered = Set<ToolExtra>()
        let preferredOrder = (saved?.shortcutOrder?.compactMap(ToolExtra.init(rawValue:)) ?? []) + ToolExtra.allCases
        shortcutOrder = preferredOrder.filter { $0 != .layers && ordered.insert($0).inserted }
        lastUsedPen = saved?.lastUsedPen
        unknownExtras = saved?.extras?.filter { ToolExtra(rawValue: $0) == nil } ?? []
        let pens = shelf.usable
        switch saved?.choice {
        case .pen(let id)? where pens.contains { $0.id == id }: choice = .pen(id)
        case .pen(let id)?:
            // Collection pens live outside the shelf. Rehydrate by stable ID,
            // using the same store as this toolbox, never a stale style copy.
            if let store, let pen = PenCollections(defaults: store).preset(id), pen.inkType != nil {
                choice = .pen(id)
                externalPens[id] = pen.withDrawableWidth
            } else {
                choice = pens.first.map { .pen($0.id) } ?? .eraser
            }
        case .eraser?: choice = .eraser
        case .lasso?: choice = .lasso
        default: choice = pens.first.map { .pen($0.id) } ?? .eraser
        }
        legacyChildObservations = [
            shelf.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        ]
        memory.select(choice, isEraser: choice == .eraser)
    }

    /// The pen in hand; nil while it is the eraser or the lasso.
    /// Pens taken from a collection, which live outside the shelf.
    private var externalPens: [UUID: ToolPreset] = [:]

    var pen: ToolPreset? {
        guard case .pen(let id) = choice else { return nil }
        return preset(id)
    }

    func preset(_ id: UUID) -> ToolPreset? { shelf.usable.first { $0.id == id } ?? externalPens[id] }

    /// Take up a pen from a collection without adding it to the main tray.
    func takeExternal(_ preset: ToolPreset) {
        guard preset.inkType != nil else { return }
        let preset = preset.withDrawableWidth
        let changed = externalPens[preset.id] != preset
        externalPens[preset.id] = preset
        if choice == .pen(preset.id) {
            if changed { post() }
        } else {
            take(.pen(preset.id))
        }
    }

    /// Called after actual ink is committed. Only write settings when the captured appearance changes.
    func rememberUsedPen() {
        guard let pen, lastUsedPen != pen else { return }
        lastUsedPen = pen
        save()
    }

    /// The pen a collection's + should save (C04): the last pen actually
    /// written with, or — before any stroke — the pen currently in hand
    /// (the preview), flagged so the caller can say which it took.
    var penToSave: (pen: ToolPreset, fromPreview: Bool)? {
        if let lastUsedPen { return (lastUsedPen, false) }
        if let pen { return (pen, true) }
        if let first = shelf.usable.first { return (first, true) }
        return nil
    }

    /// The tool in hand, as a canvas takes it.
    var tool: PKTool { tool(zoom: 1) }

    /// The tool in hand for a canvas showing `zoom` screen points per page
    /// point. The set width is drawn as set at every zoom (see
    /// `ToolPreset.liveWidth` for PencilKit's native live floor).
    func tool(zoom: CGFloat) -> PKTool {
        switch choice {
        case .pen: pen?.tool(zoom: zoom) ?? PKInkingTool(.pen)
        case .eraser: eraser.tool
        case .lasso: PKLassoTool()
        }
    }

    /// The tool in hand as a writing canvas takes it: a fine pen in clear
    /// ink (see `ToolPreset.canvasTool`), everything else as `tool(zoom:)`.
    func canvasTool(zoom: CGFloat) -> PKTool {
        switch choice {
        case .pen: pen?.canvasTool ?? PKInkingTool(.pen)
        case .eraser: eraser.tool
        case .lasso: PKLassoTool()
        }
    }

    /// The pen to go back to when a temporary eraser is done: set only while the eraser was taken up by the
    /// double-tap gesture, never by picking it in the tray.
    @Published private(set) var temporaryEraserReturn: ToolChoice?

    var isTemporaryEraser: Bool { temporaryEraserReturn != nil && choice == .eraser }

    /// Double-tap: take up the eraser for one rub, or, already on it temporarily, go straight back to the pen
    /// that was in hand. Returns true when the eraser is now in hand temporarily.
    @discardableResult
    func toggleTemporaryEraser() -> Bool {
        if isTemporaryEraser {
            finishTemporaryEraser()
            return false
        }
        if choice == .eraser {
            switchEraser()
            return false
        }
        temporaryEraserReturn = choice
        take(.eraser)
        return isTemporaryEraser
    }

    /// The rub is over (the Pencil lifted, or a second double-tap): back to the pen that was in hand before.
    func finishTemporaryEraser() {
        guard let back = temporaryEraserReturn else { return }
        temporaryEraserReturn = nil
        guard choice == .eraser else { return }
        take(back)
        // The previous pen may have been removed by a shelf edit or sync.
        if choice == .eraser { takePen() }
    }

    func gestureEraser() {
        if choice == .eraser && !isTemporaryEraser { switchEraser() }
        else { toggleTemporaryEraser() }
    }

    func finishEraserRub() {
        guard choice == .eraser else { return }
        if isTemporaryEraser { finishTemporaryEraser() }
        else if eraser.returnToPen { takePen() }
    }

    func take(_ new: ToolChoice) {
        if case .pen(let id) = new, !shelf.usable.contains(where: { $0.id == id }), externalPens[id] == nil { return }
        guard new != choice else {
            // Picking the eraser in the tray while it is only temporary makes it stay.
            if new == .eraser, isTemporaryEraser {
                temporaryEraserReturn = nil
                save()
            }
            return
        }
        // Any deliberate tool change ends a temporary eraser; `toggleTemporaryEraser` sets its return first.
        if new != .eraser { temporaryEraserReturn = nil }
        if case .pen(let id) = choice { lastPen = id }
        memory.select(new, isEraser: new == .eraser)
        // A shape is drawn in a pen's ink.
        if new == .eraser || new == .lasso { shape = nil }
        choice = new
        save()
        post()
    }

    func changePen(_ id: UUID, _ change: (inout ToolPreset) -> Void) {
        if shelf.usable.contains(where: { $0.id == id }) {
            shelf.change(id, change)
        } else if var value = externalPens[id] {
            change(&value)
            value = value.withDrawableWidth
            guard value.inkType != nil, value != externalPens[id] else { return }
            objectWillChange.send()
            externalPens[id] = value
            PenCollections.shared.updateSavedPen(value)
        }
        if choice == .pen(id) { post() }
    }

    /// A new pen like the one in hand, or the one last in hand, in the first of its colours the shelf doesn't have
    /// yet. It is taken up.
    @discardableResult
    func addPen() -> UUID? {
        let pens = shelf.usable
        let previous = lastPen.flatMap { id in pens.first { $0.id == id } ?? externalPens[id] }
        guard let like = pen ?? previous ?? pens.first, let ink = like.inkType else { return nil }
        let taken = Set(shelf.usable.filter { $0.ink == like.ink }.map(\.tint))
        guard let color = ToolPreset.palette(for: ink).first(where: { !taken.contains($0) }) else { return nil }
        var new = ToolPreset(ink: ink, color: color, width: like.width)
        new.opacity = like.opacity
        guard shelf.add(new) else { return nil }
        take(.pen(new.id))
        return new.id
    }

    /// Takes a pen off the shelf, unless it is the last one. If it was in hand, the pen beside it is taken up.
    func removePen(_ id: UUID) {
        let pens = shelf.usable
        guard pens.count > 1, let index = pens.firstIndex(where: { $0.id == id }) else { return }
        if choice == .pen(id) { take(.pen(pens[index == 0 ? 1 : index - 1].id)) }
        shelf.remove(id)
    }

    /// The tray's pens go back to the four it started with. A pen in hand gives way to the first of them; the eraser,
    /// the lasso and the shortcuts stay as they are.
    func resetPens() {
        let hadPen = choice != .eraser && choice != .lasso
        shelf.reset()
        temporaryEraserReturn = nil
        lastPen = nil
        memory = PencilToolMemory()
        if let first = shelf.usable.first {
            if hadPen { choice = .pen(first.id) }
            // So the Pencil's switches still come back to a pen.
            memory.select(.pen(first.id), isEraser: false)
        }
        memory.select(choice, isEraser: choice == .eraser)
        save()
        post()
    }

    func setEraser(_ candidate: Eraser) {
        let new = candidate.validated
        guard new != eraser else { return }
        eraser = new
        save()
        if choice == .eraser { post() }
    }

    /// Whether a helper is on. The zoom window is the editor's, so it is asked about.
    func isOn(_ extra: ToolExtra, zoomWindowOpen: Bool = false) -> Bool {
        switch extra {
        case .ruler: isRulerActive
        case .shapes: shape != nil
        case .typing: typesHandwriting
        case .zoomWindow: zoomWindowOpen
        case .undo, .redo, .deleteSelection, .pages, .find, .focusMode, .exportNotebook, .documentProperties, .layerShortcut: false
        case .picture, .text, .sticker, .link, .tape, .layers, .penCollections, .penColor, .video, .table, .subpage, .symbols: false
        }
    }

    /// The helpers on that change what the pen does, in the Tools card's order.
    var penHelpersOn: [ToolExtra] { ToolExtra.helpers.filter { $0.changesThePen && isOn($0) } }

    func setExtra(_ extra: ToolExtra, shown: Bool) {
        guard extras.contains(extra) != shown else { return }
        if shown { extras.insert(extra) } else { extras.remove(extra) }
        // A helper taken off the tray is put away, or it would stay on with nothing to turn it off.
        if !shown, extra == .ruler { isRulerActive = false }
        if !shown, extra == .typing { typesHandwriting = false }
        if !shown, extra == .shapes { shape = nil }
        save()
    }

    /// Applies a workspace's tool set and shortcut order in one step (A05).
    /// Unknown or duplicate entries are dropped, every known shortcut keeps a
    /// slot, and the layers entry always stays reachable. Helpers the new
    /// set hides are put away, exactly as `setExtra` does, so nothing stays
    /// on with no button to turn it off. Pens, the eraser and the tool in
    /// hand are untouched: hiding a tool never deletes page content.
    func applyWorkspace(extras newExtras: [ToolExtra], order newOrder: [ToolExtra]) {
        var seen = Set<ToolExtra>()
        var ordered = newOrder.filter { $0 != .layers && seen.insert($0).inserted }
        ordered += ToolExtra.allCases.filter { $0 != .layers && seen.insert($0).inserted }
        var shown = Set(newExtras)
        shown.insert(.layers)
        guard shown != extras || ordered != shortcutOrder else { return }
        extras = shown
        shortcutOrder = ordered
        if !shown.contains(.ruler) { isRulerActive = false }
        if !shown.contains(.typing) { typesHandwriting = false }
        if !shown.contains(.shapes) { shape = nil }
        save()
        post()
    }

    /// ZoomNotes-style slot reassignment: the chosen tool takes this
    /// button's place in the tray; the displaced tool keeps its order slot.
    func replaceShortcut(_ slot: ToolExtra, with chosen: ToolExtra) {
        guard slot != chosen,
              let slotIndex = shortcutOrder.firstIndex(of: slot),
              let chosenIndex = shortcutOrder.firstIndex(of: chosen) else { return }
        shortcutOrder.swapAt(slotIndex, chosenIndex)
        extras.remove(slot)
        extras.insert(chosen)
        save()
    }

    func reorderShortcuts(_ from: IndexSet, to target: Int) {
        let updated = OwlToolOrder.moving(shortcutOrder, from: from, to: target)
        guard updated != shortcutOrder else { return }
        shortcutOrder = updated
        save()
    }

    /// Brings the strip of shapes out with the shape last picked, taking up a pen if the eraser or the lasso was in
    /// hand, or puts it away.
    func setShapesOut(_ out: Bool) {
        guard out != (shape != nil) else { return }
        guard out else { return shape = nil }
        takePen()
        isRulerActive = false
        shape = lastShape
    }

    func pick(_ kind: ShapeKind) {
        lastShape = kind
        if shape == nil { setShapesOut(true) }
        shape = kind
    }

    /// Takes the pens another device changed, unless they were changed here since the sync read them. A pen in hand
    /// that went with them gives way to the one now in its place, or the first.
    func takePens(_ pens: SyncedPens, since: Date?) {
        let before = shelf.usable
        guard shelf.take(pens, since: since) else { return }
        let usable = shelf.usable
        if case .pen(let id) = choice, !usable.contains(where: { $0.id == id }), externalPens[id] == nil {
            let place = before.firstIndex { $0.id == id } ?? 0
            if let pen = usable.indices.contains(place) ? usable[place] : usable.first {
                choice = .pen(pen.id)
                memory.select(choice, isEraser: false)
                save()
            }
        }
        if let lastPen, !usable.contains(where: { $0.id == lastPen }), externalPens[lastPen] == nil { self.lastPen = nil }
        post()
    }

    /// The Pencil's eraser switch: to the eraser, or from it back to what was in hand before.
    func switchEraser() {
        let wasErasing = choice == .eraser
        if let tool = memory.eraserSwitch(eraser: .eraser) { take(tool) }
        if wasErasing && choice == .eraser { takePen() }
    }

    /// The Pencil's switch to the tool that was in hand before this one.
    func switchPrevious() {
        if let tool = memory.previous { take(tool) }
    }

    /// Takes up the pen last in hand, or the first on the shelf, unless a pen is in hand already.
    func takePen() {
        let pens = shelf.usable
        if pen == nil, let id = (lastPen.flatMap { externalPens[$0] } ?? pens.first { $0.id == lastPen } ?? pens.first)?.id {
            take(.pen(id))
        }
    }

    private func post() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func save() {
        // A system interruption during a one-rub gesture must not turn
        // a temporary eraser into the persistent startup tool.
        let saved = Saved(choice: temporaryEraserReturn ?? choice, eraser: eraser,
                          extras: ToolExtra.allCases.filter(extras.contains).map(\.rawValue) + unknownExtras,
                          lastUsedPen: lastUsedPen, layersMovedToHeader: true,
                          shortcutOrder: shortcutOrder.map(\.rawValue))
        guard let defaults, let data = try? JSONEncoder().encode(saved) else { return }
        defaults.set(data, forKey: SettingsKey.toolbox)
    }
}
