import SwiftUI

/// The one hold-then-drag gesture every bar and floating panel shares:
/// hold still (0.25s) and let go for the tool's own subordinate
/// function, hold and move past 12pt to drag the whole bar, release
/// to snap flush to the nearest of the four edges, keeping the
/// along-edge place it was let go at (`OwlTrayPlacement`).
typealias OwlDockGesture = AnyGesture<SequenceGesture<LongPressGesture, DragGesture>.Value>

enum OwlBarDock {
    /// Past this much travel after the hold, the finger is dragging the
    /// bar, not asking for a subordinate function. The same threshold
    /// `TrayHoldGate`'s probe uses, so the two never both fire.
    static let dragThreshold: CGFloat = 12
    static let holdDuration: TimeInterval = 0.25

    static func gesture(drag: GestureState<CGSize>,
                        ended: @escaping (DragGesture.Value) -> Void) -> OwlDockGesture {
        AnyGesture(LongPressGesture(minimumDuration: holdDuration, maximumDistance: 14)
            .sequenced(before: DragGesture(minimumDistance: 3, coordinateSpace: .global))
            .updating(drag) { value, state, _ in
                if case .second(true, let drag) = value, let drag { state = drag.translation }
            }
            .onEnded { value in
                guard case .second(true, let drag) = value, let drag,
                      hypot(drag.translation.width, drag.translation.height) > dragThreshold else { return }
                ended(drag)
            })
    }
}

/// A bar that stands flush against one edge of the pane it overlays
/// and can be long-press dragged to any other edge, the same logic
/// the pen and collection trays use. The bar keeps its full content
/// size while dragging (it never shrinks to fit a lane); when it
/// lands on a side edge the content is told to stand vertical.
///
/// The wrapper fills its overlay, but only the bar itself takes
/// touches: writing continues everywhere else, as with the trays.
struct OwlDockableBar<Content: View>: View {
    /// UserDefaults prefix: `<key>.edge` and `<key>.along` persist.
    let storageKey: String
    var defaultEdge: OwlTrayPlacement.Edge = .bottom
    var defaultAlong: Double = 0
    /// How far off an edge the bar stands, for standing on another
    /// docked surface (the pen tray, the zoom strip). Zero — flush —
    /// unless the caller says otherwise for a specific edge.
    var edgeInset: (OwlTrayPlacement.Edge) -> CGFloat = { _ in 0 }
    @ViewBuilder var content: (_ vertical: Bool, _ room: CGSize) -> Content

    @AppStorage private var edgeRaw: String
    @AppStorage private var along: Double
    @GestureState private var drag: CGSize = .zero
    @State private var barSize: CGSize = .zero

    init(storageKey: String, defaultEdge: OwlTrayPlacement.Edge = .bottom,
         defaultAlong: Double = 0,
         edgeInset: @escaping (OwlTrayPlacement.Edge) -> CGFloat = { _ in 0 },
         @ViewBuilder content: @escaping (_ vertical: Bool, _ room: CGSize) -> Content) {
        self.storageKey = storageKey
        self.defaultEdge = defaultEdge
        self.defaultAlong = defaultAlong
        self.edgeInset = edgeInset
        self.content = content
        _edgeRaw = AppStorage(wrappedValue: defaultEdge.rawValue, "\(storageKey).edge")
        _along = AppStorage(wrappedValue: defaultAlong, "\(storageKey).along")
    }

    var body: some View {
        GeometryReader { geo in
            let edge = OwlTrayPlacement.Edge(rawValue: edgeRaw) ?? defaultEdge
            let vertical = edge == .leading || edge == .trailing
            let resting = OwlTrayPlacement.centre(edge: edge, along: along, room: geo.size,
                                                  bar: barSize, inset: edgeInset(edge))
            let moved = CGPoint(x: resting.x + drag.width, y: resting.y + drag.height)
            let centre = OwlTrayPlacement.bounded(moved, room: geo.size, bar: barSize)
            content(vertical, geo.size)
                .onGeometryChange(for: CGSize.self) { $0.size } action: {
                    if barSize != $0 { barSize = $0 }
                }
                .trayDragFreeze()
                .simultaneousGesture(OwlBarDock.gesture(drag: $drag) { value in
                    let finger = CGPoint(x: value.location.x - geo.frame(in: .global).minX,
                                         y: value.location.y - geo.frame(in: .global).minY)
                    let landed = CGPoint(x: resting.x + value.translation.width,
                                         y: resting.y + value.translation.height)
                    guard let landing = OwlTrayPlacement.landing(finger: finger, movingCentre: landed,
                                                                 room: geo.size, bar: barSize),
                          case .edge(let newEdge, let newAlong) = landing else { return }
                    edgeRaw = newEdge.rawValue
                    along = newAlong
                })
                .position(centre)
        }
    }
}
