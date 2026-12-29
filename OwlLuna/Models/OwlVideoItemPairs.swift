import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The image and the seeking link remain ordinary PageItems for older builds.
/// The link chip alone carries an optional pointer to the image; neither their
/// order nor the media bookmark/asset identity is part of that relationship.
struct OwlVideoItemPairs {
    static let markSource = "owlVideoMark"
    private let shotsByChip: [UUID: UUID]
    private let chipsByShot: [UUID: UUID]

    init(_ items: [PageItem]) {
        let candidates = items.filter { Self.isChip($0) || Self.isScreenshot($0) }
        guard !candidates.isEmpty else { shotsByChip = [:]; chipsByShot = [:]; return }
        let distinct = Dictionary(grouping: candidates, by: \.id).compactMapValues { $0.count == 1 ? $0.first : nil }
        let claims = Dictionary(grouping: distinct.values.filter(Self.isChip).compactMap { chip in
            chip.owlVideoShotID.map { (shot: $0, chip: chip.id) }
        }, by: { $0.shot })
        var shots: [UUID: UUID] = [:], chips: [UUID: UUID] = [:]
        for (shotID, matches) in claims where matches.count == 1 && distinct[shotID].map(Self.isScreenshot) == true {
            let chipID = matches[0].chip
            shots[chipID] = shotID
            chips[shotID] = chipID
        }

        // Build18 inserted an unrotated link immediately before its unrotated image:
        // same left edge, exactly two page points of gap. Don't guess after a
        // reorder, rotation, resize or separate drag. Reject ambiguous geometry
        // even if just one of the candidates happens to be adjacent.
        let legacyChips = Dictionary(grouping: distinct.values.filter { Self.isChip($0) && !$0.hasOwlVideoShotMetadata },
                                     by: { LegacyCell(Self.chipAnchor($0)) })
        let legacyShots = Dictionary(grouping: distinct.values.filter { Self.isScreenshot($0) && claims[$0.id] == nil },
                                     by: { LegacyCell(Self.upperLeft($0)) })
        for (chip, shot) in zip(items, items.dropFirst()) {
            guard Self.isChip(chip), !chip.hasOwlVideoShotMetadata, Self.isScreenshot(shot),
                  distinct[chip.id] != nil, distinct[shot.id] != nil, claims[shot.id] == nil,
                  Self.legacyGeometry(chip: chip, shot: shot) else { continue }
            let other = LegacyCell(Self.upperLeft(shot)).neighbors.lazy.flatMap { legacyChips[$0] ?? [] }
            let images = LegacyCell(Self.chipAnchor(chip)).neighbors.lazy.flatMap { legacyShots[$0] ?? [] }
            guard other.lazy.filter({ Self.legacyGeometry(chip: $0, shot: shot) }).prefix(2).count == 1,
                  images.lazy.filter({ Self.legacyGeometry(chip: chip, shot: $0) }).prefix(2).count == 1 else { continue }
            shots[chip.id] = shot.id
            chips[shot.id] = chip.id
        }
        shotsByChip = shots
        chipsByShot = chips
    }

    func screenshot(forChip chip: UUID) -> UUID? { shotsByChip[chip] }
    func chip(forScreenshot shot: UUID) -> UUID? { chipsByShot[shot] }
    func companion(of item: UUID) -> UUID? { shotsByChip[item] ?? chipsByShot[item] }
    /// A cross-page drop is decided by the screenshot's centre. Never let the
    /// thumbnail go to one page and its chip (which can straddle the edge) to another.
    func anchor(for item: UUID) -> UUID { shotsByChip[item] ?? item }

    func expanded(_ ids: Set<UUID>) -> Set<UUID> {
        ids.union(ids.compactMap { companion(of: $0) })
    }

    /// Writes a known legacy pairing only when placing/editing it, not while
    /// decoding or viewing a notebook. Newly cloned items point to the clone.
    func retargeted(_ item: PageItem, copyIDs: [UUID: UUID]? = nil) -> PageItem {
        var placed = item
        if let screenshot = screenshot(forChip: item.id) {
            placed.owlVideoShotID = copyIDs == nil ? screenshot : copyIDs?[screenshot]
        } else if copyIDs != nil, Self.isChip(item), item.owlVideoShotID != nil {
            // Malformed/missing partner: a cloned chip must not claim the old ID.
            placed.owlVideoShotID = nil
        }
        if let id = copyIDs?[item.id] {
            placed.id = id
            placed.raw["agenda"] = nil
        }
        return placed
    }

    /// A single-item gesture edits the anchor and companion together. Moving
    /// either moves both; resizing/cropping/rotating the shot tracks its rotated
    /// lower-left bounds while keeping the
    /// time label at a readable, fixed size.
    func arranging(_ changed: PageItem, in items: [PageItem]) -> [PageItem] {
        guard let previous = items.first(where: { $0.id == changed.id }), previous != changed else { return [] }
        var result = [retargeted(changed)]
        guard let otherID = companion(of: changed.id), let original = items.first(where: { $0.id == otherID }) else { return result }
        var other = retargeted(original)
        if chip(forScreenshot: changed.id) != nil {
            other.center = Self.labelCenter(shot: changed, label: other.size)
        } else {
            other.center = CGPoint(x: other.center.x + changed.center.x - previous.center.x,
                                   y: other.center.y + changed.center.y - previous.center.y)
        }
        result.append(other)
        return result
    }

    /// Apply an edit-menu transform to a pair exactly once. The label is
    /// always readable, even after rotating or scaling the whole selection.
    func reconcileGeometry(_ items: inout [PageItem], before: [PageItem], selected: Set<UUID>) {
        guard !shotsByChip.isEmpty, items.count == before.count else { return }
        var indices: [UUID: Int] = [:]
        for i in items.indices { indices[items[i].id] = i }
        for (chipID, shotID) in shotsByChip where selected.contains(chipID) || selected.contains(shotID) {
            guard let c = indices[chipID], let s = indices[shotID],
                  before[c].id == chipID, before[s].id == shotID else { continue }
            let old = before[s], label = before[c]
            var shot = items[s], chip = items[c]
            if selected.contains(shotID) {
                chip.size = label.size
                chip.rotation = label.rotation
                if old.size != shot.size || old.rotation != shot.rotation {
                    chip.center = Self.labelCenter(shot: shot, label: chip.size)
                } else {
                    chip.center = CGPoint(x: label.center.x + (shot.center.x - old.center.x),
                                          y: label.center.y + (shot.center.y - old.center.y))
                }
            } else {
                shot.center = CGPoint(x: old.center.x + (chip.center.x - label.center.x),
                                      y: old.center.y + (chip.center.y - label.center.y))
            }
            chip.owlVideoShotID = shotID
            items[c] = chip
            items[s] = shot
        }
    }

    static func apply(_ replacements: [PageItem], to items: inout [PageItem]) {
        for item in replacements {
            if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
        }
    }

    private static func isChip(_ item: PageItem) -> Bool {
        item.source == markSource && item.link?.owlVideoID != nil
    }

    private static func isScreenshot(_ item: PageItem) -> Bool {
        item.source == markSource && item.assetFile != nil
    }

    /// Shared between insertion and later resize/rotate/crop, in page points.
    /// Placed directly below the lower-left corner of the screenshot (#1) so
    /// the timestamp never obscures the captured video frame.
    static func labelCenter(shot: PageItem, label: CGSize) -> CGPoint {
        let corner = upperLeft(shot)
        return CGPoint(x: corner.x + label.width / 2,
                       y: shot.center.y + (shot.center.y - corner.y) + 2 + label.height / 2)
    }

    static let lastScreenshotWidthKey = "owlVideo.lastScreenshotWidth"

    static func rememberedScreenshotWidth(defaults: UserDefaults = .standard) -> CGFloat? {
        let stored = defaults.double(forKey: lastScreenshotWidthKey)
        return stored.isFinite && stored >= 60 ? CGFloat(stored) : nil
    }

    static func rememberScreenshotWidth(_ width: CGFloat, defaults: UserDefaults = .standard) {
        guard width.isFinite, width >= 60 else { return }
        defaults.set(Double(width), forKey: lastScreenshotWidthKey)
    }

    /// Computes screenshot insertion size preserving natural aspect ratio (#6).
    /// First time uses the default sheet ratio; after the user resizes a video
    /// screenshot, subsequent screenshots reuse that width (clamped to sheet).
    static func fittedScreenshotSize(natural: CGSize, sheet: CGSize, rememberedWidth: CGFloat?) -> CGSize {
        guard natural.width > 0, natural.height > 0 else { return natural }
        if let rememberedWidth, rememberedWidth.isFinite, rememberedWidth >= 60 {
            let maxWidth = max(60, sheet.width * 0.90)
            let maxHeight = max(60, sheet.height * 0.85)
            let clampedWidth = min(max(rememberedWidth, 60), maxWidth)
            let aspect = natural.height / natural.width
            var width = clampedWidth
            var height = width * aspect
            if height > maxHeight {
                height = maxHeight
                width = height / aspect
            }
            return CGSize(width: width.rounded(), height: height.rounded())
        }
        let fit = min(sheet.width * 0.52 / natural.width, sheet.height * 0.36 / natural.height)
        return CGSize(width: (natural.width * fit).rounded(),
                      height: (natural.height * fit).rounded())
    }

    private static func upperLeft(_ item: PageItem) -> CGPoint {
        let c = abs(cos(item.rotation)), s = abs(sin(item.rotation))
        return CGPoint(x: item.center.x - (item.size.width * c + item.size.height * s) / 2,
                       y: item.center.y - (item.size.width * s + item.size.height * c) / 2)
    }

    /// One-point buckets keep inference near-linear, even scanning a page with
    /// hundreds of timestamps. Check neighboring buckets for rounding at edges.
    private struct LegacyCell: Hashable {
        let x: CGFloat
        let y: CGFloat

        init(_ corner: CGPoint) {
            x = floor(corner.x)
            y = floor(corner.y)
        }

        var neighbors: Set<Self> {
            var cells: Set<Self> = []
            for dx in -1...1 {
                for dy in -1...1 {
                    cells.insert(Self(CGPoint(x: x + CGFloat(dx), y: y + CGFloat(dy))))
                }
            }
            return cells
        }
    }

    private static func chipAnchor(_ chip: PageItem) -> CGPoint {
        let left = upperLeft(chip)
        return CGPoint(x: left.x, y: left.y + chip.size.height + 2)
    }

    private static func legacyGeometry(chip: PageItem, shot: PageItem) -> Bool {
        guard abs(chip.rotation) < 0.0001, abs(shot.rotation) < 0.0001 else { return false }
        let left = chipAnchor(chip), other = upperLeft(shot)
        return abs(left.x - other.x) < 0.01 && abs(left.y - other.y) < 0.01
    }
}
