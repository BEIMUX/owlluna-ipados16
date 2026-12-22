import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main struct OwlZoomWindowTests {
    static func main() {
        let parsed = ZoomWindow.Settings.parse(left: " 0.25 ", right: "12,5", top: "3。5", bottom: "0", spacing: "20")
        precondition(parsed == ZoomWindow.Settings(leftMargin: 0.25, rightMargin: 12.5, topMargin: 3.5,
                                                   bottomMargin: 0, lineSpacing: 20))
        for bad in ["", "-1", "2000.1", "nan", "inf", "1.2.3"] {
            precondition(ZoomWindow.Settings.parse(left: "10", right: "0", top: "0", bottom: bad, spacing: "0") == nil)
        }
        let page = CGSize(width: 800, height: 1000)
        let size = CGSize(width: 200, height: 60)
        let margins = ZoomWindow.Settings(leftMargin: 20, rightMargin: 400, topMargin: 10, bottomMargin: 20)
        var window = ZoomWindow(pageID: UUID(), pageSize: page, center: .zero,
                                size: size, lineHeight: 28, settings: margins)
        precondition(window.rect == CGRect(x: 20, y: 10, width: 200, height: 60))
        let stroke = CGRect(x: 183, y: 34, width: 5, height: 8)
        precondition(window.continuation(after: stroke.offsetBy(dx: -45, dy: 0)) == nil)
        precondition(window.continuation(after: stroke.offsetBy(dx: 0, dy: 100)) == nil)
        let left = window.continuation(after: stroke)!.band
        precondition(left.minX == 20 && abs(left.width - 40) < 0.00001)
        let before = window
        precondition(!window.advanceForNextStroke(startingAt: CGPoint(x: 190, y: 28), after: stroke))
        precondition(window == before)
        precondition(window.advanceForNextStroke(startingAt: CGPoint(x: 24, y: 30), after: stroke))
        precondition(window.rect.minX == 188 && window.rect.minY == 10)
        let nearEdge = CGRect(x: 357, y: 32, width: 10, height: 4)
        let overlap = window.continuation(after: nearEdge)!.band
        let delta = overlap.minX - window.rect.minX
        precondition(!window.advanceForNextStroke(startingAt: CGPoint(x: 190, y: 32), after: nearEdge))
        precondition(window.advanceForNextStroke(startingAt: CGPoint(x: overlap.midX, y: 32), after: nearEdge))
        precondition(window.rect.minX + delta == nearEdge.maxX && window.rect.maxX == 400)
        for expectedY: CGFloat in [38,66] {
            window.move(to: CGPoint(x: 700, y: window.rect.minY))
            let edge = CGRect(x: 390, y: window.rect.midY, width: 5, height: 5)
            let next = window.continuation(after: edge)!
            precondition(window.advanceForNextStroke(startingAt: CGPoint(x: next.band.midX, y: next.band.midY), after: edge))
            precondition(window.rect.origin == CGPoint(x: 20, y: expectedY))
        }
        var custom = margins
        custom.lineSpacing = 47
        window.applySettings(custom)
        precondition(window.newLine() && window.rect.minY == 113)
        window.applySettings(margins)
        precondition(window.lineHeight == 28)
        window.fit(pageSize: page, lineHeight: 0, settings: margins)
        precondition(window.newLine() && window.rect.minY == 173)
        window.resize(to: CGSize(width: 140, height: 45))
        precondition(window.newLine() && window.rect.minY == 218)
        window.move(to: CGPoint(x: 900, y: 1100))
        let last = window
        precondition(window.rect.maxY == 980 && window.pageEndHint != nil)
        precondition(!window.advance() && !window.newLine() && window == last)
        precondition(window.continuation(after: window.advanceBand) == nil)
        var bad = margins
        bad.bottomMargin = 995
        window.applySettings(bad)
        precondition(last == window)
        bad.leftMargin = 398
        bad.bottomMargin = 0
        window.applySettings(bad)
        precondition(last == window)
        window.fit(pageSize: CGSize(width: 280, height: 700), lineHeight: 32, settings: margins)
        precondition(window.settings == ZoomWindow.Settings() && window.lineHeight == 32)
        window.fit(pageSize: page, lineHeight: 0, settings: margins)
        precondition(window.settings == margins)
        window.resize(to: CGSize(width: 760, height: 190))
        precondition(window.rect.size == CGSize(width: 380, height: 95))
        for width in stride(from: 81, through: 790, by: 13) {
            var varied = ZoomWindow(pageID: UUID(), pageSize: page, center: .zero,
                                    size: CGSize(width: width, height: 64), lineHeight: 26, settings: margins)
            for _ in 0..<12 {
                let old = varied.rect
                let band = varied.continuation(after: varied.advanceBand)!.band
                precondition(varied.advanceForNextStroke(startingAt: CGPoint(x: band.midX, y: band.midY),
                                                         after: varied.advanceBand))
                precondition(varied.rect.maxX <= 400.0001 && varied.rect.minX >= 20)
                precondition(old.minY < varied.rect.minY || old.minX < varied.rect.minX)
            }
        }
        print("Zoom window continuation, margins, line spacing, resizing and page end passed")
    }
}
