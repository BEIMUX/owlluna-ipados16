import CoreGraphics
import Foundation

/// Where a notebook's pages were left in a tab, for the tab to come back to: the zoom, and a point of a page with
/// where in the view it stood.
struct EditorPlace: Equatable {
    /// The page the point is on.
    var pageID: UUID
    /// The point, in the page's own points.
    var point: CGPoint
    /// Where the point stood in the view, as a share of the view's size.
    var share: CGPoint
    var zoom: CGFloat
    /// The page's top stood just under the bar, where it comes back whatever the view's height.
    var isAtPageTop = false
    /// The page is a whiteboard that was open on its own; the point is its middle.
    var isBoardOpen = false
    /// The zoom the stack of pages comes back at when an open whiteboard is closed.
    var stackZoom: CGFloat = 1
    /// Where each whiteboard was left.
    var boards: [UUID: Board] = [:]

    /// A whiteboard's middle, in its own points, and its zoom.
    struct Board: Equatable {
        var middle: CGPoint
        var zoom: CGFloat
    }
}

extension EditorPlace: Codable {
    enum CodingKeys: String, CodingKey {
        case pageID, point, share, zoom, isAtPageTop, isBoardOpen, stackZoom, boards
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        pageID = try values.decode(UUID.self, forKey: .pageID)
        point = try values.decode(CGPoint.self, forKey: .point)
        share = try values.decode(CGPoint.self, forKey: .share)
        zoom = try values.decode(CGFloat.self, forKey: .zoom)
        isAtPageTop = try values.decodeIfPresent(Bool.self, forKey: .isAtPageTop) ?? false
        isBoardOpen = try values.decodeIfPresent(Bool.self, forKey: .isBoardOpen) ?? false
        stackZoom = try values.decodeIfPresent(CGFloat.self, forKey: .stackZoom) ?? 1
        boards = try values.decodeIfPresent([UUID: Board].self, forKey: .boards) ?? [:]
    }
}

extension EditorPlace.Board: Codable {}

extension EditorPlace {
    /// Two places a reader would call the same view: same page, near enough the same point and zoom.
    /// View history and bookmarks use it so settling twice doesn't stack duplicates.
    func isSameView(as other: EditorPlace) -> Bool {
        guard pageID == other.pageID, isBoardOpen == other.isBoardOpen else { return false }
        let dx = point.x - other.point.x, dy = point.y - other.point.y
        guard dx * dx + dy * dy < 24 * 24 else { return false }
        let ratio = zoom / max(other.zoom, 0.001)
        return ratio > 0.98 && ratio < 1.02
    }
}

/// A saved view (ZoomNotes bookmark): a name and where the reader was — page, point and zoom.
struct OwlViewBookmark: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var place: EditorPlace
    var createdAt = Date.now
}

/// The views a reader has settled at, for stepping back and forward through them.
/// Recording a new view after stepping back drops the forward branch, as a browser does.
struct OwlViewHistory: Equatable {
    private(set) var places: [EditorPlace] = []
    private(set) var index = -1
    static let limit = 50

    var canBack: Bool { index > 0 }
    var canForward: Bool { index >= 0 && index < places.count - 1 }
    var current: EditorPlace? { places.indices.contains(index) ? places[index] : nil }

    mutating func record(_ place: EditorPlace) {
        if let current, current.isSameView(as: place) { return }
        if index < places.count - 1 { places.removeSubrange((index + 1)...) }
        places.append(place)
        if places.count > Self.limit { places.removeFirst(places.count - Self.limit) }
        index = places.count - 1
    }

    mutating func back() -> EditorPlace? {
        guard canBack else { return nil }
        index -= 1
        return places[index]
    }

    mutating func forward() -> EditorPlace? {
        guard canForward else { return nil }
        index += 1
        return places[index]
    }
}

/// View bookmarks for one notebook, kept with the notebook's other sidecar state.
enum OwlViewBookmarks {
    private static func key(_ notebook: UUID) -> String { "owlViewBookmarks.\(notebook.uuidString)" }

    static func all(notebook: UUID, defaults: UserDefaults = .standard) -> [OwlViewBookmark] {
        guard let data = defaults.data(forKey: key(notebook)),
              let saved = try? JSONDecoder().decode([OwlViewBookmark].self, from: data) else { return [] }
        return saved
    }

    static func save(_ bookmarks: [OwlViewBookmark], notebook: UUID, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(bookmarks) {
            defaults.set(data, forKey: key(notebook))
        }
    }
}
