import SwiftUI
import PDFKit

/// The seven destinations of a PDF import (B03). 文档 / 选页 / 插入已有 /
/// 纸张模板 already existed; 手账 / 网格白板 / 表单字段 land here, and
/// every import is confirmed first with filename, page count, password
/// state and destination (see `OwlPDFImportConfirmView`).
enum OwlPDFDestination: String, CaseIterable, Identifiable {
    case document = "文档"
    case journal = "数字手账"
    case gridBoard = "网格白板"
    case pickPages = "选页"
    case insertExisting = "插入已有文档"
    case paperTemplate = "纸张模板"
    case formFields = "表单字段"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .document: "book.closed"
        case .journal: "calendar"
        case .gridBoard: "square.grid.3x3"
        case .pickPages: "checklist"
        case .insertExisting: "doc.badge.plus"
        case .paperTemplate: "doc.plaintext"
        case .formFields: "list.bullet.rectangle"
        }
    }
    var detail: String {
        switch self {
        case .document: "整本成为新笔记本，链接与目录保留。"
        case .journal: "按页序映射到从今天起的日期，成为手账页。"
        case .gridBoard: "每页成为网格白板的一格，可自由书写延展。"
        case .pickPages: "只导入勾选的页，链接重映射，缺失目标注明。"
        case .insertExisting: "页追加到已有笔记本末尾。"
        case .paperTemplate: "首页成为自备纸张模板。"
        case .formFields: "提取表单字段为可填写的文字框页。"
        }
    }
}

/// What the reader confirms before an import starts (B03): no half
/// notebook is made by cancelling here.
struct OwlPDFImportConfirmView: View {
    let url: URL
    let inspection: PDFImport.Inspection?
    var inspectionFailed = false
    let freeBytes: Int64?
    @Binding var destination: OwlPDFDestination
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("文件") {
                    LabeledContent("文件名", value: url.lastPathComponent)
                    LabeledContent("总页数", value: inspection.map { "\($0.pageCount)" }
                        ?? (inspectionFailed ? "读取失败：文件损坏或不是 PDF，未导入任何内容" : "读取中…"))
                    LabeledContent("密码", value: inspection?.isLocked == true ? "已加密，导入时询问" : "无")
                    if let freeBytes {
                        LabeledContent("可用空间", value: OwlNotebookSize.name(freeBytes))
                    }
                }
                Section("去向") {
                    ForEach(OwlPDFDestination.allCases) { option in
                        Button {
                            destination = option
                        } label: {
                            HStack(spacing: Space.x3) {
                                Image(systemName: option.symbol).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.rawValue).foregroundStyle(Color.ink)
                                    Text(option.detail).font(.footnote).foregroundStyle(Color.textSecondary)
                                }
                                Spacer()
                                if destination == option {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("import.destination.\(option.rawValue)")
                    }
                }
            }
            .navigationTitle("导入 PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("开始导入") { confirm(); dismiss() }
                        .disabled(inspection == nil)
                }
            }
        }
        .accessibilityIdentifier("import.confirm")
    }
}

extension LibraryStore {
    /// Free space where the library lives, for the import preflight
    /// (B03 空间余量）: an import that cannot fit is refused up front
    /// with the numbers, not half-written.
    var freeBytes: Int64? {
        let values = try? root.url.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    func checkSpace(forFileAt url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        // The PDF is kept, unlocked copies and thumbnails are made:
        // ask for the file plus half again as headroom.
        let needed = Int64(size) + Int64(size) / 2 + 1_000_000
        if let free = freeBytes, free < needed {
            throw OwlImportSpaceError(needed: needed, free: free)
        }
    }

    // MARK: B01 batch with per-item report

    private func batchLines(_ records: [NotebookRecord],
                            refusal: (NotebookRecord) -> String?) -> (ok: [NotebookRecord], lines: [OwlBatchReport.Line]) {
        var ok: [NotebookRecord] = []
        var lines: [OwlBatchReport.Line] = []
        for record in records {
            if let reason = refusal(record) {
                lines.append(.init(id: record.id, title: record.title, ok: false, reason: reason))
            } else {
                ok.append(record)
                lines.append(.init(id: record.id, title: record.title, ok: true, reason: nil))
            }
        }
        return (ok, lines)
    }

    private func writeRefusal(_ record: NotebookRecord) -> String? {
        if OwlUserReadOnly.isOn(record.id) { return OwlUserReadOnly.reason(title: record.title) }
        if record.isReadOnly { return "「\(record.title)」是新版文件，本版不能改动它。" }
        return nil
    }

    @discardableResult
    func batchMove(_ records: [NotebookRecord], to folder: FolderRecord?) -> OwlBatchReport {
        let (ok, lines) = batchLines(records, refusal: writeRefusal)
        if !ok.isEmpty { move(ok, to: folder) }
        return OwlBatchReport(action: folder.map { "移动到「\($0.name)」" } ?? "移到根目录", lines: lines)
    }

    @discardableResult
    func batchFavorite(_ records: [NotebookRecord]) -> OwlBatchReport {
        let (ok, lines) = batchLines(records, refusal: writeRefusal)
        if !ok.isEmpty { setFavorite(true, for: ok) }
        return OwlBatchReport(action: "收藏", lines: lines)
    }

    @discardableResult
    func batchTrash(_ records: [NotebookRecord]) -> OwlBatchReport {
        let (ok, lines) = batchLines(records) { record in
            record.isTrashed ? "「\(record.title)」已在废纸篓。" : nil
        }
        if !ok.isEmpty { moveToTrash(ok) }
        return OwlBatchReport(action: "移到废纸篓", lines: lines)
    }

    /// Restore, with the original-folder-gone case landing at the root
    /// and saying so per item (B01).
    @discardableResult
    func batchRestore(_ records: [NotebookRecord]) -> OwlBatchReport {
        var lines: [OwlBatchReport.Line] = []
        for record in records {
            let orphaned = record.folder == nil && record.isTrashed
                && Self.manifestFolderID(of: record, root: root) != nil
            lines.append(.init(id: record.id, title: record.title, ok: true,
                               reason: orphaned ? "原目录已不存在，已改放根目录，可从根目录打开。" : nil))
        }
        restore(records)
        // Orphans land at the root in the manifest too, not just in
        // the index, so they open from the root everywhere.
        for record in records where record.folder == nil {
            update(record.id) { $0.library.folderID = nil }
        }
        return OwlBatchReport(action: "恢复", lines: lines)
    }

    /// Batch duplicate （批量复制）: each copy is a full ID-remapped
    /// duplicate; failures are reported per item and stay ticked.
    func batchDuplicate(_ records: [NotebookRecord]) async -> OwlBatchReport {
        var lines: [OwlBatchReport.Line] = []
        for record in records {
            do {
                let copyID = try await duplicate(record)
                lines.append(.init(id: record.id, title: record.title, ok: true,
                                   reason: nil, copyID: copyID))
            } catch {
                lines.append(.init(id: record.id, title: record.title, ok: false,
                                   reason: "复制失败：\(error.localizedDescription)"))
            }
        }
        return OwlBatchReport(action: "批量复制", lines: lines)
    }

    // MARK: B03 destinations

    /// 数字手账： the PDF's pages in order, each stamped with consecutive
    /// dates from today, in a journal notebook.
    @discardableResult
    func importPDFAsJournal(from url: URL, folder: FolderRecord?,
                            password: PDFImport.Password? = nil,
                            progress: PDFImport.Progress? = nil) async throws -> UUID {
        try checkSpace(forFileAt: url)
        let id = try await importPDF(from: url, folder: folder, password: password, progress: progress)
        let calendar = Calendar.current
        update(id) { manifest in
            manifest.library.isJournal = true
            for index in manifest.pages.indices {
                let day = calendar.date(byAdding: .day, value: index, to: .now) ?? .now
                manifest.pages[index].day = DailyJournal.dayKey(for: day, calendar: calendar)
            }
        }
        await manifestWritesFor(id)
        return id
    }

    /// 网格白板： each PDF page becomes a board page on grid paper,
    /// keeping the PDF as its background so writing extends past it.
    @discardableResult
    func importPDFAsGridBoard(from url: URL, folder: FolderRecord?,
                              password: PDFImport.Password? = nil,
                              progress: PDFImport.Progress? = nil) async throws -> UUID {
        try checkSpace(forFileAt: url)
        let id = try await importPDF(from: url, folder: folder, password: password, progress: progress)
        update(id) { manifest in
            for index in manifest.pages.indices {
                manifest.pages[index].extra["owlGridBoard"] = .bool(true)
                manifest.pages[index].extra["owlTexture"] = .string("grid")
            }
            manifest.defaults = PageDefaults(template: .grid, paperColor: .white, pageSize: .widescreen)
        }
        await manifestWritesFor(id)
        return id
    }

    /// 表单字段： one page per PDF page carrying its form fields as
    /// fillable text boxes at the fields' own places, named by field.
    @discardableResult
    func importPDFFormFields(from url: URL, folder: FolderRecord?,
                             password: PDFImport.Password? = nil,
                             progress: PDFImport.Progress? = nil) async throws -> UUID {
        try checkSpace(forFileAt: url)
        let id = try await importPDF(from: url, folder: folder, password: password, progress: progress)
        // B03 加密表单： fields are read from the unlocked copy the import
        // kept in the package, so the password typed for the import is
        // the one that opens the form — never asked twice.
        var fields = Self.formFields(at: url)
        if fields.isEmpty {
            let package = NotebookPackage(root: root, id: id)
            if let manifest = try? await package.readManifest().manifest,
               let file = manifest.pages.compactMap({ page -> String? in
                   if case .pdf(let file, _) = page.background { return file }
                   return nil
               }).first {
                fields = Self.formFields(at: package.assetURL(file))
            }
        }
        guard !fields.isEmpty else {
            // Imported as an ordinary PDF; say plainly there were no
            // fields instead of silently pretending the form came in.
            throw OwlFormFieldsError.noFields
        }
        update(id) { manifest in
            for (pageIndex, pageFields) in fields where manifest.pages.indices.contains(pageIndex) {
                var items = manifest.pages[pageIndex].items
                for field in pageFields {
                    items.append(PageItem.formField(name: field.name, frame: field.frame))
                }
                manifest.pages[pageIndex].items = items
            }
        }
        await manifestWritesFor(id)
        return id
    }

    struct OwlFormField {
        var name: String
        var frame: CGRect
    }

    static func formFields(at url: URL) -> [Int: [OwlFormField]] {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: url), !document.isLocked else { return [:] }
        var result: [Int: [OwlFormField]] = [:]
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let box = page.bounds(for: .cropBox)
            var fields: [OwlFormField] = []
            for annotation in page.annotations where annotation.widgetFieldType != nil {
                let bounds = annotation.bounds
                // PDF coordinates rise from the bottom; page points fall
                // from the top.
                let frame = CGRect(x: bounds.minX - box.minX,
                                   y: box.maxY - bounds.maxY,
                                   width: max(bounds.width, 60),
                                   height: max(bounds.height, 22))
                fields.append(OwlFormField(name: annotation.fieldName ?? "字段", frame: frame))
            }
            if !fields.isEmpty { result[index] = fields }
        }
        return result
    }

    /// Waits for a queued manifest write of one notebook.
    func manifestWritesFor(_ id: UUID) async {
        // `update` chains its writes; a no-op update queued behind them
        // finishes after everything before it.
        await update(id) { _ in }.value
    }
}

struct OwlImportSpaceError: LocalizedError {
    var needed: Int64
    var free: Int64
    var errorDescription: String? {
        "空间不足：这次导入约需 \(OwlNotebookSize.name(needed))（含余量），可用 \(OwlNotebookSize.name(free))。清理一些空间后再试，库里没有留下半本。"
    }
}

extension PageItem {
    /// A fillable text box standing where a PDF form field stood,
    /// labelled with the field's name (B03 表单字段）.
    static func formField(name: String, frame: CGRect) -> PageItem {
        // B03 字段名显示： the name stands in the box until it is filled.
        var box = TextBox(string: name)
        box.fontSize = 13
        var item = PageItem(content: .text(box),
                            center: CGPoint(x: frame.midX, y: frame.midY),
                            size: frame.size)
        item.raw["owlFormField"] = .string(name)
        return item
    }
}


extension LibraryStore {
    /// The folder the manifest still names, for telling a notebook
    /// whose folder was deleted from one that always lived at root.
    static func manifestFolderID(of record: NotebookRecord, root: StorageRoot) -> UUID? {
        let url = NotebookPackage(root: root, id: record.id).directory
            .appending(path: NotebookPackage.manifestFile)
        guard let data = try? Data(contentsOf: url),
              let manifest = try? ManifestCodec.decode(data, fallbackID: record.id).manifest
        else { return nil }
        return manifest.library.folderID
    }
}


/// B03: the PDF came in, but it has no form fields to fill.
enum OwlFormFieldsError: LocalizedError {
    case noFields
    var errorDescription: String? {
        "已按普通 PDF 导入，但这份 PDF 没有表单字段，所以没有可填的字段框。"
    }
}
