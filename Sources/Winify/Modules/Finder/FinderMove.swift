import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum FinderMove {
    enum Command {
        case copy, move, undo

        func matches(character: String?, modifiers: Int?) -> Bool {
            // Command is implicit. Option distinguishes Move from Paste and Copy Path from Copy.
            switch self {
            case .copy: return character?.uppercased() == "C" && modifiers == 0
            case .move: return character?.uppercased() == "V" && modifiers == 2
            case .undo: return character?.uppercased() == "Z" && modifiers == 0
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

    static func matchesDestination(_ document: String?, folder: URL) -> Bool {
        guard let document, let current = URL(string: document),
              current.isFileURL, current.host?.isEmpty != false,
              folder.isFileURL, folder.host?.isEmpty != false else { return false }
        return current.standardizedFileURL.path == folder.standardizedFileURL.path
    }

    static func pasteDestination(in window: AXUIElement) -> URL? {
        let id = attribute(window, kAXIdentifierAttribute) as? String
        if id == "Desktop" {
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        }
        guard id == "FinderWindow", let document = attribute(window, kAXDocumentAttribute) as? String,
              let url = URL(string: document), url.isFileURL, url.host?.isEmpty != false,
              url.path != "/" else { return nil }
        return url
    }

    static func focused(on folder: URL, in finder: AXUIElement) -> Bool {
        guard let window = attribute(finder, kAXFocusedWindowAttribute),
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return false }
        let focused = window as! AXUIElement
        guard attribute(focused, kAXIdentifierAttribute) as? String == "FinderWindow" else { return false }
        return matchesDestination(attribute(focused, kAXDocumentAttribute) as? String, folder: folder)
    }

    static func undoTitle(in finder: AXUIElement) -> String? {
        guard let item = command(.undo, in: finder) else { return nil }
        return attribute(item, kAXTitleAttribute) as? String
    }

    static func copyEvents(marker: Int64) -> [CGEvent] {
        let c = CGKeyCode(kVK_ANSI_C)
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: c, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: c, keyDown: false) else { return [] }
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
    static func events(marker: Int64, restoring flags: CGEventFlags) -> [CGEvent] {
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
