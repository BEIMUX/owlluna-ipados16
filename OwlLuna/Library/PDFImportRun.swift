import Combine
import SwiftUI

/// Chosen PDFs brought in one at a time, so one that fails doesn't stop the rest: how far it has got, the locked one
/// waiting for its password, and those that didn't come in.
@MainActor
final class PDFImportRun: ObservableObject {
    private var legacyChildObservations: [AnyCancellable] = []
    typealias Bring = @MainActor (URL, @escaping PDFImport.Password, @escaping PDFImport.Progress) async throws -> Void

    struct Missed: Identifiable {
        let id = UUID()
        let name: String
        let error: any Error

        var wasSkipped: Bool { (error as? ImportError) == .locked }

        var reason: String {
            if error is CancellationError { return "已取消。未完成的笔记已清理，已导入的笔记仍保留。" }
            if error is AddPagesError || error as? PackageError == .readOnly { return String(localized: "The notebook can't take it") }
            if let failure = error as? OwlDocumentError { return failure.message }
            if let failure = error as? ZoomNotesImportError { return failure.localizedDescription }
            if let failure = error as? NotebookFile.Failure { return failure.reason }
            if let formError = error as? OwlFormFieldsError {
                return formError.errorDescription ?? String(localized: "没有表单字段")
            }
            return switch error as? ImportError {
            case .locked: String(localized: "Skipped, it's locked")
            case .unreadable, .invalidPDF: String(localized: "Can't be read")
            case .empty: String(localized: "Has no pages")
            case nil: String(localized: "Couldn't be copied")
            }
        }
    }

    typealias Asking = PDFPasswordRequest.Asking

    /// What is coming in, for the notice that counts what didn't.
    enum Noun { case pdfs, files }

    let noun: Noun
    @Published private(set) var names: [String] = []
    /// How many have come in or been missed.
    @Published private(set) var done = 0
    /// How far through the one coming in now, from 0 to 1.
    @Published private(set) var current = 0.0
    let password = PDFPasswordRequest()
    @Published private(set) var missed: [Missed] = []
    @Published private(set) var isFinished = false
    @Published private(set) var canCancel = false
    @Published private(set) var cancelling = false
    private var active: Task<Void, Error>?
    private var waiting: [(url: URL, cancellable: Bool, bring: Bring)] = []
    private var running: Task<Void, Never>?

    var asking: Asking? { password.asking }
    var fraction: Double { min((Double(done) + current) / Double(max(names.count, 1)), 1) }
    var name: String? { names.indices.contains(done) ? names[done] : nil }
    /// Once it's over, whether something didn't come in other than what was skipped.
    var hasNews: Bool { isFinished && missed.contains { !$0.wasSkipped } }

    init(noun: Noun = .pdfs) {
        self.noun = noun
        legacyChildObservations = [
            password.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        ]
    }

    /// Brings in each of `urls` with `bring`, after any still waiting.
    func add(_ urls: [URL], cancellable: Bool = false, bring: @escaping Bring) {
        waiting += urls.map { ($0, cancellable, bring) }
        names += urls.map { $0.deletingPathExtension().lastPathComponent }
        isFinished = false
        if running == nil { running = Task { await work() } }
    }

    /// Waits until everything added has come in or been missed.
    func finish() async {
        while let running { await running.value }
    }

    /// The password typed for the locked PDF, or nil to skip it.
    func answer(_ typed: String?) { password.answer(typed) }

    func cancelCurrent() {
        guard canCancel, !cancelling else { return }
        cancelling = true
        active?.cancel()
        password.answer(nil)
    }

    private func work() async {
        while done < waiting.count {
            let index = done, item = waiting[index], name = names[index]
            current = 0
            canCancel = item.cancellable
            let task = Task<Void, Error> { @MainActor [weak self] in
                try await item.bring(item.url, { [weak self] wrong in
                    guard !Task.isCancelled else { return nil }
                    return await self?.password.ask(name, wrong: wrong)
                }, { [weak self] value in Task { @MainActor in self?.advance(index, to: value) } })
            }
            active = task
            do {
                try await task.value
            } catch {
                if cancelling {
                    missed.append(Missed(name: name, error: CancellationError()))
                } else {
                    missed.append(Missed(name: name, error: error))
                }
            }
            active = nil
            canCancel = false
            cancelling = false
            done = index + 1
        }
        current = 0
        isFinished = true
        running = nil
    }

    private func advance(_ index: Int, to value: Double) {
        guard index == done, value.isFinite, value > current else { return }
        current = min(1, value)
    }
}

/// A PDF import as it shows: a thread once it has taken a moment, a notice asking for a locked one's password, and
/// at the end a notice naming what didn't come in.
struct PDFImportStatus: View {
    @ObservedObject var run: PDFImportRun
    /// The edge the thread stands at: the shelf's foot, or the top of the editor, clear of its tools.
    var edge: VerticalEdge = .bottom
    let onEnd: () -> Void
    @State private var shown = false

    private static let most = 8

    var body: some View {
        ZStack {
            Color.clear.frame(width: 0, height: 0)
            if shown, !run.isFinished, let name = run.name {
                ProgressView(value: run.fraction) {
                    HStack {
                        Text("正在导入「\(name)」")
                            .foregroundStyle(Color.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if run.canCancel {
                            Spacer()
                            Button(run.cancelling ? "正在取消…" : "取消当前文件") { run.cancelCurrent() }
                                .disabled(run.cancelling)
                                .accessibilityIdentifier("owl.import.cancel")
                        }
                    }
                } currentValueLabel: {
                    if run.names.count > 1 {
                        Text("\(run.done + 1) of \(run.names.count)")
                    } else {
                        Text(run.fraction, format: .percent.precision(.fractionLength(0)))
                    }
                }
                .padding(.horizontal, Space.x4)
                .padding(.vertical, Space.x3)
                .frame(maxWidth: 420)
                .board(in: RoundedRectangle.bar)
                .padding(.horizontal, Space.x4)
                .padding(edge == .bottom ? .bottom : .top, edge == .bottom ? Space.x4 : Space.x2)
                .accessibilityIdentifier("pdfImport.progress")
            }
        }
        .pdfPasswordNotice(run.password, message: Text("Type its password to import it."))
        .notice(missedTitle, isPresented: Binding(get: { run.hasNews }, set: { if !$0 { onEnd() } }), message: missedMessage) {
            if run.names.count > 1 { missedRows }
        } actions: {
            Button("OK", role: .cancel) {}
        }
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            shown = true
        }
        .legacyOnChange(of: run.isFinished, initial: true) { _, finished in if finished, !run.hasNews { onEnd() } }
    }

    private var missedTitle: Text {
        if run.names.count == 1, let missed = run.missed.first, missed.error is CancellationError {
            return Text("已取消导入「\(missed.name)」")
        }
        if run.names.count == 1, let missed = run.missed.first { return Text("“\(missed.name)” wasn't imported") }
        let came = run.names.count - run.missed.count
        return run.noun == .files ? Text("\(came) of \(run.names.count) files imported") : Text("\(came) of \(run.names.count) PDFs imported")
    }

    private var missedMessage: Text {
        if run.names.count == 1, let missed = run.missed.first {
            return Text(missed.error is CancellationError ? missed.reason : missed.error.localizedDescription)
        }
        return Text("These didn't come in:")
    }

    private var missedRows: some View {
        VStack(spacing: 0) {
            ForEach(run.missed.prefix(Self.most)) { missed in
                HStack(alignment: .firstTextBaseline, spacing: Space.x3) {
                    Text(missed.name)
                        .foregroundStyle(Color.ink)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Spacer(minLength: Space.x2)
                    Text(missed.reason)
                        .foregroundStyle(Color.textSecondary)
                        .multilineTextAlignment(.trailing)
                }
                .font(.subheadline)
                .padding(.vertical, Space.x2)
                .overlay(alignment: .top) { HairlineRule() }
                .accessibilityElement(children: .combine)
            }
            if run.missed.count > Self.most {
                (run.noun == .files ? Text("\(run.missed.count - Self.most) more files") : Text("\(run.missed.count - Self.most) more PDFs"))
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Space.x2)
                    .overlay(alignment: .top) { HairlineRule() }
            }
        }
        .noticeBare()
        .accessibilityIdentifier("pdfImport.missed")
    }
}

/// A locked PDF waiting for its password. What is typed goes to that PDF and is kept nowhere.
@MainActor
final class PDFPasswordRequest: ObservableObject {
    /// The PDF's name, and whether the last password tried didn't open it.
    struct Asking: Equatable {
        let name: String
        let wrong: Bool
    }

    @Published private(set) var asking: Asking?
    private var answering: CheckedContinuation<String?, Never>?

    /// The password typed, or nil when it's skipped.
    func ask(_ name: String, wrong: Bool) async -> String? {
        answer(nil)
        return await withCheckedContinuation { continuation in
            answering = continuation
            asking = Asking(name: name, wrong: wrong)
        }
    }

    func answer(_ password: String?) {
        asking = nil
        let waiting = answering
        answering = nil
        waiting?.resume(returning: password)
    }
}

extension View {
    /// Asks for a locked PDF's password in a notice: Skip, or Unlock. After a wrong one the field is ruled tomato and says so.
    func pdfPasswordNotice(_ request: PDFPasswordRequest, message: Text) -> some View {
        modifier(PDFPasswordNotice(request: request, message: message))
    }
}

private struct PDFPasswordNotice: ViewModifier {
    let request: PDFPasswordRequest
    let message: Text
    @State private var password = ""

    func body(content: Content) -> some View {
        content
            .notice(Text("“\(request.asking?.name ?? "")” is locked"), isPresented: Binding(get: { request.asking != nil }, set: { _ in }),
                    message: request.asking?.wrong == true ? Text("That password didn't work. Try again.").foregroundColor(Color.tomato) : message) {
                SecureField("Password", text: $password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .noticeFieldWrong(request.asking?.wrong == true)
                    .accessibilityIdentifier("pdfImport.password")
            } actions: {
                Button("Skip", role: .cancel) { answer(nil) }
                Button("Unlock") { answer(password) }
            }
            .legacyOnChange(of: request.asking?.wrong) { _, wrong in
                if wrong == true { LegacyAccessibility.Announcement(String(localized: "That password didn't work. Try again.")).post() }
            }
            .onDisappear { if request.asking != nil { answer(nil) } }
    }

    private func answer(_ typed: String?) {
        request.answer(typed)
        password = ""
    }
}
