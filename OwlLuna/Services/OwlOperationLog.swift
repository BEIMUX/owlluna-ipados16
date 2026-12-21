import Foundation

/// J08 保存、迁移与故障注入：追加式操作日志（带序号）、启动回放、
/// 逐级迁移到临时副本、注入点、磁盘满/只读不假成功、索引重建、
/// 附件缺失占位与重新定位。纯 Foundation，Verification 用同一文件格式
/// 做故障注入测试（python 镜像读写同一 JSONL）。

struct OwlLogEntry: Sendable, Equatable {
    var seq: Int
    var kind: String
    /// 载荷 JSON 文本（调用方自己的命令编码）。
    var payload: String
    var atMs: Int64

    var line: String {
        let object: [String: Any] = ["seq": seq, "kind": kind,
                                     "payload": payload, "atMs": atMs]
        let data = (try? JSONSerialization.data(withJSONObject: object,
                                                options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    init(seq: Int, kind: String, payload: String, atMs: Int64) {
        self.seq = seq
        self.kind = kind
        self.payload = payload
        self.atMs = atMs
    }

    init?(line: String) {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let seq = object["seq"] as? Int,
              let kind = object["kind"] as? String,
              let payload = object["payload"] as? String else { return nil }
        self.seq = seq
        self.kind = kind
        self.payload = payload
        atMs = (object["atMs"] as? NSNumber)?.int64Value ?? 0
    }
}

enum OwlStorageFailure: Error, Sendable, Equatable {
    case diskFull
    case readOnlyDirectory
    case io(String)
    /// 给用户的可操作文案：必须能重试或另存，禁止假成功（J08）。
    var userMessage: String {
        switch self {
        case .diskFull: return "磁盘空间不足，没保存上。清出空间后重试，或另存副本。"
        case .readOnlyDirectory: return "这个位置不能写，没保存上。换个位置另存，或改权限后重试。"
        case .io(let detail): return "保存失败（\(detail)），重试或另存副本。"
        }
    }
}

/// 故障注入点（J08）：分别在写附件后、日志未完整时、快照替换前、
/// 替换后未裁日志时停进程。测试把 hook 设为抛错/截断来模拟。
enum OwlFaultPoint: String, Sendable, CaseIterable {
    case afterAttachmentWrite
    case duringLogAppend
    case beforeSnapshotSwap
    case afterSnapshotSwapBeforeTrim
}

final class OwlOperationLog {
    let fileURL: URL
    private(set) var nextSeq: Int
    /// 注入 hook：返回 true 表示在此点模拟崩溃（抛错且不继续）。
    var faultHook: ((OwlFaultPoint) -> Bool)?

    init(fileURL: URL) {
        self.fileURL = fileURL
        nextSeq = (Self.readEntries(at: fileURL).entries.map(\.seq).max() ?? 0) + 1
    }

    /// 追加一条带序号的事务日志；耐久写入成功后才返回（调用方据此标已保存）。
    @discardableResult
    func append(kind: String, payload: String) throws -> OwlLogEntry {
        if faultHook?(.duringLogAppend) == true {
            // 模拟日志未完整：写半行就停，恢复时这条进隔离区。
            try writeRaw(String(OwlLogEntry(seq: nextSeq, kind: kind, payload: payload,
                                            atMs: Self.nowMs).line.prefix(17)))
            throw OwlStorageFailure.io("注入故障：日志未完整")
        }
        let entry = OwlLogEntry(seq: nextSeq, kind: kind, payload: payload, atMs: Self.nowMs)
        try writeRaw(entry.line + "\n")
        nextSeq += 1
        return entry
    }

    private func writeRaw(_ text: String) throws {
        let data = Data(text.utf8)
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                let handle = try FileHandle(forWritingTo: fileURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
                try handle.synchronize()
            } else {
                try data.write(to: fileURL, options: [.atomic])
            }
        } catch {
            throw Self.mapError(error)
        }
    }

    static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    static func mapError(_ error: Error) -> OwlStorageFailure {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileWriteOutOfSpaceError {
            return .diskFull
        }
        if ns.domain == NSCocoaErrorDomain,
           [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(ns.code) {
            return .readOnlyDirectory
        }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOSPC) { return .diskFull }
        if ns.domain == NSPOSIXErrorDomain,
           [Int(EACCES), Int(EROFS)].contains(ns.code) { return .readOnlyDirectory }
        return .io(ns.localizedDescription)
    }

    /// 读全部条目：完整行按序号排序；截断尾记录单独隔离（保留原件与诊断）。
    static func readEntries(at url: URL) -> (entries: [OwlLogEntry], quarantined: [String]) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ([], [])
        }
        var entries: [OwlLogEntry] = []
        var quarantined: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if let entry = OwlLogEntry(line: String(line)) {
                entries.append(entry)
            } else {
                quarantined.append(String(line))
            }
        }
        entries.sort { $0.seq < $1.seq }
        return (entries, quarantined)
    }

    /// 启动回放：从最近完整快照的序号之后，按递增序号回放；
    /// 已包含的序号忽略；每个已确认操作出现且只出现一次（去重同序号）。
    static func replay(entries: [OwlLogEntry], afterSeq snapshotSeq: Int) -> [OwlLogEntry] {
        var seen: Set<Int> = []
        return entries
            .filter { $0.seq > snapshotSeq }
            .sorted { $0.seq < $1.seq }
            .filter { seen.insert($0.seq).inserted }
    }

    /// 快照合并后裁日志：只留快照序号之后的条目。替换后未裁就崩溃也无妨，
    /// 回放会忽略已包含序号（注入点 afterSnapshotSwapBeforeTrim）。
    func trim(throughSeq seq: Int) throws {
        if faultHook?(.afterSnapshotSwapBeforeTrim) == true {
            throw OwlStorageFailure.io("注入故障：快照已替换、日志未裁")
        }
        let kept = Self.readEntries(at: fileURL).entries.filter { $0.seq > seq }
        let text = kept.map { $0.line + "\n" }.joined()
        do {
            try Data(text.utf8).write(to: fileURL, options: [.atomic])
        } catch {
            throw Self.mapError(error)
        }
    }
}

/// 逐级迁移到临时副本（J08）：每级在临时副本上做，检查对象数/链接/
/// 媒体清单/可打开性再切换；保留旧版本回滚；未来版本只读不覆盖未知字段。
enum OwlMigration {
    struct Check: Sendable {
        var objectCount: Int
        var linkCount: Int
        var mediaCount: Int
        var openable: Bool
    }

    enum Outcome: Sendable, Equatable {
        case migrated(from: Int, to: Int)
        case alreadyCurrent(Int)
        /// 未来版本：只读打开，不迁移、不覆盖未知字段。
        case futureVersionReadOnly(Int)
        case failed(String)
    }

    /// steps[i] 把 schema i 迁到 i+1（在临时目录上执行）。
    static func migrate(directory: URL, currentSchema: Int, targetSchema: Int,
                        steps: [Int: (URL) throws -> Void],
                        check: (URL) -> Check) -> Outcome {
        if currentSchema > targetSchema { return .futureVersionReadOnly(currentSchema) }
        if currentSchema == targetSchema { return .alreadyCurrent(currentSchema) }
        let fm = FileManager.default
        let temp = directory.deletingLastPathComponent()
            .appendingPathComponent(directory.lastPathComponent + ".migrating-\(UUID().uuidString)")
        let backup = directory.deletingLastPathComponent()
            .appendingPathComponent(directory.lastPathComponent + ".pre-migration-v\(currentSchema)")
        do {
            try fm.copyItem(at: directory, to: temp)
            var schema = currentSchema
            while schema < targetSchema {
                guard let step = steps[schema] else {
                    try? fm.removeItem(at: temp)
                    return .failed("缺少从版本 \(schema) 迁移的步骤，原件未动")
                }
                try step(temp)
                schema += 1
                let result = check(temp)
                guard result.openable else {
                    try? fm.removeItem(at: temp)
                    return .failed("迁移到版本 \(schema) 后打不开，原件未动")
                }
            }
            // 校验通过才切换；旧版本保留为回滚副本。
            if fm.fileExists(atPath: backup.path) { try fm.removeItem(at: backup) }
            try fm.moveItem(at: directory, to: backup)
            do {
                try fm.moveItem(at: temp, to: directory)
            } catch {
                try? fm.moveItem(at: backup, to: directory)
                throw error
            }
            return .migrated(from: currentSchema, to: targetSchema)
        } catch {
            try? fm.removeItem(at: temp)
            return .failed("迁移失败，原件未动：\((error as NSError).localizedDescription)")
        }
    }
}

/// 库索引重建与附件缺失（J08）：索引损坏从工程清单重建，
/// 禁止按同名覆盖另一文档；附件缺失给占位 + 重新定位候选。
enum OwlLibraryRecovery {
    struct ManifestHead: Sendable, Equatable {
        var documentID: UUID
        var title: String
        var relativePath: String
    }

    /// 扫工程根下每个子目录的 manifest.json 头，重建索引条目。
    /// 同名标题不合并：以 documentID 为键。
    static func rebuildIndex(libraryRoot: URL) -> [ManifestHead] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: libraryRoot, includingPropertiesForKeys: nil) else { return [] }
        var heads: [ManifestHead] = []
        var seenIDs: Set<UUID> = []
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let manifest = child.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifest),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let idText = object["id"] as? String,
                  let id = UUID(uuidString: idText),
                  seenIDs.insert(id).inserted else { continue }
            heads.append(ManifestHead(documentID: id,
                                      title: object["title"] as? String ?? child.lastPathComponent,
                                      relativePath: child.lastPathComponent))
        }
        return heads
    }

    /// 附件缺失：返回占位说明与同名/同大小的重新定位候选。
    static func missingAttachment(named name: String, in project: URL,
                                  searchRoots: [URL]) -> (placeholder: String, candidates: [URL]) {
        let expected = project.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: expected.path) {
            return ("", [expected])
        }
        var candidates: [URL] = []
        for root in searchRoots {
            guard let walker = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.lastPathComponent == expected.lastPathComponent {
                candidates.append(url)
            }
        }
        return ("附件「\(expected.lastPathComponent)」找不到了，点这里重新定位", candidates)
    }
}

/// 保存路径旁路日志 (J, Services side): a best-effort append-only sidecar
/// for save/export/backup/sync outcomes. It never blocks or fails the
/// operation it records, and it is diagnostic only — never a source of
/// truth for content. Document saves keep their per-package log; this is
/// the Services-level trail beside it.
enum OwlSaveLog {
    private static let lock = NSLock()

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appending(path: "OwlLuna", directoryHint: .isDirectory)
            .appending(path: "owl-save-log.jsonl")
    }

    static func log(kind: String, detail: String) {
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let log = OwlOperationLog(fileURL: url)
        _ = try? log.append(kind: kind, payload: detail)
        // Keep the trail bounded: trim to the newest 200 entries.
        let entries = OwlOperationLog.readEntries(at: url).entries
        if entries.count > 200, let cutoff = entries.dropLast(200).last {
            try? log.trim(throughSeq: cutoff.seq)
        }
    }

    static func logFailure(kind: String, error: Error) {
        log(kind: kind + ".failed",
            detail: OwlOperationLog.mapError(error).userMessage
                + " (" + error.localizedDescription + ")")
    }
}
