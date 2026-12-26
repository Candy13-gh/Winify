import AppKit
import ApplicationServices
import os

struct GreenButton {
    let window: AXUIElement
    let bounds: CGRect
    let control: AXUIElement?
    let zoomOnly: Bool

    static func accepts(_ flags: CGEventFlags) -> Bool {
        flags.intersection([.maskShift, .maskControl, .maskCommand, .maskAlternate, .maskSecondaryFn]).isEmpty
    }

    static func isGreen(role: String?, subrole: String?, enabled: Bool) -> Bool {
        role == kAXButtonRole && enabled &&
            (subrole == kAXFullScreenButtonSubrole || subrole == kAXZoomButtonSubrole)
    }

    // A system-wide AX hit test can call directly into this process's AppKit
    // views on the calling thread. Never do that from the event tap or its queues.
    static func externalPID(_ target: Int64) -> pid_t? {
        guard let pid = pid_t(exactly: target), pid > 0, pid != getpid() else { return nil }
        return pid
    }

    // NeteaseMusic 3.1.15 draws all three lights in one custom window. Only
    // use its measured green circle for a normal, non-mini player on this app.
    static func musicLight(bundleID: String?, standard: Bool, frame: CGRect, at point: CGPoint) -> CGRect? {
        guard bundleID == "com.netease.163music", standard, frame.width >= 800, frame.height >= 500 else { return nil }
        let x = frame.minX + 56, y = frame.minY + 16
        guard hypot(point.x - x, point.y - y) <= 7 else { return nil }
        return CGRect(x: x - 7, y: y - 7, width: 14, height: 14)
    }

    static func element(_ object: AXUIElement, _ name: String, pid: pid_t) -> AXUIElement? {
        guard let value = attribute(object, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let result = value as! AXUIElement
        var owner: pid_t = 0
        guard AXUIElementGetPid(result, &owner) == .success, owner == pid else { return nil }
        AXUIElementSetMessagingTimeout(result, 0.035)
        return result
    }

    static func nearControls(_ point: CGPoint, in rect: CGRect) -> Bool {
        rect.contains(point) && point.y - rect.minY <= 90 && point.x - rect.minX <= 150
    }

    // The event may still point to a system process after a Dock transition.
    // Only override its destination for a visible, normal window and require
    // the owner's AX window and actual control to match before consuming it.
    static func owner(at point: CGPoint, window: WindowLayout.ServerWindow?) -> pid_t? {
        guard let window, window.normal, nearControls(point, in: window.bounds) else { return nil }
        return externalPID(Int64(window.owner))
    }

    static func press(at point: CGPoint, eventPID: pid_t?, window: WindowLayout.ServerWindow?) -> GreenPress? {
        if let window, let pid = owner(at: point, window: window) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.115)
            if let button = restoredControl(in: app, pid: pid, frame: window.bounds, at: point) {
                return GreenPress(button: button, pid: pid)
            }
        }
        // Custom title bars may not expose AXFullScreenButton. Only try the
        // existing hit test if it would address the same owner.
        guard let pid = eventPID, window == nil || window?.owner == pid,
              let button = hit(at: point, pid: pid) else { return nil }
        return GreenPress(button: button, pid: pid)
    }

    static func hit(at point: CGPoint, pid: pid_t) -> GreenButton? {
        guard externalPID(Int64(pid)) != nil else { return nil }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.035)
        // The custom player may return no hit, or a generic content view.
        // Inspect its main window rather than relying on the hit's child role.
        if let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
           bundle == "com.netease.163music",
           let main = element(application, kAXMainWindowAttribute, pid: pid)
                    ?? element(application, kAXFocusedWindowAttribute, pid: pid),
           let rect = frame(of: main),
           let bounds = musicLight(bundleID: bundle,
                                   standard: attribute(main, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                                   frame: rect, at: point), !isFullScreen(main) {
            if let focused = element(application, kAXFocusedWindowAttribute, pid: pid),
               !CFEqual(focused, main) { return nil }
            return GreenButton(window: main, bounds: bounds, control: nil, zoomOnly: false)
        }
        var hit: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(application, Float(point.x), Float(point.y), &hit)
        if result != .success { hit = nil }
        if let hit {
            var owner: pid_t = 0
            guard AXUIElementGetPid(hit, &owner) == .success, owner == pid else { return nil }
            AXUIElementSetMessagingTimeout(hit, 0.035)
            let role = attribute(hit, kAXRoleAttribute) as? String
            guard role == kAXButtonRole || role == kAXWindowRole || role == kAXGroupRole ||
                    role == kAXToolbarRole || role == kAXUnknownRole || role == kAXApplicationRole
            else { return nil }
            if role == kAXButtonRole {
                let subrole = attribute(hit, kAXSubroleAttribute) as? String
                if subrole == kAXCloseButtonSubrole || subrole == kAXMinimizeButtonSubrole { return nil }
                if isGreen(role: role, subrole: subrole, enabled: true),
                   attribute(hit, kAXEnabledAttribute) as? Bool != false,
                   let window = element(hit, kAXWindowAttribute, pid: pid) ?? element(hit, kAXTopLevelUIElementAttribute, pid: pid),
                   let bounds = frame(of: hit), bounds.contains(point), !isFullScreen(window) {
                    return GreenButton(window: window, bounds: bounds, control: hit,
                                       zoomOnly: subrole == kAXZoomButtonSubrole)
                }
            }
        }
        // Some older title bars return the window or a group instead of the
        // button. Use the window's own control references, never guessed colors.
        let candidate = hit.flatMap { object -> AXUIElement? in
            if attribute(object, kAXRoleAttribute) as? String == kAXWindowRole { return object }
            return element(object, kAXWindowAttribute, pid: pid)
        }
        guard let window = candidate ?? element(application, kAXFocusedWindowAttribute, pid: pid)
                ?? element(application, kAXMainWindowAttribute, pid: pid),
              let rect = frame(of: window), nearControls(point, in: rect) else { return nil }
        return control(in: window, pid: pid, at: point)
    }

    // Focused and main window can both be missing until activation completes.
    // Require one exact window match and a live button, never just an offset.
    static func restoredControl(in application: AXUIElement, pid: pid_t, frame rect: CGRect,
                                at point: CGPoint) -> GreenButton? {
        guard nearControls(point, in: rect),
              let windows = attribute(application, kAXWindowsAttribute) as? [AXUIElement], windows.count <= 32 else { return nil }
        var match: AXUIElement?
        let deadline = DispatchTime.now() + .milliseconds(45)
        for window in windows {
            guard DispatchTime.now() < deadline else { return nil }
            var owner: pid_t = 0
            guard AXUIElementGetPid(window, &owner) == .success, owner == pid else { continue }
            AXUIElementSetMessagingTimeout(window, 0.035)
            guard let bounds = frame(of: window) else { continue }
            guard WindowLayout.matches(bounds, rect),
                  attribute(window, kAXMinimizedAttribute) as? Bool == false else { continue }
            guard match == nil else { return nil }
            match = window
        }
        guard let match else { return nil }
        return control(in: match, pid: pid, at: point)
    }

    private static func control(in window: AXUIElement, pid: pid_t, at point: CGPoint) -> GreenButton? {
        guard !isFullScreen(window) else { return nil }
        for key in [kAXFullScreenButtonAttribute, kAXZoomButtonAttribute] {
            guard let button = element(window, key, pid: pid), let bounds = frame(of: button),
                  bounds.contains(point), bounds.width <= 40, bounds.height <= 40 else { continue }
            guard attribute(button, kAXEnabledAttribute) as? Bool != false else { return nil }
            return GreenButton(window: window, bounds: bounds, control: button,
                               zoomOnly: key == kAXZoomButtonAttribute &&
                                   attribute(button, kAXSubroleAttribute) as? String == kAXZoomButtonSubrole)
        }
        return nil
    }

    // AppKit can expose the same full-screen control under AXZoomButton.
    // Never replay a press unless the control itself is still zoom-only.
    var safeZoomControl: AXUIElement? {
        guard zoomOnly, let control,
              Self.attribute(control, kAXSubroleAttribute) as? String == kAXZoomButtonSubrole,
              Self.attribute(window, kAXFullScreenButtonAttribute) == nil else { return nil }
        return control
    }

    static func isFullScreen(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value) {
        case .success: return value as? Bool != false
        case .attributeUnsupported, .noValue: return false
        default: return true // Let the app handle clicks if AX stopped responding.
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        var rect = CGRect.zero
        guard let position = attribute(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &rect.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &rect.size),
              !rect.isEmpty, !rect.isInfinite, !rect.isNull else { return nil }
        return rect
    }
}

// One object per green press. Only the immutable button is read by the tap.
// The activation state belongs to the serial resize queue.
final class GreenPress {
    let button: GreenButton
    private let pid: pid_t
    private(set) lazy var app: AXUIElement = {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.06)
        return application
    }()
    private(set) var raised = false

    init(button: GreenButton, pid: pid_t) {
        self.button = button
        self.pid = pid
    }

    func prepare() {
        raised = NativeTiling.requestFocus(button.window, in: app)
    }

    func ready(active: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + (raised ? 0.28 : 0)
        while active() {
            if NativeTiling.focused(button.window, in: app) {
                // Let the target finish key-window and menu validation.
                if raised { Thread.sleep(forTimeInterval: 0.025) }
                return active() && (!raised || NativeTiling.focused(button.window, in: app))
                    && !GreenButton.isFullScreen(button.window)
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else { break }
            Thread.sleep(forTimeInterval: 0.012)
        }
        return false
    }
}

// All access is serialized on the command queue. Native and manually
// expanded windows keep separate histories.
final class WindowHistory {
    private let log = Logger(subsystem: "io.github.candy13-gh.Winify", category: "Maximize")
    let manual = ManualZoom()
    private let queue: DispatchQueue
    private var press: GreenPress?
    private var entries: [(window: AXUIElement, state: TileState)] = []

    init(queue: DispatchQueue) { self.queue = queue }

    func beginPress(_ next: GreenPress?) {
        press = next
        manual.beginPress()
        next?.prepare()
    }

    func state(for window: AXUIElement) -> TileState {
        if let index = entries.firstIndex(where: { CFEqual($0.window, window) }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
            return entry.state
        }
        if entries.count >= 128 { entries.removeFirst() }
        let state = TileState()
        entries.append((window, state))
        return state
    }

    func toggle(_ click: GreenPress, screens: [WindowLayout.Display], reduceMotion: Bool,
                active: @escaping () -> Bool) {
        guard press === click, click.ready(active: active) else {
            log.info("Green press cancelled: target lost focus")
            return
        }
        let button = click.button
        let window = button.window
        guard active(), let current = GreenButton.frame(of: window),
              let display = WindowLayout.destination(for: current, on: screens) else { return }
        manual.stopWatching()
        if manual.restoreIfManaged(window, current: current, frameInterval: display.frameInterval,
                                   reduceMotion: reduceMotion, active: active) { return }
        let tile = state(for: window)
        let command = tile.command(frame: current, visible: display.visible, zoomOnly: button.zoomOnly)
        // AppKit's Untile can hold the penultimate frame for ~260 ms before
        // changing the size by one point. Keep native Fill and drag behavior,
        // but animate directly to a known original on a green-button restore.
        if command == .restore, let original = tile.restoreTarget(for: current, screen: display.bounds),
           ManualZoom.writable(window), active(), NativeTiling.focused(window, in: click.app),
           let latest = GreenButton.frame(of: window), WindowLayout.matches(current, latest) {
            guard let actual = ManualZoom.resize(window, from: current, to: original,
                                                frameInterval: display.frameInterval,
                                                reduceMotion: reduceMotion, active: active) else { return }
            if !WindowLayout.matches(current, actual) {
                tile.settled(tile.sent(.restore, from: current), at: actual)
                return
            }
        }
        let result = command.perform(on: window, in: click.app, active: active)
        log.info("Native tile: \(command.rawValue, privacy: .public) result=\(String(describing: result), privacy: .public)")
        switch result {
        case .sent, .uncertain:
            let id = tile.sent(command, from: current)
            // Some apps accept the first menu press during activation but do
            // nothing. Only retry a confirmed press if the same window is idle.
            if click.raised && result == .sent {
                queue.asyncAfter(deadline: .now() + 0.22) { [weak self, weak click] in
                    guard let self, let click, self.press === click, active(),
                          let frame = GreenButton.frame(of: window),
                          WindowLayout.matches(frame, current), !GreenButton.isFullScreen(window)
                    else { return }
                    let retry = command.perform(on: window, in: click.app, active: active)
                    self.log.info("Native tile after activation: \(String(describing: retry), privacy: .public)")
                }
            }
            queue.asyncAfter(deadline: .now() + (click.raised ? 0.75 : 0.55)) { [weak tile] in
                guard let tile, active() else { return }
                let actual = GreenButton.frame(of: window)
                tile.settled(id, at: actual)
                if let actual, WindowLayout.matches(current, actual) {
                    self.log.notice("Native tile command did not change the window frame")
                }
            }
        case .unavailable:
            if command == .fill, manual.expand(window, from: current, on: display,
                                                reduceMotion: reduceMotion, active: active) { return }
            if active(), let control = button.safeZoomControl, NativeTiling.focused(window, in: click.app) {
                AXUIElementPerformAction(control, kAXPressAction as CFString)
            }
        case .cancelled: break
        }
    }
}
