import AppKit
import ApplicationServices

// Use the two actions behind Window > Fill and Return to Previous Size.
// These AppKit menu identifiers are undocumented. Resolve at runtime
// before considering manual resizing.
enum NativeTiling: String {
    case fill = "_zoomFill:"
    case restore = "_zoomUntile:"

    static func command(frame: CGRect, visible: CGRect, zoomOnly: Bool = false) -> Self {
        // "Tiled windows have margins" insets a filled window on all sides.
        let filled = WindowLayout.matches(frame, visible) ||
            WindowLayout.matches(frame, visible.insetBy(dx: 8, dy: 8))
        // A zoom-only window, such as System Settings, can use all the
        // available height while its width is fixed. Also works after relaunch.
        let fullHeight = [visible, visible.insetBy(dx: 8, dy: 8)].contains { area in
            abs(frame.minY - area.minY) <= 2 && abs(frame.maxY - area.maxY) <= 2
        }
        return filled || (zoomOnly && fullHeight) ? .restore : .fill
    }

    @MainActor func perform(on window: NSWindow) -> Bool {
        guard #available(macOS 15, *), !window.styleMask.contains(.fullScreen),
              Self.available(on: window) else { return false }
        return NSApp.sendAction(NSSelectorFromString(rawValue), to: window, from: nil)
    }

    @MainActor static func available(on window: NSWindow) -> Bool {
        guard #available(macOS 15, *) else { return false }
        return window.responds(to: NSSelectorFromString(Self.fill.rawValue)) &&
            window.responds(to: NSSelectorFromString(Self.restore.rawValue))
    }

    static func menuCommand(identifier: String?, title: String?) -> Self? {
        if let identifier, let exact = Self(rawValue: identifier) { return exact }
        // A document may itself be named "Fill" in the open-windows list.
        if let identifier, identifier.hasSuffix(":") { return nil }
        // Only considered inside the Window menu, never Edit or the app menu.
        switch title {
        case "填充", "填滿", "Fill": return .fill
        case "恢复上一个大小", "恢复为上一个大小", "回復先前的大小",
             "Return to Previous Size", "Restore Previous Size": return .restore
        default: return nil
        }
    }

    private static func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    private static func element(_ parent: AXUIElement, _ key: String) -> AXUIElement? {
        guard let value = value(parent, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func children(_ item: AXUIElement, limit: Int) -> [AXUIElement] {
        var list: CFArray?
        guard AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString, 0, limit, &list) == .success
        else { return [] }
        return list as? [AXUIElement] ?? []
    }

    private static func items(_ parent: AXUIElement) -> [AXUIElement] {
        guard let menu = children(parent, limit: 1).first else { return [] }
        AXUIElementSetMessagingTimeout(menu, 0.05)
        return children(menu, limit: 48)
    }

    private func find(in app: AXUIElement) -> AXUIElement? {
        guard let bar = Self.element(app, kAXMenuBarAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(bar, 0.05)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.18
        let keys = [kAXIdentifierAttribute, kAXTitleAttribute] as CFArray
        func search(_ menu: AXUIElement, nested: Bool) -> AXUIElement? {
            var submenus = [AXUIElement]()
            for item in Self.items(menu) {
                guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
                AXUIElementSetMessagingTimeout(item, 0.05)
                var values: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(item, keys, [], &values) == .success,
                      let fields = values as? [Any], fields.count == 2 else { continue }
                let identifier = fields[0] as? String, title = fields[1] as? String
                if identifier == "makeKeyAndOrderFront:" { break }
                if Self.menuCommand(identifier: identifier, title: title) == self { return item }
                if !nested, let title, ["移动与调整大小", "移动和调整大小", "移動與調整大小",
                                       "Move & Resize", "Move and Resize"].contains(title) {
                    submenus.append(item)
                }
            }
            for submenu in submenus {
                if let item = search(submenu, nested: true) { return item }
            }
            return nil
        }
        for item in Self.children(bar, limit: 32).reversed() {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            AXUIElementSetMessagingTimeout(item, 0.05)
            guard let title = Self.value(item, kAXTitleAttribute) as? String,
                  ["窗口", "視窗", "Window", "Fenêtre", "Fenster", "ウインドウ", "Ventana", "Finestra", "창"].contains(title)
            else { continue }
            return search(item, nested: false)
        }
        return nil
    }

    static func focused(_ window: AXUIElement, in app: AXUIElement) -> Bool {
        guard value(app, kAXFrontmostAttribute) as? Bool == true else { return false }
        let focused = element(app, kAXFocusedWindowAttribute)
        let main = element(app, kAXMainWindowAttribute)
        if let focused, !CFEqual(focused, window) { return false }
        if let main, !CFEqual(main, window) { return false }
        return focused != nil || main != nil
    }

    // The event tap consumes the original click, including its normal activation.
    // Start that work on mouse-down so both resize paths inherit a focused window.
    static func requestFocus(_ window: AXUIElement, in app: AXUIElement) -> Bool {
        guard !focused(window, in: app) else { return false }
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        if !focused(window, in: app) {
            AXUIElementSetAttributeValue(window, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }
        return true
    }

    enum Result { case sent, uncertain, unavailable, cancelled }

    // Never bring a different window forward during command lookup or retry.
    func perform(on window: AXUIElement, in app: AXUIElement, active: () -> Bool) -> Result {
        guard #available(macOS 15, *) else { return .unavailable }
        guard active(), Self.focused(window, in: app) else { return .cancelled }
        let command = find(in: app)
        guard active(), Self.focused(window, in: app) else { return .cancelled }
        guard let item = command else { return .unavailable }
        AXUIElementSetMessagingTimeout(item, 0.25)
        // AXEnabled may reflect the last time the menu was displayed. A timeout
        // can mean the action is already animating. Never issue a second resize.
        let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        if result == .cannotComplete { return .uncertain }
        return result == .success ? .sent : .unavailable
    }
}
