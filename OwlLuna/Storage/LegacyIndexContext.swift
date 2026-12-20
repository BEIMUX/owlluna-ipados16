import Combine
import Foundation
import SwiftUI

/// These records are a cache; notebook and folder packages remain the source of truth.
final class NotebookRecord: Identifiable, Codable, ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    private(set) var id: UUID
    var title = "" { didSet { if oldValue != title { objectWillChange.send() } } }
    var createdAt = Date() { didSet { if oldValue != createdAt { objectWillChange.send() } } }
    var modifiedAt = Date() { didSet { if oldValue != modifiedAt { objectWillChange.send() } } }
    var lastOpenedAt: Date? { didSet { if oldValue != lastOpenedAt { objectWillChange.send() } } }
    var pageCount = 0 { didSet { if oldValue != pageCount { objectWillChange.send() } } }
    var currentPage = 0 { didSet { if oldValue != currentPage { objectWillChange.send() } } }
    var isFavorite = false { didSet { if oldValue != isFavorite { objectWillChange.send() } } }
    var deletedAt: Date? { didSet { if oldValue != deletedAt { objectWillChange.send() } } }
    var coverStyleRaw = CoverStyle.cloth.rawValue { didSet { if oldValue != coverStyleRaw { objectWillChange.send() } } }
    var clothRaw = ClothColor.slate.rawValue { didSet { if oldValue != clothRaw { objectWillChange.send() } } }
    var inksRaw = "teal,blue" { didSet { if oldValue != inksRaw { objectWillChange.send() } } }
    var coverSeed = 0 { didSet { if oldValue != coverSeed { objectWillChange.send() } } }
    var firstPageID: UUID? { didSet { if oldValue != firstPageID { objectWillChange.send() } } }
    var firstPageInkHash: String? { didSet { if oldValue != firstPageInkHash { objectWillChange.send() } } }
    var firstPageThumbKey: String? { didSet { if oldValue != firstPageThumbKey { objectWillChange.send() } } }
    var firstPageIsPDF = false { didSet { if oldValue != firstPageIsPDF { objectWillChange.send() } } }
    var isReadOnly = false { didSet { if oldValue != isReadOnly { objectWillChange.send() } } }
    var issueCount = 0 { didSet { if oldValue != issueCount { objectWillChange.send() } } }
    var indexedAt = Date.distantPast { didSet { if oldValue != indexedAt { objectWillChange.send() } } }
    var isLocked = false { didSet { if oldValue != isLocked { objectWillChange.send() } } }
    var tagsRaw = "" { didSet { if oldValue != tagsRaw { objectWillChange.send() } } }
    var pageTagsRaw = "" { didSet { if oldValue != pageTagsRaw { objectWillChange.send() } } }
    var manifestDate: Date? { didSet { if oldValue != manifestDate { objectWillChange.send() } } }
    var isJournal = false { didSet { if oldValue != isJournal { objectWillChange.send() } } }

    fileprivate var folderID: UUID?
    weak var folder: FolderRecord? {
        didSet {
            if oldValue !== folder {
                objectWillChange.send()
                oldValue?.members[id] = nil
                folder?.members[id] = self
            }
            folderID = folder?.id
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, title, createdAt, modifiedAt, lastOpenedAt, pageCount, currentPage, isFavorite, deletedAt
        case coverStyleRaw, clothRaw, inksRaw, coverSeed, firstPageID, firstPageInkHash, firstPageThumbKey
        case firstPageIsPDF, isReadOnly, issueCount, indexedAt, isLocked, tagsRaw, pageTagsRaw, manifestDate, isJournal
        case folderID
    }

    init(id: UUID) { self.id = id }
}

final class FolderRecord: Identifiable, Codable {
    private(set) var id: UUID
    var name = ""
    var clothRaw = ClothColor.slate.rawValue
    var createdAt = Date()
    var sortIndex = 0
    var parentID: UUID?
    fileprivate var members: [UUID: NotebookRecord] = [:]
    var notebooks: [NotebookRecord]? { Array(members.values) }

    enum CodingKeys: String, CodingKey { case id, name, clothRaw, createdAt, sortIndex, parentID }
    init(id: UUID) { self.id = id }
}

final class NotebookSearchText: Codable {
    private(set) var notebookID: UUID
    var text: String
    init(notebookID: UUID, text: String) { self.notebookID = notebookID; self.text = text }
}

fileprivate struct IndexRecords: Codable {
    var notebooks = [NotebookRecord]()
    var folders = [FolderRecord]()
    var texts = [NotebookSearchText]()
}

/// A lock protects the committed value, not mutable records. Each context decodes its own snapshot.
/// Only the main context writes in the app; separately opened readers never see partial mutations.
final class ModelContainer: @unchecked Sendable {
    private let url: URL?
    private let lock = NSLock()
    private var data: Data?
    private var revision: UInt = 0

    @MainActor lazy var mainContext = ModelContext(self)

    init() { url = nil }

    init(store: URL) throws {
        url = store
        do {
            let bytes = try Data(contentsOf: store)
            _ = try JSONDecoder().decode(IndexRecords.self, from: bytes)
            data = bytes
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            data = nil
        }
    }

    fileprivate func snapshot() -> (data: Data?, revision: UInt) {
        lock.lock()
        defer { lock.unlock() }
        return (data, revision)
    }

    fileprivate func save(_ records: IndexRecords, revision expected: UInt) throws -> UInt {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(records)
        lock.lock()
        defer { lock.unlock() }
        guard revision == expected else { throw IndexWriteError.stale }
        if data != bytes, let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url, options: .atomic)
        }
        if data != bytes {
            data = bytes
            revision &+= 1
        }
        return revision
    }

    private enum IndexWriteError: Error { case stale }
}

struct SortDescriptor<Record> {
    let precedes: (Record, Record) -> Bool
    init<Key: Comparable>(_ key: KeyPath<Record, Key>) {
        precedes = { $0[keyPath: key] < $1[keyPath: key] }
    }
}

struct FetchDescriptor<Record> {
    var predicate: ((Record) -> Bool)?
    var sortBy: [SortDescriptor<Record>]
    var fetchLimit: Int?

    init(predicate: ((Record) -> Bool)? = nil, sortBy: [SortDescriptor<Record>] = []) {
        self.predicate = predicate
        self.sortBy = sortBy
    }
}

/// Object identity is stable for the lifetime of one context, like the original main-library context.
/// Do not transfer a context across concurrent executors; pass the container and open a fresh one instead.
final class ModelContext: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    let container: ModelContainer
    private var revision: UInt
    private var notebooks: [UUID: NotebookRecord]
    private var folders: [UUID: FolderRecord]
    private var texts: [UUID: NotebookSearchText]

    init(_ container: ModelContainer) {
        self.container = container
        let snapshot = container.snapshot()
        revision = snapshot.revision
        let loaded = snapshot.data.flatMap { try? JSONDecoder().decode(IndexRecords.self, from: $0) } ?? IndexRecords()
        notebooks = Dictionary(loaded.notebooks.map { ($0.id, $0) }, uniquingKeysWith: { _, rhs in rhs })
        folders = Dictionary(loaded.folders.map { ($0.id, $0) }, uniquingKeysWith: { _, rhs in rhs })
        texts = Dictionary(loaded.texts.map { ($0.notebookID, $0) }, uniquingKeysWith: { _, rhs in rhs })
        for record in notebooks.values {
            if let id = record.folderID { record.folder = folders[id] }
        }
    }

    func insert(_ row: NotebookRecord) {
        if let former = notebooks.updateValue(row, forKey: row.id), former !== row {
            let folder = row.folder
            former.folder = nil
            folder?.members[row.id] = row
        }
    }

    func insert(_ row: FolderRecord) {
        if let former = folders.updateValue(row, forKey: row.id), former !== row {
            for notebook in Array(former.members.values) { notebook.folder = row }
        }
    }

    func insert(_ row: NotebookSearchText) { texts[row.notebookID] = row }

    func delete(_ row: NotebookRecord) {
        if let removed = notebooks.removeValue(forKey: row.id) { removed.folder = nil }
    }

    func delete(_ row: FolderRecord) {
        if let removed = folders.removeValue(forKey: row.id) {
            for notebook in Array(removed.members.values) { notebook.folder = nil }
        }
    }

    func delete(_ row: NotebookSearchText) { texts[row.notebookID] = nil }

    func notebook(_ id: UUID) -> NotebookRecord? { notebooks[id] }
    func folder(_ id: UUID) -> FolderRecord? { folders[id] }
    func searchText(_ id: UUID) -> NotebookSearchText? { texts[id] }

    func fetchCount<Record>(_ descriptor: FetchDescriptor<Record>) throws -> Int {
        try fetch(descriptor).count
    }

    func fetch<Record>(_ descriptor: FetchDescriptor<Record>) throws -> [Record] {
        var result: [Record]
        if Record.self == NotebookRecord.self { result = notebooks.values.compactMap { $0 as? Record } }
        else if Record.self == FolderRecord.self { result = folders.values.compactMap { $0 as? Record } }
        else if Record.self == NotebookSearchText.self { result = texts.values.compactMap { $0 as? Record } }
        else { result = [] }
        if let predicate = descriptor.predicate { result = result.filter(predicate) }
        if !descriptor.sortBy.isEmpty {
            result.sort { left, right in
                for rule in descriptor.sortBy {
                    if rule.precedes(left, right) { return true }
                    if rule.precedes(right, left) { return false }
                }
                return false
            }
        }
        if let limit = descriptor.fetchLimit { return Array(result.prefix(max(0, limit))) }
        return result
    }

    func save() throws {
        let snapshot = IndexRecords(
            notebooks: notebooks.values.sorted { $0.id.uuidString < $1.id.uuidString },
            folders: folders.values.sorted { $0.id.uuidString < $1.id.uuidString },
            texts: texts.values.sorted { $0.notebookID.uuidString < $1.notebookID.uuidString }
        )
        // The live context is installed and observed only on the main actor.
        // Readers open independent contexts and do not save.
        defer { objectWillChange.send() }
        revision = try container.save(snapshot, revision: revision)
    }
}

/// Query adapter for the original shelf, tabs, and picker views. Their layouts are unchanged.
@MainActor @propertyWrapper
struct IndexQuery<Record>: DynamicProperty {
    @EnvironmentObject private var context: ModelContext
    private let descriptor: FetchDescriptor<Record>

    init(filter: ((Record) -> Bool)? = nil) {
        descriptor = FetchDescriptor(predicate: filter)
    }

    init<Value: Comparable>(filter: ((Record) -> Bool)? = nil, sort: KeyPath<Record, Value>) {
        descriptor = FetchDescriptor(predicate: filter, sortBy: [SortDescriptor(sort)])
    }

    var wrappedValue: [Record] { (try? context.fetch(descriptor)) ?? [] }
}
