import AppKit
import Carbon.HIToolbox

extension AutoQuitTests {
    static func checkSwitcher(_ modules: WinifyModules, defaults: UserDefaults) {
        precondition(!modules.switcher.enabled && !modules.switcher.listening)
        ModuleID.switcher.setAdded(true, in: modules)
        precondition(ModuleID.added(in: modules) == [.switcher] && !ModuleID.switcher.ready(in: modules))
        precondition(Switcher(defaults: defaults).enabled)
        ModuleID.switcher.setAdded(false, in: modules)
        precondition(!Switcher(defaults: defaults).enabled)

        var keys = SwitchKeys()
        func route(_ type: CGEventType, _ code: Int, _ flags: CGEventFlags, _ open: Bool,
                   repeated: Bool = false) -> SwitchKeys.Action {
            keys.route(type, code: code, flags: flags, repeated: repeated, choosing: open)
        }
        for flags: CGEventFlags in [[], .maskCommand, .maskControl, .maskShift, [.maskAlternate, .maskCommand],
                                    [.maskCommand, .maskShift], [.maskAlternate, .maskControl]] {
            precondition(route(.keyDown, kVK_Tab, flags, false) == .pass)
            precondition(route(.keyUp, kVK_Tab, flags, false) == .pass)
        }
        precondition(route(.keyDown, kVK_Tab, .maskAlternate, false) == .step(1))
        precondition(route(.keyDown, kVK_Tab, .maskAlternate, true, repeated: true) == .step(1))
        precondition(route(.flagsChanged, kVK_Option, [], true) == .commit)
        precondition(route(.keyDown, kVK_Tab, .maskAlternate, false, repeated: true) == .swallow)
        precondition(route(.keyUp, kVK_Tab, [], false) == .swallow)
        precondition(route(.keyDown, kVK_Tab, [.maskAlternate, .maskShift], false) == .step(-1))
        precondition(route(.keyUp, kVK_Tab, .maskAlternate, true) == .swallow)
        precondition(route(.flagsChanged, kVK_Shift, .maskAlternate, true) == .pass)
        precondition(route(.keyDown, kVK_LeftArrow, [.maskAlternate, .maskSecondaryFn], true) == .step(-1))
        precondition(route(.keyDown, kVK_RightArrow, .maskAlternate, true) == .step(1))
        precondition(route(.keyDown, kVK_Escape, .maskAlternate, true) == .cancel)
        precondition(route(.keyDown, kVK_Return, .maskAlternate, true) == .commit)
        precondition(route(.keyDown, kVK_Tab, .maskCommand, true) == .cancelAndPass)
        precondition(route(.keyUp, kVK_Tab, .maskCommand, false) == .pass)
        print("PASS  Option-Tab, reverse, arrows, escape, release, and unmodified system Command-Tab")

        let box = CGRect(x: 10, y: 20, width: 200, height: 300)
        func sample(_ title: String, _ x: CGFloat, focused: Bool = false, mini: Bool = false) -> SwitchWindow {
            SwitchWindow(app: .current, element: AXUIElementCreateApplication(getpid()), title: title,
                         minimized: mini, focused: focused, frame: box.offsetBy(dx: x, dy: 0))
        }
        let a = sample("A", 30, focused: true), b = sample("B", 0), c = sample("C", 50)
        let minimized = sample("D", 40, mini: true)
        let sorted = SwitchWindow.sorted([minimized, c, b, a], order: [
            .init(owner: getpid() + 1, frame: c.frame!), .init(owner: getpid(), frame: box),
            .init(owner: getpid(), frame: c.frame!)
        ])
        precondition(sorted.map(\.title) == ["A", "B", "C", "D"])
        let forward = SwitchSession(1), reverse = SwitchSession(-1)
        precondition(forward.selection == nil)
        forward.released = true
        forward.windows = sorted
        reverse.windows = sorted
        precondition(forward.selection == 1 && reverse.selection == 3)
        forward.steps += 3
        precondition(forward.selection == 0)
        let desktop = SwitchSession(1)
        desktop.windows = [b, c]
        precondition(desktop.selection == 0)
        desktop.steps -= 1
        precondition(desktop.selection == 1)
        for count in 1...42 {
            let strip = SwitchStrip(count: count, screenWidth: 860)
            for i in 0..<count {
                let visible = strip.visible(i)
                precondition(visible.contains(i) && visible.lowerBound >= 0 && visible.upperBound <= count)
            }
        }
        print("PASS  foreground-first order, minimized last, quick release, desktop, wrap and overflow")
    }

    @MainActor static func checkSwitchPanel() throws {
        let samples = [("Finder", "访达", "下载"), ("TextEdit", "文本编辑", "待办清单.txt"),
                       ("TextEdit", "文本编辑", "会议记录.txt"), ("Preview", "预览", "年度总结.pdf")]
        let items = samples.enumerated().map { index, entry in
            let base = index == 0 ? "/System/Library/CoreServices/" : "/System/Applications/"
            return SwitchPanel.Item(icon: NSWorkspace.shared.icon(forFile: base + entry.0 + ".app"),
                                    name: entry.1, title: entry.2, minimized: index == 2)
        }
        var chosen: Int?
        let picker = SwitchPanel(items: items) { chosen = $0 }
        picker.panel.alphaValue = 0
        picker.panel.appearance = NSAppearance(named: .aqua)
        picker.show(1)
        precondition(!picker.panel.isKeyWindow && picker.panel.isVisible)
        try capture(picker.panel, "switcher", .aqua)
        picker.panel.appearance = NSAppearance(named: .darkAqua)
        picker.show(2)
        try capture(picker.panel, "switcher-dark", .darkAqua)
        if CommandLine.arguments.contains("--interactions") {
            click(picker.panel, at: CGPoint(x: 84, y: 70))
            precondition(chosen == 0)
        }
        picker.dismiss()
        precondition(!picker.panel.isVisible)
        print("PASS  nonactivating window switcher, selection change and dismissal")
    }
}
