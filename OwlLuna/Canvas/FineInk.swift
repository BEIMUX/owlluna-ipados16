import UIKit
import UIKit.UIGestureRecognizerSubclass
import PencilKit

extension PKStroke {
    /// How much this stroke's transform enlarges its line: 1 for an ordinary
    /// stroke, the fine scale (well under 1) for one landed by a fine pen,
    /// whose path is recorded that many times larger than the page. Anything
    /// sampling the path by a distance meant in page points, or reading a
    /// point's size as a page width, must divide/multiply by this.
    var owlTransformScale: CGFloat {
        let t = transform
        let scale = abs(t.a * t.d - t.b * t.c).squareRoot()
        return scale.isFinite && scale > 0 ? scale : 1
    }
}

/// One sample of a fine pen's live line, in the canvas's drawing coordinates.
struct FineInkSample {
    var location: CGPoint
    /// Half the line's breadth here, in page points.
    var radius: CGFloat

    /// Sample the real (never predicted) ribbon by distance. PencilKit resamples
    /// touches, so its point index is not the index in the touch array.
    static func diameters(_ samples: [FineInkSample], along distance: [CGFloat]) -> [CGFloat] {
        let real = samples.filter { $0.radius.isFinite && $0.radius > 0 &&
            $0.location.x.isFinite && $0.location.y.isFinite }
        guard let first = real.first, let total = distance.last else { return [] }
        var lengths: [CGFloat] = [0]
        var length: CGFloat = 0
        for (a, b) in zip(real, real.dropFirst()) {
            length += hypot(b.location.x - a.location.x, b.location.y - a.location.y)
            lengths.append(length)
        }
        guard length.isFinite, length > 0.01, total.isFinite, total > 0.01 else {
            return Array(repeating: first.radius * 2, count: distance.count)
        }
        var index = 1
        return distance.map { mark in
            let target = length * mark / total
            while index + 1 < real.count && lengths[index] < target { index += 1 }
            let low = lengths[index - 1]
            let fraction = min(1, max(0, (target - low) / max(0.0001, lengths[index] - low)))
            let start = real[index - 1].radius
            return 2 * (start + (real[index].radius - start) * fraction)
        }
    }
}

/// The live line of a pen set finer than PencilKit's native floor.
///
/// PencilKit records such a stroke in clear ink at its floor (see
/// `ToolPreset.canvasTool`); this layer is what the user actually sees while
/// writing: a filled ribbon through the touch samples (coalesced, with the
/// predicted tail replaced as real samples arrive), as broad as the pen is
/// set, swelling and thinning with pressure, tilt and direction the way the
/// ink does at ordinary widths. On landing the ribbon stays up as a preview
/// until the canvas is given the landed stroke, so the line never blinks
/// between the Pencil lifting and PencilKit drawing the stroke as stored.
/// The landed stroke itself is PencilKit's own, similarity-transformed
/// (`ToolPreset.fineLanded`), so texture, opacity build-up and pressure are
/// the native ones at the set width; only this live picture is an
/// approximation of them, and at these widths the grain it omits is below a
/// screen pixel until the page is magnified, by when the landed stroke is up.
enum FineInk {
    /// How strongly the live ribbon lays its colour, as a share of the pen's
    /// opacity: the plateau each ink reaches at ordinary widths. The marker
    /// and watercolour never lay full strength; the pencil builds up.
    static func alphaShare(of ink: PKInkingTool.InkType) -> CGFloat {
        switch OwlInkKind(ink) {
        case .pen, .monoline, .fountainPen: 1
        case .pencil: 0.72
        case .marker: 0.62
        case .crayon: 0.78
        case .watercolor: 0.5
        default: 0.9
        }
    }

    /// Half the breadth of the live line at a touch, in page points: the set
    /// width, varied as the ink varies. A finger (no force) writes at the
    /// set width. The fineliner and marker keep one breadth, as they do at
    /// any width; the rest swell with force, the fountain pen and reed with
    /// the direction of travel across their nib, and the pencil and crayon
    /// broaden as the Pencil is laid over.
    static func radius(of pen: ToolPreset, touch: UITouch, direction: CGFloat?,
                       speed: CGFloat = 0) -> CGFloat {
        guard let ink = pen.inkType else { return 0 }
        let base = ToolPreset.drawingWidth(pen.width, for: ink) / 2
        // C01: a self-drawn pen kind shapes its live line by the same
        // breadthFactor the landed stroke uses, so lift-off changes nothing.
        if let kind = pen.penKind {
            let factor = kind.breadthFactor(
                force: touch.type == .pencil ? touch.force : 0,
                direction: direction,
                azimuth: touch.azimuthAngle(in: nil),
                altitude: touch.altitudeAngle, speed: speed)
            return base * factor
        }
        let kind = OwlInkKind(ink)
        guard kind != .monoline, kind != .marker else { return base }
        var factor: CGFloat = 1
        if touch.type == .pencil {
            // Force 1 is an ordinary writing touch; PencilKit's swell is
            // gentler than the force itself and never quite vanishes.
            let force = min(max(touch.force, 0), 2.5)
            factor = 0.38 + 0.62 * pow(force, 0.7)
            if kind == .fountainPen || kind == .other, let direction {
                factor *= 0.32 + 0.68 * abs(sin(direction - touch.azimuthAngle(in: nil)))
            }
            if kind == .pencil || kind == .crayon {
                factor *= 1 + max(0, 0.65 - touch.altitudeAngle) * 0.9
            }
        }
        return base * min(max(factor, 0.15), 2.2)
    }

    /// The ribbon through `samples` as a filled path in layer points
    /// (`zoom` layer points to a page point). Ends are round; a finished
    /// line retains its live radii. One sample is a dot of its radius.
    static func path(through samples: [FineInkSample], zoom: CGFloat, finished: Bool) -> CGPath? {
        var points: [FineInkSample] = []
        for sample in samples where sample.location.x.isFinite && sample.location.y.isFinite {
            if let last = points.last, hypot(sample.location.x - last.location.x, sample.location.y - last.location.y) < 0.01 {
                points[points.count - 1].radius = sample.radius
            } else {
                points.append(sample)
            }
        }
        guard let first = points.first, zoom > 0 else { return nil }
        let path = CGMutablePath()
        if points.count == 1 {
            let r = max(first.radius, 0.001) * zoom
            path.addEllipse(in: CGRect(x: first.location.x * zoom - r, y: first.location.y * zoom - r, width: 2 * r, height: 2 * r))
            return path
        }
        // Do not invent a new taper on lift. Pressure is already part of each sample.
        _ = finished
        var left: [CGPoint] = [], right: [CGPoint] = []
        for index in points.indices {
            let before = points[max(index - 1, 0)].location, after = points[min(index + 1, points.count - 1)].location
            var dx = after.x - before.x, dy = after.y - before.y
            let length = hypot(dx, dy)
            if length > 0 { dx /= length; dy /= length } else { dx = 1; dy = 0 }
            let r = max(points[index].radius, 0.001)
            let at = points[index].location
            left.append(CGPoint(x: (at.x - dy * r) * zoom, y: (at.y + dx * r) * zoom))
            right.append(CGPoint(x: (at.x + dy * r) * zoom, y: (at.y - dx * r) * zoom))
        }
        func cap(from a: CGPoint, to b: CGPoint, centre: CGPoint, outward: CGPoint) {
            // A semicircle of six steps from one side of the line to the other.
            let start = atan2(a.y - centre.y, a.x - centre.x)
            let turn = atan2(outward.y, outward.x)
            var sweep = turn - start
            while sweep > .pi { sweep -= 2 * .pi }
            while sweep < -.pi { sweep += 2 * .pi }
            let r = hypot(a.x - centre.x, a.y - centre.y)
            for step in 1...6 {
                let angle = start + 2 * sweep * CGFloat(step) / 6
                path.addLine(to: CGPoint(x: centre.x + r * cos(angle), y: centre.y + r * sin(angle)))
            }
            _ = b
        }
        path.move(to: left[0])
        for point in left.dropFirst() { path.addLine(to: point) }
        let endCentre = CGPoint(x: points[points.count - 1].location.x * zoom, y: points[points.count - 1].location.y * zoom)
        let endWay = CGPoint(x: points[points.count - 1].location.x - points[points.count - 2].location.x,
                             y: points[points.count - 1].location.y - points[points.count - 2].location.y)
        cap(from: left[left.count - 1], to: right[right.count - 1], centre: endCentre, outward: endWay)
        for point in right.reversed() { path.addLine(to: point) }
        let startCentre = CGPoint(x: first.location.x * zoom, y: first.location.y * zoom)
        let startWay = CGPoint(x: first.location.x - points[1].location.x, y: first.location.y - points[1].location.y)
        cap(from: right[0], to: left[0], centre: startCentre, outward: startWay)
        path.closeSubpath()
        return path
    }
}

/// A fine line being written: its touch, pen, canvas, ribbon and samples.
struct FineActive {
    var touch: ObjectIdentifier
    var pen: ToolPreset
    weak var canvas: PageCanvasView?
    var layer: CAShapeLayer
    var samples: [FineInkSample]
    var predicted: [FineInkSample]
    /// Last real sample's time/place, for the pen kind's speed term.
    var lastTime: TimeInterval?
    var lastLocation: CGPoint?
}

/// A landed fine line's ribbon, kept up until the canvas is given the stroke.
struct FinePreview {
    weak var canvas: PageCanvasView?
    var layer: CAShapeLayer
    var samples: [FineInkSample]
}

/// Watches the touches on a canvas without ever recognising, telling the
/// canvas of each touch and the event it came in, so a fine pen's live line
/// can follow the coalesced and predicted samples. PencilKit's own drawing
/// recogniser still receives every touch untouched.
final class FineInkTrail: UIGestureRecognizer {
    var onTouch: ((UITouch, UITouch.Phase, UIEvent) -> Void)?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { onTouch?(touch, .began, event) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { onTouch?(touch, .moved, event) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { onTouch?(touch, .ended, event) }
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { onTouch?(touch, .cancelled, event) }
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

extension PageCanvasView {
    /// The fine pen in hand on this page, if the pen in hand is fine. Set on
    /// the page's canvas; the highlighter's canvas underneath reads its owner's.
    func setFinePen(_ pen: ToolPreset?) {
        finePen = pen?.isFine == true ? pen : nil
    }

    /// A touch on one of the page's canvases. Only the touch PencilKit is
    /// drawing with gets a live line: the Pencil always, a finger only where
    /// fingers draw and it is fingertip-sized, never a resting palm, and
    /// never a second touch while one is writing.
    func fineTouch(_ touch: UITouch, phase: UITouch.Phase, event: UIEvent, on canvas: PageCanvasView) {
        switch phase {
        case .began:
            // A second touch while writing (a resting palm, a fingertip) is
            // simply not the writing touch; if a pinch takes the stroke
            // away, PencilKit cancels the writing touch and the line with it.
            guard fineActive == nil, let pen = finePen, canvas.drawingGestureRecognizer.isEnabled,
                  touch.type == .pencil || (drawingPolicy == .anyInput && touch.majorRadius < 22) else { return }
            let layer = CAShapeLayer()
            layer.fillRule = .nonZero
            layer.zPosition = 90
            var color = pen.uiColor
            if overrideUserInterfaceStyle == .dark {
                color = PKInkingTool.convertColor(color, from: .light, to: .dark)
            }
            if let kind = pen.penKind {
                color = color.withAlphaComponent(color.cgColor.alpha * kind.alphaShare)
            } else if let ink = pen.inkType {
                color = color.withAlphaComponent(color.cgColor.alpha * FineInk.alphaShare(of: ink))
            }
            layer.fillColor = color.cgColor
            layer.strokeColor = nil
            canvas.layer.addSublayer(layer)
            fineActive = FineActive(touch: ObjectIdentifier(touch), pen: pen, canvas: canvas, layer: layer, samples: [], predicted: [])
            appendFineSamples(of: touch, event: event, predicted: false)
            drawFineLine(finished: false)
        case .moved:
            guard fineActive?.touch == ObjectIdentifier(touch) else { return }
            appendFineSamples(of: touch, event: event, predicted: false)
            fineActive?.predicted = []
            if let predicted = event.predictedTouches(for: touch) {
                for part in predicted { appendFineSamples(of: part, event: event, predicted: true) }
            }
            drawFineLine(finished: false)
        case .ended:
            guard fineActive?.touch == ObjectIdentifier(touch) else { return }
            appendFineSamples(of: touch, event: event, predicted: false)
            guard let active = fineActive else { return }
            fineActive?.predicted = []
            drawFineLine(finished: true)
            fineActive = nil
            // The ribbon stays as the landed stroke's preview until the
            // canvas is given that stroke (see `keepFinePreview`).
            if finePendingDates.isEmpty {
                fineUnboundPreviews.append(FinePreview(canvas: active.canvas, layer: active.layer, samples: active.samples))
            } else {
                finePreviews[finePendingDates.removeFirst()] = FinePreview(canvas: active.canvas, layer: active.layer, samples: active.samples)
            }
        case .cancelled:
            if fineActive?.touch == ObjectIdentifier(touch) { cancelFineLine() }
        default:
            break
        }
    }

    private func appendFineSamples(of touch: UITouch, event: UIEvent, predicted: Bool) {
        guard var active = fineActive, let canvas = active.canvas, canvas.zoomScale > 0 else { return }
        let parts = predicted ? [touch] : (event.coalescedTouches(for: touch) ?? [touch])
        for part in parts {
            // A touch's place in the canvas's bounds is its drawing place
            // times the zoom; the samples are kept in drawing points so the
            // ribbon can be redrawn at another zoom.
            let at = part.location(in: canvas)
            let location = CGPoint(x: at.x / canvas.zoomScale, y: at.y / canvas.zoomScale)
            let last = (predicted ? active.predicted.last : active.samples.last) ?? active.samples.last
            var direction: CGFloat?
            if let last, hypot(location.x - last.location.x, location.y - last.location.y) > 0.01 {
                direction = atan2(location.y - last.location.y, location.x - last.location.x)
            }
            var speed: CGFloat = 0
            if !predicted, let lastTime = active.lastTime, let lastLocation = active.lastLocation,
               part.timestamp > lastTime {
                speed = hypot(location.x - lastLocation.x, location.y - lastLocation.y)
                    / CGFloat(part.timestamp - lastTime)
            }
            if part.phase == .ended, part.force == 0, let last = active.samples.last {
                active.samples.append(FineInkSample(location: location, radius: last.radius))
                continue
            }
            let sample = FineInkSample(location: location,
                                       radius: FineInk.radius(of: active.pen, touch: part,
                                                              direction: direction, speed: speed))
            if predicted { active.predicted.append(sample) } else {
                active.samples.append(sample)
                active.lastTime = part.timestamp
                active.lastLocation = location
            }
        }
        fineActive = active
    }

    private func drawFineLine(finished: Bool) {
        guard let active = fineActive, let canvas = active.canvas else { return }
        let samples = active.samples + active.predicted
        CATransaction.withoutActions {
            active.layer.path = FineInk.path(through: samples, zoom: canvas.zoomScale, finished: finished)
        }
    }

    private func cancelFineLine() {
        fineActive?.layer.removeFromSuperlayer()
        fineActive = nil
    }

    /// Binds the oldest unbound preview ribbon to the stroke that just
    /// landed, or remembers the landing for the ribbon still being written
    /// if PencilKit reported the stroke before the touch ended here.
    func keepFinePreview(for date: Date) {
        if fineUnboundPreviews.isEmpty {
            finePendingDates.append(date)
        } else {
            finePreviews[date] = fineUnboundPreviews.removeFirst()
        }
    }

    /// The previews for strokes the canvas has now been given as landed ink.
    func dropFinePreviews(for dates: some Collection<Date>) {
        for date in dates {
            finePreviews.removeValue(forKey: date)?.layer.removeFromSuperlayer()
        }
        finePendingDates.removeAll { dates.contains($0) }
    }

    /// Every preview ribbon goes: the canvas is being given the page's ink
    /// afresh, landed strokes included, or the page is being taken away.
    func clearFinePreviews() {
        cancelFineLine()
        for preview in finePreviews.values { preview.layer.removeFromSuperlayer() }
        for preview in fineUnboundPreviews { preview.layer.removeFromSuperlayer() }
        finePreviews = [:]
        fineUnboundPreviews = []
        finePendingDates = []
    }

    /// Previews that never landed (a scribble erased, a loop selected):
    /// their ink is not on the page, so neither are they.
    func clearUnboundFinePreviews() {
        for preview in fineUnboundPreviews { preview.layer.removeFromSuperlayer() }
        fineUnboundPreviews = []
        finePendingDates = []
    }

    /// The page was placed at another zoom: the ribbons are redrawn at it.
    func rebuildFineOverlays() {
        if let active = fineActive, let canvas = active.canvas {
            CATransaction.withoutActions {
                active.layer.path = FineInk.path(through: active.samples + active.predicted, zoom: canvas.zoomScale, finished: false)
            }
        }
        for preview in Array(finePreviews.values) + fineUnboundPreviews {
            guard let canvas = preview.canvas else { continue }
            CATransaction.withoutActions {
                preview.layer.path = FineInk.path(through: preview.samples, zoom: canvas.zoomScale, finished: true)
            }
        }
    }
}
