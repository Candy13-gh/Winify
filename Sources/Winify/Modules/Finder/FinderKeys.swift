import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os

// A PID-specific tap never receives keystrokes destined for other apps.
final class FinderKeys {
    enum Route: Equatable { case pass, copy, cut, move }
    private let log = Logger(subsystem: "io.github.candy13-gh.Winify", category: "FinderKeys")
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var app: NSRunningApplication?
    private var root: AXUIElement?
    private var session: String?

    struct Capture {
        let before: Int
        var cutting = true
        var selection: [URL]?
        private(set) var candidate: Int?
        var deferredPaste: FinderMove.FileView?

        static func menu(_ request: FolderRequest, before count: Int) -> Self? {
            guard request.purpose == .finderCopy || request.purpose == .finderCut,
                  request.folders.isEmpty, let urls = request.selection,
                  !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return nil }
            return Self(before: count, cutting: request.purpose == .finderCut, selection: urls)
        }

        // The blue outline on a background item lasts only for the context
        // menu. Finder's subsequent Edit > Copy acts on a different selection.
        // Keep a file reference and a plain filename for each item. Build the
        // entire batch before touching the board, then verify it before cutting.
        mutating func writeMenuSelection(to board: NSPasteboard) -> Int? {
            guard let selection, !selection.isEmpty else { return nil }
            var items = [NSPasteboardItem]()
            for url in selection {
                let item = NSPasteboardItem()
                guard url.isFileURL, item.setString(url.absoluteString, forType: .fileURL),
                      item.setString(url.lastPathComponent, forType: .string) else { return nil }
                items.append(item)
            }
            guard board.changeCount == before else { return nil }
            let revision = board.clearContents()
            guard board.changeCount == revision, board.writeObjects(items) else { return nil }
            return confirmedCount(on: board)
        }

        // clearContents and the first file representation can arrive on
        // different turns of the run loop. Never adopt a later unrelated copy.
        mutating func observe(_ count: Int, files: Bool, empty: Bool = false) -> Bool {
            guard count != before, !empty else { return false }
            if candidate == nil { candidate = count }
            return count == candidate && files
        }

        // Finder can advertise file URLs before it supplies the entire
        // selection. Keep polling the same revision, never a replacement.
        mutating func confirmedCount(on board: NSPasteboard) -> Int? {
            let count = board.changeCount
            guard count != before else { return nil }
            let types = board.types ?? []
            guard observe(count, files: FinderClipboard.containsFiles(types), empty: types.isEmpty),
                  selection.map({ FinderKeys.matchesSelection($0, on: board) }) ?? true,
                  board.changeCount == count else { return nil }
            return count
        }
    }

    // A Finder Sync action arrives after menu tracking. Keep only the Shift bit
    // and time of the last possible activation, never a key code or pointer location.
    struct RemovalTrigger {
        private var last: (time: TimeInterval, shift: Bool)?

        mutating func observe(_ type: CGEventType, code: Int = 0, flags: CGEventFlags, time: TimeInterval) {
            let confirmKey = type == .keyDown && [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space].contains(code)
            last = type == .leftMouseUp || confirmKey ? (time, flags.contains(.maskShift)) : nil
        }

        mutating func consume(_ request: FolderRequest) -> Bool? {
            defer { last = nil }
            guard let last, let opened = request.removalMenuOpened, let invoked = request.menuUptime,
                  opened > 0, opened < last.time, last.time <= invoked, invoked - last.time < 0.75
            else { return nil }
            return last.shift
        }
    }

    private var removalTrigger = RemovalTrigger()

    func permanentRemoval(_ request: FolderRequest) -> Bool {
        let trigger = removalTrigger.consume(request)
        let held = request.purpose == .deleteImmediately
        log.debug("Removal modifier: matched=\(trigger != nil, privacy: .public), changed=\(trigger != nil && trigger != held, privacy: .public)")
        return trigger ?? held
    }

    private let marker = Int64.random(in: 1...Int64.max)
    private var pending: Capture?
    private var cutCount: Int?
    private var pasting = false
    private var ticket = 0
    private var held = Set<Int>()

    static func handles(_ roles: [String], window: String?) -> Bool {
        if let window, !window.isEmpty, window != "FinderWindow", window != "Desktop" { return false }
        let blocked = ["AXTextArea", "AXTextField", "AXSearchField", "AXComboBox", "AXSheet", "AXDialog",
                       "AXToolbar", "AXMenu", "AXMenuItem", "AXButton", "AXPopUpButton", "AXWebArea"]
        guard !roles.contains(where: blocked.contains) else { return false }
        let content = ["AXOutline", "AXList", "AXTable", "AXGrid", "AXBrowser", "AXLayoutArea", "AXScrollArea"]
        return roles.contains(where: content.contains) ||
            (["FinderWindow", "Desktop"].contains(window ?? "") &&
             ["AXGroup", "AXWindow", "AXSplitGroup"].contains(roles.first ?? ""))
    }

    static func route(_ code: Int, flags: CGEventFlags, files: Bool, cut: Bool) -> Route {
        guard flags.intersection([.maskShift, .maskControl, .maskCommand, .maskAlternate, .maskSecondaryFn]) == .maskCommand,
              files else { return .pass }
        switch code {
        case kVK_ANSI_X: return .cut
        case kVK_ANSI_C: return .copy
        case kVK_ANSI_V where cut: return .move
        default: return .pass
        }
    }

    func start(_ session: String) -> Bool {
        if let port, app?.isTerminated == false, session == self.session {
            if !CGEvent.tapIsEnabled(tap: port) { CGEvent.tapEnable(tap: port, enable: true) }
            return CGEvent.tapIsEnabled(tap: port)
        }
        stop()
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return false }
        let events: [CGEventType] = [.keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown]
        let mask = events.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreateForPid(pid: app.processIdentifier, place: .headInsertEventTap,
                options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, info in
                    guard let info else { return Unmanaged.passUnretained(event) }
                    let keys = Unmanaged<FinderKeys>.fromOpaque(info).takeUnretainedValue()
                    return keys.process(type, event) ? nil : Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return false }
        self.app = app
        self.session = session
        self.port = port
        self.source = source
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.06)
        self.root = root
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func stop() {
        if let port { CFMachPortInvalidate(port) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        port = nil
        source = nil
        app = nil
        root = nil
        session = nil
        removalTrigger = RemovalTrigger()
        resetCut()
        held.removeAll()
    }

    deinit { stop() }

    private func process(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            held.removeAll()
            removalTrigger = RemovalTrigger()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        guard event.getIntegerValueField(.eventSourceUserData) != marker else { return false }
        if type != .keyDown && type != .keyUp {
            removalTrigger.observe(type, flags: event.flags, time: Double(event.timestamp) / 1e9)
            return false
        }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyUp { return held.remove(code) != nil }
        removalTrigger.observe(type, code: code, flags: event.flags, time: Double(event.timestamp) / 1e9)
        guard type == .keyDown, session != nil else { return false }
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return held.contains(code) }
        held.remove(code)
        guard event.flags.contains(.maskCommand), [kVK_ANSI_X, kVK_ANSI_C, kVK_ANSI_V].contains(code),
              app?.isActive == true else { return false }
        let modifiers = event.flags.intersection([.maskShift, .maskControl, .maskCommand, .maskAlternate, .maskSecondaryFn])
        if code == kVK_ANSI_V && modifiers == [.maskCommand, .maskAlternate] {
            // An explicit native Move consumes the same cut intent.
            resetCut()
            return false
        }
        let count = NSPasteboard.general.changeCount
        switch Self.route(code, flags: event.flags, files: true,
                          cut: pending != nil || pasting || cutCount == count) {
        case .pass: return false
        case .copy:
            resetCut()
            return false
        case .cut:
            guard fileViewFocused() else { return false }
            beginKeyboardCut(before: count)
        case .move:
            guard let view = focusedFileView(pasting: true) else { return false }
            if pending != nil {
                pending?.deferredPaste = view
            } else if !pasting {
                beginPaste(count: count, target: nil, keyboardView: view)
            }
        }
        held.insert(code)
        return true
    }

    private func resetCut() {
        ticket &+= 1
        pending = nil
        cutCount = nil
        pasting = false
    }

    struct Target {
        let folder: URL
        let selected: Bool
        var menuUptime: TimeInterval
        var menuPoint: CGPoint?
        var isDesktopBackground: Bool { !selected && FinderMove.isDesktop(folder) }

        // A context click does not necessarily change keyboard focus. Leave
        // selected folder icons and already focused views on Finder's Edit path.
        func needsDirectPaste(focused: FinderMove.FileView?, menuWindow: AXUIElement?) -> Bool {
            guard !selected else { return false }
            guard let focused else { return true }
            if isDesktopBackground && menuWindow == nil { return !focused.desktop }
            return !focused.accepts(folder, selected: false, since: menuUptime, menuWindow: menuWindow)
        }

        init?(_ request: FolderRequest) {
            guard request.purpose == .finderPaste, request.folders.count == 1, let time = request.menuUptime,
                  let folder = request.folders.first, folder.isFileURL,
                  request.selection == nil || request.selection == [folder] else { return nil }
            self.folder = folder
            menuUptime = time
            selected = request.selection != nil
            menuPoint = selected ? nil : request.menuPoint
        }
    }

    // Called on the main queue after the extension and session were verified.
    func enqueue(_ request: FolderRequest) -> Bool {
        guard let session, session == request.sessionName, !pasting else { return false }
        if request.purpose == .finderRename {
            guard pending == nil, let app, let root, let job = FinderRename(request, pid: app.processIdentifier),
                  FinderMove.uninterrupted(since: job.time) else { return false }
            ticket &+= 1
            let token = ticket
            Task { @MainActor [weak self] in
                await job.run(app: app, root: root) {
                    self?.ticket == token && self?.session == session
                }
            }
            return true
        }
        guard let count = request.pasteboardCount, count == NSPasteboard.general.changeCount else { return false }
        switch request.purpose {
        case .finderCopy, .finderCut:
            guard var capture = Capture.menu(request, before: count) else { return false }
            resetCut()
            guard let revision = capture.writeMenuSelection(to: .general) else { return false }
            if capture.cutting { cutCount = revision }
        case .finderPaste:
            guard pending == nil, let target = Target(request),
                  FinderClipboard.canPaste(.general, count: count) else { return false }
            beginPaste(count: count, target: target)
        default: return false
        }
        return true
    }

    private func beginKeyboardCut(before count: Int) {
        resetCut()
        pending = Capture(before: count)
        request(.copy, count: count, target: nil, token: ticket)
    }

    static func pasteCommand(count: Int, cutCount: Int?) -> FinderMove.Command {
        cutCount == count ? .move : .paste
    }

    private func beginPaste(count: Int, target: Target?, keyboardView: FinderMove.FileView? = nil) {
        ticket &+= 1
        pasting = true
        request(Self.pasteCommand(count: count, cutCount: cutCount), count: count, target: target,
                token: ticket, keyboardView: keyboardView)
    }

    @MainActor private func pasteDirectly(_ paste: FinderDirectPaste, target: Target, count: Int, token: Int) async {
        let available = await Task.detached(priority: .userInitiated) { paste.available() }.value
        guard ticket == token else { return }
        guard available, app?.isTerminated == false, NSPasteboard.general.changeCount == count,
              FinderMove.uninterrupted(since: target.menuUptime) else {
            // No Apple event was sent. The existing route rechecks the board,
            // the original click and Finder focus before issuing any command.
            return request(paste.move ? .move : .paste, count: count, target: target, token: token, attempt: 1)
        }
        cutCount = nil
        pasting = false
        log.notice("Finder targeted command requested, move: \(paste.move, privacy: .public)")
        let result = await Task.detached(priority: .userInitiated) { paste.send() }.value
        guard result != 0 else { return }
        log.notice("Finder targeted command returned \(result, privacy: .public)")
        guard ticket == token, result != userCanceledErr else { return }
        let detail = result == errAEEventNotPermitted
            ? "未获控制访达的授权，请重新选择文件后粘贴。"
            : "请先检查目标和来源文件夹。访达未确认操作完成，Winify 没有重复执行。"
        FinderNotice.show("无法确认粘贴结果", detail)
    }

    private func request(_ action: FinderMove.Command, count: Int, target: Target?, token: Int,
                         keyboardView: FinderMove.FileView? = nil, attempt: Int = 0) {
        // Let the menu close before hit-testing the original click.
        let desktopPaste = target?.isDesktopBackground == true
        let delay = attempt == 0 ? (target != nil ? 0.08 : 0) : 0.03
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.ticket == token, let root = self.root, let app = self.app else { return }
            @MainActor func stopRequest(_ reason: String) {
                self.pasting = false
                self.pending = nil
                self.log.notice("Finder command stopped: \(reason, privacy: .public)")
                FinderNotice.show(action == .copy ? "无法复制" : "无法粘贴", reason)
            }
            @MainActor func waitForFocus(_ reason: String) {
                guard attempt < (desktopPaste ? 12 : 5) else { return stopRequest(reason) }
                self.request(action, count: count, target: target, token: token,
                             keyboardView: keyboardView, attempt: attempt + 1)
            }
            let changed = "剪贴板内容已变化，请重新打开右键菜单。"
            let inactive = "访达不在前台，请先点一下目标窗口。"
            let lostFocus = "访达焦点不在文件区域，请点击文件或空白处后重试。"
            let moved = "无法确认原来的粘贴位置，请在目标位置重新粘贴。"
            guard NSPasteboard.general.changeCount == count else { return stopRequest(changed) }
            let menuWindow = FinderMove.menuWindow(at: target?.menuPoint, pid: app.processIdentifier)
            if attempt == 0, let target, !app.isTerminated,
               FinderMove.uninterrupted(since: target.menuUptime),
               target.needsDirectPaste(focused: app.isActive ? self.focusedFileView(pasting: false) : nil,
                                       menuWindow: menuWindow),
               let files = FinderDirectPaste.files(on: .general, count: count) {
                let paste = FinderDirectPaste(files: files, destination: target.folder,
                                              move: action == .move, pid: app.processIdentifier)
                Task { @MainActor in
                    await self.pasteDirectly(paste, target: target, count: count, token: token)
                }
                return
            }
            guard app.isActive, !app.isTerminated else { return waitForFocus(inactive) }
            let isKeyboardPaste = action != .copy && target == nil
            func matchesTarget(_ view: FinderMove.FileView) -> Bool {
                guard let target else { return keyboardView?.matches(view) ?? true }
                return view.accepts(target.folder, selected: target.selected, since: target.menuUptime,
                                    menuWindow: menuWindow)
            }
            let item = action.usesEditMenu ? FinderMove.command(action, in: root) : nil
            guard self.ticket == token else { return }
            guard let view = self.focusedFileView(pasting: isKeyboardPaste) else { return waitForFocus(lostFocus) }
            guard matchesTarget(view) else {
                // A collision, cross-volume move or missing Automation access
                // needs Finder's interactive command. Raise only the verified
                // destination, then recheck focus before sending anything.
                if attempt == 1, let target, let menuWindow,
                   view.desktop || !CFEqual(menuWindow, view.element),
                   FinderMove.FileView(element: menuWindow, desktop: false)
                       .accepts(target.folder, selected: false, since: target.menuUptime, menuWindow: menuWindow),
                   NSPasteboard.general.changeCount == count {
                    AXUIElementSetAttributeValue(menuWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
                    AXUIElementPerformAction(menuWindow, kAXRaiseAction as CFString)
                    return waitForFocus(moved)
                }
                // The source window can stay focused when right-clicking the desktop.
                // Recheck focus on the next turn, never replay a sent move.
                if attempt == 1, desktopPaste, menuWindow == nil, var target, !view.desktop,
                   let point = target.menuPoint, NSPasteboard.general.changeCount == count,
                   FinderMove.focusDesktop(at: point, finder: app, since: target.menuUptime, marker: self.marker) {
                    // The focus click itself is a leftMouseDown. Re-arm the
                    // interruption check, consume the point and recheck focus.
                    target.menuPoint = nil
                    target.menuUptime = ProcessInfo.processInfo.systemUptime
                    self.log.notice("Requested Finder desktop focus")
                    return self.request(action, count: count, target: target, token: token, attempt: attempt + 1)
                }
                if attempt == 12 && desktopPaste {
                    let sameWindow = menuWindow.map { CFEqual($0, view.element) } ?? false
                    let fresh = target.map { FinderMove.uninterrupted(since: $0.menuUptime) } ?? false
                    self.log.notice("Desktop target rejected: window \(menuWindow != nil, privacy: .public), focused \(sameWindow, privacy: .public), desktop \(view.desktop, privacy: .public), uninterrupted \(fresh, privacy: .public)")
                }
                return waitForFocus(moved)
            }
            guard app.isActive else { return stopRequest(inactive) }
            guard NSPasteboard.general.changeCount == count else { return stopRequest(changed) }
            let result = item.map { AXUIElementPerformAction($0, kAXPressAction as CFString) }
            // A timeout can indicate a conflict dialog. Never repeat a command
            // that Finder may have received. Both paths use Finder's undo stack.
            if FinderMove.needsShortcut(after: result) {
                // If the AX action was rejected, recheck the view before sending keys.
                if item != nil {
                    guard let current = self.focusedFileView(pasting: isKeyboardPaste),
                          CFEqual(view.element, current.element), matchesTarget(current) else { return stopRequest(moved) }
                }
                guard app.isActive else { return stopRequest(inactive) }
                guard NSPasteboard.general.changeCount == count else { return stopRequest(changed) }
                let flags = CGEventSource.flagsState(.combinedSessionState)
                let events = FinderMove.shortcut(action, marker: self.marker, restoring: flags)
                guard !events.isEmpty else { return stopRequest("无法发送访达快捷键。") }
                for event in events { event.postToPid(app.processIdentifier) }
            }
            if action == .copy {
                self.waitForCopy(token, attempts: 40)
            } else {
                if action == .move {
                    let desktopMove = view.desktop || target?.isDesktopBackground == true
                    self.log.notice("Finder move requested, desktop: \(desktopMove, privacy: .public)")
                } else {
                    self.log.notice("Finder paste requested")
                }
                self.cutCount = nil
                self.pasting = false
            }
        }
    }

    static func matchesSelection(_ urls: [URL], on board: NSPasteboard) -> Bool {
        guard let files = board.readObjects(forClasses: [NSURL.self],
                                            options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty, files.count == urls.count else { return false }
        return Set(files.map { $0.standardizedFileURL.path }) == Set(urls.map { $0.standardizedFileURL.path })
    }

    // Only keyboard cuts need to wait for Finder's native Copy.
    private func captureCopy() {
        guard app?.isActive == true else { pending = nil; return }
        guard let count = pending?.confirmedCount(on: .general), let capture = pending else { return }
        pending = nil
        cutCount = count
        log.notice("Finder keyboard cut captured")
        if let view = capture.deferredPaste {
            beginPaste(count: count, target: nil, keyboardView: view)
        }
    }

    private func waitForCopy(_ token: Int, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            guard let self, token == self.ticket, self.pending != nil else { return }
            self.captureCopy()
            guard self.pending != nil else { return }
            if attempts > 1 {
                self.waitForCopy(token, attempts: attempts - 1)
            } else {
                self.pending = nil
                self.log.notice("Finder keyboard cut not confirmed")
                FinderNotice.show("无法剪切", "未能确认访达拷贝的项目，请重新选择文件。")
            }
        }
    }

    private func fileViewFocused(pasting: Bool = false) -> Bool {
        focusedFileView(pasting: pasting) != nil
    }

    private func focusedFileView(pasting: Bool) -> FinderMove.FileView? {
        var value: CFTypeRef?
        guard let root, AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &value) == .success
        else { return nil }
        var roles: [String] = []
        let keys = [kAXRoleAttribute, kAXIdentifierAttribute, kAXParentAttribute, kAXSubroleAttribute] as CFArray
        for _ in 0..<12 {
            guard let node = value, CFGetTypeID(node) == AXUIElementGetTypeID() else { return nil }
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(node as! AXUIElement, keys, [], &raw) == .success,
                  let fields = raw as? [Any], fields.count == 4, let role = fields[0] as? String else { return nil }
            let id = fields[1] as? String
            if !pasting && ["sidebar", "sidebaroutline", "pathbar"].contains(id?.lowercased() ?? "") { return nil }
            if ["AXDialog", "AXSystemDialog"].contains(fields[3] as? String ?? "") { return nil }
            roles.append(role)
            let element = node as! AXUIElement
            let parent = fields[2] as CFTypeRef
            if role == kAXScrollAreaRole,
               FinderMove.desktopRole(role, identifier: id,
                                      topLevel: FinderMove.isWindow(element, of: root)) {
                guard Self.handles(roles, window: "Desktop") else { return nil }
                return .init(element: element, desktop: true)
            }
            if role == kAXWindowRole || role == kAXApplicationRole {
                guard Self.handles(roles, window: role == kAXWindowRole ? id : nil) else { return nil }
                if role == kAXApplicationRole {
                    var window: CFTypeRef?
                    if AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &window) == .success,
                       let window, CFGetTypeID(window) == AXUIElementGetTypeID() {
                        let focused = window as! AXUIElement
                        var windowRole: CFTypeRef?
                        AXUIElementCopyAttributeValue(focused, kAXRoleAttribute as CFString, &windowRole)
                        let desktop = FinderMove.desktopRole(windowRole as? String, identifier: nil, topLevel: true)
                        return .init(element: focused, desktop: desktop)
                    }
                }
                return .init(element: element, desktop: id == "Desktop")
            }
            value = parent
        }
        return nil
    }
}
