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
    /// Jump to the current object location, including off-paper notes.
    /// A whiteboard has its own zoom, distinct from the stack of pages.
    func focusingVideoNote(page: UUID, center: CGPoint, board: Bool) -> Self? {
        guard center.x.isFinite, center.y.isFinite else { return nil }
        var result = self
        result.pageID = page
        result.point = center
        result.share = CGPoint(x: 0.5, y: 0.5)
        result.isAtPageTop = false
        result.isBoardOpen = board
        if !isBoardOpen { result.stackZoom = zoom }
        result.zoom = board ? (boards[page]?.zoom ?? result.stackZoom) : result.stackZoom
        guard result.zoom.isFinite, result.zoom > 0 else { return nil }
        if board { result.boards[page] = Board(middle: center, zoom: result.zoom) }
        return result
    }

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

/// A saved view (ZoomNotes bookmark): a name and where the reader was —
/// page, point and zoom — plus, for presentation, which layers were
/// showing, how long to stay, and where it sits on the timeline. The
/// presentation fields are optional so bookmarks saved before they existed
/// still decode.
struct OwlViewBookmark: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var place: EditorPlace
    var createdAt = Date.now
    /// Layer ID -> visible, as saved. Nil (old bookmarks) leaves layers alone.
    var layerVisibility: [String: Bool]?
    /// Seconds to stay on this bookmark while presenting; nil uses the
    /// panel's global stay.
    var holdSeconds: Double?
    /// Start on the presentation timeline, in seconds; nil plays in list
    /// order after the previous bookmark's stay.
    var timelineStart: Double?
    /// A locked timeline entry cannot be dragged or pushed by neighbours.
    var timelineLocked: Bool?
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

/// A bookmark presentation in progress (spec G05): the bookmarks in play
/// order, where it has got to, and the working view to restore on stop.
struct OwlBookmarkPlayback: Equatable {
    var bookmarks: [OwlViewBookmark]
    var index = 0
    var holdSeconds: Double = 4
    var loops = false
    var fitPageFirst = false
    var paused = false
    var restorePlace: EditorPlace?
    var restoreLayers: [String: Bool]?

    var current: OwlViewBookmark? { bookmarks.indices.contains(index) ? bookmarks[index] : nil }

    /// How long the current bookmark stays: until the next one's timeline
    /// start when both are placed, else its own hold or the global stay.
    func stay(for index: Int) -> Double {
        guard bookmarks.indices.contains(index) else { return holdSeconds }
        let bookmark = bookmarks[index]
        if let start = bookmark.timelineStart,
           bookmarks.indices.contains(index + 1),
           let next = bookmarks[index + 1].timelineStart, next > start {
            return next - start
        }
        return bookmark.holdSeconds ?? holdSeconds
    }

    /// One clock for the preview and player. Unplaced views follow the
    /// preceding view's own duration, even when only some have start times.
    static func placed(_ list: [OwlViewBookmark], hold: Double) -> [OwlViewBookmark] {
        var next = 0.0
        return list.map { original in
            var item = original
            let start = max(0, item.timelineStart ?? next)
            item.timelineStart = start
            next = start + (item.holdSeconds ?? hold)
            return item
        }
    }

    static func ordered(_ bookmarks: [OwlViewBookmark], hold: Double = 4) -> [OwlViewBookmark] {
        guard bookmarks.contains(where: { $0.timelineStart != nil }) else { return bookmarks }
        return placed(bookmarks, hold: hold).sorted { ($0.timelineStart ?? 0) < ($1.timelineStart ?? 0) }
    }

    /// Build a proposed edit separately. A rejected edit must not assign
    /// timeline times to unrelated entries or change the next playback.
    static func edit(_ list: inout [OwlViewBookmark], id: UUID, hold: Double,
                     start: Double? = nil, duration: Double? = nil) -> String? {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return "找不到这条书签。" }
        guard list[index].timelineLocked != true else { return "请先解锁这条书签。" }
        if let start, !start.isFinite || start < 0 { return "请检查开始时间。" }
        if let duration, !(1...60).contains(duration) { return "停留时间应为 1 到 60 秒。" }
        var proposal = list
        if let duration { proposal[index].holdSeconds = duration }
        if let start {
            proposal = placed(proposal, hold: hold)
            proposal[index].timelineStart = start
        }
        if let message = conflict(before: list, after: proposal, hold: hold, newHold: hold) {
            return message
        }
        if start != nil { proposal.sort { ($0.timelineStart ?? 0) < ($1.timelineStart ?? 0) } }
        list = proposal
        return nil
    }

    /// Also validate neighbours whose automatic start changes after a
    /// preceding duration is edited. Existing unrelated overlaps are kept.
    static func conflict(before: [OwlViewBookmark], after: [OwlViewBookmark],
                         hold: Double, newHold: Double) -> String? {
        let old = placed(before, hold: hold)
        let next = placed(after, hold: newHold)
        let locks = next.filter { $0.timelineLocked == true }
        for (prior, item) in zip(old, next) {
            let from = item.timelineStart ?? 0
            let length = item.holdSeconds ?? newHold
            guard prior.timelineStart != item.timelineStart || (prior.holdSeconds ?? hold) != length else { continue }
            for other in locks where other.id != item.id {
                let time = other.timelineStart ?? 0
                if from < time + (other.holdSeconds ?? newHold), from + length > time {
                    return "「\(other.name)」已锁定，不能挤占它的位置。"
                }
            }
        }
        return nil
    }
}
