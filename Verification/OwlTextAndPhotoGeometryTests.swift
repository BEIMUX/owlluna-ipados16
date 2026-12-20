import CoreGraphics
import Foundation

enum PageItem {
    static let minimumSide: CGFloat = 24
}

@main
enum OwlTextAndPhotoGeometryTests {
    static func main() {
        let page = CGSize(width: 800, height: 1000)
        let box = CGSize(width: 240, height: 30)
        precondition(TextPlacement.anchor(at: CGPoint(x: 128, y: 220), box: box, page: page) == CGPoint(x: 128, y: 220))
        precondition(TextPlacement.anchor(at: CGPoint(x: 785, y: 999), box: box, page: page) == CGPoint(x: 560, y: 970))
        precondition(TextPlacement.anchor(at: CGPoint(x: -1, y: -1), box: box, page: page) == .zero)
        let workspace = CGRect(x: -550, y: -460, width: 1900, height: 1920)
        precondition(TextPlacement.anchor(at: CGPoint(x: -284, y: -100), box: box, in: workspace) == CGPoint(x: -284, y: -100))
        precondition(TextPlacement.anchor(at: CGPoint(x: 2000, y: 1600), box: box, in: workspace) == CGPoint(x: 1110, y: 1430))
        let viewport = CGRect(x: 0, y: 0, width: 640, height: 420)
        let controls = CGSize(width: 420, height: 48)
        let inline = TextPlacement.toolbarOrigin(box: CGRect(x: 280, y: 160, width: 200, height: 30),
                                                 bar: controls, viewport: viewport)
        precondition(inline == CGPoint(x: 170, y: 104))
        precondition(TextPlacement.toolbarOrigin(box: CGRect(x: 610, y: 5, width: 30, height: 30),
                                                  bar: controls, viewport: viewport) == CGPoint(x: 212, y: 8))
        precondition(TextPlacement.toolbarOrigin(box: CGRect(x: 0, y: 600, width: 30, height: 30),
                                                  bar: controls, viewport: viewport) == CGPoint(x: 8, y: 364))
        let walk = TextPlacement.toolbarTravel(bar: controls, viewport: viewport)
        let pen = CGRect(x: 0, y: 94, width: 640, height: 58)
        let clear = TextPlacement.avoiding([pen], near: inline, bar: controls, walk: walk)
        precondition(walk.contains(clear) && !CGRect(origin: clear, size: controls).intersects(pen))
        let dock = TextPlacement.landed(origin: CGPoint(x: 110, y: 180), finger: CGPoint(x: 10, y: 170),
                                        walk: walk, viewport: viewport)
        let left = TextPlacement.resting(dock, walk: walk)
        precondition(left.x == 8 && abs(left.y - 180) < 0.001)
        let bottom = TextPlacement.landed(origin: CGPoint(x: 110, y: 290), finger: CGPoint(x: 320, y: 417),
                                          walk: walk, viewport: viewport)
        let keyboard = CGRect(origin: viewport.origin, size: CGSize(width: viewport.width, height: 280))
        let reduced = TextPlacement.toolbarTravel(bar: controls, viewport: keyboard)
        precondition(TextPlacement.resting(bottom, walk: reduced).y + controls.height == keyboard.maxY - 8)
        precondition(TextPlacement.ResizeHandle.allCases.count == 8)
        let startingSize = CGSize(width: 200, height: 60)
        let maximum = CGSize(width: 440, height: 260)
        let angles: [CGFloat] = [0, CGFloat.pi / 5, -CGFloat.pi / 2]
        for angle in angles {
            func rotate(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x * cos(angle) - y * sin(angle), y: x * sin(angle) + y * cos(angle))
            }
            for handle in TextPlacement.ResizeHandle.allCases {
                let axis = handle.direction
                let drag = rotate(axis.x * 35, axis.y * 27)
                let result = TextPlacement.resized(size: startingSize, rotation: angle, handle: handle, drag: drag,
                                                   minimumWidth: 40, minimumSide: 24, maximum: maximum, minimumHeight: 60,
                                                   measuredHeight: { _ in 22 })
                precondition(abs(result.size.width - (axis.x == 0 ? 200 : 235)) < 0.001)
                precondition(abs(result.size.height - (axis.y == 0 ? 60 : 87)) < 0.001)
                let relative = rotate((result.size.width - startingSize.width) * (0.5 - result.holding.x),
                                      (result.size.height - startingSize.height) * (0.5 - result.holding.y))
                let originalAnchor = rotate(startingSize.width * (result.holding.x - 0.5), startingSize.height * (result.holding.y - 0.5))
                let liveAnchor = rotate(result.size.width * (result.holding.x - 0.5), result.size.height * (result.holding.y - 0.5))
                let deltaX: CGFloat = relative.x + liveAnchor.x - originalAnchor.x
                let deltaY: CGFloat = relative.y + liveAnchor.y - originalAnchor.y
                let errorDistance: CGFloat = hypot(deltaX, deltaY)
                precondition(errorDistance < 0.001)
            }
        }
        let clamped = TextPlacement.resized(size: startingSize, rotation: 0, handle: .topLeft, drag: CGPoint(x: 600, y: 200),
                                            minimumWidth: 40, minimumSide: 24, maximum: maximum, minimumHeight: nil,
                                            measuredHeight: { width in width == 40 ? 121 : 20 })
        precondition(clamped.size == CGSize(width: 40, height: 121))
        precondition(clamped.holding == CGPoint(x: 1, y: 1) && clamped.minimumHeight == 24)
        let cameraView = CGRect(x: 180, y: 460, width: 330, height: 480)
        let accepted = CameraMediaPlacement.frame(picture: CGSize(width: 2400, height: 1600), visible: cameraView, page: page)!
        precondition(cameraView.contains(accepted))
        precondition(CGPoint(x: accepted.midX, y: accepted.midY) == CGPoint(x: cameraView.midX, y: cameraView.midY))
        let outOfView = CGRect(x: 900, y: 1800, width: 330, height: 480)
        let fallback = CameraMediaPlacement.frame(picture: CGSize(width: 1200, height: 2400), visible: outOfView, page: page)!
        precondition(CGRect(origin: .zero, size: page).contains(fallback) && fallback.midX == 400 && fallback.midY == 500)
        precondition(CameraMediaPlacement.frame(picture: .zero, visible: cameraView, page: page) == nil)
        let bounds = CGRect(x: 24, y: 24, width: 752, height: 952)
        var run = PhotoRun(visible: CGRect(x: 180, y: 460, width: 330, height: 480), bounds: bounds)
        let photo = run.size(for: CGSize(width: 2400, height: 1600))
        let first = run.place(photo)!
        let second = run.place(photo)!
        precondition(first.origin == CGPoint(x: 180, y: 460))
        precondition(second.minY == first.maxY + PhotoRun.gap)
        precondition(bounds.contains(first) && bounds.contains(second))
        precondition(run.place(CGSize(width: 1000, height: 1000)) == nil)
        run.turnPage(to: bounds)
        precondition(run.place(photo)?.origin == bounds.origin)
        var narrow = PhotoRun(visible: CGRect(x: 400, y: 450, width: 6, height: 6), bounds: bounds)
        let small = narrow.size(for: CGSize(width: 100, height: 100))
        precondition(small.width >= 1 && small.height >= 1)
        precondition(narrow.place(small) != nil)
        print("Text placement, eight resize anchors, toolbar docking and keyboard/pen clearance, centred still photos and photo-run geometry tests passed")
    }
}
