import Foundation
import Combine

final class KeyboardModule: ObservableObject {
    struct Row: Identifiable, Equatable {
        let id: String
        let name: String
        let connection: String
        let status: Status
    }

    enum Status: String {
        case active = "已互换"
        case excluded = "已排除"
        case conflict = "已有其他映射"
        case failed = "设置失败"
        case restoreFailed = "恢复失败"
    }

    private let defaults: UserDefaults
    private let devices: () -> [KeyboardDevice]?
    private var running = false
    private var owned = Set<UInt64>()
    private var failedWrites = Set<UInt64>()
    private var excluded: Set<String>
    @Published private(set) var rows = [Row]()
    @Published private(set) var unavailable = false
    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "keyboard.enabled")
            refresh()
        }
    }

    var ready: Bool {
        enabled && running && !unavailable && !rows.contains { $0.status == .failed || $0.status == .restoreFailed }
    }

    init(defaults: UserDefaults, devices: @escaping () -> [KeyboardDevice]? = KeyboardDevice.connected) {
        self.defaults = defaults
        self.devices = devices
        enabled = defaults.bool(forKey: "keyboard.enabled")
        excluded = Set(defaults.stringArray(forKey: "keyboard.excluded") ?? [])
    }

    func start() {
        running = true
        refresh()
    }

    func stop() {
        running = false
        refresh()
    }

    func includes(_ id: String) -> Bool { !excluded.contains(id) }

    func setIncluded(_ included: Bool, id: String) {
        if included { excluded.remove(id) } else { excluded.insert(id) }
        defaults.set(excluded.sorted(), forKey: "keyboard.excluded")
        refresh()
    }

    // Share the app's refresh cycle to catch hot-plug, wake and service resets.
    func refresh(periodic: Bool = false) {
        if !periodic { failedWrites.removeAll() }
        let active = running && enabled
        guard active || !owned.isEmpty else {
            if !rows.isEmpty { rows = [] }
            return
        }
        guard let connected = devices() else {
            if !unavailable { unavailable = true }
            return
        }
        if unavailable { unavailable = false }
        let live = Set(connected.map(\.registryID))
        owned.formIntersection(live)
        failedWrites.formIntersection(live)
        var results = [String: Row]()
        for device in connected {
            let status: Status
            if failedWrites.contains(device.registryID) {
                status = active && includes(device.id) ? .failed : .restoreFailed
            } else {
                status = update(device, apply: active && includes(device.id))
                // Do not continuously retry rejected writes on the app's two-second timer.
                if status == .failed || status == .restoreFailed { failedWrites.insert(device.registryID) }
            }
            // Some receivers expose multiple keyboard services for a single device.
            if let existing = results[device.id], existing.status == .failed || existing.status == .restoreFailed { continue }
            results[device.id] = Row(id: device.id, name: device.name, connection: device.connection, status: status)
        }
        let sorted = results.values.sorted {
            $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        if rows != sorted { rows = sorted }
    }

    private func update(_ device: KeyboardDevice, apply: Bool) -> Status {
        let key = device.registryID
        guard apply || owned.contains(key) else { return .excluded }
        guard let current = device.read() else { return apply ? .failed : .restoreFailed }
        let original = owned.contains(key) ? current.filter { !ModifierMap.swap.contains($0) } : current
        let conflict = device.systemMappings?.contains(where: ModifierMap.affectsModifiers) != false ||
            original.contains(where: ModifierMap.affectsModifiers)
        let shouldSwap = apply && !conflict
        let desired = shouldSwap ? original + ModifierMap.swap : original
        if current != desired {
            // A driver may reorder entries. Do not churn or overwrite unrelated remaps.
            if shouldSwap && current.count == desired.count && ModifierMap.swap.allSatisfy(current.contains) {
                return .active
            }
            guard device.write(desired) else { return shouldSwap ? .failed : .restoreFailed }
            if shouldSwap { owned.insert(key) }
            guard let actual = device.read(), actual.count == desired.count, desired.allSatisfy(actual.contains)
            else { return shouldSwap ? .failed : .restoreFailed }
        }
        if !shouldSwap { owned.remove(key) }
        return shouldSwap ? .active : (apply ? .conflict : .excluded)
    }
}
