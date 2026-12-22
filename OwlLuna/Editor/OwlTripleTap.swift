import SwiftUI

/// Screen tool-key triple tap (C02 连点）: off by default; when on, three
/// taps on the same key (each gap ≤240 ms, drift ≤12 pt) run the mapped
/// command once. The 240 ms wait after the second tap exists only while
/// triple tap is on — with it off, a double tap fires immediately and
/// never waits an extra round. Pencil body taps stay separately
/// configured (`GestureAction`).
enum OwlTripleTapAction: String, CaseIterable, Identifiable {
    case swapPens, previousTool, nextCollection, openSettings
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .swapPens: "最近两笔互换"
        case .previousTool: "上一工具"
        case .nextCollection: "下一集合"
        case .openSettings: "开设置"
        }
    }
}

enum OwlTripleTap {
    static let enabledKey = "owlTripleTapEnabled"
    static let actionKey = "owlTripleTapAction"
    /// Posted when the mapped action is 开设置； the chrome opens Settings.
    /// Wiring: EditorView observes this and presents its settings sheet.
    static let openSettingsNote = Notification.Name("owlluna.tripleTap.openSettings")

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var action: OwlTripleTapAction {
        get {
            UserDefaults.standard.string(forKey: actionKey)
                .flatMap(OwlTripleTapAction.init(rawValue:)) ?? .nextCollection
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: actionKey) }
    }

    /// Runs the mapped command. 最近两笔互换 / 上一工具 go through the
    /// toolbox's own memory; 下一集合 advances the collection tray's
    /// group (wrapping is not done — at the end it stays, like the
    /// tray's arrow greying out).
    @MainActor
    static func perform() {
        switch action {
        case .swapPens, .previousTool:
            Toolbox.shared.switchPrevious()
        case .nextCollection:
            let store = PenCollections.shared
            if let next = store.adjacent(1) {
                store.select(next)
            } else if let first = store.collections.first {
                store.select(first.id)
            }
        case .openSettings:
            NotificationCenter.default.post(name: openSettingsNote, object: nil)
        }
    }
}

/// The tap-sequence state machine, pure so the timing rules are testable:
/// feed it tap times/places for one key; it answers what to do.
/// - Triple off: first tap = single, second within 240 ms = double,
///   answered at once (no waiting round).
/// - Triple on: after the second tap the caller waits 240 ms; a third
///   tap inside the window answers triple (once), otherwise the pending
///   double is answered when the wait expires (`expire`).
struct OwlTapSequence {
    enum Answer: Equatable { case single, double, triple, waitForThird, none }

    private var taps: [(time: TimeInterval, place: CGPoint)] = []

    static let window: TimeInterval = 0.24
    static let drift: CGFloat = 12

    mutating func tap(at time: TimeInterval, place: CGPoint, tripleEnabled: Bool) -> Answer {
        if let last = taps.last,
           time - last.time > Self.window
            || hypot(place.x - last.place.x, place.y - last.place.y) > Self.drift {
            taps = []
        }
        taps.append((time, place))
        switch taps.count {
        case 1:
            return .single
        case 2:
            if tripleEnabled { return .waitForThird }
            taps = []
            return .double
        default:
            taps = []
            return .triple
        }
    }

    /// The 240 ms wait ran out with only two taps: the double stands.
    mutating func expire() -> Answer {
        guard taps.count == 2 else { return .none }
        taps = []
        return .double
    }

    /// Long press, a different key, writing, or backgrounding ends any
    /// pending sequence (C02 事件边界）.
    mutating func cancel() { taps = [] }
}

/// Pens, eraser and lasso share a single native button action. Selecting a
/// different key must never complete a sequence started by the previous key.
struct OwlPrimaryToolTaps<Key: Equatable> {
    enum Action: Equatable { case select, settings, deferSettings, triple }
    private(set) var key: Key?
    private var sequence = OwlTapSequence()

    mutating func cancel() {
        key = nil
        sequence.cancel()
    }

    mutating func tap(_ next: Key, active: Bool, at time: TimeInterval, tripleEnabled: Bool) -> Action {
        guard tripleEnabled else {
            cancel()
            return active ? .settings : .select
        }
        if next != key || !active {
            cancel()
            key = next
        }
        let result = sequence.tap(at: time, place: .zero, tripleEnabled: true)
        if result == .triple {
            cancel()
            return .triple
        }
        return active ? .deferSettings : .select
    }
}

/// Applies triple-tap handling to a screen shortcut key. The key's own
/// single/double actions are the caller's; the mapped triple command
/// runs through `OwlTripleTap.perform()`.
/// Wiring: apply `.owlToolKeyTaps(single:double:)` to each tray tool key
/// in ToolTray/EditorView (not owned by the C/D group), replacing the
/// key's own tap handling so single/double/triple stay one sequence.
struct OwlToolKeyTaps: ViewModifier {
    let single: () -> Void
    let double: () -> Void
    @State private var sequence = OwlTapSequence()
    @State private var wait: DispatchWorkItem?

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                TapGesture().onEnded {
                    handle()
                }
            )
    }

    private func handle() {
        // Place is not read from TapGesture; drift is enforced by the
        // key itself being one button, so a fixed place is honest here.
        let answer = sequence.tap(at: Date.now.timeIntervalSinceReferenceDate,
                                  place: .zero,
                                  tripleEnabled: OwlTripleTap.isEnabled)
        switch answer {
        case .single:
            single()
        case .double:
            wait?.cancel()
            double()
        case .waitForThird:
            wait?.cancel()
            let work = DispatchWorkItem {
                if sequence.expire() == .double { double() }
            }
            wait = work
            DispatchQueue.main.asyncAfter(deadline: .now() + OwlTapSequence.window, execute: work)
        case .triple:
            wait?.cancel()
            OwlTripleTap.perform()
        case .none:
            break
        }
    }
}

extension View {
    func owlToolKeyTaps(single: @escaping () -> Void, double: @escaping () -> Void = {}) -> some View {
        modifier(OwlToolKeyTaps(single: single, double: double))
    }
}

/// The triple-tap settings, shown in the pen panel (anchored with it) so
/// the mapping can be changed where the pen is set up.
struct OwlTripleTapSettings: View {
    @AppStorage(OwlTripleTap.enabledKey) private var enabled = false
    @AppStorage(OwlTripleTap.actionKey) private var actionRaw = OwlTripleTapAction.nextCollection.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Toggle(isOn: $enabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("屏幕工具键三击").foregroundStyle(Color.ink)
                    Text("默认关。开启后同一工具键连点三下执行下面选的命令；关掉时双击不多等。")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.owlLuna)
            .accessibilityIdentifier("editor.tools.tripleTap.enabled")
            if enabled {
                OwlLunaSegmentedPicker("三击命令", selection: Binding(
                    get: { OwlTripleTapAction(rawValue: actionRaw) ?? .nextCollection },
                    set: { actionRaw = $0.rawValue }
                ), options: OwlTripleTapAction.allCases, stacked: true) { Text($0.displayName) }
                .accessibilityIdentifier("editor.tools.tripleTap.action")
            }
        }
    }
}
