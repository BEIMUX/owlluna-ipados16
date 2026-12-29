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

/// 只观察落笔，以便书写放大窗续行。笔迹完全交给 PencilKit。
final class OwlWritingContact: UIGestureRecognizer {
    var onBegin: ((UITouch, UIEvent) -> Void)?
    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { onBegin?(touch, event) }
        state = .failed
    }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}
