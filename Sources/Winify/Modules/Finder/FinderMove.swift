import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum FinderMove {
    enum Command {
        case copy, paste, move

        // The alternate Paste menu item can still invoke plain Paste when
        // Option is physically up. Always deliver Move as a complete chord.
        var usesEditMenu: Bool { self != .move }

        func matches(character: String?, modifiers: Int?) -> Bool {
            // Command is implicit. Option distinguishes Move from Paste and Copy Path from Copy.
            switch self {
            case .copy: return character?.uppercased() == "C" && modifiers == 0
            case .paste: return character?.uppercased() == "V" && modifiers == 0
            case .move: return character?.uppercased() == "V" && modifiers == 2
            }
        }
    }

    static func command(_ action: Command, in finder: AXUIElement) -> AXUIElement? {
        guard let bar = attribute(finder, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let menus = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        // Apple, Finder, File, Edit. Verify the shortcut even when the menu order differs.
        guard menus.indices.contains(3),
              let edit = (attribute(menus[3], kAXChildrenAttribute) as? [AXUIElement])?.first,
              let items = attribute(edit, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        let keys = [kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute, kAXEnabledAttribute] as CFArray
        for item in items.prefix(48) {
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(item, keys, [], &values) == .success,
                  let parts = values as? [Any], parts.count == 3 else { continue }
            if parts[2] as? Bool == true,
               action.matches(character: parts[0] as? String, modifiers: parts[1] as? Int) { return item }
        }
        return nil
    }

    private static func local(_ url: URL) -> Bool {
        url.isFileURL && (url.host?.isEmpty != false || url.host?.lowercased() == "localhost")
    }

    static func destination(identifier: String?, document: Any?) -> URL? {
        if identifier == "Desktop" {
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        }
        guard identifier == "FinderWindow" || identifier?.isEmpty != false else { return nil }
        let url: URL?
        if let path = document as? String {
            url = path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true) : URL(string: path)
        } else {
            url = document as? URL
        }
        guard let url, local(url), url.standardizedFileURL.path != "/" else { return nil }
        return url
    }

    static func matchesDestination(_ current: URL?, folder: URL) -> Bool {
        guard let current, local(current), local(folder) else { return false }
        return current.standardizedFileURL.path == folder.standardizedFileURL.path
    }

    static func isDesktop(_ folder: URL) -> Bool {
        matchesDestination(destination(identifier: "Desktop", document: nil), folder: folder)
    }

    // A missing AXDocument is not a conflicting directory. Only accept the
    // signed Finder Sync target during the original, uninterrupted menu action.
    static func acceptsContext(identifier: String?, document: Any?, folder: URL, selected: Bool,
                               uninterrupted: Bool, clickedWindow: Bool = false) -> Bool {
        guard uninterrupted, local(folder), folder.standardizedFileURL.path != "/" else { return false }
        if let current = destination(identifier: identifier, document: document) {
            return matchesContext(current, folder: folder, selected: selected)
        }
        guard document == nil || (document as? String) == "" else { return false }
        // A Finder window displaying ~/Desktop can have no AXDocument. A
        // desktop background click can also leave an unrelated window focused.
        // Only the former has the original menu point inside the focused window.
        if !selected && isDesktop(folder) {
            return clickedWindow && (identifier == "FinderWindow" || identifier?.isEmpty != false)
        }
        return identifier == "FinderWindow"
    }

    static func uninterrupted(since time: TimeInterval) -> Bool {
        let elapsed = ProcessInfo.processInfo.systemUptime - time
        return elapsed >= 0 && elapsed < 1.2 &&
            [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown].allSatisfy {
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) >= elapsed
            }
    }

    // Finder lists its desktop alongside real windows as a top-level
    // AXScrollArea. A nested scroll area in a file window is not the desktop.
    static func desktopRole(_ role: String?, identifier: String?, topLevel: @autoclosure () -> Bool) -> Bool {
        role == kAXScrollAreaRole && (identifier == "Desktop" || topLevel())
    }

    static func isWindow(_ element: AXUIElement, of finder: AXUIElement) -> Bool {
        guard let windows = attribute(finder, kAXWindowsAttribute) as? [AXUIElement] else { return false }
        return windows.contains { CFEqual($0, element) }
    }

    struct FileView {
        let element: AXUIElement
        let desktop: Bool

        func matches(_ other: Self) -> Bool {
            if desktop || other.desktop { return desktop && other.desktop }
            return CFEqual(element, other.element)
        }

        func accepts(_ folder: URL, selected: Bool, since time: TimeInterval, menuWindow: AXUIElement?) -> Bool {
            if let menuWindow, desktop || !CFEqual(menuWindow, element) { return false }
            let identifier = desktop ? "Desktop" : attribute(element, kAXIdentifierAttribute) as? String
            let document = desktop ? nil : attribute(element, kAXDocumentAttribute)
            return acceptsContext(identifier: identifier, document: document, folder: folder,
                                  selected: selected, uninterrupted: uninterrupted(since: time),
                                  clickedWindow: menuWindow != nil)
        }
    }

    // Finder Sync reports the same URL for the desktop surface and a folder
    // window. Resolve the original point after the menu closes, without clicks.
    static func menuWindow(at point: CGPoint?, pid: pid_t) -> AXUIElement? {
        guard let point, point.x.isFinite, point.y.isFinite else { return nil }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x),
                                               Float(point.y), &hit) == .success, var node = hit else { return nil }
        var owner: pid_t = 0
        guard AXUIElementGetPid(node, &owner) == .success, owner == pid else { return nil }
        for _ in 0..<12 {
            guard let role = attribute(node, kAXRoleAttribute) as? String else { return nil }
            if role == kAXWindowRole { return node }
            if role == kAXApplicationRole || role == kAXMenuRole || role == kAXMenuItemRole ||
                role == kAXToolbarRole || role == kAXSheetRole { return nil }
            if let window = attribute(node, kAXWindowAttribute),
               CFGetTypeID(window) == AXUIElementGetTypeID(),
               attribute(window as! AXUIElement, kAXRoleAttribute) as? String == kAXWindowRole {
                return (window as! AXUIElement)
            }
            guard let parent = attribute(node, kAXParentAttribute),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            node = parent as! AXUIElement
        }
        return nil
    }

    static func blankDesktopPath(_ roles: [String]) -> Bool {
        roles == [kAXGroupRole, kAXScrollAreaRole, kAXApplicationRole] ||
        roles == [kAXScrollAreaRole, kAXApplicationRole]
    }

    // Finder exposes a read-only desktop AXFocused attribute. A secondary
    // click can leave the source window active. Re-hit-test the invocation
    // point globally so an overlay, icon or other app cancels the action.
    static func focusDesktop(at point: CGPoint, finder: NSRunningApplication, since time: TimeInterval,
                             marker: Int64) -> Bool {
        guard point.x.isFinite, point.y.isFinite, uninterrupted(since: time),
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                 mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                               mouseCursorPosition: point, mouseButton: .left) else { return false }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x),
                                               Float(point.y), &hit) == .success, var node = hit else { return false }
        var roles: [String] = []
        for _ in 0..<3 {
            var pid: pid_t = 0
            guard AXUIElementGetPid(node, &pid) == .success, pid == finder.processIdentifier,
                  let role = attribute(node, kAXRoleAttribute) as? String else { return false }
            roles.append(role)
            if role == kAXApplicationRole { break }
            guard attribute(node, kAXURLAttribute) == nil,
                  let parent = attribute(node, kAXParentAttribute),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return false }
            node = parent as! AXUIElement
        }
        guard blankDesktopPath(roles), finder.isActive, uninterrupted(since: time),
              !CGEventSource.buttonState(.combinedSessionState, button: .left),
              !CGEventSource.buttonState(.combinedSessionState, button: .right) else { return false }
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
        }
        return true
    }

    // Finder determines the paste target from its own selection. In column
    // view the selected folder can itself already be the current directory.
    static func matchesContext(_ current: URL?, folder: URL, selected: Bool) -> Bool {
        matchesDestination(current, folder: folder) ||
            (selected && matchesDestination(current, folder: folder.deletingLastPathComponent()))
    }

    static func needsShortcut(after result: AXError?) -> Bool {
        result != .success && result != .cannotComplete
    }

    static func shortcut(_ action: Command, marker: Int64, restoring flags: CGEventFlags) -> [CGEvent] {
        if action == .move { return moveEvents(marker: marker, restoring: flags) }
        let key = CGKeyCode(action == .copy ? kVK_ANSI_C : kVK_ANSI_V)
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return [] }
        for event in [down, up] {
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: marker)
        }
        return [down, up]
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    // Menu actions start with neither key held. A physical Command-V
    // usually has Command down already. Only release keys we pressed.
    private static func moveEvents(marker: Int64, restoring flags: CGEventFlags) -> [CGEvent] {
        let modifiers: [(Int, CGEventFlags)] = [(kVK_Command, .maskCommand), (kVK_Option, .maskAlternate)]
        let missing = modifiers.filter { !flags.contains($0.1) }
        var events: [CGEvent] = []
        var state = flags.intersection([.maskCommand, .maskAlternate])
        func append(_ key: Int, down: Bool, flags: CGEventFlags) -> Bool {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)
            else { return false }
            if key != kVK_ANSI_V { event.type = .flagsChanged }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            events.append(event)
            return true
        }
        for (key, mask) in missing {
            state.insert(mask)
            guard append(key, down: true, flags: state) else { return [] }
        }
        guard append(kVK_ANSI_V, down: true, flags: state),
              append(kVK_ANSI_V, down: false, flags: state) else { return [] }
        for (key, mask) in missing.reversed() {
            state.remove(mask)
            guard append(key, down: false, flags: state) else { return [] }
        }
        if !missing.isEmpty { events.last?.flags = flags }
        return events
    }
}
