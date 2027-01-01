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
        precondition(ModuleID.allCases == [.autoQuit, .newFile, .clipboard, .refresh, .maximize, .mouse, .dock, .keyboard, .switcher, .inputSource])
        checkMaximize(modules, defaults: store)
        checkMouse(modules, defaults: store)
        checkDock(modules, defaults: store)
        checkKeyboard(modules, defaults: store)
        checkSwitcher(modules, defaults: store)
        checkInputSources(modules, defaults: store)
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
        precondition(FolderRequest(purpose: .create, folders: []).awaitingGrant)
        for kind in [FolderRequest.Purpose.finderPaste, .renameCreatedFile, .finderCopy, .finderCut, .finderRename, .trash, .deleteImmediately, .reportError] {
            let request = FolderRequest(purpose: kind, folders: [FileManager.default.temporaryDirectory])
            precondition(!request.awaitingGrant)
            precondition((try? request.reply(allowedRoot: FullDiskAccess.root)) == nil)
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
        try checkDirectPaste()
        try checkRename()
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
        registry.switcher.inputEnabled = true
        try capture(windows.window(for: .module(.inputSource)), "input-source", .aqua)
        try capture(windows.window(for: .permissions(.inputSource)), "input-source-access", .darkAqua)
        registry.switcher.inputEnabled = false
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
        precondition(choices == [.inputSource])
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
        precondition(FinderKeys.pasteCommand(count: 41, cutCount: nil) == .paste)
        precondition(FinderKeys.pasteCommand(count: 41, cutCount: 41) == .move)
        precondition(FinderKeys.pasteCommand(count: 42, cutCount: 41) == .paste)
        precondition(!FinderMove.needsShortcut(after: .success))
        precondition(!FinderMove.needsShortcut(after: .cannotComplete))
        precondition(FinderMove.needsShortcut(after: nil))
        precondition(FinderMove.needsShortcut(after: .actionUnsupported))
        print("PASS  cut marker tracks the current copy only, no duplicate command on Finder timeout")
        var capture = FinderKeys.Capture(before: 41)
        precondition(!capture.observe(41, files: true))
        precondition(!capture.observe(42, files: false, empty: true))
        let element = AXUIElementCreateApplication(getpid())
        let desktopView = FinderMove.FileView(element: element, desktop: true)
        let folderView = FinderMove.FileView(element: element, desktop: false)
        capture.deferredPaste = desktopView
        precondition(capture.observe(43, files: true))
        precondition(capture.deferredPaste?.matches(desktopView) == true)
        precondition(capture.deferredPaste?.matches(folderView) == false)
        precondition(!folderView.matches(desktopView))
        print("PASS  quick keyboard paste retains desktop focus while waiting for Finder Copy")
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
        for cut in [false, true] {
            for flags: CGEventFlags in [.maskCommand, [.maskShift, .maskCommand], .maskControl] {
                precondition(FinderKeys.route(kVK_ANSI_Z, flags: flags, files: true, cut: cut) == .pass)
            }
        }
        let child = destination.appendingPathComponent("Child", isDirectory: true)
        precondition(FinderMove.matchesContext(destination, folder: child, selected: true))
        precondition(FinderMove.matchesContext(child, folder: child, selected: true))
        precondition(!FinderMove.matchesContext(destination, folder: child, selected: false))
        precondition(!FinderMove.matchesContext(desktop, folder: child, selected: true))
        let selected = FolderRequest(purpose: .finderPaste, folders: [child], selection: [child], menuUptime: 1)
        precondition(FinderKeys.Target(selected)?.selected == true)
        precondition(FinderKeys.Target(.init(purpose: .finderPaste, folders: [child], menuUptime: 1))?.selected == false)
        precondition(FinderKeys.Target(.init(purpose: .finderPaste, folders: [child], selection: [desktop], menuUptime: 1)) == nil)
        precondition(FinderKeys.Target(.init(purpose: .finderPaste, folders: [child])) == nil)
        func accepts(_ doc: Any?, id: String? = "FinderWindow", fresh: Bool = true) -> Bool {
            FinderMove.acceptsContext(identifier: id, document: doc, folder: destination,
                                      selected: false, uninterrupted: fresh)
        }
        precondition(accepts(nil) && accepts("") && accepts(destination as NSURL) && accepts(destination.path))
        precondition(accepts("file://localhost/Users/Test/Folder%20A/"))
        precondition(!accepts(nil, fresh: false) && !accepts(destination, fresh: false))
        precondition(!accepts(child) && !accepts(desktop.absoluteString))
        func desktopPaste(_ id: String?, _ document: String?, fresh: Bool = true, clicked: Bool = false) -> Bool {
            FinderMove.acceptsContext(identifier: id, document: document, folder: desktop,
                                      selected: false, uninterrupted: fresh, clickedWindow: clicked)
        }
        precondition(desktopPaste("FinderWindow", nil, clicked: true))
        precondition(desktopPaste("FinderWindow", "", clicked: true))
        precondition(desktopPaste(nil, nil, clicked: true))
        precondition(!desktopPaste("InfoWindow", nil, clicked: true))
        precondition(!desktopPaste("FinderWindow", destination.absoluteString, clicked: true))
        precondition(!desktopPaste("FinderWindow", nil, fresh: false, clicked: true))
        let otherWindow = AXUIElementCreateSystemWide()
        let now = ProcessInfo.processInfo.systemUptime
        precondition(!folderView.accepts(desktop, selected: false, since: now, menuWindow: otherWindow))
        precondition(!desktopView.accepts(desktop, selected: false, since: now, menuWindow: element))
        print("PASS  Desktop folder window accepts missing AXDocument only for a verified uninterrupted menu hit")
        precondition(!desktopPaste("FinderWindow", nil))
        precondition(!desktopPaste("FinderWindow", ""))
        precondition(!desktopPaste("FinderWindow", "/"))
        precondition(!desktopPaste("FinderWindow", nil, fresh: false))
        precondition(!desktopPaste("FinderWindow", destination.absoluteString))
        precondition(desktopPaste("Desktop", nil))
        precondition(FinderMove.desktopRole("AXScrollArea", identifier: nil, topLevel: true))
        precondition(FinderMove.desktopRole("AXScrollArea", identifier: "Desktop", topLevel: false))
        precondition(!FinderMove.desktopRole("AXScrollArea", identifier: nil, topLevel: false))
        precondition(!FinderMove.desktopRole("AXWindow", identifier: "FinderWindow", topLevel: true))
        precondition(!FinderMove.desktopRole("AXTextField", identifier: "Desktop", topLevel: true))
        precondition(!FinderKeys.handles(["AXTextField", "AXScrollArea"], window: "Desktop"))
        print("PASS  Finder desktop recognized by AXWindows membership without a Desktop identifier")
        precondition(desktopPaste("FinderWindow", desktop.absoluteString))
        precondition(!desktopPaste("Desktop", nil, fresh: false))
        print("PASS  desktop paste and move reject unknown folders and accept desktop without AXDocument")
        precondition(!accepts(nil, id: "InfoWindow") && !accepts(nil, id: nil))
        precondition(!accepts("file://remote/Users/Test/Folder%20A/") && !accepts("invalid"))
        print("PASS  same-directory menu paste with missing AXDocument, stale requests and conflicting paths")
        print("PASS  Finder shortcuts, delayed copy, selected folder context and native undo/redo")
    }

    @MainActor static func checkMenuLayout() throws {
        let copy = FinderMove.shortcut(.copy, marker: 71, restoring: [])
        precondition(copy.map(\.type) == [.keyDown, .keyUp])
        precondition(copy.allSatisfy { $0.flags == .maskCommand &&
            $0.getIntegerValueField(.eventSourceUserData) == 71 &&
            $0.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_C })
        let paste = FinderMove.shortcut(.paste, marker: 72, restoring: [])
        precondition(paste.map(\.type) == [.keyDown, .keyUp])
        precondition(paste.allSatisfy { $0.flags == .maskCommand &&
            $0.getIntegerValueField(.eventSourceUserData) == 72 &&
            $0.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_V })
        let chord = FinderMove.shortcut(.move, marker: 70, restoring: .maskCommand)
        precondition(chord.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
        precondition(chord.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == 70 })
        precondition(chord[1].getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_V)
        precondition(chord.prefix(3).allSatisfy { $0.flags.contains([.maskAlternate, .maskCommand]) })
        precondition(chord[3].flags == .maskCommand)
        precondition(FinderMove.Command.copy.usesEditMenu && FinderMove.Command.paste.usesEditMenu)
        precondition(!FinderMove.Command.move.usesEditMenu)
        let menuMove = FinderMove.shortcut(.move, marker: 73, restoring: [])
        precondition(menuMove.map(\.type) == [.flagsChanged, .flagsChanged, .keyDown, .keyUp,
                                              .flagsChanged, .flagsChanged])
        precondition(menuMove.map { Int($0.getIntegerValueField(.keyboardEventKeycode)) } ==
            [kVK_Command, kVK_Option, kVK_ANSI_V, kVK_ANSI_V, kVK_Option, kVK_Command])
        let both: CGEventFlags = [.maskCommand, .maskAlternate]
        precondition(menuMove.map(\.flags) == [.maskCommand, both, both, both, .maskCommand, []])
        precondition(menuMove.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == 73 })
        let held = FinderMove.shortcut(.move, marker: 74, restoring: both)
        precondition(held.map(\.type) == [.keyDown, .keyUp] && held.allSatisfy { $0.flags == both })
        print("PASS  Finder move emits one balanced Option-Command-V from a menu and preserves held keys")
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
        let urls = [URL(fileURLWithPath: "/tmp/A"), URL(fileURLWithPath: "/tmp/临时 #B %.pdf")]
        func background() -> NSMenu {
            WinifyFinder.menu(settings, background: true, target: target, board: board)!
        }
        func selection(folder: Bool) -> NSMenu {
            WinifyFinder.menu(settings, background: false, target: target, folder: folder, board: board)!
        }
        board.clearContents()
        precondition(background().items.map(\.title) == ["新建文件", "刷新"])
        precondition(WinifyFinder.menu(.init(clipboard: true), background: true, target: target, board: board) == nil)
        precondition(selection(folder: true).items.map(\.title) == ["剪切", "复制", "重命名", "删除"])
        board.setData(Data([1]), forType: .init("org.example.unsupported"))
        precondition(background().item(withTitle: "粘贴") == nil)
        board.setString("hello", forType: .string)
        precondition(background().item(withTitle: "粘贴") == nil)
        precondition(selection(folder: true).item(withTitle: "粘贴") == nil)
        board.clearContents()
        board.setData(Data([1]), forType: .png)
        precondition(background().item(withTitle: "粘贴") == nil)
        precondition(selection(folder: true).item(withTitle: "粘贴") == nil)
        board.clearContents()
        let old = URL(fileURLWithPath: "/tmp/unrelated.txt")
        precondition(board.writeObjects([old as NSURL]))
        let original = board.changeCount
        let backgroundRequest = FolderRequest(purpose: .finderCopy, folders: [], selection: [urls[1]])
        var backgroundCopy = FinderKeys.Capture.menu(backgroundRequest, before: original)!
        let copied = backgroundCopy.writeMenuSelection(to: board)
        precondition(copied == board.changeCount && copied != original)
        precondition(board.string(forType: .string) == "临时 #B %.pdf")
        precondition(FinderKeys.matchesSelection([urls[1]], on: board))
        precondition(!FinderKeys.matchesSelection([old], on: board))
        precondition(backgroundCopy.writeMenuSelection(to: board) == nil && board.changeCount == copied)
        precondition(FinderKeys.Capture.menu(.init(purpose: .finderCut, folders: [], selection: []),
                                             before: board.changeCount) == nil)
        precondition(FinderKeys.Capture.menu(.init(purpose: .finderCopy, folders: [],
                                      selection: [old, URL(string: "https://example.org/")!]),
                                      before: board.changeCount) == nil)
        print("PASS  contextual copy uses the exact background file and rejects stale or invalid requests")
        let before = board.changeCount
        let cutRequest = FolderRequest(purpose: .finderCut, folders: [], pasteboardCount: before, selection: urls)
        var cut = FinderKeys.Capture.menu(cutRequest, before: before)!
        let keyboardCut = FinderKeys.Capture(before: before)
        var wrong = FinderKeys.Capture(before: before, selection: [urls[0]])
        let menuCopy = FinderKeys.Capture.menu(.init(purpose: .finderCopy, folders: [], selection: urls), before: before)!
        precondition(cut.confirmedCount(on: board) == nil)
        guard let count = cut.writeMenuSelection(to: board) else { fatalError("Missing menu cut") }
        precondition(count == board.changeCount && FinderKeys.matchesSelection(urls, on: board))
        precondition(board.pasteboardItems?.compactMap { $0.string(forType: .string) } == urls.map(\.lastPathComponent))
        precondition(FinderKeys.pasteCommand(count: count, cutCount: copied) == .paste)
        for capture in [cut, keyboardCut, menuCopy] {
            var current = capture
            let confirmed = current.confirmedCount(on: board)
            precondition(confirmed == count)
            let command = FinderKeys.pasteCommand(count: count, cutCount: current.cutting ? confirmed : nil)
            precondition(command == (capture.cutting ? .move : .paste))
            if command == .move {
                precondition(!command.usesEditMenu)
                let events = FinderMove.shortcut(command, marker: 75, restoring: [])
                let downs = events.filter { $0.type == .keyDown }
                precondition(downs.count == 1 && downs[0].flags == [.maskCommand, .maskAlternate])
                precondition(downs[0].getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_V)
            }
        }
        precondition(cut.cutting && keyboardCut.cutting && !menuCopy.cutting)
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first!
        let desktopTarget = FinderKeys.Target(.init(purpose: .finderPaste, folders: [desktop],
                                                    pasteboardCount: count, menuUptime: 1))!
        precondition(desktopTarget.isDesktopBackground)
        precondition(FinderMove.blankDesktopPath(["AXGroup", "AXScrollArea", "AXApplication"]))
        precondition(FinderMove.blankDesktopPath(["AXScrollArea", "AXApplication"]))
        for path in [["AXImage", "AXGroup", "AXScrollArea"], ["AXGroup", "AXScrollArea", "AXWindow"],
                     ["AXButton", "AXScrollArea", "AXApplication"], ["AXGroup", "AXApplication"], []] {
            precondition(!FinderMove.blankDesktopPath(path))
        }
        let anchor = CGPoint(x: -400, y: 320)
        let request = FolderRequest(purpose: .finderPaste, folders: [desktop], pasteboardCount: count,
                                    menuUptime: 1, menuPoint: anchor)
        let decoded = try PropertyListDecoder().decode(FolderRequest.self, from: PropertyListEncoder().encode(request))
        precondition(FinderKeys.Target(decoded)?.menuPoint == anchor)
        var folderIcon = decoded
        folderIcon.selection = [desktop]
        precondition(FinderKeys.Target(folderIcon)?.menuPoint == nil)
        print("PASS  Finder context anchor survives IPC and excludes selected folder icons")
        var desktopCut = cut
        precondition(desktopCut.confirmedCount(on: board) == count)
        precondition(FinderKeys.route(kVK_ANSI_V, flags: .maskCommand, files: true, cut: true) == .move)
        precondition(FinderKeys.pasteCommand(count: count, cutCount: desktopCut.candidate) == .move)
        precondition(!FinderKeys.Target(.init(purpose: .finderPaste, folders: [desktop],
                                             selection: [desktop], menuUptime: 1))!.isDesktopBackground)
        print("PASS  menu cut to desktop via keyboard and background menu, excluding selected folder icons")
        precondition(wrong.confirmedCount(on: board) == nil)
        print("PASS  menu cut and keyboard cut select native Move, menu copy selects Paste")
        let menu = background()
        precondition(menu.items.map(\.title) == ["新建文件", "粘贴", "刷新"])
        precondition(menu.items[1].tag == count)
        let sub = menu.items[0].submenu!
        precondition(sub.items.map(\.title) == settings.types.map(\.title))
        precondition(sub.items.map(\.tag) == [1, 2, 3, 4, 5])
        let items = selection(folder: false)
        precondition(items.items.map(\.title) == ["剪切", "复制", "重命名", "删除"])
        let folder = selection(folder: true)
        precondition(folder.items.map(\.title) == ["剪切", "复制", "粘贴", "重命名", "删除"])
        precondition(items.items[2].action == NSSelectorFromString("renameFiles:"))
        for menu in [items, folder] {
            let remove = menu.items.last!
            precondition(remove.action == NSSelectorFromString("removeFiles:") && remove.tag > 0)
            precondition(TimeInterval(remove.tag) / 1000 <= ProcessInfo.processInfo.systemUptime)
        }
        precondition(folder.items[3].action == items.items[2].action && items.items[2].image != nil)
        precondition(folder.items[2].tag == count && folder.items[2].action != menu.items[1].action)
        precondition(!items.items.contains(where: \.isAlternate) && !folder.items.contains(where: \.isAlternate))
        precondition(FinderKeys.matchesSelection(urls.reversed(), on: board))
        precondition(!FinderKeys.matchesSelection([urls[0]], on: board))
        precondition(FinderClipboard.canPaste(board, count: count))
        board.clearContents()
        precondition(board.writeObjects([urls[0] as NSURL]))
        precondition(!FinderClipboard.canPaste(board, count: count))
        precondition(wrong.confirmedCount(on: board) == nil)
        print("PASS  file paste only, selected folders, stale menu and replaced selection rejected")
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
        precondition(!FolderAccess.fullDiskAccess)
    }

    static func checkRename() throws {
        let a = URL(fileURLWithPath: "/tmp/A #中文.txt", isDirectory: false)
        let b = URL(fileURLWithPath: "/tmp/B", isDirectory: true)
        func job(_ urls: [URL], time: TimeInterval? = 1) -> FinderRename? {
            FinderRename(.init(purpose: .finderRename, folders: [], selection: urls, menuUptime: time), pid: getpid())
        }
        precondition(job([]) == nil && job([a, a]) == nil && job([a], time: nil) == nil)
        precondition(job([URL(fileURLWithPath: "/")]) == nil && job([URL(string: "https://example.org/")!]) == nil)
        let one = job([a])!, both = job([b, a])!
        var created = FolderRequest(purpose: .renameCreatedFile, folders: [a.deletingLastPathComponent()],
                                    selection: [a], menuUptime: 1)
        precondition(created.usesNewFileModule && !created.awaitingGrant && created.sessionName == nil)
        precondition(!FolderRequest(purpose: .finderRename, folders: []).usesNewFileModule)
        precondition(FinderRename(created, pid: getpid())?.urls == [a])
        created.selection = [a, b]
        precondition(FinderRename(created, pid: getpid()) == nil)
        for folders in [[b], []] {
            let invalid = FolderRequest(purpose: .renameCreatedFile, folders: folders, selection: [a], menuUptime: 1)
            precondition(FinderRename(invalid, pid: getpid()) == nil)
        }
        precondition(!FinderMove.uninterrupted(since: ProcessInfo.processInfo.systemUptime - 3))
        let query = try both.selectionRequest()
        precondition(query.eventID == kAEGetData && query.paramDescriptor(forKeyword: keyAERequestedType)?.typeCodeValue == typeFileURL)
        let select = try both.selectRequest()
        precondition(select.eventID == kAESelect)
        let items = select.paramDescriptor(forKeyword: keyDirectObject)!
        precondition(both.matches(items) && job([a, b])!.matches(items) && !one.matches(items))
        let wrong = try job([b])!.selectRequest().paramDescriptor(forKeyword: keyDirectObject)!
        precondition(!one.matches(wrong) && !both.matches(wrong))
        // Inspect the event without creating a file or interacting with the user's desktop.
        let desktop = FinderMove.destination(identifier: "Desktop", document: nil)!
        let name = "新建文本文档 (2).txt"
        func newFileJob(in folder: URL) -> FinderRename {
            let request = FolderRequest(purpose: .renameCreatedFile, folders: [folder],
                                        selection: [folder.appendingPathComponent(name, isDirectory: false)], menuUptime: 1)
            return FinderRename(request, pid: getpid())!
        }
        let desktopJob = newFileJob(in: desktop)
        let set = try desktopJob.selectRequest()
        precondition(set.eventClass == kAECoreSuite && set.eventID == kAESetData)
        let target = set.paramDescriptor(forKeyword: keyDirectObject)!
        precondition(target.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == pSelection)
        let item = set.paramDescriptor(forKeyword: keyAEData)!
        precondition(item.forKeyword(AEKeyword(keyAEDesiredClass))?.typeCodeValue == cObject)
        precondition(item.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == OSType(formName))
        precondition(item.forKeyword(AEKeyword(keyAEKeyData))?.stringValue == name)
        let container = item.forKeyword(AEKeyword(keyAEContainer))!
        precondition(container.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == 0x6465736B)
        let folderJob = newFileJob(in: desktop.appendingPathComponent("Desktop", isDirectory: true))
        let nested = try folderJob.selectRequest()
        precondition(nested.eventID == kAESelect)
        precondition(folderJob.appearanceDelay(reduceMotion: false) == .milliseconds(250))
        precondition(folderJob.appearanceDelay(reduceMotion: true) == .zero)
        precondition(desktopJob.appearanceDelay(reduceMotion: false) == .zero)
        precondition(one.appearanceDelay(reduceMotion: false) == .zero)
        precondition(both.appearanceDelay(reduceMotion: false) == .zero)
        print("PASS  only automatic rename in animated Finder folders waits for the new icon")
        print("PASS  desktop creation sets Finder selection by name without revealing a folder window")
        precondition(FinderRename.isRename(identifier: "cmdRename:", title: nil))
        precondition(FinderRename.isRename(identifier: nil, title: "给2个项目重新命名…"))
        precondition(!FinderRename.isRename(identifier: "cmdTrash:", title: "Rename"))
        precondition(!FinderRename.isRename(identifier: nil, title: "撤销重新命名"))
        print("PASS  Finder rename uses exact context selection, file URLs, and native single/batch command")
    }

    static func checkDirectPaste() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let dest = dir.appendingPathComponent("Target", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dest, withIntermediateDirectories: false)
        let a = dir.appendingPathComponent("A 1.txt")
        let b = dir.appendingPathComponent("B", isDirectory: true)
        let link = dir.appendingPathComponent("link")
        try Data([1]).write(to: a)
        try fm.createDirectory(at: b, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: link, withDestinationURL: a)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        precondition(board.writeObjects([a as NSURL, b as NSURL]))
        let count = board.changeCount
        precondition(FinderDirectPaste.files(on: board, count: count)?.map(\.path) == [a.path, b.path])
        board.clearContents()
        board.setString("other", forType: .string)
        precondition(FinderDirectPaste.files(on: board, count: count) == nil)
        precondition(FinderDirectPaste.files(on: board, count: board.changeCount) == nil)
        let now = ProcessInfo.processInfo.systemUptime
        let window = AXUIElementCreateApplication(getpid())
        let desktopView = FinderMove.FileView(element: window, desktop: true)
        let anchor = CGPoint(x: -400, y: 320)
        let request = FolderRequest(purpose: .finderPaste, folders: [dest], menuUptime: now, menuPoint: anchor)
        let data = try PropertyListEncoder().encode(request)
        let decoded = try PropertyListDecoder().decode(FolderRequest.self, from: data)
        let target = FinderKeys.Target(decoded)!
        precondition(target.menuPoint == anchor)
        precondition(target.needsDirectPaste(focused: desktopView, menuWindow: window))
        precondition(target.needsDirectPaste(focused: desktopView, menuWindow: nil))
        precondition(target.needsDirectPaste(focused: nil, menuWindow: window))
        let desktop = FinderMove.destination(identifier: "Desktop", document: nil)!
        let desktopTarget = FinderKeys.Target(.init(purpose: .finderPaste, folders: [desktop], menuUptime: now))!
        precondition(!desktopTarget.needsDirectPaste(focused: desktopView, menuWindow: nil))
        var folderIcon = decoded
        folderIcon.selection = [dest]
        precondition(!FinderKeys.Target(folderIcon)!.needsDirectPaste(focused: desktopView, menuWindow: nil))
        print("PASS  menu paste from desktop targets the background folder without changing focus")
        func plan(_ files: [URL], move: Bool = false) -> FinderDirectPaste {
            FinderDirectPaste(files: files, destination: dest, move: move, pid: getpid())
        }
        for move in [false, true] {
            let transfer = plan([a, b], move: move)
            precondition(transfer.canAddressDirectly())
            let event = transfer.event()
            precondition(event.eventID == AEEventID(move ? kAEMove : kAEClone))
            let urls = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))!
            precondition(urls.numberOfItems == 2)
            precondition(urls.atIndex(1)?.fileURLValue?.path == a.path)
            precondition(urls.atIndex(2)?.fileURLValue?.path == b.path)
            precondition(event.paramDescriptor(forKeyword: AEKeyword(keyAEInsertHere))?.fileURLValue?.path == dest.path)
            precondition(event.paramDescriptor(forKeyword: AEKeyword(keyAEReplacing))?.booleanValue == false)
        }
        for invalid in [[], [link], [a, a], [a, link], [dir.appendingPathComponent("missing")]] {
            precondition(!plan(invalid).canAddressDirectly())
        }
        let conflict = dest.appendingPathComponent(a.lastPathComponent)
        try Data([2]).write(to: conflict)
        precondition(!plan([a, b]).canAddressDirectly())
        precondition(!plan([conflict]).canAddressDirectly())
        precondition(!plan([a], move: true).canAddressDirectly())
        precondition(!FinderDirectPaste(files: [a], destination: a, move: false, pid: getpid()).canAddressDirectly())
        precondition(!FinderDirectPaste(files: [a], destination: URL(fileURLWithPath: "/"), move: true, pid: getpid()).canAddressDirectly())
        print("PASS  direct Finder copy and move preserve file lists, reject collisions and stale pasteboards")
    }

    static func checkRemovals() throws {
        var trigger = FinderKeys.RemovalTrigger()
        let menu = FolderRequest(purpose: .trash, folders: [], menuUptime: 14.15, removalMenuOpened: 10)
        let data = try PropertyListEncoder().encode(menu)
        let request = try PropertyListDecoder().decode(FolderRequest.self, from: data)
        for shift in [true, false] {
            let flags: CGEventFlags = shift ? .maskShift : []
            trigger.observe(.leftMouseDown, flags: flags, time: 13.92)
            trigger.observe(.leftMouseUp, flags: flags, time: 14)
            precondition(trigger.consume(request) == shift)
            precondition(trigger.consume(request) == nil)
            for key in [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space] {
                trigger.observe(.keyDown, code: key, flags: flags, time: 14)
                precondition(trigger.consume(request) == shift)
            }
        }
        for time in [9.99, 12, 14.16] {
            trigger.observe(.leftMouseUp, flags: .maskShift, time: time)
            precondition(trigger.consume(request) == nil)
        }
        for type in [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown] {
            trigger.observe(.leftMouseUp, flags: .maskShift, time: 14)
            trigger.observe(type, code: kVK_Escape, flags: [], time: 14.05)
            precondition(trigger.consume(request) == nil)
        }
        trigger.observe(.leftMouseUp, flags: .maskShift, time: 14)
        trigger.observe(.leftMouseUp, flags: [], time: 14.12)
        precondition(trigger.consume(request) == false)
        print("PASS  Finder delete uses Shift at activation only once, rejects stale, pre-menu and interrupted clicks")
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
            let request = FolderRequest(purpose: .renameCreatedFile, folders: [dir],
                                        selection: [next], menuUptime: ProcessInfo.processInfo.systemUptime)
            let decoded = try PropertyListDecoder().decode(FolderRequest.self, from: PropertyListEncoder().encode(request))
            let rename = FinderRename(decoded, pid: getpid())!
            let selection = try rename.selectRequest().paramDescriptor(forKeyword: keyDirectObject)!
            precondition(rename.matches(selection) && selection.atIndex(1)?.fileURLValue?.path == next.path)
            let wrong = NSAppleEventDescriptor.list()
            wrong.insert(NSAppleEventDescriptor(fileURL: first), at: 1)
            precondition(!rename.matches(wrong))
        }
        print("PASS  automatic rename targets only the new collision-numbered file, without a clipboard session")
        print("PASS  empty TXT, Markdown, CSV and Office templates, no overwriting and automatic numbering")
    }

    @MainActor static func checkCredits(_ general: NSWindow) throws {
        let projects = Credit.projects
        precondition(projects.count == 14 && Set(projects.map(\.id)).count == projects.count)
        precondition(projects.filter { $0.license == .unspecified }.map(\.title) == ["Macsimize", "FinderRefresh"])
        for project in projects where project.license != .unspecified {
            let text = project.text() ?? ""
            precondition(text.count > 1000 && text.lowercased().contains("license"), project.title)
            precondition(project.sourceURL.path.contains("/blob/" + project.revision + "/"))
        }
        print("PASS  credits list 14 projects and 12 local license texts")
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
