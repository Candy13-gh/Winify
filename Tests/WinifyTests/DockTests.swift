import AppKit

extension AutoQuitTests {
    static func checkDock(_ modules: WinifyModules, defaults: UserDefaults) {
        precondition(!modules.dock.enabled && !modules.dock.listening)
        ModuleID.dock.setAdded(true, in: modules)
        precondition(ModuleID.added(in: modules) == [.dock] && !ModuleID.dock.ready(in: modules))
        precondition(DockModule(defaults: defaults).enabled)
        ModuleID.dock.setAdded(false, in: modules)
        precondition(!DockModule(defaults: defaults).enabled && ModuleID.added(in: modules).isEmpty)
        for count in 0...3 {
            for active in [false, true] {
                for minimized in [false, true] {
                    for writable in [false, true] {
                        let action = DockAction.decide(count: count, focused: active,
                                                       minimized: minimized, canMinimize: writable)
                        if count > 1 { precondition(action == .choose) }
                        else if count == 0 || !writable { precondition(action == .pass) }
                        else if minimized { precondition(action == .nativeRestore) }
                        else { precondition(action == (active ? .minimize : .pass)) }
                    }
                }
            }
        }
        typealias Kind = DockWindows.WindowKind
        let desktop = Kind.classify(subrole: nil, minimized: false, modal: false, finderRole: kAXScrollAreaRole)
        precondition(desktop == .skip)
        precondition(Kind.classify(subrole: nil, minimized: nil, modal: false, finderRole: nil) == .passThrough)
        precondition(Kind.classify(subrole: nil, minimized: false, modal: false, finderRole: kAXWindowRole) == .passThrough)
        precondition(Kind.classify(subrole: kAXStandardWindowSubrole, minimized: false, modal: false,
                                   finderRole: kAXWindowRole) == .window(minimized: false))
        precondition(Kind.classify(subrole: kAXDialogSubrole, minimized: true, modal: false,
                                   finderRole: kAXWindowRole) == .window(minimized: true))
        precondition(Kind.classify(subrole: kAXDialogSubrole, minimized: false, modal: false,
                                   finderRole: kAXWindowRole) == .passThrough)
        precondition(Kind.classify(subrole: kAXStandardWindowSubrole, minimized: false, modal: true,
                                   finderRole: kAXWindowRole) == .passThrough)
        print("PASS  skip Finder desktop scroll area while preserving windows, dialogs and unknown roles")
        let one = AXUIElementCreateApplication(getpid()), other = AXUIElementCreateSystemWide()
        precondition(DockWindows.focused(one, values: [true, one, one]))
        precondition(DockWindows.focused(one, values: [true, NSNull(), one]))
        precondition(!DockWindows.focused(one, values: [false, one, one]))
        precondition(!DockWindows.focused(one, values: [true, one, other]))
        precondition(!DockWindows.focused(one, values: [true, NSNull(), NSNull()]))
        precondition(DockClick.matches(from: .zero, to: CGPoint(x: 2, y: 2), flags: .maskAlphaShift))
        precondition(!DockClick.matches(from: .zero, to: CGPoint(x: 3, y: 4), flags: []))
        for flag in [CGEventFlags.maskShift, .maskControl, .maskCommand, .maskAlternate, .maskSecondaryFn] {
            precondition(!DockClick.matches(from: .zero, to: .zero, flags: flag))
        }
        precondition(DockPicker.labels([" ", "file", "file", "a\nb"]) == ["窗口 1", "file（2）", "file（3）", "a b"])
        let title = "Visual Studio Code"
        let sample = ["欢迎 — Demo (工作区)", "欢迎 — Docs (工作区)"]
        let normal = DockMetrics.body(title: title, labels: sample)
        let longest = sample.map { ($0 as NSString).size(withAttributes: [.font: DockMetrics.font]).width }.max()!
        precondition(DockMetrics.font.pointSize == 14 && DockMetrics.line == 26)
        precondition(normal.height == 84 && normal.width == ceil(longest) + 22 + DockMetrics.closeTarget + 2 * (DockMetrics.padding + DockMetrics.inset))
        precondition(DockMetrics.body(title: "访达", labels: ["SD", "Winify"]).width == 146)
        precondition(DockMetrics.body(title: title, labels: [String(repeating: "宽", count: 80)]).width == 360)
        print("PASS  Dock 14 pt caption, 26 pt rows and fixed icon column within width limits")
        let bundle = URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
        precondition(DockWindows.title("Visual Studio Code", bundle: nil, appName: "Code") == "Visual Studio Code")
        precondition(DockWindows.title("  ", bundle: bundle, appName: "Code") == "Visual Studio Code")
        precondition(DockWindows.title("访达", bundle: bundle, appName: "Finder") == "访达")
        precondition(DockWindows.title(nil, bundle: nil, appName: "Fallback") == "Fallback")
        let screen = CGRect(x: -1000, y: 100, width: 950, height: 700)
        func placement(_ x: CGFloat, _ y: CGFloat) -> DockPlacement {
            DockPlacement(icon: CGRect(x: x, y: y, width: 40, height: 40),
                          screen: screen, body: CGSize(width: 180, height: 100))
        }
        let bottom = placement(-500, 60), left = placement(-1040, 450), right = placement(-50, 750)
        precondition(bottom.edge == .bottom && bottom.frame.minY == 103 && bottom.frame.midX == -480)
        precondition(left.edge == .left && left.frame.minX == -1000 && left.frame.midY == 470)
        precondition(right.edge == .right && right.frame.maxX == -50 && right.frame.maxY <= 800)
        precondition(right.frame.maxY - right.arrow == right.icon.midY)
        let corner = placement(-985, 60)
        precondition(corner.frame.minX >= screen.minX && corner.frame.minX + corner.arrow == corner.icon.midX)
        for layout in [bottom, left, right] {
            precondition(layout.region(CGPoint(x: layout.icon.midX, y: layout.icon.midY)) == .inside)
            precondition(layout.region(CGPoint(x: layout.frame.midX, y: layout.frame.midY)) == .inside)
        }
        precondition(bottom.region(CGPoint(x: -480, y: 101.5)) == .inside)
        precondition(bottom.region(CGPoint(x: -440, y: 101.5)) == .outside)
        precondition(bottom.region(CGPoint(x: -440, y: 80)) == .otherTile)
        precondition(bottom.region(CGPoint(x: -520, y: 80)) == .otherTile)
        precondition(left.region(CGPoint(x: -1020, y: 515)) == .otherTile)
        precondition(right.region(CGPoint(x: -30, y: 715)) == .otherTile)
        precondition(bottom.region(CGPoint(x: -480, y: 450)) == .outside)
        print("PASS  Dock opt-in, routing, modifiers, drag threshold, titles and callout placement on three edges")
    }

    @MainActor static func checkDockWindows() {
        // Use two unrelated AX handles as mock tiles. No AX queries to Dock.
        let app = NSRunningApplication.current
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { fatalError("Missing Dock") }
        let a = DockInstances.Tile(element: AXUIElementCreateApplication(getpid()), candidates: [app, dock])
        let b = DockInstances.Tile(element: AXUIElementCreateSystemWide(), candidates: [dock, app])
        var map = DockInstances()
        precondition(map.resolve(a) == nil && map.resolve(b) == nil)
        map.learn(a, previous: app, activated: app)
        precondition(map.resolve(a) == nil)
        map.learn(a, previous: dock, activated: app)
        map.learn(b, previous: app, activated: dock)
        precondition(map.resolve(a) == app && map.resolve(b) == dock)
        precondition(map.resolve(.init(element: a.element, candidates: [dock])) == dock)
        map.learn(b, previous: dock, activated: app)
        precondition(map.resolve(a) == nil && map.resolve(b) == app)
        print("PASS  separate Dock icons require a native activation and do not share bindings")

        func newWindow(_ name: String) -> NSWindow {
            let w = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 380, height: 200),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.alphaValue = 0.03
            w.title = name
            w.makeKeyAndOrderFront(nil)
            return w
        }
        func pump() {
            let until = Date().addingTimeInterval(0.55)
            while let event = NSApp.nextEvent(matching: .any, until: until, inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
                if Date() >= until { break }
            }
        }
        let tile = CGRect(x: 410, y: 770, width: 48, height: 48)
        func inspect(_ expected: DockAction) -> DockWindows {
            let hit = DockWindows.inspect(.current, icon: tile, deadline: .now() + 1, dockTitle: "Visual Studio Code")
            guard let hit, hit.action == expected else { fatalError("Expected \(expected), got \(String(describing: hit?.action))") }
            return hit
        }
        NSApp.activate(ignoringOtherApps: true)
        let order = DockWindowOrder()
        order.observe(.current)
        let first = newWindow("欢迎 — Demo (工作区)")
        first.collectionBehavior = [.fullScreenPrimary]
        defer { first.close() }
        pump()
        let root = AXUIElementCreateApplication(getpid())
        let frame = WindowLayout.convert(first.frame, primaryTop: NSScreen.screens[0].frame.maxY)
        func center(_ kind: NSWindow.ButtonType) -> CGPoint {
            let light = first.standardWindowButton(kind)!
            var point = first.convertPoint(toScreen: light.convert(CGPoint(x: light.bounds.midX, y: light.bounds.midY), to: nil))
            point.y = NSScreen.screens[0].frame.maxY - point.y
            return point
        }
        func previewSingle(minimized: Bool) -> DockWindows {
            guard let preview = DockWindows.inspect(.current, icon: tile, deadline: .now() + 1, preview: true),
                  preview.action == .choose, preview.windows.count == 1,
                  let row = preview.windows.first, row.title == first.title,
                  row.canClose, row.minimized == minimized else { fatalError("Invalid single-window preview") }
            return preview
        }
        let single = previewSingle(minimized: false)
        let singlePicker = DockPicker(single)
        singlePicker.configure(icon: tile, screen: NSScreen.screens[0].visibleFrame)
        singlePicker.panel.alphaValue = 0
        singlePicker.panel.orderFrontRegardless()
        let centerPoint = CGPoint(x: tile.midX, y: tile.midY)
        precondition(singlePicker.keepsOpen(at: centerPoint, flags: []))
        precondition(!singlePicker.consumesClick(at: centerPoint, flags: []))
        singlePicker.dismiss()
        single.perform(.activate(0))
        pump()
        precondition(!first.isMiniaturized)
        first.miniaturize(nil)
        pump()
        let minimizedPreview = previewSingle(minimized: true)
        minimizedPreview.perform(.activate(0))
        pump()
        precondition(!first.isMiniaturized && first.isVisible)
        print("PASS  hover lists a single window with title, close light and minimized state; row activates, tile still toggles")
        let green = center(.zoomButton)
        func recover(_ point: CGPoint, in rect: CGRect) -> GreenButton? {
            GreenButton.restoredControl(in: root, pid: getpid(), frame: rect, at: point)
        }
        for viaDock in [true, false] {
            if viaDock { inspect(.minimize).perform(index: 0) }
            else { first.miniaturize(nil) }
            pump()
            precondition(first.isMiniaturized && recover(green, in: frame) == nil)
            let restore = inspect(.nativeRestore)
            // The Dock path must not fire AX restore/activate alongside AppKit.
            restore.perform(index: 0)
            precondition(first.isMiniaturized)
            first.deminiaturize(nil)
            pump()
            precondition(!first.isMiniaturized)
            restore.restoreIfNeeded { true }
            precondition(!first.isMiniaturized && first.isKeyWindow)
            guard let server = WindowLayout.ServerWindow.lookup(CGWindowID(first.windowNumber)),
                  server.owner == getpid(), server.normal, WindowLayout.matches(server.bounds, frame),
                  let match = recover(green, in: server.bounds) else { fatalError("Lost restored green control") }
            precondition(match.bounds.contains(green) && !match.zoomOnly && match.safeZoomControl == nil)
            let alias = GreenButton(window: match.window, bounds: match.bounds, control: match.control, zoomOnly: true)
            precondition(alias.safeZoomControl == nil, "AXZoomButton may refer to the full-screen button")
            precondition(recover(center(.closeButton), in: frame) == nil)
            precondition(recover(center(.miniaturizeButton), in: frame) == nil)
            precondition(recover(green, in: frame.offsetBy(dx: 5, dy: 0)) == nil)
        }
        print("PASS  green control after Dock and AppKit restore, excluding stale frames, red, yellow and full-screen replay")
        first.miniaturize(nil)
        pump()
        let pending = inspect(.nativeRestore)
        pending.restoreIfNeeded { false }
        precondition(first.isMiniaturized)
        NSApp.activate(ignoringOtherApps: true)
        pump()
        precondition(NSApp.isActive && first.isMiniaturized)
        pending.restoreIfNeeded { true }
        pump()
        precondition(!first.isMiniaturized)
        print("PASS  single-window native restore, interrupted click cancellation and still-minimized fallback")
        let second = newWindow("欢迎 — Docs (工作区)")
        defer { second.close() }
        pump()
        first.miniaturize(nil)
        pump()
        pending.restoreIfNeeded { true }
        precondition(first.isMiniaturized, "A newly opened window must cancel the old single-window fallback")
        first.deminiaturize(nil)
        pump()
        second.makeKeyAndOrderFront(nil)
        pump()
        let raw = inspect(.choose)
        let group = order.arrange(raw)
        precondition(group.windows.map(\.title) == [second.title, first.title])
        precondition(group.dockTitle == "Visual Studio Code")
        let screen = NSScreen.screens[0].visibleFrame
        let icon = CGRect(x: screen.midX - 24, y: screen.minY - 48, width: 48, height: 48)
        let picker = DockPicker(group)
        let layout = picker.configure(icon: icon, screen: screen)
        let panel = picker.panel
        // A different application may become active during pump(). Observe
        // the panel itself, including any transient focus change.
        let keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                                                  object: panel, queue: nil) { _ in
            fatalError("Dock panel stole focus")
        }
        defer { NotificationCenter.default.removeObserver(keyObserver) }
        panel.alphaValue = 0
        let originalKey = NSApp.keyWindow
        panel.orderFrontRegardless()
        precondition(NSApp.keyWindow === originalKey)
        pump()
        precondition(!panel.isKeyWindow && (!NSApp.isActive || NSApp.keyWindow === originalKey))
        let tileCenter = CGPoint(x: tile.midX, y: tile.midY)
        let content = panel.contentView
        for _ in 0..<3 {
            precondition(picker.keepsOpen(at: tileCenter, flags: []))
            precondition(picker.consumesClick(at: tileCenter, flags: []))
            precondition(panel.isVisible && panel.contentView === content)
        }
        precondition(!picker.keepsOpen(at: tileCenter, flags: .maskControl))
        precondition(!picker.keepsOpen(at: CGPoint(x: tile.maxX + 2, y: tile.midY), flags: []))
        precondition(panel.animationBehavior == .none && panel.frame.size == layout.frame.size)
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            guard let container = panel.contentView as? NSGlassEffectContainerView,
                  let group = container.contentView else { fatalError("Missing glass container") }
            let surfaces = group.subviews.compactMap { $0 as? NSGlassEffectView }
            let workspace = NSWorkspace.shared
            let strongerContrast = workspace.accessibilityDisplayShouldReduceTransparency ||
                workspace.accessibilityDisplayShouldIncreaseContrast
            let expected: NSGlassEffectView.Style = strongerContrast ? .regular : .clear
            precondition(surfaces.count == 3 && surfaces.allSatisfy {
                $0.style == expected && $0.tintColor == nil && $0.alphaValue == 1
            })
            precondition(!panel.isOpaque && panel.backgroundColor.alphaComponent == 0)
            guard let glass = surfaces.first(where: { $0.contentView != nil }) else { fatalError("Missing glass body") }
            precondition(glass.frame.height == layout.frame.height - DockPlacement.tip)
            precondition(glass.contentView?.frame.size == glass.frame.size)
            print("PASS  Dock body and pointer use matching untinted \(strongerContrast ? "regular" : "clear") glass at full opacity")
        }
        #endif
        try! capture(panel, "dock-callout", .aqua)
        let dark = DockPicker(group)
        dark.panel.appearance = NSAppearance(named: .darkAqua)
        dark.panel.alphaValue = 0
        dark.configure(icon: icon, screen: screen)
        dark.panel.orderFrontRegardless()
        pump()
        try! capture(dark.panel, "dock-callout-dark", .darkAqua)
        dark.dismiss()
        // Use synthetic titles with a real app icon, without querying Finder windows.
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            let sample = DockWindows(app: finder, root: group.root, icon: tile, windows: [
                .init(element: group.windows[0].element, title: "SD", minimized: false, canClose: true),
                .init(element: group.windows[1].element, title: "Winify", minimized: true, canClose: true)
            ], action: .choose, dockTitle: "访达")
            let preview = DockPicker(sample)
            preview.panel.alphaValue = 0
            for (appearance, name) in [(NSAppearance.Name.aqua, "dock-icons"), (.darkAqua, "dock-icons-dark")] {
                preview.panel.appearance = NSAppearance(named: appearance)
                let placement = preview.configure(icon: icon, screen: screen)
                precondition(placement.frame.size == CGSize(width: 146, height: 84 + DockPlacement.tip))
                preview.panel.orderFrontRegardless()
                try! capture(preview.panel, name, appearance)
                preview.dismiss()
                for (hover, suffix) in [(DockHover.row(1), "-hover"), (.close(1), "-close")] {
                    let hovered = preview.configure(icon: icon, screen: screen, hover: hover)
                    precondition(hovered.frame == placement.frame)
                    preview.panel.orderFrontRegardless()
                    try! capture(preview.panel, name + suffix, appearance)
                    preview.dismiss()
                }
            }
        }
        picker.track(CGPoint(x: icon.midX, y: icon.midY))
        picker.track(CGPoint(x: panel.frame.midX, y: panel.frame.midY))
        precondition(panel.isVisible)
        picker.track(CGPoint(x: icon.maxX + 15, y: icon.midY))
        precondition(!panel.isVisible, "Moving to the next tile must close the list immediately")
        precondition(!picker.keepsOpen(at: tileCenter, flags: []))
        print("PASS  repeat ignores only plain clicks on the currently open tile")
        print("PASS  moving into callout keeps it open, another icon closes it immediately")
        let outside = CGPoint(x: layout.frame.midX, y: layout.frame.maxY + 20)
        let inside = CGPoint(x: layout.frame.midX, y: layout.frame.midY)
        let nextTile = CGPoint(x: icon.maxX + 15, y: icon.midY)
        for reduced in [false, true] {
            let fading = DockPicker(group, reduceMotion: reduced)
            let window = fading.panel
            var dismissals = 0
            fading.configure(icon: icon, screen: screen) { _ in dismissals += 1 }
            window.alphaValue = 0.05
            window.orderFrontRegardless()
            let initial = window.alphaValue
            fading.track(outside, now: 1)
            fading.track(outside, now: 1.15)
            precondition(window.isVisible && window.alphaValue == initial)
            fading.track(outside, now: 1.235)
            if reduced {
                precondition(!window.isVisible && dismissals == 1)
                print("PASS  Reduce Motion skips the Dock fade without removing the grace period")
                continue
            }
            precondition(window.isVisible && abs(window.alphaValue / initial - 0.5) < 0.01)
            fading.track(inside, now: 1.24)
            fading.track(inside, now: 2)
            precondition(window.isVisible && window.alphaValue == initial && dismissals == 0)
            fading.track(outside, now: 3)
            fading.track(outside, now: 3.22)
            precondition(window.alphaValue < initial)
            fading.track(nextTile, now: 3.23)
            precondition(!window.isVisible && dismissals == 1)
            fading.configure(icon: icon, screen: screen) { _ in dismissals += 1 }
            window.orderFrontRegardless()
            fading.track(outside, now: 4)
            fading.track(outside, now: 4.30)
            precondition(window.isVisible && window.alphaValue < initial * 0.1)
            fading.track(outside, now: 4.32)
            precondition(!window.isVisible && dismissals == 2 && window.alphaValue == initial)
            print("PASS  natural Dock exit fades, re-entry cancels, another tile interrupts immediately")
        }
        guard let index = group.windows.firstIndex(where: { $0.title == first.title }) else { fatalError() }
        let other = DockPicker(group)
        var selected: DockSelection?
        let view = other.configure(icon: icon, screen: screen) { selected = $0 }
        other.panel.alphaValue = 0
        other.panel.orderFrontRegardless()
        pump()
        let center = DockMetrics.inset + (CGFloat(index) + 0.5) * DockMetrics.line
        // The app icon is part of the row's click target.
        let row = CGPoint(x: DockMetrics.inset + DockMetrics.padding + 8, y: view.frame.height - center)
        func click(_ row: CGPoint, in panel: NSPanel) {
            for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
                let event = NSEvent.mouseEvent(with: type, location: row, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                NSApp.postEvent(event, atStart: true)
            }
            pump()
        }
        let lightX = view.frame.width - DockMetrics.inset - DockMetrics.closeInset - DockMetrics.closeTarget / 2
        click(CGPoint(x: lightX, y: row.y), in: other.panel)
        precondition(selected == nil && other.panel.isVisible, "A hidden close button must not intercept clicks")
        print("PASS  hidden close controls do not respond and hover keeps the same panel geometry")
        click(row, in: other.panel)
        precondition(!other.panel.isVisible, "First click must select a window")
        precondition(selected == .activate(index))
        group.perform(selected!)
        pump()
        precondition(first.isKeyWindow && !second.isKeyWindow)
        print("PASS  native minimize, restore, choose and focus using only test windows")
        second.miniaturize(nil)
        pump()
        let minimized = inspect(.choose)
        // A front-to-back list can reverse even if both windows have the same title.
        let flipped = DockWindows(app: app, root: group.root, icon: tile, windows: group.windows.reversed(),
                                  action: .choose, dockTitle: group.dockTitle)
        precondition(order.arrange(flipped).windows.map(\.title) == [second.title, first.title])
        let reordered = order.arrange(minimized)
        precondition(reordered.windows.map(\.title) == [second.title, first.title])
        precondition(reordered.windows[0].minimized)
        print("PASS  Dock keeps oldest windows at the bottom after focus and minimization")
        let candidates = SwitchWindow.inspect(.current, front: getpid(), deadline: .now() + 1)
        guard let target = candidates.first(where: { $0.title == second.title && $0.minimized }) else {
            fatalError("Minimized window missing from switcher")
        }
        precondition(candidates.contains { $0.title == first.title && $0.focused })
        target.raise()
        pump()
        precondition(!second.isMiniaturized && second.isKeyWindow && !first.isKeyWindow)
        print("PASS  switcher finds and restores the exact minimized window in a multi-window app")

        func clickClose(_ picker: DockPicker, index: Int, beforeClick: () -> Void = {}) {
            let frame = picker.configure(icon: icon, screen: screen, hover: .close(index)) { selection in
                precondition(selection == nil, "Close must never activate a window")
            }.frame
            picker.panel.alphaValue = 0
            if !picker.panel.isVisible { picker.panel.orderFrontRegardless() }
            pump()
            beforeClick()
            let x = frame.width - DockMetrics.inset - DockMetrics.closeInset - DockMetrics.closeTarget / 2
            let y = frame.height - DockMetrics.inset - (CGFloat(index) + 0.5) * DockMetrics.line
            click(CGPoint(x: x, y: y), in: picker.panel)
            pump()
        }
        second.miniaturize(nil)
        pump()
        let third = newWindow(first.title)
        defer { third.close() }
        pump()
        let duplicate = order.arrange(inspect(.choose))
        precondition(duplicate.windows.count == 3 && duplicate.windows.first?.title == third.title)
        precondition(CFEqual(duplicate.windows[2].element, group.windows[1].element))
        final class CancelClose: NSObject, NSWindowDelegate {
            var requests = 0
            func windowShouldClose(_ sender: NSWindow) -> Bool {
                requests += 1
                return false
            }
        }
        let cancel = CancelClose()
        third.delegate = cancel
        // In-process AX calls invoke AppKit directly on the caller's thread.
        // Real Dock targets are external processes using the Dock worker.
        let live = DockPicker(duplicate, worker: .main)
        clickClose(live, index: 0) {
            first.makeKeyAndOrderFront(nil)
            pump()
        }
        precondition(cancel.requests == 1 && third.isVisible && first.isVisible)
        print("PASS  red light respects native cancellation after focus changes")
        third.delegate = nil
        precondition(live.panel.isVisible && live.visibleIndices == [0, 1, 2])
        let originalFrame = live.panel.frame
        clickClose(live, index: 0)
        precondition(live.panel.isVisible && live.visibleIndices == [1, 2])
        precondition(live.panel.frame.width == originalFrame.width && live.panel.frame.minY == originalFrame.minY)
        let above = CGPoint(x: originalFrame.midX, y: originalFrame.maxY - 15)
        live.track(above)
        pump()
        live.track(above)
        precondition(live.panel.isVisible && !live.panel.frame.contains(above))
        print("PASS  picker remains open when removing the top row leaves the pointer outside")
        precondition(first.isVisible && second.isMiniaturized && !third.isVisible, "Must target the exact background window")
        duplicate.perform(.close(0))
        pump()
        precondition(first.isVisible && second.isMiniaturized)
        print("PASS  red light closes only the targeted same-title background window and ignores stale clicks")
        // The picker itself is an extra AX window in this process. Verify
        // the surviving row against the original snapshot used for clicks.
        precondition(second.isMiniaturized && duplicate.windows[live.visibleIndices[0]].minimized)
        clickClose(live, index: 0)
        precondition(first.isVisible && !second.isVisible && !second.isMiniaturized)
        precondition(live.panel.isVisible && live.visibleIndices == [2])
        precondition(!live.consumesClick(at: tileCenter, flags: []))
        print("PASS  red light closes the minimized test window and keeps the last row visible")
        clickClose(live, index: 0)
        precondition(!first.isVisible && !live.panel.isVisible)
        print("PASS  picker dismisses only after the final window closes")
    }
}
