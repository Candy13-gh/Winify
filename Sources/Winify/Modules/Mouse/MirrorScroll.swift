import CoreGraphics
import Foundation

// Plain pixel fallback when trackpad simulation is off or unavailable.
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
    var finished: Bool { frames == 0 }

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
        let immediate = reduced || settings.smoothness == .off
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
        steps = immediate ? 1 : min(amount, settings.smoothness == .high ? 7 : 5)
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

    func next() -> [CGEvent] {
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
}
