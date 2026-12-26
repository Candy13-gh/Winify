import AppKit
import ApplicationServices

final class AutoQuit: ObservableObject {
    enum Status: String {
        case off = "未启用", permission = "等待授权"
        case empty = "等待添加应用", running = "运行中"
    }

    private let defaults: UserDefaults
    private let checkAccess: () -> Bool
    private let key = "autoQuit.rules.v1"
    private var watches = [pid_t: WindowWatch]()
    private var events = [NSObjectProtocol]()
    private var refreshWork: DispatchWorkItem?
    @Published private(set) var trusted = false
    @Published var rules: QuitRules {
        didSet {
            guard rules != oldValue else { return }
            if let data = try? JSONEncoder().encode(rules) { defaults.set(data, forKey: key) }
            refresh(reset: true)
        }
    }

    var status: Status {
        if !rules.enabled { return .off }
        if !trusted { return .permission }
        return rules.mode == .include && rules.current.isEmpty ? .empty : .running
    }

    init(defaults: UserDefaults = .standard, checkAccess: @escaping () -> Bool = AXIsProcessTrusted) {
        self.defaults = defaults
        self.checkAccess = checkAccess
        var decoded = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(QuitRules.self, from: $0) }
        if let value = decoded?.delay { decoded?.delay = QuitRules.clamp(value) }
        decoded?.included.sort(by: AppRule.nameOrder)
        decoded?.excluded.sort(by: AppRule.nameOrder)
        rules = decoded ?? QuitRules()
    }

    func refresh(reset: Bool = false) {
        if reset { stop() }
        let granted = checkAccess()
        if trusted != granted { trusted = granted }
        if !rules.enabled || !granted { stop(); return }
        if events.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                          NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                          NSWorkspace.didWakeNotification] {
                events.append(center.addObserver(forName: event, object: nil, queue: .main) { [weak self] notification in
                    guard let self else { return }
                    let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    if event == NSWorkspace.didTerminateApplicationNotification, let app {
                        self.watches.removeValue(forKey: app.processIdentifier)?.stop()
                    }
                    if event == NSWorkspace.didWakeNotification {
                        self.resetWatches()
                    }
                    self.refresh()
                    if let app { self.watches[app.processIdentifier]?.scan() }
                    if event == NSWorkspace.activeSpaceDidChangeNotification {
                        self.watches.values.forEach { $0.scan() }
                    }
                    if event == NSWorkspace.didLaunchApplicationNotification {
                        let retry = DispatchWorkItem { [weak self] in
                            self?.refresh()
                            self?.watches.values.forEach { $0.scan() }
                        }
                        self.refreshWork?.cancel()
                        self.refreshWork = retry
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: retry)
                    }
                })
            }
        }
        guard status == .running else { resetWatches(); return }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let pid = app.processIdentifier
            guard pid != getpid(), app.isFinishedLaunching, !app.isTerminated, watches[pid] == nil,
                  let id = app.bundleIdentifier, rules.allows(id) else { continue }
            watches[pid] = WindowWatch(app, delay: rules.delay) { [weak self] in
                guard let self else { return false }
                return self.rules.enabled && self.rules.allows(id) && AXIsProcessTrusted()
            }
        }
    }

    private func resetWatches() {
        for watch in watches.values { watch.stop() }
        watches.removeAll()
    }

    func stop() {
        refreshWork?.cancel()
        refreshWork = nil
        events.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        events.removeAll()
        resetWatches()
    }

    func requestAccess() {
        requestAccessibility()
        refresh()
    }
}
