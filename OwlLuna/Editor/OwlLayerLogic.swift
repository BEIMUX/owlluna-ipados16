import Foundation

/// One layer of a notebook. Objects carry their layer in `raw["layer"]`; ink strokes carry theirs
/// in the page's `owlInkLayers` map (see `OwlLayers`). Content with no tag, or a tag naming a
/// layer that no longer exists, belongs to the first (base) layer. A master layer's objects are
/// shown on every page: they are stored once, on the page they were placed on, and drawn as
/// virtual copies elsewhere. Ink never crosses pages, so a master layer holds objects only.
struct OwlLayer: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var visible = true
    var locked = false
    /// 0...1, shown on the checkerboard slider.
    var opacity = 1.0
    var isMaster = false
    /// Master layers only: pages this master does not show on (spec E05 exclusion).
    var excludedPageIDs: [UUID] = []
    /// Master layers only: pages this master applies to; empty = every page.
    var applicablePageIDs: [UUID] = []

    enum CodingKeys: String, CodingKey { case id, name, visible, locked, opacity, isMaster, excludedPageIDs, applicablePageIDs }

    init(id: UUID = UUID(), name: String, visible: Bool = true, locked: Bool = false, opacity: Double = 1,
         isMaster: Bool = false, excludedPageIDs: [UUID] = []) {
        self.id = id
        self.name = name
        self.visible = visible
        self.locked = locked
        self.opacity = opacity
        self.isMaster = isMaster
        self.excludedPageIDs = excludedPageIDs
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try values.decode(String.self, forKey: .name)
        visible = try values.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        locked = try values.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        opacity = min(max(try values.decodeIfPresent(Double.self, forKey: .opacity) ?? 1, 0), 1)
        isMaster = try values.decodeIfPresent(Bool.self, forKey: .isMaster) ?? false
        excludedPageIDs = try values.decodeIfPresent([UUID].self, forKey: .excludedPageIDs) ?? []
        applicablePageIDs = try values.decodeIfPresent([UUID].self, forKey: .applicablePageIDs) ?? []
    }

    /// Whether this master shows on a page (applicable range minus exclusions).
    func showsOn(pageID: UUID) -> Bool {
        (applicablePageIDs.isEmpty || applicablePageIDs.contains(pageID))
            && !excludedPageIDs.contains(pageID)
    }
}

/// The layer rules every surface (canvas, lasso, export, panel) must agree on, kept free of
/// UIKit/PencilKit so Verification can compile and run them on their own.
enum OwlLayerLogic {
    /// The layer tagged content belongs to: its tag when that layer still exists, otherwise the
    /// base (first) layer. This is the rule that makes untagged older content and content whose
    /// layer was deleted answer to the base layer's eye and lock instead of to nothing.
    static func resolve(tagged: String?, in layers: [OwlLayer]) -> OwlLayer? {
        if let tagged, let id = UUID(uuidString: tagged),
           let layer = layers.first(where: { $0.id == id }) { return layer }
        return layers.first
    }

    static func isHidden(tagged: String?, in layers: [OwlLayer]) -> Bool {
        resolve(tagged: tagged, in: layers)?.visible == false
    }

    static func isLocked(tagged: String?, in layers: [OwlLayer]) -> Bool {
        resolve(tagged: tagged, in: layers)?.locked == true
    }

    /// Hidden or locked: the content must not be selected, erased, moved or restyled.
    static func canErase(in layers: [OwlLayer], restrictedTo current: UUID?) -> Bool {
        layers.contains { !$0.isMaster && !$0.locked && $0.visible && (current == nil || $0.id == current) }
    }

    static func mayErase(tagged: String?, in layers: [OwlLayer], restrictedTo current: UUID?) -> Bool {
        guard let layer = resolve(tagged: tagged, in: layers), layer.visible, !layer.locked else { return false }
        return current == nil || current == layer.id
    }

    /// Reject the whole replacement if even one index is stale or points
    /// into a protected layer. The caller must not drop just the valid part.
    static func replacementIndices(_ selected: [Int], strokeCount: Int, layers: [OwlLayer],
                                   tag: (Int) -> String?) -> Set<Int>? {
        let unique = Set(selected)
        guard !unique.isEmpty, unique.count == selected.count,
              unique.allSatisfy({ (0..<strokeCount).contains($0) &&
                  !isProtected(tagged: tag($0), in: layers) }) else { return nil }
        return unique
    }

    static func isProtected(tagged: String?, in layers: [OwlLayer]) -> Bool {
        guard let layer = resolve(tagged: tagged, in: layers) else { return false }
        return !layer.visible || layer.locked
    }

    static func opacity(tagged: String?, in layers: [OwlLayer]) -> Double {
        resolve(tagged: tagged, in: layers)?.opacity ?? 1
    }

    /// The alpha a stroke is shown/exported at: nothing when its layer is hidden, else its own
    /// alpha scaled by the layer's opacity.
    static func displayAlpha(original: Double, tagged: String?, in layers: [OwlLayer]) -> Double {
        guard let layer = resolve(tagged: tagged, in: layers) else { return original }
        return layer.visible ? original * layer.opacity : 0
    }

    /// Whether new ink/objects may land on this layer. Per ZoomNotes (#22),
    /// a hidden unlocked layer may still be made current and written to; only
    /// a locked layer blocks writing.
    static func isWritable(_ layer: OwlLayer?) -> Bool {
        layer.map { !$0.locked } ?? false
    }

    /// Resolves which ordinary layer receives newly drawn ink: the pen's
    /// assigned layer (#15) when set and present, otherwise the current layer.
    /// Hidden unlocked layers are accepted (#22); locked or master layers block.
    static func assigned(name: String?, legacy: UUID?, in layers: [OwlLayer]) -> OwlLayer? {
        let ordinary = layers.filter { !$0.isMaster }
        if let name, !name.isEmpty {
            let matching = ordinary.filter { $0.name == name }
            return matching.first { !$0.locked } ?? matching.first
        }
        return ordinary.first { $0.id == legacy }
    }

    static func inkTarget(assignedLayerID: UUID?, currentID: UUID, in layers: [OwlLayer]) -> OwlLayer? {
        if let assignedLayerID,
           let assigned = layers.first(where: { $0.id == assignedLayerID && !$0.isMaster }) {
            return assigned.locked ? nil : assigned
        }
        guard let current = layers.first(where: { $0.id == currentID && !$0.isMaster }),
              !current.locked else { return nil }
        return current
    }

    /// Where a deleted layer's content goes when it is kept: the first remaining layer that is
    /// not the deleted one (the base layer unless the base itself is deleted).
    static func migrationTarget(deleting id: UUID, in layers: [OwlLayer]) -> OwlLayer? {
        layers.first { $0.id != id }
    }

    /// The identity a stroke keeps across moves, restyles and eraser masks: when its path was
    /// created and the seed PencilKit gave it. A copy starts on the same layer
    /// but must be able to move to another layer without changing its source.
    static func strokeKey(creationDate: Double, randomSeed: UInt32) -> String {
        "\(creationDate.bitPattern)|\(randomSeed)"
    }

    struct CopyClock {
        private var occupied: Set<String>
        private var nextTime: Double

        init(occupied: Set<String>, now: Date = Date()) {
            self.occupied = occupied
            nextTime = now.timeIntervalSinceReferenceDate
        }

        // Keep the texture seed. Distinct creation dates also distinguish
        // the copies for handwriting timelines, layer moves and erasing.
        mutating func date(seed: UInt32) -> Date {
            while !occupied.insert(OwlLayerLogic.strokeKey(creationDate: nextTime, randomSeed: seed)).inserted {
                nextTime += 0.001
            }
            let date = Date(timeIntervalSinceReferenceDate: nextTime)
            nextTime += 0.000001
            return date
        }
    }

    /// Resolve a batch with at most one visit per page. Old notebooks can
    /// contain the same key on several pages, so the first known tag wins.
    static func arrivalLayers<Maps: Sequence>(keys: Set<String>, sources: [String: String],
                                            existing: [String: String], otherMaps: Maps,
                                            current: String) -> [String: String] where Maps.Element == [String: String] {
        var result = existing
        var missing = Set(keys.map { sources[$0] ?? $0 })
        var known = [String: String]()
        for key in missing where existing[key] != nil { known[key] = existing[key] }
        missing.subtract(known.keys)
        if !missing.isEmpty {
            for map in otherMaps {
                for (key, value) in map where missing.remove(key) != nil { known[key] = value }
                if missing.isEmpty { break }
            }
        }
        for key in keys where existing[key] == nil { result[key] = known[sources[key] ?? key] ?? current }
        return result
    }

    /// The order strokes end in after a canvas commit, as keys: the incoming order, with any
    /// protected stroke the canvas dropped (erased/lassoed while hidden or locked) put back at
    /// the place it held before. Counts matter: two copies share a key, and losing one of them
    /// while protected still restores exactly one.
    static func reconciledKeys(before: [String], incoming: [String], protected: Set<String>) -> [String] {
        var owed: [String: Int] = [:]
        for key in before where protected.contains(key) { owed[key, default: 0] += 1 }
        for key in incoming where protected.contains(key) {
            if let left = owed[key], left > 0 { owed[key] = left - 1 }
        }
        var result = incoming
        for (index, key) in before.enumerated() where (owed[key] ?? 0) > 0 {
            owed[key]! -= 1
            result.insert(key, at: min(index, result.count))
        }
        return result
    }
}

extension OwlLayerLogic {
    /// Independent ordinary definitions are page-owned. Master identity
    /// and page ranges are always shared, even on an older detached page.
    static func definitions(shared: [OwlLayer], local: [OwlLayer]?) -> [OwlLayer] {
        guard let local, !local.isEmpty else { return shared }
        let known = Set(local.map(\.id))
        let byID = Dictionary(shared.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result = local.map { layer -> OwlLayer in
            guard let global = byID[layer.id], global.isMaster || layer.isMaster else { return layer }
            return global
        }
        result += shared.filter { $0.isMaster && !known.contains($0.id) }
        return result
    }

    /// Projection only. Never persist the extra protection or hidden flags.
    static func effective(_ definitions: [OwlLayer], on pageID: UUID, editing masterID: UUID?) -> [OwlLayer] {
        guard definitions.contains(where: \.isMaster) else { return definitions }
        return definitions.map { definition in
            guard definition.isMaster else { return definition }
            var layer = definition
            let shown = definition.showsOn(pageID: pageID)
            layer.visible = layer.visible && shown
            layer.locked = layer.locked || layer.id != masterID || !shown
            return layer
        }
    }

    static func current(in definitions: [OwlLayer], preference: UUID?, editing masterID: UUID?) -> UUID? {
        if let preference, let layer = definitions.first(where: { $0.id == preference && !$0.locked }),
           !layer.isMaster || masterID == preference { return preference }
        return definitions.first(where: { !$0.isMaster && !$0.locked })?.id
    }

    static func affectedByRemoval(layer: OwlLayer, localPage: UUID?, pageID: UUID, independent: Bool) -> Bool {
        if let localPage { return !layer.isMaster && localPage == pageID && independent }
        return !independent || layer.isMaster
    }

    static func appearance(_ layers: [OwlLayer]) -> String {
        func ids(_ values: [UUID]) -> String { values.map(\.uuidString).sorted().joined(separator: ",") }
        return layers.map { layer in
            "\(layer.id):\(layer.visible):\(layer.opacity):\(layer.isMaster):\(ids(layer.applicablePageIDs)):\(ids(layer.excludedPageIDs))"
        }.joined(separator: "|")
    }
}
