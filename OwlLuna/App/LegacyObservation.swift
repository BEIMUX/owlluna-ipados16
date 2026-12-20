import SwiftUI
import Combine

// Optional typed environments need both optional lookup and view invalidation on iPadOS 16.
private final class LegacyOptionalRelay<Value: ObservableObject>: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    private weak var object: Value?
    private var changes: AnyCancellable?
    func attach(_ next: Value?) {
        guard object !== next else { return }
        object = next
        changes = next?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
}

@propertyWrapper
struct LegacyOptionalObject<Value: ObservableObject>: DynamicProperty {
    @Environment private var value: Value?
    @StateObject private var relay = LegacyOptionalRelay<Value>()
    init(_ key: KeyPath<EnvironmentValues, Value?>) { _value = Environment(key) }
    var wrappedValue: Value? { value }
    mutating func update() { relay.attach(value) }
}

private struct LegacyAppModelKey: EnvironmentKey {
    static var defaultValue: AppModel? { nil }
}

private struct LegacyEditorWindowKey: EnvironmentKey {
    static var defaultValue: EditorWindow? { nil }
}

private struct LegacyLaunchCurtainKey: EnvironmentKey {
    static var defaultValue: LaunchCurtain? { nil }
}

private struct LegacyShelfRequestsKey: EnvironmentKey {
    static var defaultValue: ShelfRequests? { nil }
}

extension EnvironmentValues {
    var legacyAppModel: AppModel? {
        get { self[LegacyAppModelKey.self] }
        set { self[LegacyAppModelKey.self] = newValue }
    }
    var legacyEditorWindow: EditorWindow? {
        get { self[LegacyEditorWindowKey.self] }
        set { self[LegacyEditorWindowKey.self] = newValue }
    }
    var legacyLaunchCurtain: LaunchCurtain? {
        get { self[LegacyLaunchCurtainKey.self] }
        set { self[LegacyLaunchCurtainKey.self] = newValue }
    }
    var legacyShelfRequests: ShelfRequests? {
        get { self[LegacyShelfRequestsKey.self] }
        set { self[LegacyShelfRequestsKey.self] = newValue }
    }
}
