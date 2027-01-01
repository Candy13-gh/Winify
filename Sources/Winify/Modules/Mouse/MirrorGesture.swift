import AppKit
import IOKit

// Based on the iPhone Mirroring experiments in Mos #1045 and the device
// lookup and swipe model of Swipewheel (Saba Burduli, MIT). See THIRD_PARTY.md.
struct MirrorGesture {
    // This is an IORegistry entry ID, not a device serial number. Resolve it
    // locally and never store it in preferences or write it to the log.
    static let senderField = CGEventField(rawValue: 87)!
    static func trackpad() -> UInt64? {
        var devices: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
            IOServiceMatching("AppleMultitouchDevice"), &devices) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(devices) }
        var external: UInt64?
        while case let device = IOIteratorNext(devices), device != 0 {
            defer { IOObjectRelease(device) }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(device, &id) == KERN_SUCCESS, id != 0 else { continue }
            func property(_ name: String) -> Any? {
                IORegistryEntryCreateCFProperty(device, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            if property("MT Built-In") as? Bool == true { return id }
            if let name = property("Product") as? String, name.localizedCaseInsensitiveContains("Trackpad") {
                external = id
            }
        }
        return external
    }

    let sender: UInt64
    let x: Int
    let y: Int
    let flags: CGEventFlags
    private let speed: Double
    private let action: MouseSettings.Action?
    private let immediate: Bool
    private var previous: TimeInterval
    private var lastInput: TimeInterval
    private var gap: Double?
    private var velocity = 0.0
    private var fraction = 0.0
    private var down = false
    private(set) var finished = false

    init(sender: UInt64, x: Int, y: Int, flags: CGEventFlags, settings: MouseSettings,
         reduced: Bool, now: TimeInterval) {
        self.sender = sender
        self.x = x
        self.y = y
        self.flags = flags
        action = settings.action(flags)
        speed = settings.speed * (settings.smoothness == .high ? 1.15 : 1)
        immediate = reduced || settings.smoothness == .off || settings.action(flags) == .precise
        previous = now - MirrorScroll.interval
        lastInput = now
    }

    mutating func add(at now: TimeInterval) {
        let dt = max(0, now - lastInput)
        gap = gap.map { 0.6 * $0 + 0.4 * dt } ?? dt
        lastInput = now
    }

    // Let iOS coast from the velocity at lift. A long stall must not be
    // repaid in one large step, nor should each notch restart the ramp.
    mutating func frame(at now: TimeInterval, point: CGPoint) -> [CGEvent] {
        guard !finished else { return [] }
        let dt = min(2 * MirrorScroll.interval, max(0, now - previous))
        previous = now
        let boost = gap.map { min(1, max(0, (0.065 - $0) / 0.045)) } ?? 0
        // A list continues moving on the phone after lift. Keep ordinary
        // notches short while reserving higher velocity for deliberate spins.
        let target = (action == .fast ? 3000 : 900 + 1260 * boost) * speed
        let next = velocity + min(1, dt / 0.035) * (target - velocity)
        fraction += (velocity + next) * 0.5 * dt
        velocity = next
        let pixels = immediate ? (action == .precise ? 1 : Int(target / 16)) : Int(fraction)
        fraction -= Double(pixels)
        var result: [CGEvent] = []
        if pixels > 0 {
            if !down {
                // Stop a previous phone-side glide, then put the finger down.
                let prelude = [(CGScrollPhase(rawValue: 0)!, true), (.mayBegin, false),
                               (.cancelled, false), (.mayBegin, false)]
                for (phase, stop) in prelude {
                    guard let event = sample(0, phase, point, stop: stop) else { finished = true; return [] }
                    result.append(event)
                }
            }
            guard let event = sample(pixels, down ? .changed : .began, point) else { return end(at: point) }
            result.append(event)
            down = true
        }
        let hold = min(0.135, max(0.10, (gap ?? 0) * 1.35))
        if immediate || now - lastInput >= hold - 0.000001 { result += end(at: point) }
        return result
    }

    mutating func end(at point: CGPoint) -> [CGEvent] {
        defer { finished = true }
        guard !finished, down, let event = sample(0, .ended, point) else { return [] }
        return [event]
    }

    private func sample(_ pixels: Int, _ phase: CGScrollPhase, _ point: CGPoint, stop: Bool = false) -> CGEvent? {
        let dx = x * pixels, dy = y * pixels
        guard let e = Wheel.pixels(x: dx, y: dy, at: point, flags: flags, marker: Wheel.mirrorMarker) else { return nil }
        e.setIntegerValueField(Self.senderField, value: Int64(bitPattern: sender))
        guard e.getIntegerValueField(Self.senderField) == Int64(bitPattern: sender) else { return nil }
        // Writing line deltas recomputes the other fields. Always restore
        // the exact point, fixed, raw and accelerated values afterwards.
        func axis(_ value: Int, _ line: CGEventField, _ points: CGEventField, _ fixed: CGEventField,
                  _ raw: CGEventField, _ accelerated: CGEventField) {
            e.setIntegerValueField(line, value: Int64(value.signum()))
            e.setIntegerValueField(points, value: Int64(value))
            e.setDoubleValueField(fixed, value: Double(value) / 10)
            e.setDoubleValueField(raw, value: Double(value))
            e.setDoubleValueField(accelerated, value: Double(value))
        }
        axis(dy, .scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1,
             .scrollWheelEventRawDeltaAxis1, .scrollWheelEventAcceleratedDeltaAxis1)
        axis(dx, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2,
             .scrollWheelEventRawDeltaAxis2, .scrollWheelEventAcceleratedDeltaAxis2)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
        e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: stop ? 3 : 0)
        e.timestamp = DispatchTime.now().uptimeNanoseconds
        return e
    }
}
