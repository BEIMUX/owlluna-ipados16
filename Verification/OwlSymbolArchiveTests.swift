import Foundation

@main
struct OwlSymbolArchiveTests {
    static func main() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        func archive() -> OwlSymbolArchive { OwlSymbolArchive(directory: directory, defaults: defaults) }
        let key = "owlSymbolPacks"
        let a = OwlSymbolPack(name: "旧符号", itemJSONs: ["a", "b"], assets: ["x.png":"AQ=="])
        let old = try JSONEncoder().encode([a])
        defaults.set(old, forKey: key)
        let library = archive()
        let initial = try library.read()
        precondition(initial == [a] && initial.first?.favorite == nil)
        let b = OwlSymbolPack(name: "新符号", inkBase64: "Ag==", thumbnailPNG: Data([3]), notebook: UUID())
        try library.edit { $0.insert(b, at: 0) }
        precondition(defaults.object(forKey: key) == nil)
        let migrated = try archive().read()
        precondition(migrated == [b, a])
        _ = try library.update(a.id, .favorite)
        _ = try library.update(b.id, .rename(" 修改后 "))
        _ = try library.update(a.id, .swap(b.id))
        do { try library.replace(migrated, with: []); fatalError("stale sync") } catch {}
        do { try library.edit { $0.append(a) }; fatalError("duplicate ID") } catch {}
        let modified = try archive().read()
        precondition(modified.map(\.id) == [a.id, b.id])
        precondition(modified[0].favorite == true && modified[0].assets == a.assets)
        precondition(modified[1].name == "修改后" && modified[1].inkBase64 == b.inkBase64)
        _ = try library.update(a.id, .remove)
        let remaining = try archive().read()
        precondition(remaining.count == 1 && remaining.first?.id == b.id)
        let file = directory.appendingPathComponent("symbols.json")
        let bad = Data("invalid".utf8)
        try bad.write(to: file)
        do { try archive().edit { $0.append(a) }; fatalError("corrupt archive overwritten") } catch {}
        let unchanged = try Data(contentsOf: file)
        precondition(unchanged == bad)
        let bounds = CGRect(x: -100, y: 50, width: 1000, height: 300)
        let screen = CGRect(x: 110, y: 200, width: 500, height: 400)
        let centre = CGPoint(x: screen.midX, y: screen.midY)
        let transform = OwlSymbolLayout(bounds: bounds, visible: screen, point: centre)!
        precondition(transform.scale == 0.45)
        precondition(transform.map(CGPoint(x: bounds.midX, y: bounds.midY)) == centre)
        let text = transform.map(CGPoint(x: 100, y: 100))
        let ink = transform.map(CGPoint(x: 300, y: 200))
        precondition(ink.x - text.x == 90 && ink.y - text.y == 45)
        let edge = OwlSymbolLayout(bounds: CGRect(x: 0, y: 0, width: 50, height: 50),
                                   visible: screen, point: .zero)!
        precondition(edge.scale == 1 && edge.map(.zero) == screen.origin)
        precondition(OwlSymbolLayout(bounds: .null, visible: screen, point: .zero) == nil)
        precondition(OwlSymbolLayout(bounds: bounds, visible: .zero, point: .zero) == nil)
        precondition(OwlSymbolLayout(bounds: bounds, visible: screen, point: CGPoint(x: CGFloat.nan, y: 1)) == nil)
        print("Symbol archive migration, edits, data protection and shared geometry passed")
    }
}
