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
    private var lastFrame: TimeInterval?
    private var lastInput: TimeInterval = 0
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
        // Multiple notches can arrive before a display frame. Rebase on
        // the last frame, never on each arrival (which stalls a fast wheel).
        amount = min(4096, amount - emitted + distance)
        emitted = 0
        start = lastFrame ?? now - MirrorScroll.interval
        lastInput = now
        return true
    }

    // The time when drag starts and the time when the finger lifts are
    // independent. Keep the first 160 ms of each run in contact, including
    // the part that is already slowing down. See TouchAnimatorBase in MMF.
    private func position(at now: TimeInterval) -> (pixels: Int, momentum: Bool) {
        guard duration > 0, amount > 3 else { return (amount, false) }
        let total = Double(amount)
        let elapsed = max(0, now - start)
        let cutoff = pow(30.0, 1.3)
        let drag = 40.0
        // If the drag curve alone covers the whole distance, solve for
        // its initial velocity so there's no leftover travel or speed jump.
        let velocity = min(total / duration, pow(total * 1.3 * drag + cutoff, 1 / 1.3))
        let tail = max(0, (pow(velocity, 1.3) - cutoff) / (1.3 * drag))
        let transition = max(0, (total - tail) / velocity)
        if elapsed <= transition || tail == 0 {
            return (min(amount, Int((velocity * elapsed).rounded())), false)
        }
        let speed = pow(max(0, pow(velocity, 0.3) - 0.3 * drag * (elapsed - transition)), 1 / 0.3)
        let left = max(0, (pow(speed, 1.3) - cutoff) / (1.3 * drag))
        let dragOnly = (lastFrame ?? start) >= start + transition
        let lift = dragOnly && now - lastInput >= MirrorScroll.tickWindow
        return (min(amount, Int((total - left).rounded())), lift)
    }

    func next(now: TimeInterval) -> [CGEvent] {
        guard !finished else { return [] }
        if emitted == amount { return finish() }
        let sample = position(at: now)
        lastFrame = now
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
        guard let wheel = Wheel.pixels(x: dx, y: dy, at: point, flags: flags,
                                       marker: Wheel.mirrorMarker) else { return [] }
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
            return stamped([wheel])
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
        gesture.setIntegerValueField(.eventSourceUserData, value: Wheel.mirrorMarker)
        // New CGEvents can have timestamp zero. Stamp both halves before
        // posting so they describe one sample even on separate queue turns.
        return stamped([wheel, gesture])
    }
}
