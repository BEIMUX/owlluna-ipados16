import UIKit

/// Laid over the pages while PDF text is being selected: it takes the touches, and washes what is selected.
/// Rectangles are in stack points, like the ink lasso's.
final class TextSelectOverlay: UIView {
    var scale: CGFloat = 1 {
        didSet { if scale != oldValue { redraw() } }
    }

    private let wash = CAShapeLayer()
    private let handles = CAShapeLayer()
    private var rects: [CGRect] = []
    /// Dragging a selection end handle (spec G02 长按词后拖两端）: true is
    /// the start handle; the point is in stack points.
    var onHandleDrag: ((Bool, CGPoint) -> Void)?
    private var draggingStart: Bool?
    /// Where the touch that is now dragging came down: a pan only begins some way on from there.
    private(set) var touchDown: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = false
        wash.lineWidth = 1
        layer.addSublayer(wash)
        handles.lineWidth = 2
        layer.addSublayer(handles)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePanned(_:)))
        pan.delegate = self
        addGestureRecognizer(pan)
        colour()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        colour()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        touchDown = touches.first?.location(in: self)
    }

    private func colour() {
        wash.fillColor = tintColor.withAlphaComponent(0.26).cgColor
        wash.strokeColor = tintColor.withAlphaComponent(0.7).cgColor
        handles.fillColor = tintColor.cgColor
        handles.strokeColor = tintColor.cgColor
    }

    /// The two end handles in view points: start of the first line, end of
    /// the last.
    private var handlePoints: (start: CGPoint, end: CGPoint)? {
        guard let first = rects.first, let last = rects.last else { return nil }
        return (CGPoint(x: first.minX * scale, y: first.minY * scale),
                CGPoint(x: last.maxX * scale, y: last.maxY * scale))
    }

    @objc private func handlePanned(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            guard let points = handlePoints else { return }
            draggingStart = hypot(point.x - points.start.x, point.y - points.start.y)
                <= hypot(point.x - points.end.x, point.y - points.end.y)
        case .changed, .ended:
            if let draggingStart {
                onHandleDrag?(draggingStart, CGPoint(x: point.x / max(scale, 0.001),
                                                     y: point.y / max(scale, 0.001)))
            }
            if gesture.state == .ended { draggingStart = nil }
        default:
            draggingStart = nil
        }
    }

    func show(_ rects: [CGRect]) {
        self.rects = rects
        redraw()
    }

    private func redraw() {
        let path = CGMutablePath()
        for rect in rects {
            let box = rect.scaled(by: scale).insetBy(dx: -1, dy: 0)
            let corner = min(2, box.width / 2, box.height / 2)
            path.addRoundedRect(in: box, cornerWidth: corner, cornerHeight: corner)
        }
        CATransaction.withoutActions {
            wash.path = rects.isEmpty ? nil : path
            if let points = handlePoints {
                let dots = CGMutablePath()
                for point in [points.start, points.end] {
                    dots.addEllipse(in: CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14))
                    dots.move(to: point)
                    dots.addLine(to: CGPoint(x: point.x, y: point.y + (point == points.start ? 18 : -18)))
                }
                handles.path = dots
            } else {
                handles.path = nil
            }
        }
    }
}


extension TextSelectOverlay: UIGestureRecognizerDelegate {
    /// Only take the pan when it starts on a handle; other drags belong to
    /// the page's own text-selection gesture.
    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let points = handlePoints else { return false }
        let point = gesture.location(in: self)
        return min(hypot(point.x - points.start.x, point.y - points.start.y),
                   hypot(point.x - points.end.x, point.y - points.end.y)) <= 28
    }
    func gestureRecognizer(_ gesture: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { false }
}
