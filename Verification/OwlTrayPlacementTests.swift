import Foundation
import CoreGraphics

@main enum OwlTrayPlacementTests {
    static func main() {
        typealias Placement = OwlTrayPlacement
        let room = CGSize(width: 960, height: 680)
        let horizontal = CGSize(width: 430, height: 48)
        let vertical = CGSize(width: 48, height: 300)
        let upward = Placement.snap(finger: CGPoint(x: 709, y: 50),
                                    movingCentre: CGPoint(x: 673, y: 65), room: room)!
        precondition(upward.edge == .top)
        precondition(Placement.centre(edge: .top, along: upward.along, room: room, bar: horizontal) == CGPoint(x: 673, y: 24))
        let leading = Placement.snap(finger: CGPoint(x: 15, y: 407),
                                     movingCentre: CGPoint(x: 40, y: 444), room: room)!
        precondition(leading.edge == .leading)
        precondition(Placement.centre(edge: .leading, along: leading.along, room: room, bar: vertical) == CGPoint(x: 24, y: 444))
        precondition(Placement.centre(edge: .leading, along: -900, room: room, bar: vertical) == CGPoint(x: 24, y: 150))
        precondition(Placement.centre(edge: .top, along: 900, room: room, bar: horizontal) == CGPoint(x: 745, y: 24))
        precondition(Placement.snap(finger: .zero, movingCentre: .zero, room: .zero) == nil)
        precondition(Placement.landing(finger: CGPoint(x: 712, y: 32), movingCentre: CGPoint(x: 670, y: 62), room: room) ==
                     .edge(.top, along: 190))
        precondition(Placement.landing(finger: CGPoint(x: 16, y: 407), movingCentre: CGPoint(x: 40, y: 444), room: room) ==
                     .edge(.leading, along: 104))
        // Released mid-page, a bar still snaps flush to its nearest edge,
        // keeping its along-edge place: centre (400,500) of a 430x48 bar
        // is nearest the bottom frame-edge, along = 400-480.
        precondition(Placement.landing(finger: CGPoint(x: 600, y: 340), movingCentre: CGPoint(x: 400, y: 500),
                                       room: room, bar: horizontal) == .edge(.bottom, along: -80))
        precondition(Placement.snappedCentre(movingCentre: CGPoint(x: 400, y: 500), room: room, bar: horizontal) ==
                     CGPoint(x: 400, y: 680 - 24))
        // A grip at the far end does not choose the edge: the frame does.
        precondition(Placement.landing(finger: CGPoint(x: 950, y: 340), movingCentre: CGPoint(x: 400, y: 500),
                                       room: room, bar: horizontal) == .edge(.bottom, along: -80))
        precondition(Placement.nearestEdge(movingCentre: CGPoint(x: 60, y: 444), room: room, bar: vertical)?.edge == .leading)
        precondition(Placement.floatingCentre(x: 0.6, y: 0.5, room: room, bar: horizontal) == CGPoint(x: 576, y: 340))
        precondition(Placement.floatingCentre(x: 0.6, y: 0.5, room: CGSize(width: 350, height: 480), bar: horizontal) ==
                     CGPoint(x: 175, y: 240))
        print("OwlLuna tray placement keeps release position, reaches left edge, and clamps at corners")
    }
}
