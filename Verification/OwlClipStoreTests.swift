import Foundation

@main
struct OwlClipStoreTests {
    struct Legacy: Codable {
        let id: UUID
        let name: String
        let itemJSONs: [String]
        let assets: [String: String]
        let inkBase64: String?
        let createdAt: Date
    }

    static func main() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "OwlClipStoreTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? manager.removeItem(at: root)
        }
        let payload = Data([0, 1, 2, 255])
        let saved = OwlClip(name: "旧剪辑", itemJSON: ["old"], thumbnailPNG: payload)
        let legacy = Legacy(id: UUID(), name: "从历史移入", itemJSONs: ["legacy"],
                            assets: ["test.png": payload.base64EncodedString(), "movie.mov": payload.base64EncodedString()],
                            inkBase64: payload.base64EncodedString(), createdAt: Date())
        defaults.set(try JSONEncoder().encode([saved]), forKey: "owlClipLibrary")
        defaults.set(try JSONEncoder().encode([legacy]), forKey: "owlClipHistory")
        defaults.set(1, forKey: "owlClipCapacity")
        let shelf = OwlClipStore(directory: root)
        let first = try await shelf.open(defaultsSuite: suite)
        precondition(first.capacity == 1 && first.cards.count == 2)
        precondition(first.list(history: true).first?.containsMovie == true)
        precondition(first.list(history: false).first?.thumbnailPNG == payload)
        let old = try await shelf.read(legacy.id)
        precondition(old.inkData == payload && old.resources?["test.png"] == payload)
        precondition(defaults.data(forKey: "owlClipHistory") == nil)
        _ = try await shelf.apply(.promote(legacy.id))
        _ = try await shelf.apply(.rename(legacy.id, "  重命名后  "))
        let renamed = try await shelf.read(legacy.id)
        precondition(renamed.name == "重命名后")
        let a = OwlClip(name: "笔迹", itemJSON: [], version: 1, inkData: payload)
        let b = OwlClip(name: "混合", itemJSON: ["shot", "tag"], version: 1, notebook: UUID(),
                        inkData: payload, resources: ["shot.png": payload])
        _ = try await shelf.add(a, history: true)
        let latest = try await shelf.add(b, history: true)
        precondition(latest.list(history: true).map(\.id) == [b.id])
        precondition(latest.list(history: false).map(\.id) == [legacy.id, saved.id])
        precondition(!manager.fileExists(atPath: root.appendingPathComponent(a.id.uuidString + ".clip").path))
        do { _ = try await shelf.read(a.id); preconditionFailure() } catch OwlClipFailure.unavailable {}
        do { _ = try await shelf.add(b, history: true); preconditionFailure() } catch OwlClipFailure.invalid {}
        do {
            _ = try await shelf.add(OwlClip(name: "future", itemJSON: ["item"], version: 2), history: true)
            preconditionFailure()
        } catch OwlClipFailure.invalid {}
        let reloaded = OwlClipStore(directory: root)
        let restored = try await reloaded.read(b.id)
        precondition(restored.resources == b.resources && restored.notebook == b.notebook && restored.inkData == b.inkData)
        let capacity = try await reloaded.apply(.capacity(2))
        precondition(capacity.capacity == 2)
        _ = try await reloaded.add(a, history: true)
        let smaller = try await reloaded.apply(.capacity(1))
        precondition(smaller.list(history: true).map(\.id) == [a.id])
        let emptyHistory = try await reloaded.apply(.clear(history: true))
        precondition(emptyHistory.cards.count == 2 && !emptyHistory.cards.contains(where: { $0.history }))
        _ = try await reloaded.apply(.remove(legacy.id))
        let stillSaved = try await reloaded.read(saved.id)
        precondition(stillSaved.itemJSON == ["old"])
        let bookImage = root.appendingPathComponent("source.png")
        try payload.write(to: bookImage)
        let symlink = root.appendingPathComponent("alias.png")
        try manager.createSymbolicLink(at: symlink, withDestinationURL: bookImage)
        precondition(OwlClipStore.asset("source.png", in: root) != nil)
        precondition(OwlClipStore.asset("alias.png", in: root) == nil)
        for path in ["", ".", "..", "a/b", "a\\b", "\u{0}", "../source.png"] {
            precondition(!OwlClipStore.simpleName(path))
        }
        _ = try await reloaded.apply(.clear(history: false))
        let bytes = try Data(contentsOf: bookImage)
        precondition(bytes == payload)
        // A failed migration must leave both legacy arrays intact.
        defaults.set(Data([255]), forKey: "owlClipLibrary")
        let damaged = OwlClipStore(directory: root.appendingPathComponent("broken"))
        do { _ = try await damaged.open(defaultsSuite: suite); preconditionFailure() } catch is DecodingError {}
        precondition(defaults.data(forKey: "owlClipLibrary") == Data([255]))
        print("PASS: saved clips and history migration, full payload reload, trim, promotion, cleanup, invalid data and unsafe paths")
    }
}
