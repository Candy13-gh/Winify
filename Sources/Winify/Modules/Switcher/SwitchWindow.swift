import AppKit
import ApplicationServices

struct SwitchWindow {
    let app: NSRunningApplication
    let element: AXUIElement
    let title: String
    let minimized: Bool
    let focused: Bool
    let frame: CGRect?

    func raise(active: @escaping () -> Bool = { true }) {
        guard !app.isTerminated else { return }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.15)
        AXUIElementSetMessagingTimeout(element, 0.15)
        guard let state = DockWindows.batch(element, [kAXMinimizedAttribute, kAXModalAttribute]),
              let nowMinimized = state[0] as? Bool, state[1] as? Bool != true else { return }
        let previous = nowMinimized ? GreenButton.element(root, kAXFocusedWindowAttribute,
                                                            pid: app.processIdentifier) : nil
        guard active() else { return }
        DockWindows.raise(element, minimized: nowMinimized, app: app, root: root)
        // Some apps return focus to the old window while deminiaturizing.
        // Only retry if it is still that same window and the user has not moved on.
        guard let previous, !CFEqual(previous, element) else { return }
        let check = {
            guard active(), app.isActive, !app.isTerminated,
                  CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) > 0.36,
                  CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown) > 0.36,
                  let current = GreenButton.element(root, kAXFocusedWindowAttribute, pid: app.processIdentifier),
                  CFEqual(current, previous),
                  DockWindows.batch(element, [kAXMinimizedAttribute])?.first as? Bool == false else { return }
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        }
        let queue: DispatchQueue = app.processIdentifier == getpid() ? .main : .global(qos: .userInitiated)
        queue.asyncAfter(deadline: .now() + 0.32, execute: DispatchWorkItem(block: check))
    }

    static func inspect(_ app: NSRunningApplication, front: pid_t?, deadline: DispatchTime) -> [Self] {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.075)
        guard DispatchTime.now() < deadline,
              let state = DockWindows.batch(root, [kAXWindowsAttribute, kAXFocusedWindowAttribute, kAXMainWindowAttribute]),
              let elements = state[0] as? [AXUIElement] else { return [] }
        let current = app.processIdentifier == front ? state.dropFirst().first {
            CFGetTypeID($0 as CFTypeRef) == AXUIElementGetTypeID()
        } : nil
        let keys = [kAXSubroleAttribute, kAXMinimizedAttribute, kAXModalAttribute, kAXRoleAttribute,
                    kAXTitleAttribute, kAXPositionAttribute, kAXSizeAttribute]
        var result = [Self]()
        for element in elements {
            guard DispatchTime.now() < deadline else { break }
            AXUIElementSetMessagingTimeout(element, 0.055)
            guard let fields = DockWindows.batch(element, keys),
                  case let .window(minimized) = DockWindows.WindowKind.classify(
                    subrole: fields[0] as? String, minimized: fields[1] as? Bool,
                    modal: fields[2] as? Bool == true, finderRole: fields[3] as? String) else { continue }
            let title = (fields[4] as? String ?? "").split(whereSeparator: \.isNewline)
                .joined(separator: " ").trimmingCharacters(in: .whitespaces)
            var rect = CGRect.zero
            let valid = CFGetTypeID(fields[5] as CFTypeRef) == AXValueGetTypeID() &&
                CFGetTypeID(fields[6] as CFTypeRef) == AXValueGetTypeID() &&
                AXValueGetValue(fields[5] as! AXValue, .cgPoint, &rect.origin) &&
                AXValueGetValue(fields[6] as! AXValue, .cgSize, &rect.size) && !rect.isEmpty
            let focused = !minimized && current.map { CFEqual(element, $0 as CFTypeRef) } == true
            result.append(Self(app: app, element: element, title: title, minimized: minimized,
                               focused: focused, frame: valid ? rect : nil))
        }
        return result
    }

    // Read window metadata only on demand. Keep each AX handle paired with its
    // owner, including when two instances share a bundle ID or identical titles.
    static func collect() -> [Self] {
        let workspace = NSWorkspace.shared
        let front = workspace.frontmostApplication?.processIdentifier
        let apps = workspace.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.isFinishedLaunching &&
                $0.processIdentifier > 0 && $0.processIdentifier != getpid()
        }
        let order = serverOrder()
        let deadline = DispatchTime.now() + .milliseconds(210)
        let lock = NSLock()
        var groups = [[Self]](repeating: [], count: apps.count)
        DispatchQueue.concurrentPerform(iterations: apps.count) { i in
            let list = inspect(apps[i], front: front, deadline: deadline)
            lock.withLock { groups[i] = list }
        }
        return sorted(groups.flatMap { $0 }, order: order)
    }

    struct Layer {
        let owner: pid_t
        let frame: CGRect
    }

    private static func serverOrder() -> [Layer] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        return rows.compactMap {
            guard $0[kCGWindowLayer as String] as? Int == 0,
                  let owner = $0[kCGWindowOwnerPID as String] as? pid_t,
                  let box = $0[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: box as CFDictionary) else { return nil }
            return Layer(owner: owner, frame: frame)
        }
    }

    static func sorted(_ windows: [Self], order: [Layer]) -> [Self] {
        var used = Set<Int>()
        let ranked = windows.map { window -> (Int, Self) in
            var rank = order.count
            if window.minimized { rank += 1 }
            else if let frame = window.frame, let index = order.indices.first(where: {
                !used.contains($0) && order[$0].owner == window.app.processIdentifier &&
                    WindowLayout.matches(order[$0].frame, frame)
            }) {
                used.insert(index)
                rank = index
            }
            return (window.focused ? -1 : rank, window)
        }
        return ranked.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
}
