import SwiftUI
import Carbon.HIToolbox

@MainActor
private final class QuitProbe: NSObject, NSApplicationDelegate {
    var requests = 0

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        requests += 1
        return .terminateCancel
    }
}

@main
enum AutoQuitTests {
    @MainActor static func main() throws {
        // NSApplication.run() registers the process's own AX endpoint. Snapshot
        // tests run without that event loop, so use a dedicated invocation.
        if CommandLine.arguments.contains("--manual-zoom") || CommandLine.arguments.contains("--dock-windows") {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            // Pumping test windows must also service main-queue callbacks from
            // the Dock worker. A main-queue block cannot re-enter that queue.
            Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { _ in
                MainActor.assumeIsolated {
                    if CommandLine.arguments.contains("--dock-windows") { checkDockWindows() }
                    else { checkManualZoom() }
                    app.terminate(nil)
                }
            }
            app.run()
            return
        }
        var rules = QuitRules()
        precondition(!rules.enabled && rules.delay == 300 && rules.mode == .include)
        let example = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        guard let app = AppRule(url: example) else { fatalError("TextEdit unavailable") }
        precondition(!rules.allows(app.id))
        rules.add([app, app])
        precondition(rules.allows(app.id) && rules.current.count == 1)
        rules.mode = .exclude
        precondition(rules.current.isEmpty && rules.allows(app.id))
        rules.add([app])
        precondition(!rules.allows(app.id) && rules.allows("test.other"))
        for id in QuitRules.protected { precondition(!rules.allows(id)) }
        let encoded = try JSONEncoder().encode(rules)
        let decoded = try JSONDecoder().decode(QuitRules.self, from: encoded)
        precondition(decoded == rules)
        precondition(QuitRules.clamp(-1) == 0 && QuitRules.clamp(9999) == 5000)
        print("PASS  defaults, rules, protected apps, persistence, delay limits")

        var timer = Countdown()
        let first = timer.start()
        timer.cancel()
        precondition(!timer.finish(first, remaining: 0))
        let older = timer.start()
        let latest = timer.start()
        precondition(!timer.finish(older, remaining: 0))
        precondition(timer.finish(latest, remaining: 0) && !timer.finish(latest, remaining: 0))
        for count: Int? in [nil, 1, 2] {
            let ticket = timer.start()
            precondition(!timer.finish(ticket, remaining: count))
        }
        print("PASS  reopening, superseded requests, one-shot exit, AX failure, multiple windows")

        let suite = "Winify.tests." + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        guard let previewApp = AppRule(url: URL(fileURLWithPath: "/System/Applications/Preview.app"))
        else { fatalError("Preview unavailable") }
        let ordered = [previewApp, app]
        var unsorted = QuitRules()
        unsorted.included = [app, previewApp]
        unsorted.excluded = [app, previewApp]
        store.set(try JSONEncoder().encode(unsorted), forKey: "autoQuit.rules.v1")
        let model = AutoQuit(defaults: store)
        precondition(model.rules.included == ordered && model.rules.excluded == ordered)
        for mode in [QuitRules.Mode.include, .exclude] {
            var list = QuitRules()
            list.mode = mode
            list.add([app])
            list.add([previewApp, app, previewApp])
            precondition(list.current == ordered)
        }
        print("PASS  alphabetic order on load and after additions in both scopes")
        let modules = WinifyModules(autoQuit: model, defaults: store)
        defer { model.stop() }
        precondition(model.status == .off && ModuleID.added(in: modules).isEmpty)
        rules.mode = .include
        rules.delay = 275
        model.rules = rules
        precondition(AutoQuit(defaults: store).rules == rules)
        // Use an empty inclusion list throughout live enable/disable checks.
        model.rules.current = []
        ModuleID.autoQuit.setAdded(true, in: modules)
        precondition(ModuleID.added(in: modules) == [.autoQuit])
        precondition(AutoQuit(defaults: store).rules.enabled)
        ModuleID.autoQuit.setAdded(false, in: modules)
        precondition(model.status == .off && model.rules.delay == rules.delay)
        precondition(ModuleID.added(in: modules).isEmpty)
        precondition(ModuleID.allCases == [.autoQuit, .newFile, .clipboard, .refresh, .maximize, .mouse, .dock, .keyboard, .switcher])
        checkMaximize(modules, defaults: store)
        checkMouse(modules, defaults: store)
        checkDock(modules, defaults: store)
        checkKeyboard(modules, defaults: store)
        checkSwitcher(modules, defaults: store)
        ModuleID.newFile.setAdded(true, in: modules)
        // An old root selection is not a system privacy grant.
        store.set(try FullDiskAccess.root.bookmarkData(options: [.withoutImplicitSecurityScope]),
                  forKey: "finder.startupVolume.v1")
        precondition(!FinderModules(defaults: store).diskGranted)
        store.removeObject(forKey: "finder.startupVolume.v1")
        let probe = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let path = "Library/Application Support/com.apple.TCC/TCC.db"
        precondition(FullDiskAccess.probeURL(majorVersion: 26, home: probe).path == probe.path + "/" + path)
        for version in [27, 28] {
            precondition(FullDiskAccess.probeURL(majorVersion: version, home: probe).path == "/" + path)
        }
        precondition(FullDiskAccess.probe(probe) == .unavailable(ENOENT))
        precondition(FullDiskAccess.probe(probe.deletingLastPathComponent()) == .unavailable(EINVAL))
        try Data([1]).write(to: probe, options: .withoutOverwriting)
        precondition(FullDiskAccess.probe(probe) == .granted)
        try FileManager.default.removeItem(at: probe)
        precondition(FullDiskAccess.probe(probe) == .unavailable(ENOENT))
        print("PASS  macOS 27 system probe, legacy path, missing and invalid probes are inconclusive")
        precondition(FolderRequest(purpose: .paste, folders: []).awaitingGrant)
        precondition(FolderRequest(purpose: .create, folders: []).awaitingGrant)
        for kind in [FolderRequest.Purpose.finderPaste, .finderMove, .registerUndo, .trash, .deleteImmediately, .reportError] {
            precondition(!FolderRequest(purpose: kind, folders: []).awaitingGrant)
        }
        print("PASS  extended wait only for grant replies")
        let forbidden = FolderRequest(purpose: .create, folders: [FullDiskAccess.root])
        precondition((try? forbidden.reply(allowedRoot: FullDiskAccess.root)) == nil)
        print("PASS  old selection ignored, live access check, disk-wide sandbox handoff rejected")
        let finder = modules.finder
        precondition(ModuleID.clipboard.title == "常用操作")
        precondition(!finder.settings.active)
        finder.previewExtension(granted: true)
        checkKeys()
        precondition(ModuleID.added(in: modules) == [.newFile] && finder.types == NewFileType.defaults)
        let custom = NewFileType.custom(".CsV", title: "CSV 文件")!
        precondition(custom.id == "csv" && NewFileType.custom("../bad") == nil)
        precondition(NewFileType.custom("txt", title: "dir/name") == nil)
        let reordered = [custom] + NewFileType.defaults.reversed()
        finder.setTypes(reordered)
        finder.setTypes(reordered + [custom])
        let restored = FinderModules(defaults: store)
        precondition(restored.types == reordered && restored.newFile)
        ModuleID.clipboard.setAdded(true, in: modules)
        ModuleID.refresh.setAdded(true, in: modules)
        precondition(FinderSettings.decode(finder.settings.message) == finder.settings)
        precondition(finder.settings.clipboard && !finder.settings.types.isEmpty && finder.settings.refresh)
        finder.previewExtension(granted: true, available: false)
        precondition(!finder.settings.active && !ModuleID.clipboard.ready(in: modules))
        finder.previewExtension(granted: true, disk: false)
        precondition(finder.settings.refresh && !finder.settings.clipboard && finder.settings.types.isEmpty)
        precondition(!finder.settings.fullDiskAccess && !finder.canOperate && !finder.canCreate && !finder.listening)
        precondition(!ModuleID.newFile.ready(in: modules) && !ModuleID.clipboard.ready(in: modules))
        precondition(ModuleID.refresh.ready(in: modules))
        finder.previewExtension(granted: false, disk: true)
        precondition(finder.settings.refresh && !finder.settings.clipboard && !finder.settings.types.isEmpty)
        finder.previewExtension(granted: true)
        precondition(ModuleID.clipboard.ready(in: modules) && finder.settings.clipboard)
        precondition(finder.settings.fullDiskAccess && finder.canCreate && finder.listening)
        finder.previewExtension(granted: true, disk: false)
        precondition(!finder.settings.clipboard && !finder.listening && finder.settings.types.isEmpty)
        finder.previewExtension(granted: true)
        print("PASS  Full Disk Access required for both file modules, refresh remains independent")
        print("PASS  missing permissions stop entire affected modules, grant resumes without re-adding")
        precondition(!FinderSettings.decode("txt").active)
        ModuleID.newFile.setAdded(false, in: modules)
        precondition(finder.settings.types.isEmpty && finder.settings.active && finder.types == reordered)
        precondition(ModuleID.added(in: modules) == [.clipboard, .refresh])
        finder.setTypes(NewFileType.defaults)
        finder.clipboard = false
        finder.refreshMenu = false
        precondition(finder.settings.message == "off")
        try checkNewFiles()
        try checkTransfers()
        try checkCopyUndo()
        try checkRemovals()
        print("PASS  module catalog, enable, disable, persistence")

        guard CommandLine.arguments.contains("--snapshot") else { return }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let delegate = AppDelegate()
        let savedAppearance = NSApp.appearance
        for mode in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
            NSApp.appearance = NSAppearance(named: mode)
            let popup = delegate.makeStatusMenu()
            precondition(popup.appearance?.bestMatch(from: [.aqua, .darkAqua]) == mode)
        }
        NSApp.appearance = savedAppearance
        print("PASS  status menu follows application light, dark and light again")
        let menu = delegate.makeStatusMenu()
        precondition(menu.items.map(\.title) == ["打开 Winify…", "通用设置…", "退出 Winify"])
        precondition(menu.items.map(\.keyEquivalent) == ["", ",", "q"])
        precondition(menu.items.prefix(2).allSatisfy { $0.target === delegate })
        precondition(menu.items.last?.action == #selector(NSApplication.winifyRequestQuit(_:)))
        precondition(menu.items.last?.target === NSApp && menu.items.last?.keyEquivalent == "q")
        func statusClick(_ type: NSEvent.EventType, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: modifiers,
                               timestamp: 0, windowNumber: 0, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        precondition(!AppDelegate.opensStatusMenu(for: statusClick(.leftMouseUp)))
        precondition(AppDelegate.opensStatusMenu(for: statusClick(.rightMouseUp)))
        precondition(AppDelegate.opensStatusMenu(for: statusClick(.leftMouseUp, .control)))
        print("PASS  left click opens dashboard, right and Control clicks choose the status menu")
        try checkIcons()
        try checkMenuLayout()
        // Read sample entries without starting workspace monitoring.
        var exampleRules = QuitRules()
        exampleRules.add([app, previewApp])
        exampleRules.enabled = true
        store.set(try JSONEncoder().encode(exampleRules), forKey: "autoQuit.rules.v1")
        var granted = false
        let preview = AutoQuit(defaults: store, checkAccess: { granted })
        var keyboards = [TestKeyboard]()
        let registry = WinifyModules(autoQuit: preview, defaults: store, keyboards: {
            keyboards.compactMap { $0.device() }
        })
        let windows = WinifyWindows(model: registry)
        let filePanel = windows.window(for: .module(.newFile))
        registry.finder.previewExtension()
        registry.finder.newFile = true
        registry.finder.clipboard = true
        registry.finder.refreshMenu = true
        let clipPanel = windows.window(for: .module(.clipboard))
        let permissions = windows.window(for: .permissions(.clipboard))
        precondition(permissions !== clipPanel && permissions.title == "权限管理")
        registry.finder.previewExtension(available: false)
        try capture(permissions, "all-permissions", .aqua)
        registry.finder.previewExtension()
        let refreshPanel = windows.window(for: .module(.refresh))
        let maximizePanel = windows.window(for: .module(.maximize))
        registry.mouse.enabled = true
        let mousePanel = windows.window(for: .module(.mouse))
        try capture(mousePanel, "mouse", .aqua)
        mousePanel.setContentSize(WinifyPanel.module(.mouse).minimum)
        try capture(mousePanel, "mouse-min", .darkAqua)
        try capture(windows.window(for: .permissions(.mouse)), "mouse-permissions", .aqua)
        registry.maximize.enabled = true
        try capture(maximizePanel, "maximize", .aqua)
        try capture(windows.window(for: .permissions(.maximize)), "maximize-permissions", .aqua)
        try capture(windows.window(for: .dashboard), "dashboard-six", .aqua)
        registry.dock.enabled = true
        let dockPanel = windows.window(for: .module(.dock))
        try capture(dockPanel, "dock", .aqua)
        dockPanel.setContentSize(WinifyPanel.module(.dock).minimum)
        try capture(dockPanel, "dock-min", .darkAqua)
        try capture(windows.window(for: .permissions(.dock)), "dock-permissions", .aqua)
        registry.switcher.enabled = true
        try capture(windows.window(for: .module(.switcher)), "switcher-settings", .aqua)
        try capture(windows.window(for: .permissions(.switcher)), "switcher-access", .darkAqua)
        try checkSwitchPanel()
        registry.switcher.enabled = false
        registry.keyboard.start()
        registry.keyboard.enabled = true
        let keyboardPanel = windows.window(for: .module(.keyboard))
        try capture(keyboardPanel, "keyboard-empty", .aqua)
        let usb = TestKeyboard(), wireless = TestKeyboard()
        wireless.info["Transport"] = "Bluetooth"
        wireless.info["Product"] = "Wireless Keyboard"
        wireless.registryID = 2
        keyboards = [usb, wireless]
        registry.keyboard.refresh()
        registry.keyboard.setIncluded(false, id: wireless.device()!.id)
        try capture(keyboardPanel, "keyboard", .aqua)
        if CommandLine.arguments.contains("--interactions") {
            click(keyboardPanel, at: CGPoint(x: 410, y: 112))
            precondition(usb.mappings.isEmpty && registry.keyboard.rows[0].status == .excluded)
            print("PASS  keyboard settings switch restores only the chosen device")
        }
        keyboardPanel.setContentSize(WinifyPanel.module(.keyboard).minimum)
        try capture(keyboardPanel, "keyboard-min", .darkAqua)
        registry.keyboard.enabled = false
        registry.keyboard.stop()
        registry.dock.enabled = false
        registry.maximize.enabled = false
        registry.mouse.enabled = false
        let dashboard = windows.window(for: .dashboard)
        let module = windows.window(for: .module(.autoQuit))
        let general = windows.window(for: .general)
        precondition(dashboard.collectionBehavior.contains(.moveToActiveSpace))
        precondition(module !== dashboard && module !== general && general !== dashboard)
        precondition(windows.window(for: .module(.autoQuit)) === module)
        precondition(module.contentView!.bounds.width > dashboard.contentView!.bounds.width)
        for (appearance, suffix) in [(NSAppearance.Name.aqua, ""), (.darkAqua, "-dark")] {
            try capture(dashboard, "dashboard" + suffix, appearance)
            try capture(module, "settings" + suffix, appearance)
            try capture(filePanel, "newfile" + suffix, appearance)
            try capture(clipPanel, "clipboard" + suffix, appearance)
            try capture(permissions, "permissions" + suffix, appearance)
            try capture(refreshPanel, "refresh" + suffix, appearance)
            try capture(general, "general" + suffix, appearance)
        }
        registry.finder.previewExtension(granted: true)
        try capture(clipPanel, "clipboard-granted", .aqua)
        try capture(permissions, "permissions-granted", .aqua)
        granted = true
        preview.refresh()
        try capture(dashboard, "dashboard-granted", .aqua)
        granted = false
        preview.refresh()
        try capture(filePanel, "newfile-granted", .aqua)
        registry.finder.clipboard = false
        registry.finder.refreshMenu = false
        registry.finder.newFile = false
        dashboard.setContentSize(WinifyPanel.dashboard.minimum)
        try capture(dashboard, "dashboard-min", .aqua)
        dashboard.setContentSize(WinifyPanel.dashboard.size)
        module.setContentSize(WinifyPanel.module(.autoQuit).minimum)
        precondition(dashboard.contentView!.bounds.size == WinifyPanel.dashboard.size)
        try capture(module, "settings-min", .aqua)
        if CommandLine.arguments.contains("--interactions") {
            click(dashboard, at: CGPoint(x: 72, y: 29))
            precondition(!preview.rules.enabled)
        } else {
            ModuleID.autoQuit.setAdded(false, in: registry)
        }
        precondition(preview.rules.current == exampleRules.current)
        try capture(dashboard, "empty", .aqua)
        try capture(module, "settings-disabled", .aqua)
        var choices = [ModuleID]()
        let picker = NSWindow(contentViewController: NSHostingController(rootView:
            ModulePicker(modules: ModuleID.allCases) { choices.append($0) }))
        try capture(picker, "picker", .aqua)
        print("PASS  independent windows, window reuse, layouts, light and dark snapshots")
        guard CommandLine.arguments.contains("--interactions") else { return }
        checkLocalGreenButton(dashboard)
        try checkCredits(general)
        checkQuitConfirmation(menu, general)
        for access in [false, true] {
            granted = access
            preview.refresh()
            precondition(preview.trusted == access)
            preview.rules.current = ordered
            try checkAppSelection(module, preview, ordered)
        }
        granted = false
        preview.refresh()
        precondition(!preview.trusted)
        print("PASS  permission changes in the same settings window")
        click(picker, at: CGPoint(x: 110, y: 37))
        precondition(choices == [.switcher])
        preview.rules.current = []
        filePanel.alphaValue = 0
        module.alphaValue = 0
        general.alphaValue = 0
        defer { preview.stop() }
        click(dashboard, at: CGPoint(x: 32, y: 29), keepOpen: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let popover = NSApp.windows.first(where: {
            $0.isVisible && $0 !== dashboard && (340...400).contains($0.frame.width)
        }) else { fatalError("Missing module picker") }
        click(popover, at: CGPoint(x: 317, y: popover.frame.height - 72), keepOpen: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        precondition(ModuleID.added(in: registry) == [.autoQuit])
        precondition(!popover.isVisible && !module.isVisible && !general.isVisible)
        click(dashboard, at: CGPoint(x: 32, y: 29), keepOpen: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let remaining = NSApp.windows.first(where: {
            $0.isVisible && $0 !== dashboard && (340...400).contains($0.frame.width)
        }) else { fatalError("Missing second module") }
        click(remaining, at: CGPoint(x: 120, y: remaining.frame.height - 72), keepOpen: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        precondition(ModuleID.added(in: registry) == [.autoQuit, .newFile])
        precondition(!remaining.isVisible && !filePanel.isVisible && !module.isVisible)
        click(dashboard, at: CGPoint(x: 315, y: dashboard.frame.height - 174), keepOpen: true)
        precondition(filePanel.isVisible && !module.isVisible)
        windows.show(.module(.autoQuit))
        precondition(module.isVisible && !filePanel.isVisible)
        click(dashboard, at: CGPoint(x: 72, y: 29), keepOpen: true)
        precondition(ModuleID.added(in: registry) == [.autoQuit])
        let accessWindow = windows.window(for: .permissions(.autoQuit))
        accessWindow.alphaValue = 0
        click(dashboard, at: CGPoint(x: 278, y: dashboard.frame.height - 111), keepOpen: true)
        precondition(accessWindow.isVisible && !module.isVisible)
        print("PASS  permission button replaces module settings with the permission window")
        click(dashboard, at: CGPoint(x: 315, y: dashboard.frame.height - 111), keepOpen: true)
        precondition(module.isVisible && !accessWindow.isVisible && windows.window(for: .module(.autoQuit)) === module)
        click(dashboard, at: CGPoint(x: 328, y: 29), keepOpen: true)
        precondition(general.isVisible && !module.isVisible && dashboard.isVisible)
        windows.show(.general)
        precondition(general.isVisible && windows.window(for: .general) === general)
        general.performClose(nil)
        precondition(dashboard.isVisible && !general.isVisible)
        print("PASS  settings and permissions share one visible secondary window, closing it keeps dashboard open")
        windows.show(.permissions(.autoQuit))
        windows.show(.dashboard)
        precondition(accessWindow.isVisible && dashboard.isVisible)
        dashboard.performClose(nil)
        precondition(!dashboard.isVisible && !accessWindow.isVisible)
        windows.show(.dashboard)
        precondition(dashboard.isVisible && !accessWindow.isVisible)
        windows.show(.module(.newFile))
        click(filePanel, at: CGPoint(x: 47, y: 47), keepOpen: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        guard let editor = filePanel.attachedSheet else { fatalError("Missing file type editor") }
        dashboard.close()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        precondition(!editor.isVisible && !filePanel.isVisible && !dashboard.isVisible)
        windows.show(.dashboard)
        windows.show(.module(.newFile))
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        precondition(filePanel.isVisible && filePanel.attachedSheet == nil)
        click(filePanel, at: CGPoint(x: 47, y: 47), keepOpen: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        guard let reopened = filePanel.attachedSheet else { fatalError("Could not reopen file type editor") }
        windows.show(.general)
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        precondition(!reopened.isVisible && !filePanel.isVisible && general.isVisible)
        dashboard.close()
        precondition(!general.isVisible)
        windows.show(.general)
        precondition(general.isVisible && !dashboard.isVisible)
        general.close()
        print("PASS  dashboard close dismisses permission, settings and nested editor, standalone general settings still work")
    }

    static func checkKeys() {
        precondition(FinderKeys.handles(["AXOutline", "AXScrollArea", "AXWindow"], window: "FinderWindow"))
        precondition(FinderKeys.handles(["AXGroup", "AXScrollArea"], window: nil))
        for role in ["AXTextField", "AXSearchField", "AXTextArea", "AXSheet", "AXComboBox"] {
            precondition(!FinderKeys.handles([role, "AXOutline", "AXScrollArea"], window: "FinderWindow"))
        }
        precondition(!FinderKeys.handles(["AXScrollArea"], window: "InfoWindow"))
        precondition(FinderKeys.route(kVK_ANSI_X, flags: .maskCommand, files: true, cut: false) == .cut)
        precondition(FinderKeys.route(kVK_ANSI_C, flags: .maskCommand, files: true, cut: true) == .copy)
        precondition(FinderKeys.route(kVK_ANSI_V, flags: .maskCommand, files: true, cut: false) == .pass)
        precondition(FinderKeys.route(kVK_ANSI_V, flags: .maskCommand, files: true, cut: true) == .move)
        precondition(FinderKeys.route(kVK_ANSI_V, flags: .maskCommand, files: false, cut: true) == .pass)
        precondition(FinderKeys.route(kVK_ANSI_V, flags: [.maskCommand, .maskAlternate], files: true, cut: true) == .pass)
        precondition(FinderKeys.handles(["AXGroup", "AXWindow"], window: "FinderWindow"))
        var capture = FinderKeys.Capture(before: 41)
        precondition(!capture.observe(41, files: true))
        precondition(!capture.observe(42, files: false, empty: true))
        capture.pasteRequested = true
        precondition(capture.observe(43, files: true) && capture.pasteRequested)
        precondition(!capture.observe(44, files: true))
        var delayed = FinderKeys.Capture(before: 88)
        precondition(!delayed.observe(89, files: false))
        precondition(delayed.observe(89, files: true))
        let destination = URL(fileURLWithPath: "/Users/Test/Folder A", isDirectory: true)
        func matches(_ document: String?) -> Bool {
            FinderMove.matchesDestination(FinderMove.destination(identifier: "FinderWindow", document: document),
                                          folder: destination)
        }
        precondition(matches("file:///Users/Test/Folder%20A/"))
        precondition(!matches("file:///Users/Test/") && !matches("file:///Users/Test/Folder%20AB/"))
        precondition(!matches(nil) && !matches("file://remote/Users/Test/Folder%20A"))
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first!
        let focusedDesktop = FinderMove.destination(identifier: "Desktop", document: nil)
        precondition(FinderMove.matchesDestination(focusedDesktop, folder: desktop))
        precondition(!FinderMove.matchesDestination(focusedDesktop, folder: destination))
        precondition(FinderMove.destination(identifier: "InfoWindow", document: destination.absoluteString) == nil)
        precondition(FinderMove.Command.paste.matches(character: "v", modifiers: 0))
        precondition(!FinderMove.Command.paste.matches(character: "V", modifiers: 2))
        precondition(!FinderMove.Command.paste.matches(character: "C", modifiers: 0))
        print("PASS  native paste matches the exact Finder folder or desktop and excludes Move")
        precondition(FinderMove.Command.move.matches(character: "v", modifiers: 2))
        precondition(!FinderMove.Command.move.matches(character: "V", modifiers: 0))
        precondition(FinderMove.Command.copy.matches(character: "c", modifiers: 0))
        precondition(!FinderMove.Command.copy.matches(character: "C", modifiers: 2))
        precondition(FinderKeys.route(kVK_ANSI_Z, flags: .maskCommand, files: true, cut: false) == .pass)
        precondition(FinderKeys.route(kVK_ANSI_Z, flags: .maskCommand, files: true, cut: true, hasPaste: true) == .pass)
        precondition(FinderKeys.route(kVK_ANSI_Z, flags: .maskCommand, files: true, cut: false, hasPaste: true) == .undo)
        precondition(FinderKeys.route(kVK_ANSI_Z, flags: [.maskShift, .maskCommand], files: true, cut: false, hasPaste: true) == .pass)
        precondition(FinderKeys.route(kVK_ANSI_Z, flags: .maskCommand, files: false, cut: false, hasPaste: true) == .pass)
        print("PASS  Finder shortcuts, delayed copy, immediate paste, Move only, text fields and dialogs")
    }

    @MainActor static func checkPastedImages(_ board: NSPasteboard) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 7, pixelsHigh: 5, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for x in 0..<7 {
            for y in 0..<5 {
                let pixel = bitmap.bitmapData!.advanced(by: y * bitmap.bytesPerRow + x * 4)
                pixel[0] = 0
                pixel[1] = 0
                pixel[2] = x == 0 ? 0 : 255
                pixel[3] = x == 0 ? 0 : 255
            }
        }
        let png = bitmap.representation(using: .png, properties: [:])!
        let tiff = bitmap.representation(using: .tiff, properties: [:])!
        let jpeg = bitmap.representation(using: .jpeg, properties: [:])!
        let values: [(NSPasteboard.PasteboardType, Data)] = [(.png, png), (.tiff, tiff), (.init("public.jpeg"), jpeg)]
        var feedback: [FinderSound] = []
        func record(_ sound: FinderSound) { feedback.append(sound) }
        for (index, entry) in values.enumerated() {
            board.clearContents()
            board.setData(entry.1, forType: entry.0)
            board.setString("image caption", forType: .string)
            precondition(PasteContent.available(on: board) == .image)
            let count = board.changeCount
            guard let payload = PasteContent.read(from: board, count: count) else { fatalError("Missing image") }
            let url = try payload.write(in: dir, feedback: record)
            let bytes = try Data(contentsOf: url)
            precondition(bytes.starts(with: [137,80,78,71,13,10,26,10]))
            if index == 0 { precondition(bytes == png && url.lastPathComponent == "粘贴的图片.png") }
            else { precondition(url.lastPathComponent == "粘贴的图片 (\(index+1)).png") }
            let saved = NSBitmapImageRep(data: bytes)!
            precondition(saved.pixelsWide == 7 && saved.pixelsHigh == 5)
            if index < 2 {
                precondition(saved.colorAt(x: 0, y: 0)!.alphaComponent == 0)
                let pixel = saved.colorAt(x: 4, y: 2)!.usingColorSpace(.deviceRGB)!
                precondition(pixel.alphaComponent == 1 && pixel.blueComponent > 0.95)
            }
            board.clearContents()
            precondition(PasteContent.read(from: board, count: count) == nil)
        }
        board.setData(Data([0]), forType: .png)
        let bad = PasteContent.read(from: board, count: board.changeCount)!
        precondition((try? bad.write(in: dir, feedback: record)) == nil)
        precondition(feedback == [.paste, .paste, .paste])
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        precondition(files.count == 3)
        let text = try PasteContent.Payload.text("Winify").write(in: dir, feedback: record)
        precondition(FileManager.default.fileExists(atPath: text.path))
        precondition(feedback == [.paste, .paste, .paste, .paste])
        print("PASS  successful image and text pastes emit feedback, malformed images stay silent")
        board.clearContents()
        board.setData(png, forType: .png)
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        precondition(PasteContent.available(on: board) == nil)
        board.clearContents()
        board.setString(dir.appendingPathComponent("photo.jpeg").absoluteString, forType: .fileURL)
        board.setData(png, forType: .png)
        precondition(PasteContent.available(on: board) == .files)
        board.clearContents()
        board.setData(png, forType: .png)
        print("PASS  PNG, TIFF and JPEG paste, transparency, size, collisions, concealed and malformed images")
    }

    @MainActor static func checkMenuLayout() throws {
        let copy = FinderMove.copyEvents(marker: 71)
        precondition(copy.map(\.type) == [.keyDown, .keyUp])
        precondition(copy.allSatisfy { $0.flags == .maskCommand &&
            $0.getIntegerValueField(.eventSourceUserData) == 71 &&
            $0.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_C })
        let chord = FinderMove.events(marker: 70, restoring: .maskCommand)
        precondition(chord.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
        precondition(chord.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == 70 })
        precondition(chord[1].getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_V)
        precondition(chord.prefix(3).allSatisfy { $0.flags.contains([.maskAlternate, .maskCommand]) })
        precondition(chord[3].flags == .maskCommand)
        precondition(FullDiskAccess.settingsURL.query == "Privacy_AllFiles")
        print("PASS  permission control targets Full Disk Access")
        let notice = FinderNotice.panel
        notice.alphaValue = 0
        FinderNotice.show("无法粘贴", "请检查文件夹的读写权限。")
        precondition(notice.isVisible && !notice.isKeyWindow && NSApp.modalWindow == nil)
        FinderNotice.show("无法粘贴", "剪贴板中的文件已变更或不再可用。")
        precondition(notice === FinderNotice.panel && notice.isVisible && NSApp.modalWindow == nil)
        try capture(notice, "finder-notice", .aqua)
        notice.orderOut(nil)
        print("PASS  nonmodal Finder errors reuse a single host panel without taking focus")
        let target = NSObject()
        let settings = FinderSettings(types: NewFileType.defaults, clipboard: true, refresh: true)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = FileClipboard(board: board)
        let urls = [URL(fileURLWithPath: "/tmp/A"), URL(fileURLWithPath: "/tmp/B")]
        func background() -> NSMenu {
            WinifyFinder.menu(settings, background: true, target: target, board: board)!
        }
        func selection(folder: Bool) -> NSMenu {
            WinifyFinder.menu(settings, background: false, target: target, folder: folder, board: board)!
        }
        board.clearContents()
        precondition(background().items.map(\.title) == ["新建文件", "刷新"])
        precondition(WinifyFinder.menu(.init(clipboard: true), background: true, target: target, board: board) == nil)
        precondition(selection(folder: true).items.map(\.title) == ["剪切", "复制", "删除"])
        board.setData(Data([1]), forType: .init("org.example.unsupported"))
        precondition(background().item(withTitle: "粘贴") == nil)
        try checkPastedImages(board)
        precondition(background().item(withTitle: "粘贴")?.tag == board.changeCount)
        precondition(selection(folder: true).item(withTitle: "粘贴") != nil)
        precondition(selection(folder: false).item(withTitle: "粘贴") == nil)
        board.clearContents()
        let text = "文本 🐬\r\n第二行\n"
        board.setString(text, forType: .string)
        let menu = background()
        precondition(menu.items.map(\.title) == ["新建文件", "粘贴", "刷新"])
        let textCount = menu.items[1].tag
        guard case .text(let copied) = PasteContent.read(from: board, count: textCount) else { fatalError("Missing text") }
        precondition(copied == text)
        let sub = menu.items[0].submenu!
        precondition(sub.items.map(\.title) == settings.types.map(\.title))
        precondition(sub.items.map(\.tag) == [1, 2, 3, 4, 5])
        let items = selection(folder: false)
        precondition(items.items.map(\.title) == ["剪切", "复制", "删除"])
        let folder = selection(folder: true)
        precondition(folder.items.map(\.title) == ["剪切", "复制", "粘贴", "删除"])
        precondition(!items.items.contains(where: \.isAlternate) && !folder.items.contains(where: \.isAlternate))
        board.clearContents()
        board.setString("changed", forType: .string)
        precondition(PasteContent.read(from: board, count: textCount) == nil)
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        precondition(background().item(withTitle: "粘贴") == nil)
        try clipboard.write(urls, cutting: false)
        precondition(PasteContent.available(on: board) == .files)
        precondition(background().item(withTitle: "粘贴")?.tag == board.changeCount)
        precondition(PasteContent.read(from: board, count: board.changeCount) == nil)
        print("PASS  conditional paste, private text, file precedence and stale menu rejection")
        let sample = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0]).write(to: sample, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: sample) }
        for permanent in [false, true] {
            let dialog = try FileRemoval([sample], permanent: permanent).confirmation()
            let action = permanent ? "彻底删除" : "移至废纸篓"
            precondition(dialog.buttons.map(\.title) == ["取消", action])
            precondition(dialog.buttons[0].keyEquivalent == "\r" && dialog.buttons[1].hasDestructiveAction)
            precondition(dialog.buttons[1].keyEquivalent.isEmpty && dialog.messageText.contains(action))
            precondition(dialog.informativeText.contains(sample.lastPathComponent))
            precondition(dialog.informativeText.contains(permanent ? "无法撤销" : "取回"))
        }
        print("PASS  single Delete command and cancel-by-default confirmations for trash and permanent deletion")
        precondition(WinifyFinder.menu(.init(), background: true, target: target) == nil)
        precondition(WinifyFinder.menu(.init(refresh: true), background: false, target: target) == nil)
        try clipboard.write(urls, cutting: true)
        let cut = try clipboard.transfer(to: urls[0].deletingLastPathComponent())
        precondition(cut.moving && cut.sources.map(\.path) == urls.map(\.path))
        board.clearContents()
        board.writeObjects(urls as [NSURL])
        let external = try clipboard.transfer(to: urls[0].deletingLastPathComponent())
        precondition(!external.moving)
        try clipboard.write(urls, cutting: true)
        clipboard.cancelCut()
        let cancelled = try clipboard.transfer(to: urls[0].deletingLastPathComponent())
        precondition(!cancelled.moving)
        let session = CutSession()
        precondition(CutSession(name: NSPasteboard.Name.general.rawValue) == nil)
        clipboard.join(session.name)
        try clipboard.write(urls, cutting: true)
        precondition(session.matches(board.changeCount))
        session.cancel()
        let consumed = try clipboard.transfer(to: urls[0].deletingLastPathComponent())
        precondition(!consumed.moving)
        session.mark(board.changeCount)
        let mixed = try clipboard.transfer(to: urls[0].deletingLastPathComponent())
        precondition(mixed.moving)
        board.clearContents()
        board.writeObjects(urls as [NSURL])
        let replacement = try clipboard.transfer(to: urls[0].deletingLastPathComponent())
        precondition(!replacement.moving)
        precondition(!FolderAccess.fullDiskAccess)
        print("PASS  native menus, private clipboard cut cancellation, mixed shortcuts, no automatic grant")
    }

    static func checkTransfers() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let target = dir.appendingPathComponent("dest")
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: dir) }
        let a = dir.appendingPathComponent("A.txt")
        let b = dir.appendingPathComponent("B")
        try Data([1]).write(to: a)
        try files.createDirectory(at: b, withIntermediateDirectories: false)
        try Data([2]).write(to: b.appendingPathComponent("child"))
        var feedback: [FinderSound] = []
        func record(_ sound: FinderSound) { feedback.append(sound) }
        try FileTransfer(sources: [a,b], folder: target, moving: false).run(feedback: record)
        precondition(files.fileExists(atPath: a.path) && files.fileExists(atPath: target.appendingPathComponent("B/child").path))
        do {
            try FileTransfer(sources: [a,dir], folder: target, moving: true).run(feedback: record)
            fatalError("recursive paste allowed")
        } catch FileTransfer.Failure.recursive {}
        try FileTransfer(sources: [a], folder: dir, moving: true).run(feedback: record)
        precondition(files.fileExists(atPath: a.path))
        precondition(feedback == [.paste])
        try Data([3]).write(to: a)
        let batch = try FileTransfer(sources: [a,b], folder: target, moving: true).run(feedback: record)
        precondition(!files.fileExists(atPath: a.path) && !files.fileExists(atPath: b.path))
        precondition(feedback == [.paste, .paste])
        print("PASS  one sound per file paste batch, none for rejected or same-folder moves")
        let original = try Data(contentsOf: target.appendingPathComponent("A.txt"))
        let moved = try Data(contentsOf: target.appendingPathComponent("A (2).txt"))
        precondition(original == Data([1]) && moved == Data([3]))
        precondition(files.fileExists(atPath: target.appendingPathComponent("B (2)/child").path))
        precondition(batch.count == 2)
        try Data([9]).write(to: a)
        do {
            try PastedItem.restore(batch)
            fatalError("undo replaced an occupied name")
        } catch PastedItem.Failure.occupied {}
        let occupied = try Data(contentsOf: a)
        precondition(occupied == Data([9]) && !files.fileExists(atPath: b.path))
        try files.removeItem(at: a)
        try PastedItem.restore(batch)
        let restored = try Data(contentsOf: a)
        precondition(restored == Data([3]) && files.fileExists(atPath: b.appendingPathComponent("child").path))
        let replaced = try FileTransfer(sources: [a], folder: target, moving: true).run(feedback: record)
        let destination = replaced[0].target
        try files.moveItem(at: destination, to: target.appendingPathComponent("saved"))
        try Data([4]).write(to: destination)
        do {
            try PastedItem.restore(replaced)
            fatalError("undo moved a replacement")
        } catch PastedItem.Failure.changed {}
        precondition(!files.fileExists(atPath: a.path) && files.fileExists(atPath: destination.path))
        print("PASS  multi-file copy, move, undo, conflicts, changed identities and no overwrites")
    }

    static func checkCopyUndo() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: dir) }
        let bin = dir.appendingPathComponent("undo-bin", isDirectory: true)
        let folder = dir.appendingPathComponent("docs.v1", isDirectory: true)
        let file = dir.appendingPathComponent("A.B.txt")
        try files.createDirectory(at: bin, withIntermediateDirectories: false)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([7]).write(to: file)
        let zh = FinderCopyName(first: "_副本", numbered: "_副本^=0")
        precondition(zh.name("A.B.txt", isFolder: false, index: 1) == "A.B_副本.txt")
        precondition(zh.name("docs.v1", isFolder: true, index: 2) == "docs.v1_副本2")
        let copy = FileTransfer(sources: [file, folder], folder: dir, moving: false)
        let first = try copy.run { _ in }
        let second = try copy.run { _ in }
        for (index, items) in [first, second].enumerated() {
            precondition(items.count == 2)
            precondition(items[0].target.lastPathComponent == FinderCopyName.current.name("A.B.txt", isFolder: false, index: index + 1))
            precondition(items[1].target.lastPathComponent == FinderCopyName.current.name("docs.v1", isFolder: true, index: index + 1))
        }
        var trashed: [URL] = []
        func trash(_ item: URL) throws {
            try files.moveItem(at: item, to: bin.appendingPathComponent(item.lastPathComponent))
            trashed.append(item)
        }
        try PastedItem.restore(second, trash: trash)
        precondition(trashed == second.reversed().map(\.target))
        precondition(first.allSatisfy { files.fileExists(atPath: $0.target.path) })
        precondition(files.fileExists(atPath: file.path) && files.fileExists(atPath: folder.path))
        print("PASS  local duplicate names \(first[0].target.lastPathComponent), \(second[0].target.lastPathComponent); undo only the copied batch")
        do {
            try PastedItem.restore(first) { _ in throw CocoaError(.fileWriteNoPermission) }
            fatalError("trash failure must not permanently delete a copy")
        } catch CocoaError.fileWriteNoPermission {}
        precondition(first.allSatisfy { files.fileExists(atPath: $0.target.path) })
        try Data([1,2,3]).write(to: first[0].target)
        do {
            try PastedItem.restore(first) { _ in fatalError("edited copy must cancel the entire undo") }
            fatalError("expected copy edit rejection")
        } catch PastedItem.Failure.changed {}
        let elsewhere = try FileTransfer(sources: [file], folder: folder, moving: false).run { _ in }
        let replacement = elsewhere[0].target
        try files.moveItem(at: replacement, to: folder.appendingPathComponent("saved"))
        try Data([7]).write(to: replacement)
        do {
            try PastedItem.restore(elsewhere) { _ in fatalError("replacement trashed") }
            fatalError("expected replacement rejection")
        } catch PastedItem.Failure.changed {}
        print("PASS  copy undo preserves originals, edited and replaced copies, and fails safely without Trash")
    }

    static func checkRemovals() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: dir) }
        let a = dir.appendingPathComponent("A.txt")
        let b = dir.appendingPathComponent("B")
        let link = dir.appendingPathComponent("link")
        try Data([1]).write(to: a)
        try files.createDirectory(at: b, withIntermediateDirectories: false)
        let child = b.appendingPathComponent("child")
        try Data([2]).write(to: child)
        try files.createSymbolicLink(at: link, withDestinationURL: b)
        for invalid in [[], [FullDiskAccess.root], [a, a], [b, child]] {
            precondition((try? FileRemoval(invalid, permanent: true)) == nil)
        }
        precondition(FinderSound.moveToTrash.url.path.hasSuffix("/dock/drag to trash.aif"))
        var sounds: [FinderSound] = []
        func record(_ sound: FinderSound) { sounds.append(sound) }
        let cancel = try FileRemoval([a, b], permanent: true)
        try cancel.run(confirmed: false, feedback: record)
        precondition(files.fileExists(atPath: a.path) && files.fileExists(atPath: child.path))
        let normal = try FileRemoval([a], permanent: false)
        try normal.run(confirmed: false, feedback: record) { _ in fatalError("cancelled trash request was executed") }
        precondition(files.fileExists(atPath: a.path))
        do {
            try normal.run(confirmed: true, feedback: record) { _ in throw CocoaError(.fileWriteNoPermission) }
            fatalError("expected trash failure")
        } catch CocoaError.fileWriteNoPermission {}
        let batch = try FileRemoval([a, b], permanent: false)
        do {
            try batch.run(confirmed: true, feedback: record) { item in
                if item == b { throw CocoaError(.fileWriteNoPermission) }
            }
            fatalError("expected second trash request to fail")
        } catch CocoaError.fileWriteNoPermission {}
        precondition(sounds.isEmpty)
        try batch.run(confirmed: true, feedback: record) { _ in }
        precondition(sounds == [.moveToTrash])
        sounds.removeAll()
        let bin = dir.appendingPathComponent("test-bin")
        try normal.run(confirmed: true, feedback: record) { try files.moveItem(at: $0, to: bin) }
        precondition(files.fileExists(atPath: bin.path))
        try Data([3]).write(to: a)
        do {
            try normal.run(confirmed: true, feedback: record) { _ in fatalError("replacement moved to trash") }
            fatalError("expected replaced file to be rejected")
        } catch FileRemoval.Failure.changed {}
        do {
            try cancel.run(confirmed: true, feedback: record)
            fatalError("replaced file deleted")
        } catch FileRemoval.Failure.changed {}
        precondition(files.fileExists(atPath: a.path) && files.fileExists(atPath: child.path))
        precondition(sounds == [.moveToTrash])
        try FileRemoval([link], permanent: true).run(confirmed: true, feedback: record)
        precondition(!files.fileExists(atPath: link.path) && files.fileExists(atPath: child.path))
        try FileRemoval([a, b], permanent: true).run(confirmed: true, feedback: record)
        precondition(!files.fileExists(atPath: a.path) && !files.fileExists(atPath: b.path))
        precondition(sounds == [.moveToTrash, .emptyTrash, .emptyTrash])
        print("PASS  one Finder sound per completed deletion batch, silence on cancellation and failure")
        print("PASS  trash failure, cancel, bulk deletion, replacements, symlinks, invalid paths")
    }

    static func checkNewFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let text = "中文 🐬\r\nsecond line\n"
        let pasted = try NewFileType.saveText(text, in: dir)
        let another = try NewFileType.saveText("粘贴", in: dir)
        precondition(pasted.lastPathComponent == "粘贴的文本.txt" && another.lastPathComponent == "粘贴的文本 (2).txt")
        let bytes = try Data(contentsOf: pasted)
        precondition(bytes == Data(text.utf8))
        precondition((try? NewFileType.saveText("", in: dir)) == nil)
        print("PASS  pasted TXT preserves UTF-8 and line endings without overwriting")
        for type in NewFileType.defaults + [NewFileType.custom("csv")!] {
            let first = try type.create(in: dir)
            precondition(first.lastPathComponent == "新建" + type.title + "." + type.suffix)
            let original = Data("preserve".utf8)
            try original.write(to: first)
            let next = try type.create(in: dir)
            let bytes = try Data(contentsOf: next)
            let previous = try Data(contentsOf: first)
            precondition(previous == original && (type.usesTemplate ? bytes.starts(with: [80, 75, 3, 4]) : bytes.isEmpty))
            precondition(next.deletingPathExtension().lastPathComponent.hasSuffix(" (2)"))
            precondition(next.pathExtension == type.suffix)
        }
        print("PASS  empty TXT, Markdown, CSV and Office templates, no overwriting and automatic numbering")
    }

    @MainActor static func checkCredits(_ general: NSWindow) throws {
        let projects = Credit.projects
        precondition(Set(projects.map(\.id)).count == 13)
        precondition(projects.filter { $0.license == .unspecified }.map(\.title) == ["Macsimize", "FinderRefresh"])
        for project in projects where project.license != .unspecified {
            let text = project.text() ?? ""
            precondition(text.count > 1000 && text.lowercased().contains("license"), project.title)
            precondition(project.sourceURL.path.contains("/blob/" + project.revision + "/"))
        }
        print("PASS  credits list 13 projects and 11 local license texts")
        click(general, at: CGPoint(x: general.frame.width - 83, y: general.frame.height - 73), keepOpen: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        guard let sheet = general.attachedSheet else { fatalError("Missing credits sheet") }
        defer { general.orderOut(nil) }
        try capture(sheet, "credits", .aqua)
        click(sheet, at: CGPoint(x: 420, y: 280), keepOpen: true)
        try capture(sheet, "credits-detail", .darkAqua)
        click(sheet, at: CGPoint(x: 36, y: 464), keepOpen: true)
        click(sheet, at: CGPoint(x: 444, y: 464), keepOpen: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))
        precondition(general.attachedSheet == nil && general.isVisible)
        print("PASS  acknowledgements open and dismiss within General settings")
    }

    @MainActor static func checkQuitConfirmation(_ menu: NSMenu, _ general: NSWindow) {
        let probe = QuitProbe()
        let previous = NSApp.delegate
        NSApp.delegate = probe
        defer { NSApp.delegate = previous }

        var prompts = 0
        func answer(_ choice: NSApplication.ModalResponse) {
            RunLoop.main.perform(inModes: [.modalPanel]) {
                guard let alert = NSApp.modalWindow else { fatalError("Missing quit alert") }
                alert.alphaValue = 0
                prompts += 1
                NSApp.stopModal(withCode: choice)
            }
        }
        answer(.alertSecondButtonReturn)
        click(general, at: CGPoint(x: general.frame.width - 32, y: general.frame.height - 73))
        precondition(prompts == 1 && probe.requests == 0)
        answer(.alertFirstButtonReturn)
        menu.performActionForItem(at: menu.numberOfItems - 1)
        precondition(prompts == 2 && probe.requests == 1)
        print("PASS  cancelling the power button keeps Winify running, confirming the menu requests quit")
    }

    @MainActor static func checkAppSelection(_ window: NSWindow, _ model: AutoQuit,
                                            _ apps: [AppRule]) throws {
        precondition(!model.rules.enabled)
        model.rules.excluded = apps
        window.setContentSize(WinifyPanel.module(.autoQuit).size)
        let remove = CGPoint(x: 87, y: 47)
        let firstRow = CGPoint(x: 340, y: window.contentView!.bounds.height - 279)
        let secondRow = CGPoint(x: firstRow.x, y: firstRow.y - 32)
        let original = model.rules
        click(window, at: remove)
        precondition(model.rules == original)
        click(window, at: secondRow)
        precondition(model.rules == original)
        try capture(window, "settings-selected", .aqua)
        try capture(window, "settings-selected-dark", .darkAqua)
        model.rules.mode = .exclude
        click(window, at: remove)
        precondition(model.rules.excluded == apps)
        click(window, at: firstRow)
        click(window, at: remove)
        precondition(model.rules.excluded == [apps[1]] && model.rules.included == apps)
        click(window, at: remove)
        precondition(model.rules.excluded == [apps[1]])
        model.rules.mode = .include
        click(window, at: secondRow)
        click(window, at: remove)
        precondition(model.rules.included == [apps[0]] && model.rules.excluded == [apps[1]])
        click(window, at: firstRow)
        click(window, at: remove)
        precondition(model.rules.included.isEmpty)
        try capture(window, "settings-empty", .aqua)
        print("PASS  full-row selection, scoped removal, reset on mode switch and empty list")

        let names = ["Calculator", "Calendar", "Chess", "Contacts", "Dictionary", "FaceTime",
                     "Mail", "Maps", "Messages", "Music", "Notes", "Preview", "TextEdit"]
        model.rules.add(names.compactMap { AppRule(url: URL(fileURLWithPath: "/System/Applications/\($0).app")) })
        let sorted = model.rules.current
        let lastVisibleIndex = 9
        precondition(sorted.count > lastVisibleIndex)
        click(window, at: CGPoint(x: firstRow.x, y: firstRow.y - CGFloat(lastVisibleIndex) * 32))
        try capture(window, model.trusted ? "settings-long-granted" : "settings-long", .aqua)
        click(window, at: remove)
        precondition(model.rules.current == sorted.filter { $0.id != sorted[lastVisibleIndex].id })
        model.rules.current = []
        print("PASS  selected and removed row \(lastVisibleIndex + 1) without scrolling at default size")
    }

    @MainActor static func checkIcons() throws {
        let icon = Brand.menuIcon
        precondition(icon.isTemplate && icon.size == NSSize(width: 19, height: 18))
        precondition(Brand.appIcon.representations.contains { $0.pixelsWide == 1024 && $0.pixelsHigh == 1024 })
        let samples = HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { dark in
                Image(nsImage: icon).renderingMode(.template)
                    .foregroundStyle(dark ? Color.white : .black)
                    .frame(width: 63, height: 32)
                    .background(dark ? Color(white: 0.13) : Color(white: 0.94))
            }
        }
        for scale in [1, 2] {
            let renderer = ImageRenderer(content: samples)
            renderer.scale = CGFloat(scale)
            guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
            let bitmap = NSBitmapImageRep(cgImage: image)
            let png = bitmap.representation(using: .png, properties: [:])!
            try png.write(to: URL(fileURLWithPath: ".build/menu-\(scale)x.png"))
            for dark in [false, true] {
                func ink(_ x: Int, _ y: Int) -> Bool {
                    let px = ((dark ? 85 : 22) + x) * scale
                    let color = bitmap.colorAt(x: px, y: (7 + y) * scale)!
                    let value = color.usingColorSpace(.deviceRGB)!.redComponent
                    return dark ? value > 0.6 : value < 0.4
                }
                for x in [7, 11] {
                    precondition(ink(x, 4) && ink(x, 8) && !ink(x, 6))
                }
                precondition(!ink(9, 4) && !ink(9, 8) && ink(9, 15))
            }
        }
        print("PASS  app icon, menu template, four separate panes at 1x and 2x in both appearances")
    }

    // Local AppKit events only. The host needs an ordered window for hit testing.
    @MainActor static func click(_ window: NSWindow, at point: CGPoint, keepOpen: Bool = false) {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        defer { if !keepOpen { window.orderOut(nil) } }
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        let up = event(.leftMouseUp)
        NSApp.postEvent(up, atStart: true)
        NSApp.sendEvent(event(.leftMouseDown))
        if let end = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) {
            NSApp.sendEvent(end)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    @MainActor static func capture(_ window: NSWindow, _ name: String, _ appearance: NSAppearance.Name) throws {
        window.appearance = NSAppearance(named: appearance)
        let view = window.contentView!.superview!
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.18))
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        let png = image.representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
    }
}
