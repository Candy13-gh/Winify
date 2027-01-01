import AppKit
import ApplicationServices
import os

final class Mouse: ObservableObject {
    private let defaults: UserDefaults
    private let log = Logger(subsystem: "io.github.candy13-gh.Winify", category: "Mouse")
    private var running = false
    private var tap: WheelTap?
    @Published private(set) var trusted = false
    @Published private(set) var listening = false
    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "mouse.enabled")
            if running { refresh() }
        }
    }
    @Published var settings: MouseSettings {
        didSet {
            guard oldValue != settings else { return }
            if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: "mouse.settings.v1") }
            tap?.settings = settings
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: "mouse.enabled")
        var saved = defaults.data(forKey: "mouse.settings.v1").flatMap {
            try? JSONDecoder().decode(MouseSettings.self, from: $0)
        } ?? MouseSettings()
        saved.speed = min(2, max(0.5, saved.speed))
        settings = saved
    }

    func start() {
        running = true
        refresh()
    }

    func refresh() {
        guard running else { return }
        let allowed = enabled && AXIsProcessTrusted()
        if trusted != allowed { trusted = allowed }
        if allowed {
            if tap?.active != true { tap = WheelTap(settings: settings) }
        } else { tap = nil }
        let active = tap?.active == true
        if active != listening {
            listening = active
            log.notice("Wheel listener active: \(active, privacy: .public)")
        }
    }

    func stop() {
        running = false
        tap = nil
        listening = false
    }
}

// Both the event source and the animation timer run on the main run loop.
// No AX queries, sleeps or file access in the scroll callback.
private final class WheelTap {
    private var port: CFMachPort!
    private var source: CFRunLoopSource!
    private var motion: WheelMotion?
    private var mirrorApp: NSRunningApplication?
    private var mirrorLaunch: NSObjectProtocol?
    private var mirrorScroll: MirrorScroll?
    private var timer: Timer?
    private var lastZoom: (pid: pid_t, inward: Bool, time: TimeInterval)?
    var settings: MouseSettings { didSet { cancel(); lastZoom = nil } }
    var active: Bool { CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port) }

    init?(settings: MouseSettings) {
        self.settings = settings
        // Resolve the app outside the tap. Scrolling follows the event target,
        // even when the foreground app is on the other side of the screen.
        mirrorLaunch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == MirrorScroll.bundleID else { return }
            self?.mirrorApp = app
        }
        mirrorApp = NSRunningApplication.runningApplications(withBundleIdentifier: MirrorScroll.bundleID)
            .first { !$0.isTerminated }
        let mask = (CGEventMask(1) << CGEventType.scrollWheel.rawValue)
                 | (CGEventMask(1) << MirrorGesture.type.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<WheelTap>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    tap.cancel()
                    CGEvent.tapEnable(tap: tap.port, enable: true)
                    return Unmanaged.passUnretained(event)
                }
                return tap.handle(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return nil }
        self.port = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    deinit {
        if let mirrorLaunch { NSWorkspace.shared.notificationCenter.removeObserver(mirrorLaunch) }
        cancel()
        if let port { CFMachPortInvalidate(port) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    private func cancel() {
        timer?.invalidate()
        timer = nil
        motion = nil
        if let scroll = mirrorScroll, let app = mirrorApp,
           app.processIdentifier == scroll.pid, !app.isTerminated {
            scroll.finish().forEach(postMirror)
        }
        mirrorScroll = nil
    }

    private func postMirror(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: Wheel.mirrorMarker)
        event.post(tap: .cgSessionEventTap)
    }

    private func startMirror(_ event: CGEvent, pid: pid_t, x: Int, y: Int) -> Unmanaged<CGEvent>? {
        if mirrorScroll?.append(event, x: x, y: y) == true { return nil }
        cancel()
        guard let scroll = MirrorScroll(pid: pid, event: event, x: x, y: y, settings: settings,
                                        reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                        screenSpan: span(at: event.location, horizontal: x != 0))
        else { return Unmanaged.passUnretained(event) }
        let packet = scroll.next()
        guard let first = packet.first else { return Unmanaged.passUnretained(event) }
        if !scroll.finished {
            mirrorScroll = scroll
            let watch = Timer(timeInterval: MirrorScroll.interval, repeats: true) { [weak self] _ in
                self?.tickMirror()
            }
            timer = watch
            RunLoop.main.add(watch, forMode: .common)
        }
        // Keep a previous lift and the next contact ordered on the same
        // session queue, including when reversing the wheel mid-gesture.
        if scroll.simulating {
            packet.forEach(postMirror)
            return nil
        }
        return Unmanaged.passRetained(first)
    }

    private func tickMirror() {
        guard active, let scroll = mirrorScroll, let app = mirrorApp,
              app.processIdentifier == scroll.pid, !app.isTerminated, let cursor = CGEvent(source: nil),
              scroll.matches(cursor.location, flags: CGEventSource.flagsState(.combinedSessionState))
        else { cancel(); return }
        scroll.next().forEach(postMirror)
        if scroll.finished { cancel() }
    }

    private func span(at point: CGPoint, horizontal: Bool) -> Double {
        var display = CGDirectDisplayID()
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0 else {
            return horizontal ? 1920 : 1080
        }
        let bounds = CGDisplayBounds(display)
        return horizontal ? bounds.width : bounds.height
    }

    private func handle(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let original = Unmanaged.passUnretained(event)
        let marker = event.getIntegerValueField(.eventSourceUserData)
        if marker == Wheel.marker { return original }
        if marker == Wheel.mirrorMarker {
            // The window under the cursor can change between animation ticks.
            guard let app = mirrorApp, MirrorScroll.targets(event, pid: app.processIdentifier),
                  !app.isTerminated else { return nil }
            return original
        }
        guard event.type == .scrollWheel else { return original }
        let now = ProcessInfo.processInfo.systemUptime
        switch Wheel.route(event, settings: settings) {
        case .pass:
            cancel()
            return original
        case .zoom(let inward):
            cancel()
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid > 0 else { return original }
            let target = event.getIntegerValueField(.eventTargetUnixProcessID)
            guard target <= 0 || target == Int64(pid) else { return original }
            if let lastZoom, lastZoom.pid == pid, lastZoom.inward == inward, now - lastZoom.time < 0.08 { return nil }
            guard let keys = Wheel.zoomKeys(inward: inward) else { return original }
            lastZoom = (pid, inward, now)
            for key in keys { key.postToPid(pid) }
            return nil
        case .scroll(let x, let y):
            lastZoom = nil
            if let app = mirrorApp, MirrorScroll.targets(event, pid: app.processIdentifier), !app.isTerminated {
                return startMirror(event, pid: app.processIdentifier, x: x, y: y)
            }
            if mirrorScroll != nil { cancel() }
            var next = WheelMotion(x: x, y: y, event: event, settings: settings, now: now,
                                   screenSpan: span(at: event.location, horizontal: x != 0),
                                   reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                   previous: motion)
            let step = next.step(at: now)
            motion = next
            if step.done {
                timer?.invalidate()
                timer = nil
            } else if timer == nil {
                let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.tick() }
                self.timer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
            guard step.x != 0 || step.y != 0 else { return nil }
            guard let first = Wheel.pixels(x: step.x, y: step.y, at: next.point, flags: next.flags) else {
                cancel()
                return original
            }
            return Unmanaged.passRetained(first)
        }
    }

    private func tick() {
        guard active, var current = motion, let cursor = CGEvent(source: nil),
              current.matches(cursor.location, flags: CGEventSource.flagsState(.combinedSessionState)) else {
            cancel()
            return
        }
        let delta = current.step(at: ProcessInfo.processInfo.systemUptime)
        if delta.x != 0 || delta.y != 0 {
            Wheel.pixels(x: delta.x, y: delta.y, at: current.point, flags: current.flags)?.post(tap: .cgSessionEventTap)
        }
        // Retain timing history for a second flick without running an idle timer.
        motion = current
        if delta.done {
            timer?.invalidate()
            timer = nil
        }
    }
}
