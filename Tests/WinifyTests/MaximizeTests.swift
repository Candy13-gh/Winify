import AppKit
import ApplicationServices

extension AutoQuitTests {
    static func checkMaximize(_ modules: WinifyModules, defaults: UserDefaults) {
        for target in [Int64(getpid()), 0, -1, Int64.max] {
            precondition(GreenButton.externalPID(target) == nil)
        }
        precondition(GreenButton.externalPID(1) == 1)
        precondition(GreenButton.hit(at: .zero, pid: getpid()) == nil)
        print("PASS  local and unknown processes never enter AX hit testing")
        let frame = CGRect(x: -850, y: 50, width: 620, height: 420)
        let titlePoint = CGPoint(x: -788, y: 66)
        let external: pid_t = getpid() + 1
        let visible = WindowLayout.ServerWindow(owner: external, bounds: frame, normal: true)
        precondition(GreenButton.owner(at: titlePoint, window: visible) == external)
        precondition(GreenButton.owner(at: .zero, window: visible) == nil)
        precondition(GreenButton.owner(at: CGPoint(x: frame.midX, y: frame.midY), window: visible) == nil)
        precondition(GreenButton.owner(at: titlePoint, window: .init(owner: external, bounds: frame, normal: false)) == nil)
        precondition(GreenButton.owner(at: titlePoint, window: .init(owner: getpid(), bounds: frame, normal: true)) == nil)
        precondition(GreenButton.owner(at: titlePoint, window: nil) == nil)
        precondition(GreenButton.press(at: titlePoint, eventPID: nil, window: nil) == nil)
        print("PASS  window owner recovery limited to external, visible normal title bars")
        ModuleID.maximize.setAdded(true, in: modules)
        precondition(ModuleID.added(in: modules) == [.maximize])
        precondition(!ModuleID.maximize.ready(in: modules) && Maximize(defaults: defaults).enabled)
        ModuleID.maximize.setAdded(false, in: modules)
        precondition(!Maximize(defaults: defaults).enabled && ModuleID.added(in: modules).isEmpty)
        precondition(GreenButton.accepts([]) && GreenButton.accepts(.maskAlphaShift))
        for flag in [CGEventFlags.maskAlternate, .maskCommand, .maskControl, .maskShift, .maskSecondaryFn] {
            precondition(!GreenButton.accepts(flag))
        }
        for subrole in [kAXFullScreenButtonSubrole, kAXZoomButtonSubrole] {
            precondition(GreenButton.isGreen(role: kAXButtonRole, subrole: subrole, enabled: true))
            precondition(!GreenButton.isGreen(role: kAXButtonRole, subrole: subrole, enabled: false))
        }
        for subrole in [kAXCloseButtonSubrole, kAXMinimizeButtonSubrole, "AXUnknown"] {
            precondition(!GreenButton.isGreen(role: kAXButtonRole, subrole: subrole, enabled: true))
        }
        print("PASS  green button module persistence, permission gate, button identity and modifier passthrough")
        let primary = WindowLayout.Display(bounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                            visible: CGRect(x: 0, y: 32, width: 1440, height: 810),
                                            minimumRefreshInterval: 1.0 / 120)
        let left = WindowLayout.Display(bounds: CGRect(x: -1200, y: -100, width: 1200, height: 1000),
                                         visible: CGRect(x: -1150, y: -74, width: 1150, height: 974),
                                         minimumRefreshInterval: 1.0 / 60)
        let screens = [primary, left]
        precondition(WindowLayout.convert(CGRect(x: -1150, y: 0, width: 1150, height: 974),
                                           primaryTop: 900) == left.visible)
        let original = CGRect(x: 300, y: 120, width: 600, height: 420)
        let primaryTarget = WindowLayout.destination(for: original, on: screens)
        let leftTarget = WindowLayout.destination(for: original.offsetBy(dx: -800, dy: 0), on: screens)
        precondition(primaryTarget?.visible == primary.visible && primaryTarget?.frameInterval == 1.0 / 120)
        precondition(leftTarget?.visible == left.visible && leftTarget?.frameInterval == 1.0 / 60)
        precondition(WindowLayout.destination(for: original, on: []) == nil)
        for interval in [0, -1, Double.nan, .infinity, 1.0 / 144] {
            let display = WindowLayout.Display(bounds: primary.bounds, visible: primary.visible,
                                               minimumRefreshInterval: interval)
            precondition(display.frameInterval == 1.0 / 120)
        }
        for fps in [60.0, 90.0, 120.0] {
            let interval = 1 / fps
            var elapsed = 0.0
            var frames = 0
            while elapsed < ZoomFrames.duration {
                let next = ZoomFrames.nextFrame(after: elapsed, interval: interval)
                precondition(next > elapsed && next <= ZoomFrames.duration)
                frames += 1
                elapsed = next + 0.001 // Simulated AX work between deadlines.
            }
            precondition(frames == Int(ceil(fps * ZoomFrames.duration)))
            precondition(ZoomFrames.nextFrame(after: 3.5 * interval, interval: interval) == 4 * interval)
            precondition(ZoomFrames.nextFrame(after: 0.30, interval: interval) == ZoomFrames.duration)
        }
        print("PASS  60/90/120 Hz zoom deadlines, mixed screens, invalid refresh rates and skipped frames")
        precondition(NativeTiling.command(frame: primary.visible, visible: primary.visible) == .restore)
        precondition(NativeTiling.command(frame: left.visible.insetBy(dx: 8, dy: 8), visible: left.visible) == .restore)
        precondition(NativeTiling.command(frame: original, visible: primary.visible) == .fill)
        precondition(NativeTiling.command(frame: primary.visible.offsetBy(dx: 40, dy: 0), visible: primary.visible) == .fill)
        precondition(NativeTiling.menuCommand(identifier: "_zoomFill:", title: nil) == .fill)
        precondition(NativeTiling.menuCommand(identifier: "_zoomUntile:", title: nil) == .restore)
        precondition(NativeTiling.menuCommand(identifier: nil, title: "填充") == .fill)
        precondition(NativeTiling.menuCommand(identifier: nil, title: "恢复上一个大小") == .restore)
        precondition(NativeTiling.menuCommand(identifier: "performZoom:", title: "缩放") == nil)
        precondition(NativeTiling.menuCommand(identifier: "makeKeyAndOrderFront:", title: "填充") == nil)
        precondition(NativeTiling.menuCommand(identifier: "toggleFullScreen:", title: "进入全屏幕") == nil)
        print("PASS  native Fill and Return to Previous Size, tiled margins, no Zoom or Full Screen")
        let desktop = CGRect(x: 0, y: 32, width: 1920, height: 969)
        let settings = CGRect(x: 470, y: 150, width: 740, height: 631)
        let expanded = CGRect(x: 470, y: 32, width: 740, height: 969)
        precondition(NativeTiling.command(frame: expanded, visible: desktop, zoomOnly: true) == .restore)
        precondition(NativeTiling.command(frame: expanded, visible: desktop) == .fill)
        let history = WindowHistory(queue: .main)
        let a = AXUIElementCreateApplication(getpid()), b = AXUIElementCreateSystemWide()
        let first = history.state(for: a), second = history.state(for: b)
        let fill = first.sent(.fill, from: settings)
        precondition(first.command(frame: settings, visible: desktop) == .restore)
        precondition(first.restoreTarget(for: expanded, screen: desktop) == nil)
        first.settled(fill, at: expanded)
        precondition(first.restoreTarget(for: expanded, screen: desktop) == settings)
        precondition(first.restoreTarget(for: expanded, screen: left.bounds) == nil)
        precondition(first.restoreTarget(for: settings, screen: desktop) == nil)
        precondition(second.restoreTarget(for: expanded, screen: desktop) == nil)
        precondition(history.state(for: a).command(frame: expanded, visible: desktop) == .restore)
        precondition(second.command(frame: expanded, visible: desktop) == .fill)
        let restore = first.sent(.restore, from: expanded)
        first.settled(fill, at: expanded)
        first.settled(restore, at: settings)
        precondition(first.restoreTarget(for: expanded, screen: desktop) == nil)
        print("PASS  only a settled, unchanged Fill has an exact click restore target on the same screen")
        precondition(first.command(frame: settings, visible: desktop) == .fill)
        let constrained = expanded.insetBy(dx: 32, dy: 40)
        first.settled(first.sent(.fill, from: settings), at: constrained)
        precondition(first.command(frame: constrained, visible: desktop) == .restore)
        precondition(first.command(frame: settings, visible: desktop) == .fill)
        precondition(first.command(frame: constrained, visible: desktop) == .fill)
        second.settled(second.sent(.fill, from: original), at: original)
        precondition(second.command(frame: original, visible: desktop) == .fill)
        print("PASS  fixed-width Settings and size-limited windows restore, manual drag resets, independent states")
        let zoom = ZoomFrames(original: original, expanded: primary.visible)
        let down = CGPoint(x: 1080, y: 48)
        let point = CGPoint(x: 1100, y: 100)
        let moved = primary.visible.offsetBy(dx: 20, dy: 52)
        precondition(zoom.canStart(down: down, pointer: point, current: moved))
        precondition(!zoom.canStart(down: down, pointer: down, current: moved))
        precondition(!zoom.canStart(down: down, pointer: point, current: moved.offsetBy(dx: 50, dy: 0)))
        precondition(zoom.decision(down: down, pointer: point, frame: primary.visible) == .wait)
        precondition(zoom.decision(down: down, pointer: down, frame: moved) == .wait)
        precondition(zoom.decision(down: down, pointer: point, frame: primary.visible.offsetBy(dx: 2, dy: 1)) == .wait)
        precondition(zoom.decision(down: down, pointer: point, frame: primary.visible.offsetBy(dx: -20, dy: -52)) == .wait)
        precondition(zoom.decision(down: down, pointer: point, frame: moved.insetBy(dx: 6, dy: 0)) == .invalidate)
        precondition(zoom.decision(down: down, pointer: point, frame: moved) ==
                     .restore(CGRect(x: 650, y: 84, width: 600, height: 420)))
        let destination = CGRect(x: 650, y: 84, width: 600, height: 420)
        var motion = DragRestore(start: moved, end: destination, grab: point, began: 0)
        precondition(motion.sample(now: 0, pointer: point).frame == moved)
        var last = moved
        for i in 1...10 {
            let cursor = CGPoint(x: point.x - CGFloat(i * 8), y: point.y + CGFloat(i * 2))
            let step = motion.sample(now: Double(i) / 10 * DragRestore.duration, pointer: cursor)
            precondition(step.finished == (i == 10))
            precondition(step.frame.width < last.width && step.frame.height < last.height)
            precondition(abs(step.frame.minX + step.frame.width * 0.75 - cursor.x) <= 1)
            precondition(step.frame.minY + 16 == cursor.y)
            last = step.frame
        }
        precondition(last == destination.offsetBy(dx: -80, dy: 20))
        motion.releasedAt = CGPoint(x: point.x - 80, y: point.y + 20)
        let afterRelease = motion.sample(now: 0.10, pointer: .zero)
        precondition(!afterRelease.finished && afterRelease.frame.width > destination.width)
        precondition(motion.sample(now: 0.35, pointer: .zero).frame == last)
        print("PASS  drag restore tracks the grab point, eases size and stays at the drop point after release")
        let other = ZoomFrames(original: original, expanded: left.visible)
        precondition(other.decision(down: CGPoint(x: -575, y: -60), pointer: CGPoint(x: -530, y: 14),
                                    frame: left.visible.offsetBy(dx: 45, dy: 74)) ==
                     .restore(CGRect(x: -830, y: 0, width: 600, height: 420)))
        let travel = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        func progress(_ seconds: Double) -> Double {
            ZoomFrames.interpolate(.zero, travel, progress: seconds / ZoomFrames.duration).width / 1000
        }
        precondition((0.47...0.53).contains(progress(0.075)))
        precondition((0.87...0.93).contains(progress(0.155)))
        precondition(progress(0.25) == 1 && progress(0) == 0)
        print("PASS  manual animation timing tracks local native halfway and 90% points")
        let mid = ZoomFrames.interpolate(original, primary.visible, progress: 0.5)
        precondition(original.width < mid.width && mid.width < primary.visible.width)
        precondition(ZoomFrames.interpolate(original, primary.visible, progress: 1) == primary.visible)
        print("PASS  manual zoom drag anchor, secondary screen, resize invalidation and stationary content")
        let music = CGRect(x: -1120, y: 80, width: 1067, height: 752)
        func light(_ x: CGFloat, _ y: CGFloat, _ id: String = "com.netease.163music",
                   standard: Bool = true, frame: CGRect = music) -> Bool {
            GreenButton.musicLight(bundleID: id, standard: standard, frame: frame,
                                   at: CGPoint(x: frame.minX + x, y: frame.minY + y)) != nil
        }
        precondition(light(56, 16) && light(60, 13) && light(56, 16, frame: desktop))
        precondition(!light(16, 16) && !light(36, 16) && !light(56, 27) && !light(56, 16, "other"))
        precondition(!light(56, 16, standard: false) && !light(56, 16, frame: CGRect(x: 0, y: 0, width: 380, height: 150)))
        print("PASS  NeteaseMusic green circle on multiple displays, excludes close, minimize, mini player and other apps")
    }

    @MainActor static func checkManualZoom() {
        let w = NSWindow(contentRect: NSRect(x: 50, y: 100, width: 540, height: 310),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Winify manual zoom test"
        w.isReleasedWhenClosed = false
        w.alphaValue = 0.03
        w.center()
        w.orderFrontRegardless()
        defer { w.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let app = AXUIElementCreateApplication(getpid())
        var list: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list)
        guard status == .success,
              let windows = list as? [AXUIElement],
              let window = windows.first(where: {
                  var title: CFTypeRef?
                  return AXUIElementCopyAttributeValue($0, kAXTitleAttribute as CFString, &title) == .success
                      && (title as? String) == w.title
              }),
              let start = GreenButton.frame(of: window),
              let display = WindowLayout.destination(for: start, on: WindowLayout.displays())
        else { fatalError("Missing test window, AX status \(status.rawValue), count \((list as? [AXUIElement])?.count ?? -1)") }
        let target = display.visible
        precondition(WindowLayout.matches(start, WindowLayout.convert(w.frame, primaryTop: NSScreen.screens[0].frame.maxY)))
        // An inactive window and its sibling have the same PID. Switching
        // applications alone is not enough to route the next menu action.
        let sibling = NSWindow(contentRect: NSRect(x: 60, y: 70, width: 280, height: 160),
                               styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        sibling.isReleasedWhenClosed = false
        sibling.alphaValue = 0.03
        sibling.title = "Winify focus test"
        defer { sibling.close() }
        // Dispatch application activation events during this synchronous test.
        func waitForKey(_ target: NSWindow) {
            let deadline = Date().addingTimeInterval(0.8)
            while !target.isKeyWindow, Date() < deadline {
                if let event = NSApp.nextEvent(matching: .any, until: deadline, inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
            }
        }
        let button = GreenButton(window: window, bounds: .zero, control: nil, zoomOnly: false)
        let initial = GreenPress(button: button, pid: getpid())
        let wasInactive = !NSApp.isActive
        initial.prepare()
        waitForKey(w)
        precondition(w.isKeyWindow && initial.ready(active: { true }), "Test application did not receive focus")
        if wasInactive {
            precondition(initial.raised)
            print("PASS  green press activates the inactive test app")
        }
        sibling.makeKeyAndOrderFront(nil)
        waitForKey(sibling)
        precondition(sibling.isKeyWindow)
        let press = GreenPress(button: button, pid: getpid())
        precondition(!NativeTiling.focused(window, in: app))
        press.prepare()
        waitForKey(w)
        precondition(press.raised && press.ready(active: { true }) && w.isKeyWindow,
                     "Background green focus: app=\(NSApp.isActive), key=\(w.isKeyWindow), main=\(w.isMainWindow)")
        let foreground = GreenPress(button: button, pid: getpid())
        foreground.prepare()
        precondition(!foreground.raised && foreground.ready(active: { true }))
        precondition(!foreground.ready(active: { false }))
        sibling.makeKeyAndOrderFront(nil)
        waitForKey(sibling)
        precondition(!foreground.ready(active: { true }))
        sibling.orderOut(nil)
        w.makeKeyAndOrderFront(nil)
        print("PASS  green press focuses a background window, preserves current focus and detects switched targets")
        final class ResizeCounter: NSObject, NSWindowDelegate {
            var count = 0
            func windowDidResize(_ notification: Notification) { count += 1 }
        }
        func measure(from: CGRect, to: CGRect, interval: TimeInterval) -> CGRect {
            let counter = ResizeCounter()
            w.delegate = counter
            defer { w.delegate = nil }
            let began = ProcessInfo.processInfo.systemUptime
            let actual = ManualZoom.resize(window, from: from, to: to, frameInterval: interval,
                                           reduceMotion: false, active: { true })!
            let ms = Int((ProcessInfo.processInfo.systemUptime - began) * 1000)
            print("Zoom target \(Int((1 / interval).rounded())) Hz, \(counter.count) resize notifications in \(ms) ms")
            return actual
        }
        let actual = measure(from: start, to: target, interval: display.frameInterval)
        precondition(WindowLayout.matches(actual, target), "Manual fill: \(actual) vs \(target)")
        let highRate = measure(from: actual, to: start, interval: 1.0 / 120)
        precondition(WindowLayout.matches(highRate, start))
        let refilled = ManualZoom.resize(window, from: highRate, to: target, frameInterval: display.frameInterval,
                                         reduceMotion: true, active: { true })!
        precondition(WindowLayout.matches(refilled, actual))
        let down = CGPoint(x: actual.midX, y: actual.minY + 16)
        let pointer = CGPoint(x: down.x, y: down.y + 50)
        let sample = ZoomFrames(original: start, expanded: actual)
        guard case .restore(let anchor) = sample.decision(down: down, pointer: pointer,
                                                         frame: actual.offsetBy(dx: 0, dy: 50)) else {
            fatalError("Expected a drag restore")
        }
        var motion = DragRestore(start: actual.offsetBy(dx: 0, dy: 50), end: anchor, grab: pointer, began: 0)
        var widths = [CGFloat]()
        for i in 1...10 {
            if i == 6 { motion.releasedAt = pointer }
            let cursor = i < 6 ? pointer : .zero
            let step = motion.sample(now: Double(i) / 10 * DragRestore.duration, pointer: cursor)
            precondition(ManualZoom.apply(step.frame, to: window))
            RunLoop.main.run(until: Date().addingTimeInterval(DragRestore.duration / 10))
            widths.append(GreenButton.frame(of: window)!.width)
        }
        precondition(Set(widths).count >= 6 && widths == widths.sorted(by: >), "Drag widths: \(widths)")
        precondition(WindowLayout.matches(GreenButton.frame(of: window)!, anchor))
        print("PASS  intermediate AX drag restore widths and early release: \(widths)")
        let restored = ManualZoom.resize(window, from: anchor, to: start, frameInterval: display.frameInterval,
                                         reduceMotion: true, active: { true })!
        precondition(WindowLayout.matches(restored, start))
        precondition(ManualZoom.resize(window, from: start, to: target, frameInterval: display.frameInterval,
                                       reduceMotion: false, active: { false }) == nil)
        precondition(WindowLayout.matches(GreenButton.frame(of: window)!, start))
        print("PASS  real AX animation, reduced motion restore and cancelled resize on test window")
    }

    @MainActor static func checkLocalGreenButton(_ panel: NSWindow) {
        guard let window = panel as? WinifyWindow else { fatalError("Expected local window") }
        let enabled = window.maximizeEnabled
        let alpha = window.alphaValue
        window.alphaValue = 0
        window.maximizeEnabled = { true }
        window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil)
            window.maximizeEnabled = enabled
            window.alphaValue = alpha
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        guard let screen = window.screen, let button = window.standardWindowButton(.zoomButton),
              button.isEnabled else { fatalError("Missing green button") }
        let original = window.frame
        let visible = screen.visibleFrame
        func center() -> CGPoint {
            button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        }
        func finishAnimation(_ delay: TimeInterval = 0.5) {
            RunLoop.main.run(until: Date().addingTimeInterval(delay))
        }
        let supportsNative = window.responds(to: NSSelectorFromString(NativeTiling.fill.rawValue))
            && window.responds(to: NSSelectorFromString(NativeTiling.restore.rawValue))
        guard #available(macOS 15, *), supportsNative else { return }
        for iteration in 0..<3 {
            click(window, at: center(), keepOpen: true)
            // Cover both a quick reversal and a fully settled system Fill.
            finishAnimation(iteration == 0 ? 0.5 : 0.8)
            precondition(NativeTiling.command(frame: window.frame, visible: visible) == .restore && !window.styleMask.contains(.fullScreen))
            click(window, at: center(), keepOpen: true)
            finishAnimation()
            precondition(WindowLayout.matches(window.frame, original), "Iteration \(iteration) restored \(window.frame), expected \(original)")
            if iteration > 0 {
                let stopped = window.frame
                finishAnimation(0.30)
                precondition(stopped == window.frame, "Late frame change from \(stopped) to \(window.frame)")
            }
        }
        // Fill through Winify, then ask AppKit alone to undo the tile. This
        // fails when Winify merely writes a frame that looks maximized.
        click(window, at: center(), keepOpen: true)
        finishAnimation(0.8)
        precondition(NativeTiling.restore.perform(on: window))
        finishAnimation(0.8)
        precondition(WindowLayout.matches(window.frame, original), "System restore \(window.frame), expected \(original)")
        precondition(NativeTiling.fill.perform(on: window))
        finishAnimation(0.8)
        click(window, at: center(), keepOpen: true)
        finishAnimation(0.8)
        precondition(WindowLayout.matches(window.frame, original), "Green restore \(window.frame), expected \(original)")
        print("PASS  system restore undoes a green-button fill, green button undoes a system fill")
        print("PASS  native Winify title-bar green button maximizes and restores three times during SwiftUI layout")
        let size = NSSize(width: 740, height: min(631, visible.height - 120))
        let constrained = WinifyWindow(contentRect: NSRect(origin: .zero, size: size),
                                       styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                       backing: .buffered, defer: false)
        constrained.maximizeEnabled = { true }
        constrained.minSize = NSSize(width: size.width, height: 280)
        constrained.maxSize = NSSize(width: size.width, height: 4000)
        constrained.alphaValue = 0
        constrained.center()
        constrained.makeKeyAndOrderFront(nil)
        defer { constrained.orderOut(nil) }
        finishAnimation()
        let normal = constrained.frame
        func clickGreen() {
            let light = constrained.standardWindowButton(.zoomButton)!
            let point = light.convert(CGPoint(x: light.bounds.midX, y: light.bounds.midY), to: nil)
            click(constrained, at: point, keepOpen: true)
            finishAnimation()
        }
        clickGreen()
        precondition(abs(constrained.frame.width - normal.width) < 2 && constrained.frame.height > normal.height,
                     "normal \(normal), filled \(constrained.frame), limit \(constrained.maxSize)")
        clickGreen()
        precondition(WindowLayout.matches(constrained.frame, normal), "restore \(constrained.frame), expected \(normal)")
        print("PASS  native fixed-width AppKit window restores via green button after height-only fill")
    }
}
