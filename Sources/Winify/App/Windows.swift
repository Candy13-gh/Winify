import SwiftUI

enum WinifyPanel: Hashable {
    case dashboard, general, module(ModuleID), permissions(ModuleID)

    var title: String {
        switch self {
        case .dashboard: return "Winify"
        case .general: return "通用设置"
        case .permissions: return "权限管理"
        case .module(let module): return module.title
        }
    }

    var heading: String {
        if case .module = self { return "模块设置" }
        return title
    }

    private static func permissionSize(_ module: ModuleID) -> CGSize {
        CGSize(width: 368, height: module == .clipboard ? 302 : (module == .newFile ? 256 : 158))
    }

    var size: CGSize {
        switch self {
        case .permissions(let module): return Self.permissionSize(module)
        case .dashboard: return CGSize(width: 360, height: 512)
        case .general: return CGSize(width: 500, height: 230)
        case .module(.autoQuit): return CGSize(width: 564, height: 651)
        case .module(.newFile): return CGSize(width: 500, height: 478)
        case .module(.clipboard): return CGSize(width: 460, height: 251)
        case .module(.inputSource), .module(.switcher): return CGSize(width: 460, height: 286)
        case .module(.keyboard): return CGSize(width: 460, height: 336)
        case .module(.dock): return CGSize(width: 460, height: 251)
        case .module(.mouse): return CGSize(width: 474, height: 481)
        case .module(.maximize): return CGSize(width: 460, height: 206)
        case .module(.refresh): return CGSize(width: 460, height: 164)
        }
    }

    var minimum: CGSize {
        switch self {
        case .permissions(let module): return Self.permissionSize(module)
        case .dashboard: return CGSize(width: 320, height: 287)
        case .general: return CGSize(width: 460, height: 230)
        case .module(.autoQuit): return CGSize(width: 460, height: 459)
        case .module(.newFile): return CGSize(width: 460, height: 390)
        case .module(.clipboard): return CGSize(width: 420, height: 251)
        case .module(.inputSource), .module(.switcher): return CGSize(width: 420, height: 286)
        case .module(.keyboard): return CGSize(width: 420, height: 326)
        case .module(.dock): return CGSize(width: 420, height: 251)
        case .module(.mouse): return CGSize(width: 424, height: 481)
        case .module(.maximize): return CGSize(width: 420, height: 206)
        case .module(.refresh): return CGSize(width: 420, height: 164)
        }
    }
}

private struct WindowContent<Content: View>: View {
    let title: String
    let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity).frame(height: 34)
                .accessibilityHidden(true)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(scheme == .dark ? Color(red: 0.145, green: 0.15, blue: 0.18)
                                    : Color(red: 0.96, green: 0.968, blue: 0.987))
        .tint(.iris)
        .ignoresSafeArea()
    }
}

@MainActor
final class WinifyWindows: NSObject, NSWindowDelegate {
    private let model: WinifyModules
    private var panels = [WinifyPanel: NSWindow]()

    init(model: WinifyModules) { self.model = model }

    @ViewBuilder private func content(_ panel: WinifyPanel) -> some View {
        switch panel {
        case .dashboard:
            Dashboard(model: model) { [weak self] in self?.show($0) }
        case .general:
            GeneralView().padding(16)
        case .permissions(let id):
            PermissionView(model: model, module: id).padding(16)
        case .module(.autoQuit):
            AutoQuitView(model: model.autoQuit).padding(16)
        case .module(.mouse):
            MouseView(model: model.mouse).padding(16)
        case .module(let id) where id == .switcher || id == .inputSource:
            SwitcherView(model: model.switcher, module: id).padding(16)
        case .module(.keyboard):
            KeyboardView(model: model.keyboard).padding(16)
        case .module(.dock):
            DockView(model: model.dock).padding(16)
        case .module(.maximize):
            MaximizeView(model: model.maximize).padding(16)
        case .module(let id):
            FinderModuleView(model: model.finder, module: id).padding(16)
        }
    }

    func window(for panel: WinifyPanel) -> NSWindow {
        if let window = panels[panel] { return window }
        let window = WinifyWindow(contentRect: NSRect(origin: .zero, size: panel.size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.maximizeEnabled = { [weak model] in model?.maximize.listening == true }
        window.title = panel.title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.isReleasedWhenClosed = false
        if panel == .dashboard { window.delegate = self }
        window.contentMinSize = panel.minimum
        let view = NSHostingView(rootView: WindowContent(title: panel.heading, content: content(panel)))
        view.sizingOptions = []
        window.contentView = view
        window.setContentSize(panel.size)
        window.center()
        panels[panel] = window
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panels[.dashboard] else { return }
        closeSecondaryWindows()
    }

    private func closeSecondaryWindows(except keep: WinifyPanel? = nil) {
        // Only manage our settings and permissions, never unrelated Finder alerts.
        for (panel, window) in panels where panel != .dashboard && panel != keep {
            guard window.isVisible || window.isMiniaturized || window.attachedSheet != nil else { continue }
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
            window.close()
        }
    }

    func show(_ panel: WinifyPanel) {
        if panel != .dashboard { closeSecondaryWindows(except: panel) }
        if case .permissions = panel {
            model.autoQuit.refresh()
            model.finder.refresh()
            model.maximize.refresh()
            model.mouse.refresh()
            model.dock.refresh()
            model.switcher.refresh()
        }
        if panel == .module(.keyboard) { model.keyboard.refresh() }
        if panel == .module(.autoQuit) { model.autoQuit.refresh() }
        if case .module(let id) = panel, [.newFile, .clipboard, .refresh].contains(id) { model.finder.refresh() }
        let window = window(for: panel)
        if NSApp.isHidden { NSApp.unhide(nil) }
        if #available(macOS 14, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        } else if !window.isVisible, panel != .dashboard, let main = panels[.dashboard],
                  main.isVisible, !main.isMiniaturized, let screen = main.screen {
            // Prefer the free side of the dashboard without moving it.
            let visible = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            let width = window.frame.width
            let right = main.frame.maxX + 16
            let left = main.frame.minX - 16 - width
            // If neither side fits, keep the dashboard's right-hand settings buttons reachable.
            let x = right + width <= visible.maxX ? right : max(visible.minX, left)
            let y = main.frame.midY - window.frame.height / 2
            window.setFrameOrigin(NSPoint(x: max(visible.minX, min(x, visible.maxX - width)),
                                          y: max(visible.minY, min(y, visible.maxY - window.frame.height))))
        }
        window.makeKeyAndOrderFront(nil)
        // Activation can be asynchronous for a menu bar app.
        if !NSApp.isActive { window.orderFrontRegardless() }
    }
}
