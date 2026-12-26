import Foundation
import CoreGraphics

// Independent model tuned against Mac Mouse Fix 3.1.0 (Noah Nuebling).
// See Docs/OpenSourceComparison.md for the reference settings and differences.
struct WheelMotion {
    let point: CGPoint
    let flags: CGEventFlags
    private let target: Int64
    private let x: Int
    private let y: Int
    private let timestamp: TimeInterval
    private var gaps: [TimeInterval] = []
    private var runLength = 1
    private var streak = 0
    private var sequenceStart: TimeInterval
    private var ticks = 1

    let distance: Int
    let baseTime: TimeInterval
    let start: TimeInterval
    private let decay: Double
    private var sent = 0
    private var pending: Int

    init(x: Int, y: Int, event: CGEvent, settings: MouseSettings, now: TimeInterval,
         screenSpan: Double, reduceMotion: Bool, previous: Self?) {
        self.x = x
        self.y = y
        point = event.location
        flags = event.flags
        target = event.getIntegerValueField(.eventTargetUnixProcessID)
        timestamp = event.timestamp == 0 ? now : Double(event.timestamp) / 1e9
        sequenceStart = timestamp
        let mode = settings.smoothness
        let action = settings.action(flags)
        var carry = 0
        var pending = 0
        if var old = previous, old.target == target, old.matches(point, flags: flags),
           old.x == x, old.y == y, timestamp >= old.timestamp {
            let gap = timestamp - old.timestamp
            let due = old.step(at: now)
            let catchUp = abs(due.x) + abs(due.y)
            if gap <= 0.160 {
                gaps = Array(old.gaps.suffix(2)) + [max(gap, 0.001)]
                runLength = old.runLength + 1
                streak = old.streak
                sequenceStart = old.sequenceStart
                ticks = old.ticks + 1
                carry = old.distance - old.sent
                pending = catchUp
            } else if gap <= 0.375, old.runLength >= 3,
                      Double(old.ticks) >= 16 * (timestamp - old.sequenceStart) {
                streak = old.streak + 1
                sequenceStart = old.sequenceStart
                ticks = old.ticks + 1
                carry = old.distance - old.sent
                pending = catchUp
            }
        }
        if mode == .high && gaps.isEmpty { gaps = [0.160] }
        let interval = gaps.isEmpty ? 0.160 : gaps.reduce(0, +) / Double(gaps.count)
        let rate = 1 / max(0.015, interval)
        let speed = max(0, min(1, (rate - 6.25) / (1 / 0.015 - 6.25)))
        let ratio = min(3, max(0.5, screenSpan / (x == 0 ? 1080 : 1920)))
        let peak = (mode == .high ? 180.0 : 120.0) * (0.9 + 0.1 * ratio)
        let low = mode == .high ? 90.0 : 60.0
        var pixels = low + (peak - low) * speed
        // Limit sustained free-spin acceleration and total queued travel.
        let extra = min(2, max(0, streak - 2) + max(0, runLength - 11) / 11)
        pixels *= 1 + 0.33 * Double(extra * extra)
        let fastness = min(1, max(0, (0.160 - interval) / 0.159))
        var time = mode == .high ? 0.220 : 0.180 - 0.070 * expm1(4 * fastness) / expm1(4)
        if mode == .off { pixels = 30 + 30 * (1 - pow(1 - speed, 4)) }
        if action == .precise {
            pixels = 1 + 19 * (1 - pow(1 - speed, 3))
            time = 0.14
        } else if action == .fast {
            pixels = max(1, screenSpan) * (0.425 + 0.85 * speed)
            time = 0.30
        }
        let animate = !reduceMotion && mode != .off
        let amount = max(1, Int(pixels * min(2, max(0.5, settings.speed))))
        distance = min(4096, amount + (animate ? carry : 0))
        self.pending = pending
        baseTime = animate && distance > 3 ? time : 0
        decay = mode == .high ? 12 : 23
        // Only lead the first sample of a burst. Repeated input must not
        // spend an extra frame of distance on every callback.
        start = now - (carry == 0 ? 1.0 / 120 : 0)
    }

    func matches(_ cursor: CGPoint, flags: CGEventFlags) -> Bool {
        self.flags.intersection(MouseSettings.modifiers) == flags.intersection(MouseSettings.modifiers)
            && hypot(cursor.x - point.x, cursor.y - point.y) <= 32
    }

    // Reserve the integral of a falling velocity for the tail. The linear
    // segment and the tail have the same velocity at the transition.
    private func displacement(_ elapsed: TimeInterval) -> Double {
        let total = Double(distance)
        guard baseTime > 0 else { return total }
        let velocity = total / baseTime
        let tail = max(0, (velocity - 30) / decay)
        let transition = (total - tail) / velocity
        if elapsed <= transition { return velocity * elapsed }
        return total - tail + velocity * -expm1(-decay * (elapsed - transition)) / decay
    }

    mutating func step(at now: TimeInterval) -> (x: Int, y: Int, done: Bool) {
        let position = min(distance, max(sent, Int(displacement(max(0, now - start)).rounded())))
        let move = position - sent + pending
        pending = 0
        sent = position
        return (x * move, y * move, position == distance)
    }
}
