import AppKit
import Carbon.HIToolbox

final class Switcher: ObservableObject {
    private let defaults: UserDefaults
    private var running = false
    private var tap: SwitchTap?
    @Published private(set) var trusted = false
    @Published private(set) var listening = false
    @Published var inputActions: Set<InputShortcut> {
        didSet {
            defaults.set(inputActions.map(\.rawValue).sorted(), forKey: "inputSource.shortcuts")
            refresh()
        }
    }
    @Published var inputEnabled: Bool {
        didSet {
            defaults.set(inputEnabled, forKey: "inputSource.enabled")
            refresh()
        }
    }
    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "switcher.enabled")
            refresh()
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let saved = defaults.stringArray(forKey: "inputSource.shortcuts")
        inputActions = saved.map { Set($0.compactMap(InputShortcut.init(rawValue:))) } ?? InputShortcut.defaults
        inputEnabled = defaults.bool(forKey: "inputSource.enabled")
        enabled = defaults.bool(forKey: "switcher.enabled")
    }

    func start() {
        running = true
        refresh()
    }

    func refresh() {
        guard running else { return }
        let allowed = (enabled || inputEnabled) && AXIsProcessTrusted()
        if trusted != allowed { trusted = allowed }
        if !allowed || tap?.active != true {
            tap?.stop()
            tap = allowed ? SwitchTap() : nil
        }
        tap?.configure(windows: enabled, actions: inputEnabled ? inputActions : [])
        let active = tap?.active == true
        if active != listening { listening = active }
    }

    func stop() {
        running = false
        tap?.stop()
        tap = nil
        listening = false
    }
}

// Track only the keys consumed by the switcher. Their releases must not leak
// into the next app if the modifier was released before Tab.
struct SwitchKeys {
    enum Action: Equatable { case pass, swallow, step(Int), commit, cancel, cancelAndPass }
    private var held = Set<Int>()

    mutating func route(_ type: CGEventType, code: Int, flags: CGEventFlags, repeated: Bool,
                        choosing: Bool) -> Action {
        if type == .keyUp { return held.remove(code) == nil ? .pass : .swallow }
        if type == .flagsChanged {
            return choosing && !flags.contains(.maskAlternate) ? .commit : .pass
        }
        guard type == .keyDown else { return .pass }
        if repeated && !held.contains(code) { return .pass }
        if repeated && !choosing { return .swallow }
        if !repeated { held.remove(code) }
        let modifiers = flags.intersection([.maskAlternate, .maskCommand, .maskControl])
        let action: Action
        if code == kVK_Tab && modifiers == .maskAlternate && !flags.contains(.maskSecondaryFn) {
            action = .step(flags.contains(.maskShift) ? -1 : 1)
        } else if choosing && modifiers == .maskAlternate {
            switch code {
            case kVK_Escape: action = .cancel
            case kVK_Return, kVK_ANSI_KeypadEnter: action = .commit
            case kVK_LeftArrow: action = .step(-1)
            case kVK_RightArrow: action = .step(1)
            default: return .cancelAndPass
            }
        } else if repeated && held.contains(code) {
            return .swallow
        } else {
            return choosing ? .cancelAndPass : .pass
        }
        held.insert(code)
        return action
    }
}

final class SwitchSession {
    var steps: Int
    var windows: [SwitchWindow]?
    var released = false
    var canShow = false
    var panel: SwitchPanel?

    private let startedForward: Bool

    init(_ steps: Int) {
        self.steps = steps
        startedForward = steps > 0
    }

    // When the foreground app has no eligible window (e.g. Finder desktop),
    // the first Tab selects the very first candidate instead of skipping it.
    var selection: Int? {
        guard let windows, !windows.isEmpty else { return nil }
        let start = windows[0].focused || !startedForward ? 0 : -1
        return ((start + steps) % windows.count + windows.count) % windows.count
    }
}

private final class SwitchTap {
    private var port: CFMachPort?
    private var keys = SwitchKeys()
    private var windowsEnabled = false
    private var inputs: InputSources?
    private var actions = Set<InputShortcut>()
    private var shortcuts = InputShortcuts()
    private var session: SwitchSession?
    private let worker = DispatchQueue(label: "Winify.SwitchWindows", qos: .userInteractive)

    var active: Bool {
        guard let port else { return false }
        return CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port)
    }

    init?() {
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown,
                    .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp, .leftMouseDragged,
                    .rightMouseDragged, .otherMouseDragged, .scrollWheel]
            .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, info in
                    guard let info else { return Unmanaged.passUnretained(event) }
                    let tap = Unmanaged<SwitchTap>.fromOpaque(info).takeUnretainedValue()
                    return tap.process(type, event) ? nil : Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return nil }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    func configure(windows: Bool, actions: Set<InputShortcut>) {
        if windowsEnabled != windows {
            windowsEnabled = windows
            keys = SwitchKeys()
            cancel()
        }
        if self.actions != actions {
            self.actions = actions
            shortcuts = InputShortcuts()
            if actions.isEmpty { inputs = nil }
            else if inputs == nil { inputs = InputSources() }
        }
    }

    func stop() {
        inputs = nil
        cancel()
        if let port { CFMachPortInvalidate(port) }
        port = nil
    }

    deinit { stop() }

    private func process(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancel()
            keys = SwitchKeys()
            shortcuts = InputShortcuts()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        // Both modules share this tap so a consumed Tab still cancels Option-Shift.
        if let inputs {
            let keyboard = type == .flagsChanged || type == .keyDown || type == .keyUp
            let code = keyboard ? Int(event.getIntegerValueField(.keyboardEventKeycode)) : 0
            let result = shortcuts.route(type, code: code, flags: event.flags, time: event.timestamp,
                                         repeated: type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                                         enabled: actions)
            if result.action != nil || result.restoreStep {
                DispatchQueue.main.async { [weak inputs] in inputs?.perform(result) }
            }
            if result.consume { return true }
        }
        guard windowsEnabled else { return false }
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            if let session, type != .leftMouseDown || session.panel?.contains(event.location) != true { cancel() }
            return false
        }
        guard type == .keyDown || type == .keyUp || type == .flagsChanged else { return false }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        // A new shortcut takes precedence over a slow, already released switch.
        if session?.released == true && type == .keyDown &&
            event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { cancel() }
        let action = keys.route(type, code: code, flags: event.flags,
                                repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                                choosing: session?.released == false)
        switch action {
        case .pass: return false
        case .swallow: return true
        case .cancelAndPass: cancel(); return false
        case .cancel: cancel()
        case .step(let delta):
            if let session, !session.released {
                session.steps += delta
                schedule(session)
            } else { begin(delta) }
        case .commit:
            if let session {
                session.released = true
                schedule(session)
            }
            return type != .flagsChanged
        }
        return true
    }

    private func begin(_ delta: Int) {
        cancel()
        let current = SwitchSession(delta)
        session = current
        // Resolve windows off the event tap. A quick tap still commits when
        // enumeration completes, without flashing a panel on screen.
        worker.async { [weak self, weak current] in
            guard current != nil else { return }
            let windows = SwitchWindow.collect()
            DispatchQueue.main.async { [weak self, weak current] in
                guard let self, let current, self.session === current else { return }
                current.windows = windows
                self.update(current)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self, weak current] in
            guard let self, let current, self.session === current else { return }
            current.canShow = true
            self.update(current)
        }
    }

    private func schedule(_ current: SwitchSession) {
        DispatchQueue.main.async { [weak self, weak current] in
            guard let self, let current, self.session === current else { return }
            self.update(current)
        }
    }

    private func update(_ current: SwitchSession) {
        guard let windows = current.windows else { return }
        guard let selected = current.selection else { cancel(); return }
        if current.released { commit(selected); return }
        guard current.canShow else { return }
        if current.panel == nil {
            current.panel = SwitchPanel(windows: windows) { [weak self, weak current] index in
                guard let self, let current, self.session === current else { return }
                self.commit(index)
            }
        }
        current.panel?.show(selected)
    }

    private func commit(_ index: Int) {
        guard let windows = session?.windows, windows.indices.contains(index) else { return }
        let target = windows[index]
        cancel()
        guard !target.focused else { return }
        worker.async { [weak self] in
            guard self != nil else { return }
            target.raise { [weak self] in self != nil }
        }
    }

    private func cancel() {
        session?.panel?.dismiss()
        session = nil
    }
}
