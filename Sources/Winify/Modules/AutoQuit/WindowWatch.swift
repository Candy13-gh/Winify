import AppKit
import ApplicationServices

// Each observer is attached to the main run loop. Its callback never blocks on
// another process. AX reads and registrations run serially per application.
private func windowEvent(_ observer: AXObserver, _ element: AXUIElement,
                         _ name: CFString, _ context: UnsafeMutableRawPointer?) {
    WindowWatch.receive(observer, element: element, event: name as String)
}

final class WindowWatch {
    private static var active = [ObjectIdentifier: WindowWatch]()
    private let process: NSRunningApplication
    private let observer: AXObserver
    private let root: AXUIElement
    private let queue: DispatchQueue
    private var windows = [AXUIElement]()
    private var countdown = Countdown()
    private var scanning = false
    private var rescan = false
    private var stopped = false
    private let delay: Int
    private let permitted: () -> Bool

    init?(_ app: NSRunningApplication, delay: Int, permitted: @escaping () -> Bool) {
        let pid = app.processIdentifier
        var ref: AXObserver?
        guard AXObserverCreate(pid, windowEvent, &ref) == .success, let ref else { return nil }
        process = app
        observer = ref
        root = AXUIElementCreateApplication(pid)
        queue = DispatchQueue(label: "Winify.AX.\(pid)", qos: .userInitiated)
        self.delay = delay
        self.permitted = permitted
        Self.active[ObjectIdentifier(ref)] = self
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(ref), .commonModes)
        queue.async { [root] in
            AXUIElementSetMessagingTimeout(root, 0.45)
            for name in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification] {
                AXObserverAddNotification(ref, root, name as CFString, nil)
            }
        }
        scan()
    }

    func stop() {
        stopped = true
        countdown.cancel()
        Self.active[ObjectIdentifier(observer)] = nil
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        windows.removeAll()
    }

    private static func readWindows(_ app: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success
        else { return nil }
        return value as? [AXUIElement]
    }

    func scan() {
        guard !stopped else { return }
        if scanning { rescan = true; return }
        scanning = true
        let known = windows
        queue.async { [observer, root, weak self] in
            let current = Self.readWindows(root)
            var added = [AXUIElement]()
            for window in current ?? [] where !known.contains(where: { CFEqual($0, window) }) {
                // Don't use the disappearance of a transient popover, sheet or
                // preferences dialog alone to infer the user closed the last window.
                var role: CFTypeRef?
                guard AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &role) == .success,
                      role as? String == kAXStandardWindowSubrole else { continue }
                let result = AXObserverAddNotification(observer, window, kAXUIElementDestroyedNotification as CFString, nil)
                if result == .success || result == .notificationAlreadyRegistered { added.append(window) }
            }
            let discovered = added
            DispatchQueue.main.async {
                guard let self, !self.stopped else { return }
                self.scanning = false
                self.windows.append(contentsOf: discovered)
                if !discovered.isEmpty { self.countdown.cancel() }
                if self.rescan {
                    self.rescan = false
                    self.scan()
                }
            }
        }
    }

    fileprivate static func receive(_ observer: AXObserver, element: AXUIElement, event: String) {
        guard let watch = active[ObjectIdentifier(observer)] else { return }
        switch event {
        case kAXWindowCreatedNotification:
            watch.countdown.cancel()
            watch.scan()
        case kAXUIElementDestroyedNotification:
            guard let index = watch.windows.firstIndex(where: { CFEqual($0, element) }) else { return }
            watch.windows.remove(at: index)
            if watch.windows.isEmpty { watch.scheduleCheck() }
        default:
            watch.scan()
        }
    }

    private func scheduleCheck() {
        let id = countdown.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in
            guard let self, self.countdown.isCurrent(id), !self.process.isTerminated else { return }
            self.queue.async { [root = self.root, weak self] in
                let count = Self.readWindows(root)?.count
                DispatchQueue.main.async {
                    guard let self, self.countdown.finish(id, remaining: count),
                          self.windows.isEmpty, self.permitted(), self.process.isFinishedLaunching,
                          !self.process.isTerminated, self.process.activationPolicy == .regular else { return }
                    self.process.terminate()
                }
            }
        }
    }
}
