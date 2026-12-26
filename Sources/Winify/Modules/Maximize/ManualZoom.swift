import AppKit
import ApplicationServices
import os

struct ZoomFrames {
    let original: CGRect
    let expanded: CGRect

    enum Decision: Equatable {
        case wait, invalidate, restore(CGRect)
    }

    // The original mouse-down reaches the application unchanged. Only a real
    // translation of the managed window in the pointer's direction can qualify.
    func decision(down: CGPoint, pointer: CGPoint, frame: CGRect) -> Decision {
        guard abs(frame.width - expanded.width) <= 2,
              abs(frame.height - expanded.height) <= 2 else { return .invalidate }
        let dx = frame.minX - expanded.minX, dy = frame.minY - expanded.minY
        let px = pointer.x - down.x, py = pointer.y - down.y
        guard max(abs(dx), abs(dy)) >= 4, max(abs(px), abs(py)) >= 4,
              dx * px + dy * py > 0, expanded.contains(down) else { return .wait }
        let fraction = (down.x - expanded.minX) / expanded.width
        let offsetY = min(down.y - expanded.minY, original.height / 2)
        let origin = CGPoint(x: (pointer.x - fraction * original.width).rounded(),
                             y: (pointer.y - offsetY).rounded())
        return .restore(CGRect(origin: origin, size: original.size))
    }

    // The first AX read can arrive after the system has already moved the
    // window. Accept that motion only when it follows this press.
    func canStart(down: CGPoint, pointer: CGPoint, current: CGRect) -> Bool {
        if WindowLayout.matches(current, expanded) { return true }
        guard abs(current.width - expanded.width) <= 2,
              abs(current.height - expanded.height) <= 2 else { return false }
        let dx = current.minX - expanded.minX, dy = current.minY - expanded.minY
        let px = pointer.x - down.x, py = pointer.y - down.y
        return dx * px + dy * py > 0 && abs(dx) <= abs(px) + 3 && abs(dy) <= abs(py) + 3
    }

    // Local Fill/Untile observations: halfway near 75 ms, 90% near 155 ms.
    // Approximate the damped motion and trim the very slow final 1%.
    static let duration: TimeInterval = 0.25

    // Keep deadlines on the original timeline even after a late AX write.
    static func nextFrame(after elapsed: TimeInterval, interval: TimeInterval) -> TimeInterval {
        min(duration, (floor(elapsed / interval) + 1) * interval)
    }

    static func interpolate(_ a: CGRect, _ b: CGRect, progress: Double) -> CGRect {
        let t = min(1, max(0, progress))
        let amount = (1 - exp(-5.0 * pow(t, 1.65))) / (1 - exp(-5.0))
        return blend(a, b, amount: amount)
    }

    static func blend(_ a: CGRect, _ b: CGRect, amount t: Double) -> CGRect {
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { (x + (y - x) * t).rounded() }
        return CGRect(x: mix(a.minX, b.minX), y: mix(a.minY, b.minY),
                      width: mix(a.width, b.width), height: mix(a.height, b.height))
    }
}

// Interpolate relative to the grab point. Pointer movement must translate the
// entire animation without easing or restarting its clock.
struct DragRestore {
    static let duration: TimeInterval = 0.20
    let start: CGRect
    let end: CGRect
    let grab: CGPoint
    let began: TimeInterval
    var releasedAt: CGPoint?

    func sample(now: TimeInterval, pointer: CGPoint) -> (frame: CGRect, finished: Bool) {
        let t = min(1, max(0, (now - began) / Self.duration))
        let rect = ZoomFrames.blend(start, end, amount: t * t * (3 - 2 * t))
        let location = releasedAt ?? pointer
        return (rect.offsetBy(dx: (location.x - grab.x).rounded(),
                              dy: (location.y - grab.y).rounded()), t >= 1)
    }
}

// Used only for windows without a native Fill command. All state and AX work
// live on GreenResize, never on the mouse event tap or the main thread.
final class ManualZoom {
    private struct Entry {
        let window: AXUIElement
        let pid: pid_t
        let frames: ZoomFrames
        let frameInterval: TimeInterval
        let reduceMotion: Bool
    }

    private let log = Logger(subsystem: "io.github.candy13-gh.Winify", category: "Maximize")
    private var entries: [Entry] = []
    private var timer: DispatchSourceTimer?
    private var restoring: (window: AXUIElement, motion: DragRestore)?

    static func writable(_ window: AXUIElement) -> Bool {
        for key in [kAXSizeAttribute, kAXPositionAttribute] {
            var allowed = DarwinBoolean(false)
            guard AXUIElementIsAttributeSettable(window, key as CFString, &allowed) == .success,
                  allowed.boolValue else { return false }
        }
        return true
    }

    private static func focused(_ window: AXUIElement, pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.04)
        return NativeTiling.focused(window, in: app) && !GreenButton.isFullScreen(window)
    }

    @discardableResult
    static func apply(_ frame: CGRect, to window: AXUIElement) -> Bool {
        var size = frame.size, origin = frame.origin
        guard let s = AXValueCreate(.cgSize, &size), let p = AXValueCreate(.cgPoint, &origin),
              AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s) == .success
        else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, p) == .success
    }

    // A short, time-based animation. Skip missed frames on slow AX clients.
    // This dedicated serial queue also orders a second green click after the first.
    static func resize(_ window: AXUIElement, from start: CGRect, to end: CGRect,
                       frameInterval: TimeInterval, reduceMotion: Bool, active: () -> Bool) -> CGRect? {
        let begin = ProcessInfo.processInfo.systemUptime
        while !reduceMotion && active() {
            let elapsed = ProcessInfo.processInfo.systemUptime - begin
            let remaining = ZoomFrames.nextFrame(after: elapsed, interval: frameInterval) - elapsed
            if remaining > 0 { Thread.sleep(forTimeInterval: remaining) }
            let now = ProcessInfo.processInfo.systemUptime
            let fraction = (now - begin) / ZoomFrames.duration
            if fraction >= 1 || !active() { break }
            let frame = ZoomFrames.interpolate(start, end, progress: fraction)
            if !apply(frame, to: window) { break }
        }
        guard active() else { return nil }
        apply(end, to: window)
        // AppKit may clamp the first size to the space below the old origin.
        if let actual = GreenButton.frame(of: window), !WindowLayout.matches(actual, end), active() {
            apply(end, to: window)
        }
        return GreenButton.frame(of: window)
    }

    func restoreIfManaged(_ window: AXUIElement, current: CGRect, frameInterval: TimeInterval,
                          reduceMotion: Bool, active: () -> Bool) -> Bool {
        guard let i = entries.firstIndex(where: { CFEqual($0.window, window) }) else { return false }
        let entry = entries[i]
        guard WindowLayout.matches(current, entry.frames.expanded) else {
            entries.remove(at: i)
            return false
        }
        guard active(), Self.focused(window, pid: entry.pid) else { return true }
        if let actual = Self.resize(window, from: current, to: entry.frames.original,
                                    frameInterval: frameInterval, reduceMotion: reduceMotion, active: active),
           !WindowLayout.matches(actual, current) {
            entries.remove(at: i)
        }
        return true
    }

    func expand(_ window: AXUIElement, from start: CGRect, on display: WindowLayout.Display,
                reduceMotion: Bool, active: () -> Bool) -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success, GreenButton.externalPID(Int64(pid)) != nil,
              Self.writable(window), Self.focused(window, pid: pid), active(),
              let latest = GreenButton.frame(of: window), WindowLayout.matches(start, latest)
        else { return false }
        guard let actual = Self.resize(window, from: start, to: display.visible, frameInterval: display.frameInterval,
                                       reduceMotion: reduceMotion, active: active) else { return true }
        guard actual.width > start.width + 2 || actual.height > start.height + 2 else {
            if !WindowLayout.matches(actual, start), active() { Self.apply(start, to: window) }
            return true
        }
        if entries.count >= 128 { entries.removeFirst() }
        entries.append(Entry(window: window, pid: pid, frames: ZoomFrames(original: start, expanded: actual),
                             frameInterval: display.frameInterval, reduceMotion: reduceMotion))
        log.info("Manual fill recorded")
        return true
    }

    func stopWatching() {
        timer?.cancel()
        timer = nil
        restoring = nil
    }

    func release(at point: CGPoint) {
        guard restoring != nil else { stopWatching(); return }
        // A short flick can end before the animation. Finish at the drop point,
        // ignoring subsequent motion of the now-free pointer.
        restoring?.motion.releasedAt = point
    }

    func beginPress() {
        // Finish a short flick before a new click can take over the window.
        if let (window, motion) = restoring, let point = motion.releasedAt {
            Self.apply(motion.sample(now: .infinity, pointer: point).frame, to: window)
        }
        stopWatching()
    }

    private func tickRestore() {
        guard let (window, motion) = restoring else { return }
        let point = motion.releasedAt ?? CGEvent(source: nil)?.location ?? motion.grab
        if motion.releasedAt == nil && !Self.held() { release(at: point) }
        let sample = motion.sample(now: ProcessInfo.processInfo.systemUptime, pointer: point)
        let success = Self.apply(sample.frame, to: window)
        if sample.finished || !success {
            stopWatching()
            log.info("Drag restore animation finished: \(success, privacy: .public)")
        }
    }

    // WindowServer can report movement before the application's AX frame is
    // updated. Read only the window under this mouse-down and check its owner.
    static func bounds(id: CGWindowID, pid: pid_t) -> CGRect? {
        guard let window = WindowLayout.ServerWindow.lookup(id), window.owner == pid else { return nil }
        return window.bounds
    }

    func watch(pid: pid_t, id: CGWindowID, down: CGPoint, queue: DispatchQueue,
               active: @escaping () -> Bool) {
        stopWatching()
        guard entries.contains(where: { $0.pid == pid && $0.frames.expanded.contains(down) }),
              active(), Self.held() else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.035)
        guard let focused = GreenButton.element(app, kAXFocusedWindowAttribute, pid: pid)
                ?? GreenButton.element(app, kAXMainWindowAttribute, pid: pid),
              let i = entries.firstIndex(where: { $0.pid == pid && CFEqual($0.window, focused) })
        else { return }
        let entry = entries[i]
        guard entry.frames.expanded.contains(down), let current = GreenButton.frame(of: focused) else { return }
        guard let pointer = CGEvent(source: nil)?.location,
              entry.frames.canStart(down: down, pointer: pointer, current: current) else {
            entries.remove(at: i)
            return
        }
        let server = Self.bounds(id: id, pid: pid)
        if let server, !entry.frames.canStart(down: down, pointer: pointer, current: server) { return }
        let useServer = server != nil
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            guard active() else { self.stopWatching(); return }
            if self.restoring != nil { self.tickRestore(); return }
            guard Self.held(),
                  let point = CGEvent(source: nil)?.location else { self.stopWatching(); return }
            guard max(abs(point.x - down.x), abs(point.y - down.y)) >= 4 else { return }
            guard let frame = useServer ? Self.bounds(id: id, pid: pid) : GreenButton.frame(of: entry.window)
            else { self.stopWatching(); return }
            switch entry.frames.decision(down: down, pointer: point, frame: frame) {
            case .wait: return
            case .invalidate:
                self.stopWatching()
                self.entries.removeAll { CFEqual($0.window, entry.window) }
            case .restore(let rect):
                guard Self.focused(entry.window, pid: pid), active(), Self.held() else {
                    self.stopWatching()
                    return
                }
                self.entries.removeAll { CFEqual($0.window, entry.window) }
                if entry.reduceMotion {
                    self.stopWatching()
                    Self.apply(rect, to: entry.window)
                } else {
                    // Increase the sampling rate only during the animation.
                    // Ordinary clicks and long presses keep the cheaper poll.
                    let interval = DispatchTimeInterval.nanoseconds(Int((entry.frameInterval * 1e9).rounded()))
                    self.timer?.schedule(deadline: .now() + interval, repeating: interval, leeway: .microseconds(500))
                    self.restoring = (entry.window, DragRestore(start: frame, end: rect, grab: point,
                                                               began: ProcessInfo.processInfo.systemUptime))
                }
            }
        }
        timer = source
        source.resume()
    }

    private static func held() -> Bool {
        CGEventSource.buttonState(.combinedSessionState, button: .left)
    }
}
