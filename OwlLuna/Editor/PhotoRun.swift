import CoreGraphics

/// Where photos taken one after another land, in page points. They are sized to what was showing of the page when the
/// camera opened, two to its width; the first goes at its top left, each next one below the last, then in a column to
/// the right, and when the page is full the run goes on at the top of a new one.
struct PhotoRun: Equatable {
    static let gap: CGFloat = 12
    static let margin: CGFloat = 24

    /// What each photo is fitted into.
    let box: CGSize
    private(set) var bounds: CGRect
    private(set) var last: CGRect?
    private var start: CGPoint
    private var top: CGFloat = 0
    private var columnLeft: CGFloat = 0
    private var columnRight: CGFloat = 0

    init(visible: CGRect, bounds: CGRect) {
        let shown = visible.intersection(bounds)
        let area = shown.isNull || shown.width < 1 || shown.height < 1 ? bounds : shown
        box = CGSize(width: max(1, min(max((area.width - Self.gap) / 2, PageItem.minimumSide), bounds.width)),
                     height: max(1, min(max(area.height * 0.45, PageItem.minimumSide), bounds.height)))
        start = area.origin
        self.bounds = bounds
    }

    func size(for picture: CGSize) -> CGSize {
        let fit = min(box.width / max(picture.width, 1), box.height / max(picture.height, 1))
        return CGSize(width: min(max((picture.width * fit).rounded(), 1), bounds.width),
                      height: min(max((picture.height * fit).rounded(), 1), bounds.height))
    }

    /// The frame for the next photo, or nil when there is no room left for it on this page.
    mutating func place(_ size: CGSize) -> CGRect? {
        guard size.width > 0, size.height > 0, size.width <= bounds.width, size.height <= bounds.height else { return nil }
        let frame: CGRect
        if let last {
            let below = CGRect(origin: CGPoint(x: columnLeft, y: last.maxY + Self.gap), size: size)
            if below.maxY <= bounds.maxY, below.maxX <= bounds.maxX {
                frame = below
            } else {
                let beside = CGRect(origin: CGPoint(x: columnRight + Self.gap, y: top), size: size)
                guard beside.maxX <= bounds.maxX, beside.maxY <= bounds.maxY else { return nil }
                frame = beside
                columnLeft = beside.minX
            }
        } else {
            frame = CGRect(x: min(max(start.x, bounds.minX), max(bounds.maxX - size.width, bounds.minX)),
                           y: min(max(start.y, bounds.minY), max(bounds.maxY - size.height, bounds.minY)),
                           width: size.width, height: size.height)
            top = frame.minY
            columnLeft = frame.minX
            columnRight = frame.maxX
        }
        columnRight = max(columnRight, frame.maxX)
        last = frame
        return frame
    }

    /// Goes on at the top left of a fresh page.
    mutating func turnPage(to bounds: CGRect) {
        self.bounds = bounds
        last = nil
        start = bounds.origin
    }
}

/// A single still captured in the system camera lands at the centre of
/// what the editor showed when the shutter was opened, not in an
/// unseen corner of a zoomed page and never on an unrelated new page.
enum CameraMediaPlacement {
    static func frame(picture: CGSize, visible: CGRect, page: CGSize) -> CGRect? {
        guard [picture.width, picture.height, page.width, page.height].allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        let bounds = CGRect(origin: .zero, size: page)
        let intersection = visible.standardized.intersection(bounds)
        let area = intersection.isNull || intersection.width < 8 || intersection.height < 8 ? bounds : intersection
        let fit = min(area.width * 0.76 / picture.width, area.height * 0.60 / picture.height)
        let size = CGSize(width: min(area.width, max(1, (picture.width * fit).rounded())),
                          height: min(area.height, max(1, (picture.height * fit).rounded())))
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                      width: size.width, height: size.height)
    }
}
