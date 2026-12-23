import Foundation

/// The first five keys are the original saved-clip format. A missing
/// version means an older, reference-only entry, never an empty selection.
struct OwlClip: Identifiable, Codable, Sendable {
    var id = UUID()
    var name: String
    var itemJSON: [String]
    var thumbnailPNG: Data?
    var savedAt = Date()
    var version: Int?
    var notebook: UUID?
    var inkData: Data?
    var resources: [String: Data]?
}

struct OwlClipCard: Codable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var savedAt: Date
    var thumbnailPNG: Data?
    var history: Bool
    var containsMovie: Bool?
}

struct OwlClipIndex: Codable, Sendable {
    var cards: [OwlClipCard] = []
    var capacity = 5

    func list(history: Bool) -> [OwlClipCard] { cards.filter { $0.history == history } }

    mutating func trim(to value: Int) {
        capacity = min(50, max(1, value))
        var remaining = capacity
        cards.removeAll { card in
            guard card.history else { return false }
            remaining -= 1
            return remaining < 0
        }
    }
}

enum OwlClipFailure: LocalizedError {
    case invalid, unavailable, tooLarge, destination
    var errorDescription: String? {
        switch self {
        case .invalid: return "剪辑数据不完整或版本不支持，未覆盖原内容"
        case .unavailable: return "剪辑已移除，请重新选择"
        case .tooLarge: return "剪辑超过 32 MB，请缩小选区后重试"
        case .destination: return "原页已切换、只读或图层不可写，未粘贴"
        }
    }
}

/// Only keep the small index in memory. Each selection has its own
/// immutable file. Nothing here writes into a notebook's assets folder.
actor OwlClipStore {
    static let maximumBytes = 32 * 1024 * 1024
    private let directory: URL
    private var indexFile: URL { directory.appendingPathComponent("index.plist") }
    private var loaded: OwlClipIndex?

    init(directory: URL) { self.directory = directory }

    static func simpleName(_ file: String) -> Bool {
        !file.isEmpty && file != "." && file != ".." && !file.contains("/")
            && !file.contains("\\") && !file.utf8.contains(0) && file.utf8.count <= 255
    }

    static func asset(_ name: String, in folder: URL) -> URL? {
        guard simpleName(name) else { return nil }
        let url = folder.appendingPathComponent(name)
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true else { return nil }
        return url
    }

    private func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".clip") }

    // E04 previously recorded a separate array of OwlSymbolPack values.
    private struct LegacyHistory: Decodable {
        let id: UUID
        let name: String
        let itemJSONs: [String]
        let assets: [String: String]
        let inkBase64: String?
        let createdAt: Date

        func converted() throws -> OwlClip {
            func bytes(_ text: String) throws -> Data {
                guard let data = Data(base64Encoded: text) else { throw OwlClipFailure.invalid }
                return data
            }
            return try OwlClip(id: id, name: name, itemJSON: itemJSONs, savedAt: createdAt,
                               inkData: inkBase64.map(bytes), resources: assets.mapValues(bytes))
        }
    }

    func open(defaultsSuite: String? = nil) throws -> OwlClipIndex {
        if let loaded { return loaded }
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        if manager.fileExists(atPath: indexFile.path) {
            let result = try PropertyListDecoder().decode(OwlClipIndex.self, from: Data(contentsOf: indexFile))
            guard Set(result.cards.map(\.id)).count == result.cards.count, (1...50).contains(result.capacity)
            else { throw OwlClipFailure.invalid }
            loaded = result
            return result
        }
        let defaults = defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        let saved = try defaults.data(forKey: "owlClipLibrary").map {
            try JSONDecoder().decode([OwlClip].self, from: $0)
        } ?? []
        let history = try defaults.data(forKey: "owlClipHistory").map {
            try JSONDecoder().decode([LegacyHistory].self, from: $0).map { try $0.converted() }
        } ?? []
        let previous = defaults.object(forKey: "owlClipCapacity") as? Int ?? 5
        // Never discard existing entries on upgrade, including old 1–4 limits
        // that were read back as 5. Trimming is an explicit user action.
        var result = OwlClipIndex(capacity: min(50, max(1, previous, history.count)))
        for clip in saved + history {
            guard !result.cards.contains(where: { $0.id == clip.id }) else { throw OwlClipFailure.invalid }
            let card = try write(clip, history: result.cards.count >= saved.count, migrating: true)
            result.cards.append(card)
        }
        // Verify every migrated payload before retiring the old defaults.
        for card in result.cards {
            let back = try PropertyListDecoder().decode(OwlClip.self, from: Data(contentsOf: file(card.id)))
            guard back.id == card.id else { throw OwlClipFailure.invalid }
        }
        try commit(result)
        defaults.removeObject(forKey: "owlClipLibrary")
        defaults.removeObject(forKey: "owlClipHistory")
        return result
    }

    private func write(_ clip: OwlClip, history: Bool, migrating: Bool = false) throws -> OwlClipCard {
        let data = try PropertyListEncoder().encode(clip)
        guard migrating || data.count <= Self.maximumBytes else { throw OwlClipFailure.tooLarge }
        try data.write(to: file(clip.id), options: .atomic)
        let movie = clip.resources?.keys.contains {
            ["mp4", "mov", "m4v"].contains(($0 as NSString).pathExtension.lowercased())
        }
        return OwlClipCard(id: clip.id, name: clip.name, savedAt: clip.savedAt,
                           thumbnailPNG: clip.thumbnailPNG, history: history, containsMovie: movie)
    }

    private func commit(_ next: OwlClipIndex) throws {
        let previous = loaded
        try PropertyListEncoder().encode(next).write(to: indexFile, options: .atomic)
        loaded = next
        let keep = Set(next.cards.map(\.id))
        for old in previous?.cards ?? [] where !keep.contains(old.id) {
            try? FileManager.default.removeItem(at: file(old.id))
        }
    }

    func read(_ id: UUID) throws -> OwlClip {
        guard let card = try open().cards.first(where: { $0.id == id }) else { throw OwlClipFailure.unavailable }
        var clip = try PropertyListDecoder().decode(OwlClip.self, from: Data(contentsOf: file(id)))
        guard clip.id == id, clip.version == nil || clip.version == 1 else { throw OwlClipFailure.invalid }
        clip.name = card.name
        return clip
    }

    func add(_ clip: OwlClip, history: Bool) throws -> OwlClipIndex {
        var next = try open()
        guard clip.version == 1, !next.cards.contains(where: { $0.id == clip.id }),
              !clip.itemJSON.isEmpty || clip.inkData?.isEmpty == false else { throw OwlClipFailure.invalid }
        let card = try write(clip, history: history)
        next.cards.insert(card, at: 0)
        if history { next.trim(to: next.capacity) }
        do { try commit(next) }
        catch {
            try? FileManager.default.removeItem(at: file(card.id))
            throw error
        }
        return next
    }

    enum Change: Sendable {
        case rename(UUID, String), promote(UUID), remove(UUID), clear(history: Bool), capacity(Int)
    }

    func apply(_ change: Change) throws -> OwlClipIndex {
        var next = try open()
        switch change {
        case .rename(let id, let text):
            let name = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
            guard !name.isEmpty, let i = next.cards.firstIndex(where: { $0.id == id })
            else { throw OwlClipFailure.invalid }
            next.cards[i].name = name
        case .promote(let id):
            guard let i = next.cards.firstIndex(where: { $0.id == id }) else { throw OwlClipFailure.unavailable }
            var card = next.cards.remove(at: i)
            card.history = false
            next.cards.insert(card, at: 0)
        case .remove(let id): next.cards.removeAll { $0.id == id }
        case .clear(let history): next.cards.removeAll { $0.history == history }
        case .capacity(let limit): next.trim(to: limit)
        }
        try commit(next)
        return next
    }
}
