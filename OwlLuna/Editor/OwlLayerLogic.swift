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

    /// Whether new ink/objects may land on this layer. A hidden or locked current layer stops
    /// writing (spec E05) instead of silently writing somewhere the user cannot see.
    static func isWritable(_ layer: OwlLayer?) -> Bool {
        layer.map { $0.visible && !$0.locked } ?? false
    }

    /// Where a deleted layer's content goes when it is kept: the first remaining layer that is
    /// not the deleted one (the base layer unless the base itself is deleted).
    static func migrationTarget(deleting id: UUID, in layers: [OwlLayer]) -> OwlLayer? {
        layers.first { $0.id != id }
    }

    /// The identity a stroke keeps across moves, restyles and eraser masks: when its path was
    /// created and the seed PencilKit gave it. Copies share a key and therefore a layer, which
    /// is what a duplicated stroke should do.
    static func strokeKey(creationDate: Double, randomSeed: UInt32) -> String {
        "\(creationDate.bitPattern)|\(randomSeed)"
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
