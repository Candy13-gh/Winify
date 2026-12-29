import AppKit
import ApplicationServices

enum DockAction: Equatable {
    case pass, minimize, nativeRestore, choose

    static func decide(count: Int, focused: Bool, minimized: Bool, canMinimize: Bool) -> Self {
        if count > 1 { return .choose }
        guard count == 1, canMinimize else { return .pass }
        if minimized { return .nativeRestore }
        return focused ? .minimize : .pass
    }
}

enum DockSelection: Equatable {
    case activate(Int)
    case close(Int)
}

struct DockWindows {
    struct Window {
        let element: AXUIElement
        let title: String
        let minimized: Bool
        let canClose: Bool
    }

    let app: NSRunningApplication
    let root: AXUIElement
    let icon: CGRect
    let windows: [Window]
    let action: DockAction

    let dockTitle: String?

    // The process name can be shorter than the label on the clicked tile.
    static func title(_ label: String?, bundle: URL?, appName: String?) -> String {
        if let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { return label }
        if let bundle {
            let name = FileManager.default.displayName(atPath: bundle.path)
            let display = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
            if !display.isEmpty { return display }
        }
        return appName ?? "选择窗口"
    }

    // Resolve by bundle path, never by a localized name or an arbitrary first
    // process. Two sessions of the same app can share one Dock icon.
    static func lookup(dock: pid_t, at point: CGPoint, deadline: DispatchTime,
                       instances: DockInstances, preview: Bool = false) -> DockTarget? {
        let owner = AXUIElementCreateApplication(dock)
        AXUIElementSetMessagingTimeout(owner, 0.03)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(owner, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return nil }
        AXUIElementSetMessagingTimeout(hit, 0.03)
        guard let tileInfo = batch(hit, [kAXSubroleAttribute, kAXURLAttribute, kAXTitleAttribute]),
              tileInfo[0] as? String == kAXApplicationDockItemSubrole,
              let url = tileInfo[1] as? URL, url.isFileURL,
              let icon = GreenButton.frame(of: hit), icon.contains(point) else { return nil }
        let path = url.standardizedFileURL.path
        let matches = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleURL?.standardizedFileURL.path == path
        }
        guard !matches.isEmpty, matches.allSatisfy({
            $0.processIdentifier != getpid() && $0.processIdentifier > 0 && $0.isFinishedLaunching && !$0.isTerminated
        }) else { return nil }
        let tile = DockInstances.Tile(element: hit, candidates: Set(matches))
        guard let app = instances.resolve(tile) else { return .native(tile) }
        if let windows = inspect(app, icon: icon, deadline: deadline,
                                 dockTitle: tileInfo[2] as? String, preview: preview) {
            return .windows(windows)
        }
        // Refresh a binding on background activation, even for a hidden app
        // which currently exposes no windows.
        return matches.count > 1 ? .native(tile) : nil
    }

    // Some render loops service AX only once per frame. Read related values
    // together so a single click does not require a frame per attribute.
    static func batch(_ element: AXUIElement, _ keys: [String]) -> [Any]? {
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &raw) == .success,
              let values = raw as? [Any], values.count == keys.count else { return nil }
        return values
    }

    private static let focusKeys = [kAXFrontmostAttribute, kAXFocusedWindowAttribute, kAXMainWindowAttribute]

    static func focused(_ window: AXUIElement, values: [Any]) -> Bool {
        guard values.count >= 3, values[0] as? Bool == true else { return false }
        var found = false
        for value in values[1...2] where CFGetTypeID(value as CFTypeRef) == AXUIElementGetTypeID() {
            if !CFEqual(value as CFTypeRef, window) { return false }
            found = true
        }
        return found
    }

    enum WindowKind: Equatable {
        case skip, passThrough, window(minimized: Bool)

        static func classify(subrole: String?, minimized: Bool?, modal: Bool, finderRole: String?) -> Self {
            guard !modal, subrole != kAXSystemDialogSubrole else { return .passThrough }
            // Finder includes its desktop scroll area in AXWindows. It has no
            // subrole, so filter it before validating actual window subroles.
            if finderRole == kAXScrollAreaRole { return .skip }
            guard let subrole else { return .passThrough }
            guard subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole else { return .skip }
            // AppKit reports ordinary miniaturized windows as AXDialog on macOS 27.
            guard let minimized, minimized || subrole != kAXDialogSubrole else { return .passThrough }
            return .window(minimized: minimized)
        }
    }

    static func inspect(_ app: NSRunningApplication, icon: CGRect, deadline: DispatchTime,
                        dockTitle: String? = nil, preview: Bool = false) -> Self? {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.09)
        guard DispatchTime.now() < deadline,
              let state = batch(root, focusKeys + [kAXWindowsAttribute]),
              let elements = state[3] as? [AXUIElement] else { return nil }
        var windows = [Window]()
        var fullScreen = false
        var keys = [kAXSubroleAttribute, kAXMinimizedAttribute, "AXFullScreen", kAXModalAttribute]
        let needsRows = preview || elements.count > 1
        if needsRows { keys += [kAXTitleAttribute, kAXCloseButtonAttribute] }
        let isFinder = app.bundleIdentifier == "com.apple.finder"
        if isFinder { keys.append(kAXRoleAttribute) }
        for element in elements {
            guard DispatchTime.now() < deadline else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.09)
            guard let fields = batch(element, keys) else { return nil }
            let minimized: Bool
            switch WindowKind.classify(subrole: fields[0] as? String, minimized: fields[1] as? Bool,
                                       modal: fields[3] as? Bool == true,
                                       finderRole: isFinder ? fields.last as? String : nil) {
            case .skip: continue
            case .passThrough: return nil
            case .window(let value): minimized = value
            }
            fullScreen = fields[2] as? Bool == true
            let title = needsRows ? fields[4] as? String : nil
            let canClose = needsRows && CFGetTypeID(fields[5] as CFTypeRef) == AXUIElementGetTypeID()
            windows.append(Window(element: element, title: title ?? "", minimized: minimized, canClose: canClose))
        }
        guard let first = windows.first, DispatchTime.now() < deadline else { return nil }
        // Selecting a preview row always raises its window. Only a click on
        // the Dock tile itself can minimize or request a native restore.
        if preview {
            return Self(app: app, root: root, icon: icon, windows: windows, action: .choose, dockTitle: dockTitle)
        }
        var writable = DarwinBoolean(false)
        let single = windows.count == 1
        let front = single && focused(first.element, values: state)
        if single {
            guard !fullScreen, first.minimized || front,
                  AXUIElementIsAttributeSettable(first.element, kAXMinimizedAttribute as CFString, &writable) == .success
            else { return nil }
        }
        let action = DockAction.decide(count: windows.count, focused: front,
                                       minimized: first.minimized, canMinimize: writable.boolValue)
        guard action != .pass, DispatchTime.now() < deadline else { return nil }
        return Self(app: app, root: root, icon: icon, windows: windows, action: action, dockTitle: dockTitle)
    }

    // Some apps accept a Dock reopen but leave their only window minimized.
    // Never issue a second restore during the animation, raise a new window,
    // or take focus back after the user has switched away.
    func restoreIfNeeded(uninterrupted: () -> Bool) {
        guard action == .nativeRestore, let original = windows.first,
              !app.isTerminated, app.isActive, !app.isHidden, uninterrupted(),
              let current = Self.inspect(app, icon: icon, deadline: .now() + .milliseconds(150)),
              current.action == .nativeRestore, let window = current.windows.first,
              CFEqual(window.element, original.element), app.isActive, !app.isHidden, uninterrupted()
        else { return }
        AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }

    func perform(_ selection: DockSelection) {
        switch selection {
        case .activate(let index): perform(index: index)
        case .close(let index): close(index: index)
        }
    }

    // An AX press can succeed even when the app cancels closing a document.
    // Only remove a row once its original window is absent from AXWindows.
    func openIndices() -> Set<Int>? {
        if app.isTerminated { return [] }
        guard let current = Self.batch(root, [kAXWindowsAttribute])?.first as? [AXUIElement] else { return nil }
        return Set(windows.indices.filter { index in
            current.contains { CFEqual(windows[index].element, $0) }
        })
    }

    // Revalidate the exact window. Never send a shortcut to whichever window
    // happens to be frontmost, or retry a press after a messaging timeout.
    private func close(index: Int) {
        guard action == .choose, windows.indices.contains(index), windows[index].canClose,
              !app.isTerminated else { return }
        let window = windows[index].element
        guard let current = Self.batch(root, [kAXWindowsAttribute])?.first as? [AXUIElement],
              current.contains(where: { CFEqual($0, window) }),
              let state = Self.batch(window, [kAXModalAttribute]), state[0] as? Bool != true,
              let button = GreenButton.element(window, kAXCloseButtonAttribute, pid: app.processIdentifier)
        else { return }
        AXUIElementSetMessagingTimeout(button, 0.18)
        guard let fields = Self.batch(button, [kAXEnabledAttribute, kAXWindowAttribute]),
              fields[0] as? Bool != false else { return }
        let owner = fields[1] as CFTypeRef
        if CFGetTypeID(owner) == AXUIElementGetTypeID(), !CFEqual(owner, window) { return }
        AXUIElementPerformAction(button, kAXPressAction as CFString)
    }

    func perform(index: Int) {
        guard action == .minimize || action == .choose,
              !app.isTerminated, windows.indices.contains(index) else { return }
        let window = windows[index].element
        AXUIElementSetMessagingTimeout(window, 0.18)
        guard let fields = Self.batch(window, [kAXMinimizedAttribute, "AXFullScreen", kAXModalAttribute]),
              let minimized = fields[0] as? Bool else { return }
        if action == .minimize {
            guard !minimized, fields[1] as? Bool != true, fields[2] as? Bool != true,
                  let state = Self.batch(root, Self.focusKeys), Self.focused(window, values: state) else { return }
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        } else {
            Self.raise(window, minimized: minimized, app: app, root: root)
        }
    }

    static func raise(_ window: AXUIElement, minimized: Bool, app: NSRunningApplication, root: AXUIElement) {
        if minimized {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        if app.isHidden { app.unhide() }
        app.activate(options: [])
        _ = NativeTiling.requestFocus(window, in: root)
    }
}
