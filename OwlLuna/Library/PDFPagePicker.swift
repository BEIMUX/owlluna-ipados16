import PDFKit
import SwiftUI

/// B03 选页导入: choose which pages of one PDF become a new notebook,
/// before anything is created — cancelling leaves the library untouched,
/// and a wrong password stays on this step. The preview names the target
/// order (原第3页 → 新第2页) and marks links whose target page is not
/// being imported; those links are kept in the notebook marked as a
/// missing target (see `PDFImport.addLinks`).
struct PDFPagePickerView: View {
    let url: URL
    /// The chosen source page indices (0-based, in target order) and the
    /// password that opened the PDF, if it needed one.
    let onImport: ([Int], String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: PDFPagePickerModel
    @State private var selected: Set<Int> = []
    @State private var passwordText = ""
    @State private var unlockedPassword: String?
    @State private var wrongPassword = false

    init(url: URL, onImport: @escaping ([Int], String?) -> Void) {
        self.url = url
        self.onImport = onImport
        _model = StateObject(wrappedValue: PDFPagePickerModel(url: url))
    }

    private var inspection: PDFImport.Inspection? { model.inspection }
    private var pageCount: Int { inspection?.pageCount ?? 0 }
    private var isLocked: Bool { inspection?.isLocked == true }
    private var orderedSelection: [Int] { selected.sorted() }

    /// Links from a chosen page to a page that is not chosen:
    /// (from, to) in 1-based source page numbers, each pair once.
    private var missingLinks: [(from: Int, to: Int)] {
        guard let inspection else { return [] }
        var pairs: [(from: Int, to: Int)] = []
        for page in orderedSelection {
            for target in inspection.internalLinkTargets[page] ?? [] where !selected.contains(target) {
                let pair = (from: page + 1, to: target + 1)
                if !pairs.contains(where: { $0 == pair }) { pairs.append(pair) }
            }
        }
        return pairs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x4) {
            header
            if let error = model.errorText {
                Text(error).foregroundStyle(Color.ink).font(.subheadline)
            } else if isLocked {
                passwordStep
            } else {
                pageGrid
                preview
            }
            footer
        }
        .padding(Space.x5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.paper)
        .onAppear {
            guard model.inspection == nil else { return }
            model.load(password: nil)
            if !isLocked { selected = Set(0..<pageCount) }
        }
        .onDisappear { model.stop() }
        .accessibilityIdentifier("pdfPagePicker")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Text("选页导入 PDF").font(.headline).foregroundStyle(Color.ink)
            Text(url.lastPathComponent)
                .font(.subheadline).foregroundStyle(Color.textSecondary)
                .lineLimit(1).truncationMode(.middle)
            Text(headerDetail)
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
    }

    private var headerDetail: String {
        guard let inspection else { return String(localized: "正在读取…") }
        let lock = inspection.isLocked
            ? String(localized: "需要密码")
            : unlockedPassword == nil ? String(localized: "无密码") : String(localized: "已解锁")
        return String(localized: "共 \(inspection.pageCount) 页 · \(lock) · 去向：新建笔记本（只导入勾选页）")
    }

    private var passwordStep: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("这个 PDF 有密码，输入后才能选页。密码只用来打开这份文件，不会保存。")
                .font(.subheadline).foregroundStyle(Color.ink)
            SecureField("PDF 密码", text: $passwordText)
                .textContentType(.password)
                .padding(.horizontal, Space.x3)
                .frame(minHeight: 42)
                .background(Color.board, in: RoundedRectangle.plate)
                .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                .accessibilityIdentifier("pdfPagePicker.password")
            if wrongPassword {
                Text("密码不对，再试一次。")
                    .font(.footnote).foregroundStyle(Color.ink)
            }
            Button("解锁并选页") {
                if model.load(password: passwordText) {
                    unlockedPassword = passwordText
                    wrongPassword = false
                    selected = Set(0..<pageCount)
                } else {
                    // Stay on this step; nothing has been imported.
                    wrongPassword = true
                }
            }
            .buttonStyle(.owlLuna(.primary, compact: true))
            .disabled(passwordText.isEmpty)
            .accessibilityIdentifier("pdfPagePicker.unlock")
        }
    }

    private var pageGrid: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            HStack(spacing: Space.x2) {
                Button("全选") { selected = Set(0..<pageCount) }
                Button("清空") { selected = [] }
                Spacer()
                Text("已选 \(selected.count) / \(pageCount) 页")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
                    .monospacedDigit()
            }
            .buttonStyle(.owlLuna(.secondary, compact: true))
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: Space.x3)],
                          spacing: Space.x3) {
                    ForEach(0..<pageCount, id: \.self) { index in
                        pageCell(index)
                    }
                }
                .padding(.vertical, Space.x1)
            }
        }
    }

    private func pageCell(_ index: Int) -> some View {
        let isSelected = selected.contains(index)
        let newPosition = orderedSelection.firstIndex(of: index).map { $0 + 1 }
        let hasMissing = missingLinks.contains { $0.from == index + 1 }
        return Button {
            if isSelected { selected.remove(index) } else { selected.insert(index) }
        } label: {
            VStack(spacing: Space.x1) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let thumbnail = model.thumbnail(index) {
                            Image(uiImage: thumbnail).resizable().scaledToFit()
                        } else {
                            Color.board
                        }
                    }
                    .frame(height: 132)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle.plate)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.textSecondary)
                        .padding(Space.x1)
                }
                HStack(spacing: Space.x1) {
                    Text("原第 \(index + 1) 页").font(.footnote).foregroundStyle(Color.ink)
                    if let newPosition {
                        Text("→ 新第 \(newPosition) 页")
                            .font(.footnote).foregroundStyle(Color.textSecondary)
                    }
                    if hasMissing {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(Color.textSecondary)
                            .accessibilityLabel("这一页有链接指向未导入的页")
                    }
                }
                .lineLimit(1)
            }
            .padding(Space.x2)
            .background(Color.board, in: RoundedRectangle.plate)
            .overlay {
                RoundedRectangle.plate.strokeBorder(
                    isSelected ? Color.accentColor : Color.hairline,
                    lineWidth: isSelected ? 2 : 1)
            }
            .opacity(isSelected ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pdfPagePicker.page.\(index + 1)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            if orderedSelection.isEmpty {
                Text("至少勾选一页才能导入。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            } else {
                let shown = orderedSelection.prefix(12).enumerated()
                    .map { "原第 \($0.element + 1) 页 → 新第 \($0.offset + 1) 页" }
                    .joined(separator: "，")
                Text("将导入 \(orderedSelection.count) 页：\(shown)\(orderedSelection.count > 12 ? "…" : "")")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            }
            ForEach(Array(missingLinks.prefix(6).enumerated()), id: \.offset) { _, link in
                Text("原第 \(link.from) 页的链接指向原第 \(link.to) 页（未导入，将标为目标缺失）")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            }
            if missingLinks.count > 6 {
                Text("另有 \(missingLinks.count - 6) 处链接目标未导入，同样会标为目标缺失。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: Space.x3) {
            Button("取消") { dismiss() }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                .accessibilityIdentifier("pdfPagePicker.cancel")
            Spacer()
            Button("导入所选 \(selected.count) 页") {
                let chosen = orderedSelection
                dismiss()
                onImport(chosen, unlockedPassword)
            }
            .buttonStyle(.owlLuna(.primary, compact: true))
            .disabled(selected.isEmpty || isLocked || model.errorText != nil)
            .accessibilityIdentifier("pdfPagePicker.import")
        }
    }
}

/// Holds the PDF open while its pages are being picked. The file stays
/// where it is; importing copies it into the new notebook as usual.
@MainActor
final class PDFPagePickerModel: ObservableObject {
    @Published private(set) var inspection: PDFImport.Inspection?
    @Published private(set) var errorText: String?

    private let url: URL
    private var document: PDFDocument?
    private var thumbnails: [Int: UIImage] = [:]
    private var accessing = false

    init(url: URL) { self.url = url }

    /// Reads (or re-reads, with a password) the PDF. False when the
    /// password did not open it, so the picker stays on that step.
    @discardableResult
    func load(password: String?) -> Bool {
        if !accessing { accessing = url.startAccessingSecurityScopedResource() }
        do {
            let found = try PDFImport.inspect(url, password: password)
            inspection = found
            errorText = nil
            if !found.isLocked {
                document = PDFDocument(url: url)
                if let password { document?.unlock(withPassword: password) }
                thumbnails = [:]
            }
            return true
        } catch {
            if (error as? ImportError) == .locked { return false }
            errorText = error.localizedDescription
            return false
        }
    }

    func thumbnail(_ index: Int) -> UIImage? {
        if let cached = thumbnails[index] { return cached }
        guard let page = document?.page(at: index) else { return nil }
        let image = page.thumbnail(of: CGSize(width: 180, height: 240), for: .cropBox)
        thumbnails[index] = image
        return image
    }

    func stop() {
        document = nil
        thumbnails = [:]
        if accessing {
            url.stopAccessingSecurityScopedResource()
            accessing = false
        }
    }
}
