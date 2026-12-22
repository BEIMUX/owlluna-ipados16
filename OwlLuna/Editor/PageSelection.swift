import Foundation

/// The pages ticked in the Pages grid while selecting.
struct PageSelection: Equatable {
    private(set) var ids: Set<UUID> = []
    /// The page ticked last, where a Shift-click's run starts.
    private(set) var anchor: UUID?

    init(_ ids: some Sequence<UUID> = [UUID]()) {
        self.ids = Set(ids)
    }

    var isEmpty: Bool { ids.isEmpty }
    var count: Int { ids.count }

    func contains(_ id: UUID) -> Bool { ids.contains(id) }

    mutating func toggle(_ id: UUID) {
        if ids.remove(id) == nil {
            ids.insert(id)
            anchor = id
        } else if anchor == id {
            anchor = nil
        }
    }

    /// Ticks every page from the anchor to `id`. With no anchor in `pages` it ticks `id` alone.
    mutating func extend(to id: UUID, in pages: [UUID]) {
        guard let end = pages.firstIndex(of: id) else { return }
        let start = anchor.flatMap(pages.firstIndex(of:)) ?? end
        ids.formUnion(pages[min(start, end)...max(start, end)])
        anchor = id
    }

    mutating func selectAll(_ pages: [UUID]) {
        ids = Set(pages)
    }

    /// Ticks every page that wasn't ticked, and unticks the rest (反选).
    mutating func invert(in pages: [UUID]) {
        ids = Set(pages).subtracting(ids)
        if let anchor, !ids.contains(anchor) { self.anchor = nil }
    }

    mutating func clear() {
        ids = []
        anchor = nil
    }

    /// Forgets pages the notebook no longer has, after a delete or an undo.
    mutating func keep(only pages: [UUID]) {
        ids.formIntersection(pages)
        if let anchor, !ids.contains(anchor) { self.anchor = nil }
    }

    /// The ticked pages in the notebook's order.
    func ordered(in pages: [UUID]) -> [UUID] { pages.filter(ids.contains) }
}

/// Where pages that move together end up.
enum PageOrder {
    /// `pages` once `moving` are lifted out and set down together, in their own order, in the gap at `slot`.
    /// Gaps are counted in the order before the move: 0 is before the first page, `pages.count` after the last.
    static func moving(_ moving: Set<UUID>, toSlot slot: Int, in pages: [UUID]) -> [UUID] {
        let slot = min(max(slot, 0), pages.count)
        let lifted = pages.filter(moving.contains)
        guard !lifted.isEmpty else { return pages }
        return pages[..<slot].filter { !moving.contains($0) } + lifted + pages[slot...].filter { !moving.contains($0) }
    }

    /// The gap a drop on the page at `target` stands for: after it when the first page lifted comes before it,
    /// otherwise before it. One page dropped this way takes the target's place, as it always has.
    static func slot(droppingOn target: Int, moving: Set<UUID>, in pages: [UUID]) -> Int {
        guard let first = pages.firstIndex(where: moving.contains) else { return target }
        return first < target ? target + 1 : target
    }
}

/// Keep the sequence of individual taps even while notebook order is selected.
/// Batch selections (e.g. from the page navigator) have no tap history.
struct OwlExportPageOrder {
    private(set) var picked: [Int] = []

    mutating func update(_ selection: Set<Int>) {
        picked.removeAll { !selection.contains($0) }
        picked.append(contentsOf: selection.subtracting(picked).sorted())
    }

    func indices(inTapOrder: Bool) -> [Int] {
        inTapOrder ? picked : picked.sorted()
    }
}

/// One map per original PDF, built from the entire notebook before selecting pages.
/// A repeated background is not an identity. Only a self-link can safely pick
/// one of several copies without an explicit notebook page ID.
struct OwlPDFPageMap {
    enum Target: Equatable { case page(UUID), ambiguous, missing }
    private var targets: [Int: Target] = [:]

    mutating func add(_ id: UUID, sheet: Int) {
        guard sheet >= 0 else { return }
        if let old = targets[sheet], old != .page(id) {
            targets[sheet] = .ambiguous
        } else {
            targets[sheet] = .page(id)
        }
    }

    func resolve(_ sheet: Int, from source: Int, pageID: UUID) -> Target {
        if sheet == source, targets[sheet] != nil { return .page(pageID) }
        return targets[sheet] ?? .missing
    }
}
