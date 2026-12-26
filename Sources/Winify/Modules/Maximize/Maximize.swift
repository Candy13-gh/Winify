import AppKit
import ApplicationServices
import os

final class Maximize: ObservableObject {
    private let defaults: UserDefaults
    private var tap: GreenTap?
    private var running = false
    private let log = Logger(subsystem: "io.github.candy13-gh.Winify", category: "Maximize")
    @Published private(set) var listening = false
    @Published private(set) var trusted = false
    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "maximize.enabled")
            if running { refresh() }
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: "maximize.enabled")
    }

    func start() {
        running = true
        refresh()
    }

    func refresh() {
        guard running else { return }
        let allowed = AXIsProcessTrusted()
        if trusted != allowed { trusted = allowed }
        if enabled && allowed {
            if tap?.active != true {
                tap?.stop()
                tap = GreenTap.start()
            }
        } else {
            tap?.stop()
            tap = nil
        }
        let active = tap?.active == true
        if active != listening {
            listening = active
            log.notice("Green button listener active: \(active, privacy: .public)")
        }
    }

    func stop() {
        running = false
        tap?.stop()
        tap = nil
        listening = false
    }

    deinit { tap?.stop() }
}

// Resolve external title bars on the worker. WinifyWindow handles Winify's
// own controls on the main thread.
private final class GreenTap {
    private var port: CFMachPort!
    private var pressed: GreenPress?
    private let hitQueue = DispatchQueue(label: "Winify.GreenHit", qos: .userInteractive)
    private let resizeQueue = DispatchQueue(label: "Winify.GreenResize", qos: .userInitiated)
    private lazy var history = WindowHistory(queue: resizeQueue)
    private let slot = DispatchSemaphore(value: 1)
    var active: Bool { CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port) }

    static func start() -> GreenTap? {
        let tap = GreenTap()
        let mask: CGEventMask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<GreenTap>.fromOpaque(context).takeUnretainedValue()
                return tap.process(type, event) ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(tap).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return nil }
        tap.port = port
        CGEvent.tapEnable(tap: port, enable: true)
        Thread.detachNewThread {
            // Retain callback context until the port is removed from this loop.
            withExtendedLifetime(tap) {
                let loop = CFRunLoopGetCurrent()
                CFRunLoopAddSource(loop, source, .defaultMode)
                CFRunLoopRun()
                CFRunLoopRemoveSource(loop, source, .defaultMode)
            }
        }
        return tap
    }

    func stop() {
        CFMachPortInvalidate(port)
        endObservation()
    }

    private func endObservation() {
        resizeQueue.async { [weak self] in self?.history.manual.stopWatching() }
    }

    private final class Hit {
        let done = DispatchSemaphore(value: 0)
        let nearControls = DispatchSemaphore(value: 0)
        var press: GreenPress?
    }

    private func target(at point: CGPoint, pid: pid_t?, id: CGWindowID) -> GreenPress? {
        // A hung app must not stall unrelated clicks or queue up more AX calls.
        guard slot.wait(timeout: .now()) == .success else { return nil }
        let start = DispatchTime.now()
        let hit = Hit()
        hitQueue.async { [slot] in
            let window = WindowLayout.ServerWindow.lookup(id)
            if GreenButton.owner(at: point, window: window) != nil {
                hit.nearControls.signal()
            }
            hit.press = GreenButton.press(at: point, eventPID: pid, window: window)
            slot.signal()
            hit.done.signal()
        }
        if hit.done.wait(timeout: start + .milliseconds(55)) == .timedOut {
            guard hit.nearControls.wait(timeout: .now()) == .success,
                  hit.done.wait(timeout: start + .milliseconds(165)) == .success else { return nil }
        }
        return hit.press
    }

    private func process(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            pressed = nil
            endObservation()
            if CFMachPortIsValid(port) { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        if type == .leftMouseDown {
            pressed = nil
            let pid = GreenButton.externalPID(event.getIntegerValueField(.eventTargetUnixProcessID))
            let plain = GreenButton.accepts(event.flags)
            let raw = event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)
            let fallback = event.getIntegerValueField(.mouseEventWindowUnderMousePointer)
            let id = CGWindowID(exactly: raw > 0 ? raw : fallback) ?? 0
            if plain, pid != nil || id != 0 {
                pressed = target(at: event.location, pid: pid, id: id)
            }
            resizeQueue.async { [weak self, click = pressed] in
                guard let self, self.active else { return }
                self.history.beginPress(click)
            }
            if pressed != nil { return true }
            guard plain, let pid else { return false }
            let down = event.location
            resizeQueue.async { [weak self] in
                guard let self, self.active else { return }
                self.history.manual.watch(pid: pid, id: id, down: down, queue: self.resizeQueue) { [weak self] in
                    self?.active == true
                }
            }
            return false
        }
        guard type == .leftMouseUp else { return false }
        let point = event.location
        resizeQueue.async { [weak self] in self?.history.manual.release(at: point) }
        guard let click = pressed else { return false }
        pressed = nil
        guard click.button.bounds.contains(point) else { return true }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.active else { return }
            let screens = WindowLayout.displays()
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            self.resizeQueue.async { [self] in
                guard self.active, AXIsProcessTrusted() else { return }
                self.history.toggle(click, screens: screens, reduceMotion: reduceMotion) { [weak self] in
                    self?.active == true
                }
            }
        }
        return true
    }
}
