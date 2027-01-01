import AppKit

// The annotated tap sees the destination PID, but by then Mirroring can
// already have processed the physical notch. Intercept earlier and check
// the actual topmost window, including when Mirroring isn't frontmost.
final class MirrorSwipeTap {
    private let app: NSRunningApplication
    private let sender: UInt64
    private let settings: MouseSettings
    private let onStart: () -> Void
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var gesture: MirrorGesture?
    private var timer: Timer?
    private var window: CGWindowID = 0

    init?(app: NSRunningApplication, settings: MouseSettings, onStart: @escaping () -> Void) {
        guard settings.simulateTrackpad, !app.isTerminated, let sender = MirrorGesture.trackpad() else { return nil }
        self.app = app
        self.sender = sender
        self.settings = settings
        self.onStart = onStart
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<MirrorSwipeTap>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    tap.reset()
                    if let port = tap.port { CGEvent.tapEnable(tap: port, enable: true) }
                } else if tap.handle(event) { return nil }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return nil }
        port = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    deinit {
        reset()
        if let port { CFMachPortInvalidate(port) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    private func hit(_ point: CGPoint) -> CGWindowID {
        guard !app.isTerminated else { return 0 }
        let flipped = CGPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
        return CGWindowID(clamping: NSWindow.windowNumber(at: flipped, belowWindowWithWindowNumber: 0))
    }

    private func reset() {
        timer?.invalidate()
        timer = nil
        gesture = nil
        window = 0
    }

    private func post(_ event: CGEvent) { event.post(tap: .cghidEventTap) }

    private func handle(_ event: CGEvent) -> Bool {
        let tag = event.getIntegerValueField(.eventSourceUserData)
        guard tag != Wheel.marker, tag != Wheel.mirrorMarker else { return false }
        guard case let .scroll(x, y) = Wheel.route(event, settings: settings) else {
            if gesture != nil { reset() }
            return false
        }
        let point = event.location
        let id = hit(point)
        guard id != 0 else { reset(); return false }
        let now = ProcessInfo.processInfo.systemUptime
        if let current = gesture, window == id, current.x == x, current.y == y,
           current.flags.intersection(MouseSettings.modifiers) == event.flags.intersection(MouseSettings.modifiers) {
            gesture?.add(at: now)
            return true
        }
        if window == id { gesture?.end(at: point).forEach(post) }
        reset()
        guard let target = WindowLayout.ServerWindow.lookup(id), target.normal,
              target.owner == app.processIdentifier, min(target.bounds.width, target.bounds.height) > 200 else {
            return false
        }
        var swipe = MirrorGesture(sender: sender, x: x, y: y, flags: event.flags, settings: settings,
                                  reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, now: now)
        let first = swipe.frame(at: now, point: point)
        guard !first.isEmpty else { return false }
        onStart()
        first.forEach(post)
        if !swipe.finished {
            window = id
            gesture = swipe
            let watch = Timer(fire: Date(timeIntervalSinceNow: MirrorScroll.interval),
                              interval: MirrorScroll.interval, repeats: true) { [weak self] _ in self?.advance() }
            timer = watch
            RunLoop.main.add(watch, forMode: .common)
        }
        return true
    }

    private func advance() {
        guard let cursor = CGEvent(source: nil), window != 0, hit(cursor.location) == window else {
            // Never lift on a different window or resume an abandoned swipe.
            reset()
            return
        }
        let flags = CGEventSource.flagsState(.combinedSessionState).intersection(MouseSettings.modifiers)
        if gesture?.flags.intersection(MouseSettings.modifiers) != flags {
            gesture?.end(at: cursor.location).forEach(post)
            reset()
            return
        }
        gesture?.frame(at: ProcessInfo.processInfo.systemUptime, point: cursor.location).forEach(post)
        if gesture?.finished != false { reset() }
    }
}
