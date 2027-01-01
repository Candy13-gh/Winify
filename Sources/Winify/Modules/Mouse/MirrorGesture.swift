import AppKit

// See Docs/OpenSourceComparison.md. The companion event fields describe
// AppKit's undocumented scroll gesture. Only emit them for iPhone Mirroring.
final class MirrorGesture {
    static let type = CGEventType(rawValue: UInt32(NSEvent.EventType.gesture.rawValue))!
    private enum Field {
        static let kind = CGEventField(rawValue: 110)!
        static let x = CGEventField(rawValue: 116)!
        static let y = CGEventField(rawValue: 119)!
        static let phase = CGEventField(rawValue: 132)!
        static let inverted = CGEventField(rawValue: 137)!
    }

    private let point: CGPoint
    private let flags: CGEventFlags
    private let x: Int
    private let y: Int
    private let duration: Double
    private var amount = 0
    private var emitted = 0
    private var start: TimeInterval = 0
    private var touching = false
    private var coasting = false
    private var lineRemainder = 0
    private var lift: [CGEvent] = []
    private var stop: [CGEvent] = []
    private(set) var finished = false

    init?(point: CGPoint, flags: CGEventFlags, x: Int, y: Int, duration: Double) {
        self.point = point
        self.flags = flags
        self.x = x
        self.y = y
        self.duration = duration
        // Reserve both terminal packets before the first contact. No allocation
        // should be necessary to end a stream when the tap is interrupted.
        lift = packet(0, contact: .ended)
        stop = packet(0, momentum: .end)
        guard lift.count == 2, stop.count == 1 else { return nil }
    }

    func add(_ distance: Int, now: TimeInterval) -> Bool {
        guard !finished, !coasting else { return false }
        amount = min(max(480, distance), amount - emitted + distance)
        emitted = 0
        start = now - (touching ? 0 : MirrorScroll.interval)
        return true
    }

    // Integrate a drag force proportional to speed^0.7. Match the speed at
    // lift and reserve the distance of the coast from the original tick.
    private func position(_ elapsed: Double) -> (pixels: Int, momentum: Bool) {
        let total = Double(amount)
        guard duration > 0, amount > 3 else { return (amount, false) }
        let velocity = total / duration
        let cutoff = 30.0
        let drag = 40.0
        let tail = max(0, (pow(velocity, 1.3) - pow(cutoff, 1.3)) / (1.3 * drag))
        let release = max(MirrorScroll.interval, (total - tail) / velocity)
        if elapsed <= release || tail == 0 {
            return (min(amount, Int((velocity * max(0, elapsed)).rounded())), false)
        }
        let speed = pow(max(0, pow(velocity, 0.3) - 0.3 * drag * (elapsed - release)), 1 / 0.3)
        let left = max(0, (pow(speed, 1.3) - pow(cutoff, 1.3)) / (1.3 * drag))
        let reserved = total - release * velocity
        return (min(amount, Int((total - reserved * left / tail).rounded())), true)
    }

    func next(now: TimeInterval) -> [CGEvent] {
        guard !finished else { return [] }
        if emitted == amount { return finish() }
        let sample = position(now - start)
        let delta = sample.pixels - emitted
        guard delta > 0 else { return [] }
        emitted += delta
        var events: [CGEvent]
        if !touching && !coasting {
            events = packet(delta, contact: .began)
            touching = !events.isEmpty
        } else if sample.momentum {
            let phase = coasting ? CGMomentumScrollPhase(rawValue: 2)! : .begin
            events = packet(delta, momentum: phase)
            if !events.isEmpty && touching {
                events = stamped(lift) + stamped(events)
                touching = false
                coasting = true
            }
        } else {
            events = packet(delta, contact: .changed)
        }
        if events.isEmpty { return finish() }
        if duration == 0 || amount <= 3 { events += finish() }
        return events
    }

    func finish() -> [CGEvent] {
        guard !finished else { return [] }
        finished = true
        if touching { return stamped(lift) }
        if coasting { return stamped(stop) }
        return []
    }

    private func stamped(_ events: [CGEvent]) -> [CGEvent] {
        let timestamp = DispatchTime.now().uptimeNanoseconds
        for event in events { event.timestamp = timestamp }
        return events
    }

    private func packet(_ pixels: Int, contact: CGScrollPhase? = nil,
                        momentum: CGMomentumScrollPhase? = nil) -> [CGEvent] {
        let dx = x * pixels, dy = y * pixels
        guard let wheel = Wheel.pixels(x: dx, y: dy, at: point, flags: flags) else { return [] }
        // Quantize cumulative line travel, not every small frame independently.
        lineRemainder += pixels
        let lines = (lineRemainder + 5) / 10
        lineRemainder -= lines * 10
        wheel.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(y * lines))
        wheel.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(x * lines))
        // Writing integer lines also recalculates point deltas on macOS.
        // Restore the exact pixel travel before setting fixed-point lines.
        wheel.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(dy))
        wheel.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(dx))
        wheel.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(y * lines))
        wheel.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(x * lines))
        wheel.setIntegerValueField(Field.inverted, value: 1)
        if let momentum {
            wheel.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue))
            return [wheel]
        }
        guard let contact, let gesture = CGEvent(source: nil) else { return [] }
        let phase = Int64(contact.rawValue)
        wheel.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        gesture.type = Self.type
        gesture.location = point
        gesture.flags = wheel.flags
        gesture.setIntegerValueField(Field.kind, value: 6)
        gesture.setIntegerValueField(Field.phase, value: phase)
        gesture.setDoubleValueField(Field.x, value: Double(dx) * 1.67)
        gesture.setDoubleValueField(Field.y, value: Double(dy) * 1.67)
        gesture.timestamp = wheel.timestamp
        return [wheel, gesture]
    }
}
