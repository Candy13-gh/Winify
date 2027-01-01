import CoreGraphics
import Foundation

// Isolate simulated trackpad scrolling and the plain pixel fallback from desktop scrolling.
final class MirrorScroll {
    static let bundleID = "com.apple.ScreenContinuity"
    static let interval: TimeInterval = 1.0 / 60
    static let tickWindow = 0.160
    let pid: pid_t
    private let point: CGPoint
    private let flags: CGEventFlags
    private let x: Int
    private let y: Int
    private let amount: Int
    private let peak: Double
    private var lastTick: TimeInterval
    private var gaps = [tickWindow]
    private let steps: Int
    private var remaining = 0
    private var frames = 0
    private let gesture: MirrorGesture?
    var simulating: Bool { gesture != nil }
    var finished: Bool { gesture?.finished ?? (frames == 0) }

    static func targets(_ event: CGEvent, pid: pid_t) -> Bool {
        pid > 0 && event.getIntegerValueField(.eventTargetUnixProcessID) == Int64(pid)
    }

    init?(pid: pid_t, event: CGEvent, x: Int, y: Int, settings: MouseSettings, reduced: Bool,
          screenSpan: Double? = nil, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard Self.targets(event, pid: pid) else { return nil }
        self.pid = pid
        self.x = x
        self.y = y
        point = event.location
        flags = event.flags
        let immediate = reduced || settings.smoothness == .off
        if settings.simulateTrackpad {
            guard let pad = MirrorGesture(point: point, flags: flags, x: x, y: y,
                                          duration: immediate ? 0 : 0.220) else { return nil }
            gesture = pad
        } else { gesture = nil }
        let pixels: Int
        switch settings.action(flags) {
        case .precise: pixels = 1
        case .fast: pixels = 360
        default:
            switch settings.smoothness {
            case .off: pixels = 75
            case .regular: pixels = settings.simulateTrackpad ? 90 : 150
            case .high: pixels = settings.simulateTrackpad ? 120 : 210
            }
        }
        amount = max(1, Int(Double(pixels) * settings.speed))
        lastTick = event.timestamp == 0 ? now : Double(event.timestamp) / 1e9
        let span = x == 0 ? 1080.0 : 1920.0
        let ratio = min(3, max(0.5, (screenSpan ?? span) / span))
        switch settings.action(flags) {
        case .precise, .fast: peak = Double(amount)
        default: peak = 180 * (0.9 + 0.1 * ratio) * settings.speed
        }
        steps = immediate ? 1 : min(amount, settings.smoothness == .high ? 7 : 5)
        if let gesture { _ = gesture.add(amount, now: now) } else { enqueue() }
    }

    func matches(_ cursor: CGPoint, flags current: CGEventFlags) -> Bool {
        flags.intersection(MouseSettings.modifiers) == current.intersection(MouseSettings.modifiers)
            && hypot(cursor.x - point.x, cursor.y - point.y) <= 32
    }

    private func enqueue() {
        // Bound queued travel on free-spinning wheels. Do not restart the
        // timer or emit another device sample between display frames.
        remaining = min(remaining + amount, max(480, amount))
        frames = steps
    }

    func append(_ event: CGEvent, x: Int, y: Int, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard !finished, Self.targets(event, pid: pid), self.x == x, self.y == y,
              matches(event.location, flags: event.flags) else { return false }
        if let gesture {
            let time = event.timestamp == 0 ? now : Double(event.timestamp) / 1e9
            let gap = time - lastTick
            guard gap >= 0, gap <= Self.tickWindow else { return false }
            lastTick = time
            // The high-smoothness preset starts the three-interval mean
            // with a slow tick so an isolated double notch stays precise.
            if gaps.count == 3 { gaps.removeFirst() }
            gaps.append(max(0.001, gap))
            let rate = min(1 / 0.015, Double(gaps.count) / gaps.reduce(0, +))
            let slow = 1 / Self.tickWindow
            let fraction = max(0, (rate - slow) / (1 / 0.015 - slow))
            let travel = Double(amount) + max(0, peak - Double(amount)) * fraction
            return gesture.add(Int(travel), now: now)
        }
        enqueue()
        return true
    }

    func next(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [CGEvent] {
        if let gesture { return gesture.next(now: now) }
        guard frames > 0 else { return [] }
        let delta = (remaining + frames - 1) / frames
        remaining -= delta
        frames -= 1
        guard let sample = Wheel.pixels(x: x * delta, y: y * delta, at: point, flags: flags,
                                        marker: Wheel.mirrorMarker) else {
            frames = 0
            return []
        }
        return [sample]
    }

    func finish() -> [CGEvent] {
        frames = 0
        return gesture?.finish() ?? []
    }
}
