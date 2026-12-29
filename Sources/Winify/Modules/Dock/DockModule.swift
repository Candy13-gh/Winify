import AppKit
import ApplicationServices
import os

final class DockModule: ObservableObject {
    private let defaults: UserDefaults
    private var running = false
    private var tap: DockTap?
    private let log = Logger(subsystem: "io.github.candy13-gh.Winify", category: "Dock")
    @Published private(set) var trusted = false
    @Published private(set) var listening = false
    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "dock.enabled")
            if running { refresh() }
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: "dock.enabled")
    }

    func start() {
        running = true
        refresh()
    }

    func refresh() {
        guard running else { return }
        let allowed = enabled && AXIsProcessTrusted()
        if trusted != allowed { trusted = allowed }
        if !allowed || tap?.active != true {
            tap?.stop()
            tap = allowed ? DockTap() : nil
        }
        let active = tap?.active == true
        if active != listening {
            listening = active
            log.notice("Dock listener active: \(active, privacy: .public)")
        }
    }

    func stop() {
        running = false
        tap?.stop()
        tap = nil
        listening = false
    }
}

struct DockClick {
    static func plain(_ flags: CGEventFlags) -> Bool {
        flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]).isEmpty
    }

    static func uninterrupted(since release: TimeInterval) -> Bool {
        let elapsed = ProcessInfo.processInfo.systemUptime - release
        guard elapsed >= 0, elapsed < 1.2 else { return false }
        return [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown].allSatisfy {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) >= elapsed
        }
    }

    static func matches(from start: CGPoint, to end: CGPoint, flags: CGEventFlags) -> Bool {
        plain(flags) && hypot(start.x - end.x, start.y - end.y) < 5
    }
}

// Only receive events addressed to the current Dock. The main run loop owns
// the gesture and menu. Never make AX calls from a tap callback.
private final class DockTap {
    private let dock: NSRunningApplication
    private let worker = DispatchQueue(label: "Winify.DockAX", qos: .userInteractive)
    // A slow background app must never hold up the click path.
    private let previewWorker = DispatchQueue(label: "Winify.DockPreview", qos: .userInitiated)
    private var previewRunning = false
    private var pendingPoint: CGPoint?
    private var port: CFMachPort?
    private var picker: DockPicker?
    private let marker = Int64.random(in: 1...Int64.max)
    private var press: Press?
    private var instances = DockInstances()
    private var activation: NSObjectProtocol?
    private var generation = 0
    private var windowOrders: [NSRunningApplication: DockWindowOrder] = [:]
    private var appActivation: NSObjectProtocol?

    private final class Press {
        let down: CGEvent
        var target: DockTarget?
        var up: CGEvent?
        var repeatsPicker = false
        init(_ down: CGEvent) { self.down = down }
    }

    var active: Bool {
        guard !dock.isTerminated, let port else { return false }
        return CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port)
    }

    init?() {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
            .first(where: { !$0.isTerminated }) else { return nil }
        dock = app
        let mask: CGEventMask = (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) | (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.mouseMoved.rawValue)
        guard let port = CGEvent.tapCreateForPid(pid: dock.processIdentifier, place: .headInsertEventTap,
                options: .defaultTap, eventsOfInterest: mask, callback: { proxy, type, event, info in
                    guard let info else { return Unmanaged.passUnretained(event) }
                    let tap = Unmanaged<DockTap>.fromOpaque(info).takeUnretainedValue()
                    return tap.handle(proxy, type, event) ? nil : Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return nil }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        let workspace = NSWorkspace.shared
        appActivation = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular, app.processIdentifier != getpid() else { return }
            _ = self?.order(for: app)
        }
        if let front = workspace.frontmostApplication, front.processIdentifier != getpid() {
            _ = order(for: front)
        }
    }

    private func order(for app: NSRunningApplication) -> DockWindowOrder {
        windowOrders = windowOrders.filter { !$0.key.isTerminated }
        if let order = windowOrders[app] { return order }
        let order = DockWindowOrder()
        windowOrders[app] = order
        order.observe(app)
        return order
    }

    func stop() {
        pendingPoint = nil
        stopLearning()
        if let appActivation { NSWorkspace.shared.notificationCenter.removeObserver(appActivation) }
        appActivation = nil
        windowOrders.removeAll()
        picker?.dismiss()
        if let port { CFMachPortInvalidate(port) }
        port = nil
        passThrough()
    }

    deinit { stop() }

    // Replay the original press before the first real drag. A timeout also
    // returns long presses to Dock so its context menu remains available.
    private func passThrough(_ proxy: CGEventTapProxy? = nil) {
        guard let current = press else { return }
        press = nil
        if current.repeatsPicker { picker?.dismiss() }
        guard !dock.isTerminated else { return }
        for saved in [current.down, current.up].compactMap({ $0 }) {
            if let proxy { saved.tapPostEvent(proxy) }
            else {
                saved.setIntegerValueField(.eventSourceUserData, value: marker)
                saved.postToPid(dock.processIdentifier)
            }
        }
    }

    private func handle(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stopLearning()
            passThrough()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        guard event.getIntegerValueField(.eventSourceUserData) != marker else { return false }
        if type == .mouseMoved {
            guard press == nil, DockClick.plain(event.flags),
                  picker?.keepsOpen(at: event.location, flags: event.flags) != true else {
                pendingPoint = nil
                return false
            }
            preview(at: event.location)
            return false
        }
        if type == .leftMouseDown {
            pendingPoint = nil
            stopLearning()
            passThrough(proxy)
            guard DockClick.plain(event.flags), let copy = event.copy() else {
                picker?.dismiss()
                return false
            }
            let current = Press(copy)
            press = current
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300)) { [weak self, weak current] in
                guard let self, let current, self.press === current else { return }
                self.passThrough()
            }
            // Consume both halves of a repeat without dismissing, looking up
            // windows or losing scroll position. Long presses and drags pass through.
            if picker?.consumesClick(at: copy.location, flags: copy.flags) == true {
                current.repeatsPicker = true
                return true
            }
            picker?.dismiss()
            let deadline = DispatchTime.now() + .milliseconds(210)
            let point = copy.location
            worker.async { [weak self, weak current, instances, pid = dock.processIdentifier] in
                guard current != nil, DispatchTime.now() < deadline else { return }
                let hit = DockWindows.lookup(dock: pid, at: point, deadline: deadline, instances: instances)
                DispatchQueue.main.async { [weak self, weak current] in
                    guard let self, let current, self.press === current else { return }
                    guard let hit else { self.passThrough(); return }
                    current.target = hit
                    if current.up != nil { self.finish(current, hit) }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: deadline) { [weak self, weak current] in
                guard let self, let current, self.press === current, current.target == nil else { return }
                self.passThrough()
            }
            return true
        }
        guard let current = press, current.up == nil else { return false }
        guard DockClick.matches(from: current.down.location, to: event.location, flags: event.flags) else {
            passThrough(proxy)
            return false
        }
        if type == .leftMouseDragged { return true }
        guard type == .leftMouseUp, let up = event.copy() else {
            passThrough(proxy)
            return false
        }
        if current.repeatsPicker {
            press = nil
            return true
        }
        current.up = up
        if let hit = current.target { finish(current, hit, proxy: proxy) }
        return true
    }

    // Start immediately on entry. During an AX read only keep the latest
    // pointer position, then check the live cursor before showing anything.
    private func preview(at point: CGPoint) {
        guard !previewRunning else { pendingPoint = point; return }
        previewRunning = true
        let started = ProcessInfo.processInfo.systemUptime
        let deadline = DispatchTime.now() + .milliseconds(210)
        previewWorker.async { [weak self, instances, pid = dock.processIdentifier] in
            let hit = DockWindows.lookup(dock: pid, at: point, deadline: deadline, instances: instances, preview: true)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.previewRunning = false
                let next = self.pendingPoint
                self.pendingPoint = nil
                guard self.active, self.press == nil, let cursor = CGEvent(source: nil),
                      DockClick.plain(CGEventSource.flagsState(.combinedSessionState)),
                      NSEvent.pressedMouseButtons == 0 else { return }
                let location = cursor.location
                guard self.picker?.keepsOpen(at: location, flags: []) != true else { return }
                if case .windows(let windows) = hit, windows.icon.contains(location),
                   DockClick.uninterrupted(since: started) {
                    self.showPicker(windows)
                } else if let next, next != point {
                    self.preview(at: next)
                }
            }
        }
    }

    private func stopLearning() {
        generation &+= 1
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
    }

    private func learnNextActivation(_ tile: DockInstances.Tile) {
        stopLearning()
        let ticket = generation
        let workspace = NSWorkspace.shared
        let previous = workspace.frontmostApplication
        activation = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, self.generation == ticket else { return }
            self.stopLearning()
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.isActive else { return }
            self.instances.learn(tile, previous: previous, activated: app)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(450)) { [weak self] in
            guard let self, self.generation == ticket else { return }
            self.stopLearning()
        }
    }

    private func finish(_ current: Press, _ target: DockTarget, proxy: CGEventTapProxy? = nil) {
        guard press === current else { return }
        let hit: DockWindows
        switch target {
        case .native(let tile):
            learnNextActivation(tile)
            passThrough(proxy)
            return
        case .windows(let windows):
            hit = windows
        }
        if hit.action == .nativeRestore {
            // Deliver the original click exactly once. Dock owns both the
            // deminiaturization animation and activation of the app.
            passThrough(proxy)
            let release = ProcessInfo.processInfo.systemUptime
            let ticket = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(650)) { [weak self] in
                guard let self, self.generation == ticket, self.active else { return }
                self.worker.async { [weak self] in
                    hit.restoreIfNeeded { self != nil && DockClick.uninterrupted(since: release) }
                }
            }
            return
        }
        press = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, self.active, !hit.app.isTerminated else { return }
            guard hit.action == .choose else {
                self.worker.async { hit.perform(index: 0) }
                return
            }
            // A rapid second click may already have queued its lookup
            // before the first picker became visible.
            if self.picker?.keepsOpen(at: current.down.location, flags: current.down.flags) == true { return }
            self.showPicker(hit)
        }
    }

    private func showPicker(_ hit: DockWindows) {
        guard !hit.app.isTerminated else { return }
        self.picker?.dismiss()
        let ordered = self.order(for: hit.app).arrange(hit)
        let list = DockPicker(ordered, worker: self.worker)
        self.picker = list
        list.show { [weak self, weak list] selected in
            guard let self, self.picker === list else { return }
            self.picker = nil
            guard let selected, self.active else { return }
            self.worker.async { ordered.perform(selected) }
        }
    }
}
