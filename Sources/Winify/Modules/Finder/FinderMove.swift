import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum FinderMove {
    enum Command {
        case copy, paste, move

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

    // A missing AXDocument is not a conflicting directory. Only accept the
    // signed Finder Sync target during the original, uninterrupted menu action.
    static func acceptsContext(identifier: String?, document: Any?, folder: URL, selected: Bool,
                               uninterrupted: Bool) -> Bool {
        guard uninterrupted, local(folder), folder.standardizedFileURL.path != "/" else { return false }
        if let current = destination(identifier: identifier, document: document) {
            return matchesContext(current, folder: folder, selected: selected)
        }
        return identifier == "FinderWindow" && (document == nil || (document as? String) == "")
    }

    static func acceptsMenuPaste(in view: AXUIElement, folder: URL, selected: Bool, since time: TimeInterval) -> Bool {
        let identifier = attribute(view, kAXIdentifierAttribute) as? String
        let document = attribute(view, kAXDocumentAttribute)
        let elapsed = ProcessInfo.processInfo.systemUptime - time
        let uninterrupted = elapsed >= 0 && elapsed < 1.2 &&
            [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown].allSatisfy {
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) >= elapsed
            }
        return acceptsContext(identifier: identifier, document: document, folder: folder,
                              selected: selected, uninterrupted: uninterrupted)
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

    // Some Finder versions expose the alternate only while Option is down.
    // Send a balanced modifier sequence to Finder alone, separate from the
    // original V event. Never inject a system-wide modifier.
    private static func moveEvents(marker: Int64, restoring flags: CGEventFlags) -> [CGEvent] {
        guard let option = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Option), keyDown: true),
              let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false),
              let release = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Option), keyDown: false)
        else { return [] }
        option.type = .flagsChanged
        release.type = .flagsChanged
        let events = [option, down, up, release]
        for event in events {
            event.flags = [.maskCommand, .maskAlternate]
            event.setIntegerValueField(.eventSourceUserData, value: marker)
        }
        release.flags = flags
        return events
    }
}
