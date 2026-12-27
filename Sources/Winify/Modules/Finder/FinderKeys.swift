import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os

// A PID-specific tap never receives keystrokes destined for other apps.
final class FinderKeys {
    enum Route: Equatable { case pass, copy, cut, move, undo }
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var app: NSRunningApplication?
    private var root: AXUIElement?
    private var session: CutSession?
    struct Capture {
        let before: Int
        private(set) var candidate: Int?
        var pasteRequested = false

        // clearContents and the first file representation can arrive on
        // different turns of the run loop. Never adopt a later unrelated copy.
        mutating func observe(_ count: Int, files: Bool, empty: Bool = false) -> Bool {
            guard count != before, !empty else { return false }
            if candidate == nil { candidate = count }
            return count == candidate && files
        }
    }

    private let log = Logger(subsystem: "io.github.candy13-gh.Winify", category: "FinderKeys")
    private let marker = Int64.random(in: 1...Int64.max)
    private var pending: Capture?
    private var localCut: (count: Int, revision: Int)?
    private var moving = false
    private var ticket = 0
    private var held = Set<Int>()
    private var lastPaste: (id: UUID, nativeUndo: String?)?

    func registerPaste(_ id: UUID?) {
        guard let root, let id else { lastPaste = nil; return }
        lastPaste = (id, FinderMove.undoTitle(in: root))
    }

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

    static func route(_ code: Int, flags: CGEventFlags, files: Bool, cut: Bool, hasPaste: Bool = false) -> Route {
        guard flags.intersection([.maskShift, .maskControl, .maskCommand, .maskAlternate, .maskSecondaryFn]) == .maskCommand,
              files else { return .pass }
        switch code {
        case kVK_ANSI_X: return .cut
        case kVK_ANSI_C: return .copy
        case kVK_ANSI_V where cut: return .move
        case kVK_ANSI_Z where hasPaste && !cut: return .undo
        default: return .pass
        }
    }

    func start(_ session: CutSession) -> Bool {
        if let port, app?.isTerminated == false, session === self.session {
            if !CGEvent.tapIsEnabled(tap: port) { CGEvent.tapEnable(tap: port, enable: true) }
            return CGEvent.tapIsEnabled(tap: port)
        }
        stop()
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return false }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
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
        lastPaste = nil
        pending = nil
        localCut = nil
        moving = false
        ticket &+= 1
        held.removeAll()
    }

    deinit { stop() }

    private func process(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            held.removeAll()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        guard event.getIntegerValueField(.eventSourceUserData) != marker else { return false }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyUp { return held.remove(code) != nil }
        guard type == .keyDown, let session else { return false }
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return held.contains(code) }
        held.remove(code)
        guard event.flags.contains(.maskCommand), app?.isActive == true else { return false }
        if lastPaste != nil && [kVK_Delete, kVK_ANSI_D, kVK_ANSI_N, kVK_ANSI_V].contains(code) {
            lastPaste = nil
        }
        if code == kVK_ANSI_Z {
            guard let paste = lastPaste, pending == nil, !moving,
                  Self.route(code, flags: event.flags, files: true,
                             cut: isCut(NSPasteboard.general.changeCount, in: session), hasPaste: true) == .undo,
                  fileViewFocused(pasting: true), let root else { return false }
            lastPaste = nil
            // Give a newer native Finder operation priority over our last menu paste.
            guard paste.nativeUndo == FinderMove.undoTitle(in: root) else { return false }
            DistributedNotificationCenter.default().postNotificationName(
                FinderSettings.undo, object: paste.id.uuidString, userInfo: nil, deliverImmediately: true)
            held.insert(code)
            return true
        }
        guard Self.route(code, flags: event.flags, files: true, cut: true) != .pass else { return false }
        if code == kVK_ANSI_C {
            ticket &+= 1
            moving = false
            pending = nil
            localCut = nil
            session.cancel()
            return false
        }

        let count = NSPasteboard.general.changeCount
        if code == kVK_ANSI_V {
            if !moving, pending == nil, !isCut(count, in: session) {
                guard let kind = PasteContent.available(on: .general), kind != .files,
                      let window = focusedFileView(pasting: false),
                      let folder = FinderMove.pasteDestination(in: window) else { return false }
                pasteContent(to: folder, count: count)
                return swallowPaste()
            }
            guard fileViewFocused(pasting: true) else { return false }
            if moving { return swallowPaste() }
            if pending != nil {
                pending?.pasteRequested = true
                captureCopy()
                return swallowPaste()
            }
            move(count)
            return swallowPaste()
        }

        guard fileViewFocused() else { return false }
        ticket &+= 1
        moving = false
        localCut = nil
        session.cancel()
        pending = Capture(before: count)
        held.insert(code)
        let token = ticket
        DispatchQueue.main.async { [weak self] in self?.requestCopy(token) }
        return true
    }

    // Do not read promised pasteboard data or perform file I/O inside the key tap.
    private func pasteContent(to folder: URL, count: Int) {
        let token = ticket
        Task { @MainActor [weak self] in
            guard let self, self.ticket == token, self.app?.isActive == true,
                  let window = self.focusedFileView(pasting: false),
                  FinderMove.pasteDestination(in: window)?.standardizedFileURL.path == folder.standardizedFileURL.path,
                  let payload = PasteContent.read(from: .general, count: count) else { return }
            self.localCut = nil
            self.session?.cancel()
            do { try await payload.save(in: folder) }
            catch {
                FinderNotice.show("无法保存粘贴的内容", error.localizedDescription)
            }
        }
    }

    private func swallowPaste() -> Bool {
        held.insert(kVK_ANSI_V)
        return true
    }

    private func isCut(_ count: Int, in session: CutSession) -> Bool {
        if let localCut, localCut.count == count, localCut.revision == session.revision { return true }
        return session.matches(count)
    }

    // Finder's Paste owns localized copy names, conflict prompts and undo.
    // Never send it to a different window or turn an expired cut into a copy.
    func pasteFromMenu(to folder: URL, count: Int, moving moveFiles: Bool, sessionName: String) -> Bool {
        guard !moving, pending == nil, let session, session.name == sessionName,
              let root, app?.isActive == true, NSPasteboard.general.changeCount == count,
              isCut(count, in: session) == moveFiles,
              let command = FinderMove.command(moveFiles ? .move : .paste, in: root),
              let view = focusedFileView(pasting: false),
              FinderMove.matchesDestination(FinderMove.pasteDestination(in: view), folder: folder),
              app?.isActive == true, NSPasteboard.general.changeCount == count,
              isCut(count, in: session) == moveFiles else { return false }
        let result = AXUIElementPerformAction(command, kAXPressAction as CFString)
        // A timeout may mean Finder is showing a conflict dialog. Never replay.
        guard result == .success || result == .cannotComplete else { return false }
        localCut = nil
        lastPaste = nil
        if moveFiles && session.matches(count) { session.cancel() }
        log.notice("Requested native Finder paste, moving: \(moveFiles, privacy: .public)")
        return true
    }

    private func move(_ count: Int) {
        moving = true
        let token = ticket
        DispatchQueue.main.async { [weak self] in
            guard let self, self.ticket == token else { return }
            defer { self.moving = false }
            guard let session = self.session, let app = self.app, let root = self.root,
                  app.isActive, !app.isTerminated, self.fileViewFocused(pasting: true) else { return }
            let command = FinderMove.command(.move, in: root)
            guard self.ticket == token, self.isCut(count, in: session),
                  NSPasteboard.general.changeCount == count, app.isActive, self.fileViewFocused(pasting: true) else { return }
            self.localCut = nil
            session.cancel()
            if let command {
                let result = AXUIElementPerformAction(command, kAXPressAction as CFString)
                // A timeout may mean the action was delivered. Never send it twice.
                if result == .success || result == .cannotComplete {
                    self.log.notice("Requested Finder Move via Edit menu")
                    return
                }
            }
            guard app.isActive, NSPasteboard.general.changeCount == count else { return }
            let flags = CGEventSource.flagsState(.combinedSessionState)
            let events = FinderMove.events(marker: self.marker, restoring: flags)
            for event in events { event.postToPid(app.processIdentifier) }
            self.log.notice("Requested Finder Move via Option-Command-V")
        }
    }

    // Do not mutate the original X event. Finder can still interpret its
    // cached characters as X. Ask the Edit menu directly outside the tap.
    private func requestCopy(_ token: Int) {
        guard ticket == token, let root, let before = pending?.before else { return }
        let command = FinderMove.command(.copy, in: root)
        guard app?.isActive == true, fileViewFocused(), NSPasteboard.general.changeCount == before else {
            pending = nil
            return
        }
        let result = command.map { AXUIElementPerformAction($0, kAXPressAction as CFString) }
        let sent = result == .success || result == .cannotComplete
        log.notice("Finder Copy menu request sent: \(sent, privacy: .public)")
        // The menu may be missing or stale. Retry only while the original
        // clipboard is untouched, and only in the active Finder file view.
        DispatchQueue.main.asyncAfter(deadline: .now() + (sent ? 0.15 : 0)) { [weak self] in
            guard let self, token == self.ticket, self.pending != nil,
                  let app = self.app, app.isActive, !app.isTerminated,
                  NSPasteboard.general.changeCount == before, self.fileViewFocused() else { return }
            for event in FinderMove.copyEvents(marker: self.marker) { event.postToPid(app.processIdentifier) }
            self.log.notice("Requested Finder Copy via Command-C")
        }
        waitForCopy(token, attempts: 40)
    }

    // Finder owns the copy. Only the next file pasteboard change can become a cut.
    private func captureCopy() {
        guard pending != nil, let session else { return }
        let board = NSPasteboard.general
        guard app?.isActive == true else { pending = nil; return }
        let count = board.changeCount
        guard count != pending?.before else { return }
        let types = board.types ?? []
        let files = types.contains(.fileURL) || types.contains(.init("NSFilenamesPboardType")) ||
            board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        guard pending?.observe(count, files: files, empty: types.isEmpty && !files) == true,
              count == board.changeCount else { return }
        let pasteRequested = pending?.pasteRequested == true
        pending = nil
        session.mark(count)
        localCut = (count, session.revision)
        log.notice("Captured Finder file cut")
        if pasteRequested { move(count) }
    }

    private func waitForCopy(_ token: Int, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            guard let self, token == self.ticket, self.pending != nil else { return }
            self.captureCopy()
            if attempts > 1 && self.pending != nil { self.waitForCopy(token, attempts: attempts - 1) }
            else if self.pending != nil {
                let changed = NSPasteboard.general.changeCount != self.pending?.before
                self.pending = nil
                self.log.notice("No file copy was captured. Clipboard changed: \(changed, privacy: .public)")
            }
        }
    }

    private func fileViewFocused(pasting: Bool = false) -> Bool {
        focusedFileView(pasting: pasting) != nil
    }

    private func focusedFileView(pasting: Bool) -> AXUIElement? {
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
            // Finder can expose the desktop as a scroll area without an AXWindow.
            if role == kAXScrollAreaRole && id == "Desktop" {
                guard Self.handles(roles, window: id) else { return nil }
                return (node as! AXUIElement)
            }
            if role == kAXWindowRole || role == kAXApplicationRole {
                guard Self.handles(roles, window: role == kAXWindowRole ? id : nil) else { return nil }
                return (node as! AXUIElement)
            }
            value = fields[2] as CFTypeRef
        }
        return nil
    }
}
