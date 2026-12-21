import Foundation

/// J05 DocumentStore：actor 串行维护版本，apply 带 expectedRevision 校验；
/// J04 后台任务回前台先核对文档/修订/请求号，三者不符丢弃结果。
struct OwlDocumentChange: Sendable, Equatable {
    var revision: Int
    var dirtyPageIDs: Set<UUID>
    var label: String
}

enum OwlDocumentStoreError: Error, Sendable, Equatable {
    /// 调用方拿的修订已过期：先重取再重放，不能合并的改动显示选择（J08 冲突）。
    case revisionMismatch(expected: Int, current: Int)
    case readOnly
}

actor OwlDocumentStore {
    let documentID: UUID
    private(set) var revision: Int
    private(set) var isReadOnly: Bool
    /// 已落盘确认到的修订；低于当前修订时界面保持未保存标记（J04 会话）。
    private(set) var savedRevision: Int

    init(documentID: UUID, revision: Int = 0, isReadOnly: Bool = false) {
        self.documentID = documentID
        self.revision = revision
        self.savedRevision = revision
        self.isReadOnly = isReadOnly
    }

    var hasUnsavedChanges: Bool { savedRevision < revision }

    func setReadOnly(_ readOnly: Bool) { isReadOnly = readOnly }

    /// 串行提交一次命令。expectedRevision 不符直接拒绝，不静默覆盖。
    func apply(label: String, dirtyPageIDs: Set<UUID>,
               expectedRevision: Int) throws -> OwlDocumentChange {
        guard !isReadOnly else { throw OwlDocumentStoreError.readOnly }
        guard expectedRevision == revision else {
            throw OwlDocumentStoreError.revisionMismatch(expected: expectedRevision, current: revision)
        }
        revision += 1
        return OwlDocumentChange(revision: revision, dirtyPageIDs: dirtyPageIDs, label: label)
    }

    /// 保存回调只能确认它快照的那个版本：快照版本低于当前版本时，
    /// 界面仍显示未保存（J04）。
    func confirmSaved(snapshotRevision: Int) {
        savedRevision = max(savedRevision, min(snapshotRevision, revision))
    }
}

/// 后台任务（导出/OCR/取帧等）回前台的核对票据（J04 不变量）。
struct OwlBackgroundTicket: Sendable, Equatable {
    var documentID: UUID
    var revision: Int
    var requestID: Int
}

@MainActor
final class OwlBackgroundGate {
    private var nextRequestID = 0
    private var live: [Int: OwlBackgroundTicket] = [:]

    func issue(documentID: UUID, revision: Int) -> OwlBackgroundTicket {
        nextRequestID += 1
        let ticket = OwlBackgroundTicket(documentID: documentID, revision: revision,
                                         requestID: nextRequestID)
        live[ticket.requestID] = ticket
        return ticket
    }

    /// 三者核对：文档没换、修订没被新编辑越过（或调用方明确接受旧修订）、
    /// 请求号仍是活的。任一不符丢弃结果，不覆盖新状态。
    func accept(_ ticket: OwlBackgroundTicket, currentDocumentID: UUID,
                currentRevision: Int, acceptsOlderRevision: Bool = false) -> Bool {
        guard live[ticket.requestID] == ticket else { return false }
        guard ticket.documentID == currentDocumentID else { return false }
        return acceptsOlderRevision ? ticket.revision <= currentRevision
                                    : ticket.revision == currentRevision
    }

    func retire(_ ticket: OwlBackgroundTicket) { live[ticket.requestID] = nil }

    /// 切本/关窗时整批作废，旧回调回来全部被挡。
    func invalidateAll() { live.removeAll() }
}
