import Foundation

/// A self-contained symbol: every object (structure and connectors kept),
/// the image assets they need as data, and optionally ink strokes.
/// Placing it makes fresh copies with new IDs, grouped, connectors
/// rebound inside the copy — never a flattened picture.
struct OwlSymbolPack: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var itemJSONs: [String] = []
    /// file name -> base64 data, copied in at save time.
    var assets: [String: String] = [:]
    /// PKDrawing data, base64, for ink symbols.
    var inkBase64: String?
    var createdAt = Date.now

    var thumbnailPNG: Data?
    var notebook: UUID?
    var favorite: Bool?

    var objectCount: Int { itemJSONs.count }
    var hasInk: Bool { inkBase64 != nil }
}

/// One transaction per library operation. Preserve the old Codable keys for
/// sync and migrate the defaults blob only after a successful atomic write.
final class OwlSymbolArchive: @unchecked Sendable {
    private let lock = NSLock()
    private let file: URL
    private let defaults: UserDefaults
    private let key = "owlSymbolPacks"
    private var cache: [OwlSymbolPack]?

    init(directory: URL, defaults: UserDefaults = .standard) {
        file = directory.appendingPathComponent("symbols.json")
        self.defaults = defaults
    }

    private func load() throws -> [OwlSymbolPack] {
        if let cache { return cache }
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            guard let legacy = defaults.data(forKey: key) else { return [] }
            data = legacy
        }
        let list = try JSONDecoder().decode([OwlSymbolPack].self, from: data)
        guard Set(list.map(\.id)).count == list.count else { throw OwlClipFailure.invalid }
        cache = list
        return list
    }

    func read() throws -> [OwlSymbolPack] {
        lock.lock()
        defer { lock.unlock() }
        return try load()
    }

    @discardableResult
    func edit(_ change: (inout [OwlSymbolPack]) throws -> Void) throws -> [OwlSymbolPack] {
        lock.lock()
        defer { lock.unlock() }
        var list = try load()
        try change(&list)
        guard Set(list.map(\.id)).count == list.count else { throw OwlClipFailure.invalid }
        let data = try JSONEncoder().encode(list)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        cache = list
        defaults.removeObject(forKey: key)
        return list
    }

    func replace(_ expected: [OwlSymbolPack], with merged: [OwlSymbolPack]) throws {
        try edit {
            guard $0 == expected else { throw CocoaError(.fileWriteFileExists) }
            $0 = merged
        }
    }

    enum Change: Sendable {
        case rename(String), favorite, remove, swap(UUID)
    }

    func update(_ id: UUID, _ change: Change) throws -> [OwlSymbolPack] {
        try edit { list in
            guard let i = list.firstIndex(where: { $0.id == id }) else { throw OwlClipFailure.unavailable }
            switch change {
            case .remove: list.remove(at: i)
            case .favorite: list[i].favorite = list[i].favorite != true
            case .rename(let name):
                let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { throw OwlClipFailure.invalid }
                list[i].name = title
            case .swap(let other):
                guard let j = list.firstIndex(where: { $0.id == other }) else { throw OwlClipFailure.unavailable }
                list.swapAt(i, j)
            }
        }
    }
}

/// One affine map for the whole selection, including handwriting outside
/// the object bounds. Keep a margin for large symbols, never enlarge.
struct OwlSymbolLayout {
    let scale: CGFloat
    let tx: CGFloat
    let ty: CGFloat

    init?(bounds: CGRect, visible: CGRect, point: CGPoint, fit: CGRect? = nil, autoScale: Bool = true) {
        guard !bounds.isNull, !visible.isEmpty, !visible.isNull,
              [bounds.width, bounds.height, bounds.midX, bounds.midY, visible.width, visible.height,
               visible.midX, visible.midY, point.x, point.y].allSatisfy(\.isFinite) else { return nil }
        if let fit, !fit.isEmpty, !fit.isNull {
            scale = min(fit.width / max(bounds.width, 1), fit.height / max(bounds.height, 1))
            tx = fit.midX - bounds.midX * scale
            ty = fit.midY - bounds.midY * scale
            guard scale > 0, scale.isFinite, tx.isFinite, ty.isFinite else { return nil }
            return
        }
        if !autoScale {
            scale = 1
            tx = point.x - bounds.midX
            ty = point.y - bounds.midY
            return
        }
        let factor = min(1, visible.width * 0.9 / max(bounds.width, 1),
                         visible.height * 0.9 / max(bounds.height, 1))
        let dx = bounds.width * factor / 2, dy = bounds.height * factor / 2
        scale = factor
        tx = min(max(point.x, visible.minX + dx), visible.maxX - dx) - bounds.midX * factor
        ty = min(max(point.y, visible.minY + dy), visible.maxY - dy) - bounds.midY * factor
        guard factor > 0, tx.isFinite, ty.isFinite else { return nil }
    }

    func map(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x * scale + tx, y: p.y * scale + ty)
    }
}
