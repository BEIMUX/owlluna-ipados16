import Foundation

struct ItemSelection: Equatable {
    let pageID: UUID
    let itemID: UUID
}

/// The session publishes a whole selection at once. A lasso may span pages
/// and include strokes plus objects. A focused object belongs to one page.
struct OwlEditorSelection: Equatable {
    private(set) var focus: ItemSelection?
    private(set) var multiIDs = Set<UUID>()
    private(set) var strokes: [UUID: [Int]] = [:]
    private(set) var objects: [UUID: Set<UUID>] = [:]
    private(set) var strokeCount = 0
    private(set) var objectCount = 0

    init() {}

    var hasLasso: Bool { strokeCount > 0 || objectCount > 0 }
    var pages: Set<UUID> { Set(strokes.keys).union(objects.keys) }

    static func items(on page: UUID, ids: Set<UUID>, preferred: UUID?) -> Self {
        var next = Self()
        let kept = preferred.flatMap { ids.contains($0) ? $0 : nil }
        guard let id = kept ?? ids.min(by: { $0.uuidString < $1.uuidString }) else { return next }
        next.focus = ItemSelection(pageID: page, itemID: id)
        if ids.count > 1 { next.multiIDs = ids }
        return next
    }

    func focusing(_ item: ItemSelection?) -> Self {
        // Removing the single-item outline must not dismiss a live loop.
        guard let item else { return hasLasso ? self : Self() }
        var next = Self()
        next.focus = item
        if focus?.pageID == item.pageID && multiIDs.contains(item.itemID) { next.multiIDs = multiIDs }
        return next
    }

    func loop(strokes ink: [UUID: [Int]], objects picked: [UUID: Set<UUID>]?) -> Self {
        var next = Self()
        next.strokes = ink.filter { !$0.value.isEmpty }
        next.objects = picked?.filter { !$0.value.isEmpty } ?? objects
        next.strokeCount = next.strokes.values.reduce(0) { $0 + $1.count }
        next.objectCount = next.objects.values.reduce(0) { $0 + $1.count }
        // A delayed lasso cleanup does not own a newer item selection.
        return next.hasLasso || hasLasso ? next : self
    }
}
