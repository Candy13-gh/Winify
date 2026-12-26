import SwiftUI
import AppKit

#if !WINIFY_TEST
@main
enum Winify {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif

// Only explicit UI actions ask for confirmation. System and installer quit
// requests still use the normal application termination path.
extension NSApplication {
    @objc func winifyRequestQuit(_ sender: Any?) {
        guard modalWindow == nil else { return }
        if #available(macOS 14, *) { activate() }
        else { activate(ignoringOtherApps: true) }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = Brand.appIcon
        alert.messageText = "确定要退出 Winify 吗？"
        alert.informativeText = "退出后，所有模块将停止运行。"
        alert.addButton(withTitle: "退出")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        if alert.runModal() == .alertFirstButtonReturn { terminate(sender) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let modules = WinifyModules()
    private lazy var windows = WinifyWindows(model: modules)
    private var item: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let main = NSMenu()
        let appMenu = NSMenu()
        main.addItem(withTitle: "Winify", action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: "通用设置…", action: #selector(showGeneral), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        addQuitItem(to: appMenu)
        let edit = NSMenu(title: "编辑")
        main.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        for (name, key, selector) in [("剪切", "x", "cut:"), ("拷贝", "c", "copy:"),
                                      ("粘贴", "v", "paste:"), ("全选", "a", "selectAll:")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        NSApp.mainMenu = main
        let bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = bar.button { configureStatusButton(button) }
        item = bar
        modules.start()
        if !UserDefaults.standard.bool(forKey: "hideAtLaunch") { windows.show(.dashboard) }
    }

    func configureStatusButton(_ button: NSStatusBarButton) {
        button.image = Brand.menuIcon
        button.toolTip = "打开 Winify，右键显示菜单"
        button.setAccessibilityLabel("Winify")
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    static func opensStatusMenu(for event: NSEvent?) -> Bool {
        event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
    }

    @objc private func statusItemClicked(_ button: NSStatusBarButton) {
        guard Self.opensStatusMenu(for: NSApp.currentEvent) else {
            showDashboard()
            return
        }
        button.highlight(true)
        defer { button.highlight(false) }
        guard let window = button.window else { return }
        // Anchor in screen coordinates. A status button can use a contrasting
        // menu-bar appearance independent of the application's windows.
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let x = NSApp.userInterfaceLayoutDirection == .rightToLeft ? frame.maxX : frame.minX
        makeStatusMenu().popUp(positioning: nil, at: NSPoint(x: x, y: frame.minY), in: nil)
    }

    func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.appearance = NSApp.effectiveAppearance
        menu.addItem(withTitle: "打开 Winify…", action: #selector(showDashboard), keyEquivalent: "").target = self
        menu.addItem(withTitle: "通用设置…", action: #selector(showGeneral), keyEquivalent: ",").target = self
        addQuitItem(to: menu)
        return menu
    }

    private func addQuitItem(to menu: NSMenu) {
        menu.addItem(withTitle: "退出 Winify", action: #selector(NSApplication.winifyRequestQuit(_:)),
                     keyEquivalent: "q").target = NSApp
    }

    // Let AppKit finish tracking the menu before requesting focus.
    private func showAfterMenu(_ panel: WinifyPanel) {
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated { self?.windows.show(panel) }
        }
    }

    @objc private func showDashboard() { showAfterMenu(.dashboard) }
    @objc private func showGeneral() { showAfterMenu(.general) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showDashboard()
        return true
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        modules.autoQuit.refresh()
        modules.finder.refresh()
        modules.maximize.refresh()
        modules.mouse.refresh()
        modules.dock.refresh()
        modules.switcher.refresh()
    }
    func applicationWillTerminate(_ notification: Notification) {
        modules.stop()
    }
}
