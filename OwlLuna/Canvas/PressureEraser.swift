import UIKit
import PencilKit

/// Clips only the portion of a stroke swept by the pencil. The document edit
/// is applied once on touch-up; cancellation never commits partially erased ink.
enum PressureEraser {
    struct Contact {
        var point: CGPoint
        var radius: CGFloat

        var bounds: CGRect { CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2) }
    }

    /// Approximate the visible nib in page points, including its old clipping
    /// mask. PencilKit remains responsible for the actual ink appearance.
    static func strokeContour(_ stroke: PKStroke) -> CGPath {
        let p = stroke.path
        // Sampled in the path's own coordinates, which a fine pen records
        // larger than the page: the spacing asked for is in page points.
        let sampleDistance = max(2, max(stroke.renderBounds.width, stroke.renderBounds.height) / 400) / stroke.owlTransformScale
        var samples = Array(p.interpolatedPoints(by: .distance(sampleDistance)).prefix(1700))
        if let last = p.last, samples.last?.location != last.location { samples.append(last) }
        if samples.isEmpty { samples = Array(p.prefix(1700)) }
        let hull = contour(samples.map {
            let diameter = max(0.4, min($0.size.width, $0.size.height))
            return Contact(point: $0.location, radius: diameter / 2)
        })
        let visible: CGPath
        if let mask = stroke.mask {
            visible = hull.intersection(mask.cgPath.normalized(using: mask.usesEvenOddFillRule ? .evenOdd : .winding))
        } else { visible = hull }
        var transform = stroke.transform
        let placed = visible.copy(using: &transform) ?? visible
        return placed.intersection(CGPath(rect: stroke.renderBounds, transform: nil))
    }

    /// A round variable-width sweep. All discs and connecting trapezoids have
    /// the same winding, so overlapping turns add coverage rather than holes.
    static let chunkCount = 28

    static func contour(_ samples: [Contact]) -> CGPath {
        let path = CGMutablePath()
        var previous: Contact?
        for sample in samples {
            guard sample.radius.isFinite, sample.radius > 0,
                  sample.point.x.isFinite, sample.point.y.isFinite else { continue }
            let ring: [CGPoint] = (0..<12).map { i in
                let angle = CGFloat(i) * .pi / 6
                return CGPoint(x: sample.point.x + cos(angle) * sample.radius, y: sample.point.y + sin(angle) * sample.radius)
            }
            path.addLines(between: ring)
            path.closeSubpath()
            if let prior = previous {
                let dx = sample.point.x - prior.point.x, dy = sample.point.y - prior.point.y
                let length = hypot(dx, dy)
                if length > 0.001 {
                    let nx = -dy / length, ny = dx / length
                    func edge(_ contact: Contact, _ side: CGFloat) -> CGPoint {
                        CGPoint(x: contact.point.x + side * nx * contact.radius, y: contact.point.y + side * ny * contact.radius)
                    }
                    path.addLines(between: [edge(prior, 1), edge(prior, -1), edge(sample, -1), edge(sample, 1)])
                    path.closeSubpath()
                }
            }
            previous = sample
        }
        return path.normalized(using: .winding)
    }

    /// `eligibleStroke` is the 仅当前层 gate (C06): when the eraser is
    /// set to the current layer only, the caller (which knows the page
    /// and notebook) passes a test that admits just that layer's strokes;
    /// nil admits everything the other rules admit. The whole-stroke
    /// PencilKit eraser has no such gate and is unaffected.
    static func erasing(_ contacts: [Contact], from drawing: PKDrawing, highlightsOnly: Bool,
                        wholeStrokes: Bool = false, eligibleStroke: ((PKStroke) -> Bool)? = nil) -> PKDrawing? {
        guard !contacts.isEmpty, !drawing.strokes.isEmpty else { return nil }
        let sweepBounds = contacts.reduce(CGRect.null) { $0.union($1.bounds) }
        let strokes = drawing.strokes
        let hasCandidate = strokes.contains { $0.renderBounds.intersects(sweepBounds)
            && (!highlightsOnly || $0.ink.inkType == .marker) && (eligibleStroke?($0) ?? true) }
        guard hasCandidate else { return nil }
        // A long path is broken into bounded local chunks. An individual
        // stroke only clips with nearby chunks rather than the entire gesture.
        let chunks = stride(from: 0, to: contacts.count, by: chunkCount).map { offset in
            let slice = Array(contacts[max(0, offset - 1)..<min(offset + chunkCount, contacts.count)])
            return (box: slice.reduce(CGRect.null) { $0.union($1.bounds) }, path: contour(slice))
        }
        var changed = false
        let remaining = strokes.compactMap { stroke -> PKStroke? in
            let box = stroke.renderBounds
            guard box.intersects(sweepBounds), !highlightsOnly || stroke.ink.inkType == .marker,
                  eligibleStroke?(stroke) ?? true else { return stroke }
            let candidate = CGMutablePath()
            for chunk in chunks where box.intersects(chunk.box) { candidate.addPath(chunk.path) }
            guard !candidate.isEmpty else { return stroke }
            // The swept nib or its mask decides the visual hit. This avoids
            // touching unrelated ink merely because its bounding box overlaps.
            let sweep = candidate.normalized(using: .winding)
            guard strokeContour(stroke).normalized(using: .winding).intersects(sweep) else { return stroke }

            if wholeStrokes { changed = true; return nil }
            let transform = stroke.transform
            let determinant = transform.a * transform.d - transform.b * transform.c
            guard determinant.isFinite, abs(determinant) > 1e-9 else { return stroke }
            var back = transform.inverted()
            let originalMask: CGPath
            if let old = stroke.mask {
                originalMask = old.cgPath.normalized(using: old.usesEvenOddFillRule ? .evenOdd : .winding)
            } else {
                originalMask = CGPath(rect: box.insetBy(dx: -0.5, dy: -0.5).applying(back), transform: nil)
            }
            guard let erase = sweep.copy(using: &back)?.normalized(using: .winding), originalMask.intersects(erase) else { return stroke }
            let left = originalMask.subtracting(erase)
            changed = true
            // Keep the source path, ink, transform, seed and all still-visible areas.
            guard !left.isEmpty else { return nil }
            var clipped = PKStroke(ink: stroke.ink, path: stroke.path, transform: transform,
                                   mask: UIBezierPath(cgPath: left), randomSeed: stroke.randomSeed)
            #if OWL_SDK27
            if #available(iOS 27.0, *) {
                clipped.renderGroupID = stroke.renderGroupID
                clipped.renderState = stroke.renderState
            }
            #endif
            return clipped
        }
        return changed ? PKDrawing(strokes: remaining) : nil
    }
}

/// The gesture masks only its ink lanes. Repaint local mask tiles with
/// Core Graphics instead of submitting a full PKDrawing on every move or
/// relying on a Core Animation compositing filter unavailable in iPadOS.
final class OwlPressurePreview {
    private static let side = 128

    private final class Tile {
        let layer = CALayer()
        private var bitmap: CGContext?

        init(_ frame: CGRect) {
            layer.frame = frame
            layer.backgroundColor = UIColor.black.cgColor
        }

        func clear(_ sweep: CGPath) {
            let frame = layer.frame
            if bitmap == nil {
                guard let context = CGContext(data: nil, width: Int(frame.width), height: Int(frame.height),
                                              bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                context.translateBy(x: -frame.minX, y: frame.maxY)
                context.scaleBy(x: 1, y: -1)
                context.setFillColor(UIColor.black.cgColor)
                context.fill(frame)
                context.setBlendMode(.clear)
                bitmap = context
            }
            guard let bitmap else { return }
            bitmap.addPath(sweep)
            bitmap.fillPath()
            if let image = bitmap.makeImage() {
                layer.backgroundColor = nil
                layer.contents = image
            }
        }
    }

    private let mask = CALayer()
    private weak var target: UIView?
    private var tiles: [Tile] = []
    private var columns = 0
    private var rows = 0
    private var sized: CGRect = .null
    private var scale: CGFloat = 0
    private var filled = 0
    // One compact swept path per touch event, replayed only when the viewport moves.
    private var history: [CGPath] = []

    init(_ target: UIView) { self.target = target }

    func show(_ contacts: [PressureEraser.Contact], scale: CGFloat) {
        guard let target, filled < contacts.count else { return }
        let slice = contacts[max(0, filled - 1)..<contacts.count]
        filled = contacts.count
        let sweep = PressureEraser.contour(Array(slice))
        CATransaction.withoutActions {
            updateGeometry(scale)
            history.append(sweep)
            apply(sweep)
            if target.layer.mask !== mask { target.layer.mask = mask }
        }
    }

    func updateGeometry(_ scale: CGFloat) {
        guard let target, scale != self.scale || sized != target.bounds else { return }
        sized = target.bounds
        self.scale = scale
        let side = CGFloat(Self.side)
        columns = Int(ceil(sized.width / side))
        rows = Int(ceil(sized.height / side))
        CATransaction.withoutActions {
            mask.frame = sized
            mask.sublayers = nil
            tiles = (0..<rows).flatMap { row in
                (0..<columns).map { column in
                    let tile = Tile(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side))
                    mask.addSublayer(tile.layer)
                    return tile
                }
            }
            for sweep in history { apply(sweep) }
        }
    }

    private func apply(_ sweep: CGPath) {
        guard columns > 0, rows > 0 else { return }
        var transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: -sized.minX, ty: -sized.minY)
        guard let path = sweep.copy(using: &transform) else { return }
        let extent = path.boundingBoxOfPath.intersection(CGRect(origin: .zero, size: sized.size))
        guard !extent.isNull, !extent.isEmpty else { return }
        let side = CGFloat(Self.side)
        let firstColumn = max(0, Int(floor(extent.minX / side))), lastColumn = min(columns - 1, Int(floor(extent.maxX / side)))
        let firstRow = max(0, Int(floor(extent.minY / side))), lastRow = min(rows - 1, Int(floor(extent.maxY / side)))
        guard firstColumn <= lastColumn, firstRow <= lastRow else { return }
        for row in firstRow...lastRow {
            for column in firstColumn...lastColumn { tiles[row * columns + column].clear(path) }
        }
    }

    func clear() {
        if let target, target.layer.mask === mask { target.layer.mask = nil }
    }
}

/// Owns only pressure-capable pencil touches while the bitmap eraser is in
/// hand. Finger input and the whole-stroke eraser stay with PencilKit.
final class OwlPressureEraserTouch: UIGestureRecognizer {
    var currentWidth: (() -> CGFloat?)?
    var onBegin: (() -> Void)?
    var onPreview: ((_ point: CGPoint, _ width: CGFloat) -> Void)?
    var onSweep: (([PressureEraser.Contact]) -> Void)?
    var onFinished: (([PressureEraser.Contact]) -> Void)?
    var onReset: (() -> Void)?
    private var contacts: [PressureEraser.Contact] = []
    private var followed: UITouch?
    private var pageID: UUID?
    private var usingSpeed = false
    private var minimum = 0.1
    private var gamma = 1.0
    private var width: CGFloat = 0
    private var lastSample: (point: CGPoint, time: TimeInterval)?

    init() {
        super.init(target: nil, action: nil)
        // Pencil always; a finger only joins in speed mode (checked at
        // touch-down), where it sizes the eraser by sweep speed (C06).
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue),
                             NSNumber(value: UITouch.TouchType.direct.rawValue)]
        cancelsTouchesInView = true
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard followed == nil else { return }
        let eraser = Toolbox.shared.eraser
        guard let touch = touches.first, let base = currentWidth?(), base.isFinite, base > 0,
              let canvas = view as? PageCanvasView, let id = canvas.owner.pageID else {
            state = .failed
            return
        }
        let input = OwlPressureProfile.input(pencil: touch.type == .pencil,
            fingersDraw: canvas.drawingPolicy == .anyInput, speedMode: eraser.speedMode,
            force: touch.force, limit: touch.maximumPossibleForce,
            estimating: touch.estimatedPropertiesExpectingUpdates.contains(.force))
        let custom = eraser.needsSweep && (touch.type == .pencil || canvas.drawingPolicy == .anyInput)
        guard input != .native || custom else { state = .failed; return }
        let dynamic = eraser.usesPressure && eraser.kind == .part && input != .native
        usingSpeed = dynamic && input == .speed
        minimum = dynamic ? eraser.minimumWidth : Double(base)
        gamma = eraser.gamma
        lastSample = nil
        width = base
        pageID = id
        followed = touch
        state = .began
        onBegin?()
        capture(touch)
        onSweep?(contacts)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let followed, touches.contains(followed) else { return }
        let count = contacts.count
        for sample in event.coalescedTouches(for: followed) ?? [followed] { capture(sample) }
        if count != contacts.count { onSweep?(contacts) }
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let followed, touches.contains(followed) else { return }
        guard let pageID, pageID == (view as? PageCanvasView)?.owner.pageID else { return state = .cancelled }
        // The lift may report zero force; reuse the prior radius then.
        capture(followed, atLift: true)
        let sweep = contacts
        onSweep?(sweep)
        // Committing a temporary eraser can synchronously disable this
        // recognizer. Complete its state transition before changing tools.
        state = .ended
        onFinished?(sweep)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }

    override func reset() {
        super.reset()
        contacts.removeAll(keepingCapacity: true)
        followed = nil
        pageID = nil
        lastSample = nil
        onReset?()
    }

    private func capture(_ touch: UITouch, atLift: Bool = false) {
        guard let canvas = view as? PageCanvasView else { return }
        let shown = touch.preciseLocation(in: canvas)
        let scale = max(canvas.pageZoom, 0.01)
        let applied: CGFloat
        if usingSpeed {
            // Speed mode (C06): page points a second between samples.
            let point = CGPoint(x: shown.x / scale, y: shown.y / scale)
            var speed: CGFloat = 0
            if let lastSample {
                let dt = touch.timestamp - lastSample.time
                if dt > 0.001 {
                    speed = hypot(point.x - lastSample.point.x, point.y - lastSample.point.y) / CGFloat(dt)
                }
            }
            lastSample = (point, touch.timestamp)
            applied = OwlPressureProfile.width(base: width, speed: speed, minimumWidth: minimum, gamma: gamma)
        } else {
            applied = OwlPressureProfile.width(base: width, force: touch.force, limit: touch.maximumPossibleForce, minimumWidth: minimum, gamma: gamma)
        }
        let last = contacts.last
        let radius = atLift && touch.force <= 0 ? last?.radius ?? applied / 2 : applied / 2
        let contact = PressureEraser.Contact(point: CGPoint(x: shown.x / scale, y: shown.y / scale), radius: radius)
        guard contact.point.x.isFinite, contact.point.y.isFinite else { return }
        onPreview?(shown, radius * 2 * scale)
        if let last {
            let gap = hypot(last.point.x - contact.point.x, last.point.y - contact.point.y)
            let spacing = min(0.24, max(0.016, 0.14 * radius))
            if gap < spacing, abs(last.radius - radius) < max(0.008, min(0.12, 0.035 * radius)) { return }
        }
        contacts.append(contact)
    }
}
