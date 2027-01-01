import CoreGraphics
import Foundation

// Keep each notch short, with larger pixel steps than desktop scrolling.
// Use the same session route as desktop scrolling.
final class MirrorScroll {
    static let bundleID = "com.apple.ScreenContinuity"
    static let interval: TimeInterval = 1.0 / 60
    let pid: pid_t
    private let point: CGPoint
    private let flags: CGEventFlags
    private let x: Int
    private let y: Int
    private let amount: Int
    private let steps: Int
    private var remaining = 0
    private var frames = 0
    private var prime: CGEvent?
    private var lift: CGEvent?
    private var began = false
    var simulating: Bool { lift != nil }
    var finished: Bool { frames == 0 && !simulating }

    static func targets(_ event: CGEvent, pid: pid_t) -> Bool {
        pid > 0 && event.getIntegerValueField(.eventTargetUnixProcessID) == Int64(pid)
    }

    init?(pid: pid_t, event: CGEvent, x: Int, y: Int, settings: MouseSettings, reduced: Bool) {
        guard Self.targets(event, pid: pid) else { return nil }
        self.pid = pid
        self.x = x
        self.y = y
        point = event.location
        flags = event.flags
        if settings.simulateTrackpad {
            // Reserve both boundaries before sending anything. The lift must
            // still be available after a failed allocation or a cancelled timer.
            guard let start = Wheel.pixels(x: 0, y: 0, at: point, flags: flags),
                  let end = Wheel.pixels(x: 0, y: 0, at: point, flags: flags) else { return nil }
            start.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(CGScrollPhase.mayBegin.rawValue))
            prime = start
            lift = end
        }
        let pixels: Int
        switch settings.action(flags) {
        case .precise: pixels = 1
        case .fast: pixels = 360
        default:
            switch settings.smoothness {
            case .off: pixels = 75
            case .regular: pixels = 150
            case .high: pixels = 210
            }
        }
        amount = max(1, Int(Double(pixels) * settings.speed))
        steps = reduced || settings.smoothness == .off ? 1 : min(amount, settings.smoothness == .high ? 7 : 5)
        enqueue()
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

    func append(_ event: CGEvent, x: Int, y: Int) -> Bool {
        guard !finished, Self.targets(event, pid: pid), self.x == x, self.y == y,
              matches(event.location, flags: event.flags) else { return false }
        enqueue()
        return true
    }

    func next() -> CGEvent? {
        if let prime {
            self.prime = nil
            return prime
        }
        guard frames > 0 else { return finish() }
        let delta = (remaining + frames - 1) / frames
        remaining -= delta
        frames -= 1
        guard let sample = Wheel.pixels(x: x * delta, y: y * delta, at: point, flags: flags) else { return nil }
        if simulating {
            let phase: CGScrollPhase = began ? .changed : .began
            sample.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            began = true
        }
        return sample
    }

    func finish() -> CGEvent? {
        frames = 0
        defer { prime = nil; lift = nil }
        guard prime == nil, let lift else { return nil }
        let phase: CGScrollPhase = began ? .ended : .cancelled
        lift.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
        lift.timestamp = DispatchTime.now().uptimeNanoseconds
        return lift
    }
}
