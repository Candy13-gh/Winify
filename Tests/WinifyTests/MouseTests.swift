import AppKit
import Carbon.HIToolbox

extension AutoQuitTests {
    static func checkMouse(_ modules: WinifyModules, defaults: UserDefaults) {
        let model = modules.mouse
        precondition(!model.enabled && !model.listening && model.settings == MouseSettings())
        ModuleID.mouse.setAdded(true, in: modules)
        precondition(ModuleID.added(in: modules) == [.mouse] && !ModuleID.mouse.ready(in: modules))
        model.settings.speed = 1.4
        model.settings.command = .system
        let legacy = try! JSONEncoder().encode(model.settings)
        let decoded = try! JSONDecoder().decode(MouseSettings.self, from: legacy)
        precondition(decoded.simulateTrackpad && decoded.command == .system && decoded.speed == 1.4)
        model.settings.simulateTrackpad = false
        let saved = Mouse(defaults: defaults)
        precondition(saved.enabled && saved.settings == model.settings)
        ModuleID.mouse.setAdded(false, in: modules)
        precondition(!Mouse(defaults: defaults).enabled && Mouse(defaults: defaults).settings == saved.settings)
        model.settings = MouseSettings()
        print("PASS  mouse module opt-in, disabled until listening, settings saved across removal")

        var settings = MouseSettings()
        func line(_ y: Int32, x: Int32 = 0, flags: CGEventFlags = []) -> CGEvent {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                            wheel1: y, wheel2: x, wheel3: 0)!
            e.flags = flags
            e.location = CGPoint(x: 80, y: 110)
            return e
        }
        func route(_ e: CGEvent) -> Wheel.Output { Wheel.route(e, settings: settings) }
        precondition(route(line(1)) == .scroll(x: 0, y: -1))
        precondition(route(line(-1, flags: .maskCommand)) == .zoom(inward: true))
        precondition(route(line(1, flags: .maskCommand)) == .zoom(inward: false))
        precondition(route(line(1, flags: .maskShift)) == .scroll(x: -1, y: 0))
        precondition(route(line(0, x: -1, flags: .maskShift)) == .scroll(x: 1, y: 0))
        precondition(route(line(1, flags: .maskAlternate)) == .scroll(x: 0, y: -1))
        precondition(route(line(1, flags: .maskControl)) == .scroll(x: 0, y: -1))
        precondition(route(line(1, flags: [.maskControl, .maskCommand])) == .pass)
        settings.reverse = false
        settings.speed = 1.5
        settings.smoothness = .off
        settings.command = .system
        settings.control = .zoom
        precondition(route(line(1)) == .scroll(x: 0, y: 1))
        precondition(route(line(1, flags: .maskCommand)) == .pass)
        precondition(route(line(1, flags: .maskControl)) == .zoom(inward: true))
        for inward in [true, false] {
            let keys = Wheel.zoomKeys(inward: inward)!
            precondition(keys.map(\.type) == [.keyDown, .keyUp])
            precondition(keys.allSatisfy { $0.flags == .maskCommand &&
                $0.getIntegerValueField(.keyboardEventKeycode) == (inward ? kVK_ANSI_Equal : kVK_ANSI_Minus) })
        }
        print("PASS  mouse reversal, speed, system passthrough, remapping and zoom shortcut pairs")
        for field in [CGEventField.scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase, .scrollWheelEventIsContinuous] {
            let e = line(1, flags: .maskControl)
            e.setIntegerValueField(field, value: 1)
            precondition(route(e) == .pass)
        }
        let synthetic = Wheel.pixels(x: -12, y: 0, at: .zero, flags: .maskShift)!
        precondition(synthetic.flags.isEmpty && synthetic.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == -12)
        precondition(synthetic.getIntegerValueField(.scrollWheelEventIsContinuous) == 1 && route(synthetic) == .pass)
        let horizontal = NSEvent(cgEvent: synthetic)!
        precondition(horizontal.hasPreciseScrollingDeltas && horizontal.scrollingDeltaX == -12 && horizontal.scrollingDeltaY == 0)
        let vertical = NSEvent(cgEvent: Wheel.pixels(x: 0, y: 6, at: .zero, flags: .maskControl)!)!
        precondition(vertical.scrollingDeltaY == 6 && vertical.scrollingDeltaX == 0)
        synthetic.setIntegerValueField(.scrollWheelEventIsContinuous, value: 0)
        precondition(route(synthetic) == .pass)
        print("PASS  continuous and phased events bypass mouse optimization, emitted pixels never loop")

        settings = MouseSettings()
        settings.simulateTrackpad = false
        let mirror = line(1)
        mirror.setIntegerValueField(.eventTargetUnixProcessID, value: 42)
        precondition(MirrorScroll.targets(mirror, pid: 42))
        precondition(!MirrorScroll.targets(mirror, pid: 41) && !MirrorScroll.targets(line(1), pid: 0))
        func gesture(_ event: CGEvent, reduced: Bool = false) -> MirrorScroll {
            guard case let .scroll(x, y) = route(event),
                  let scroll = MirrorScroll(pid: 42, event: event, x: x, y: y, settings: settings, reduced: reduced)
            else { fatalError("Expected a mirror gesture") }
            return scroll
        }
        func drain(_ scroll: MirrorScroll, horizontal: Bool = false) -> [Int] {
            var steps = [Int]()
            while let sample = scroll.next().first {
                precondition(sample.getIntegerValueField(.eventSourceUserData) == Wheel.mirrorMarker)
                let e = NSEvent(cgEvent: sample)!
                precondition(e.hasPreciseScrollingDeltas && e.phase.isEmpty)
                precondition(e.momentumPhase.isEmpty && route(sample) == .pass)
                precondition((horizontal ? e.scrollingDeltaY : e.scrollingDeltaX) == 0)
                steps.append(Int(horizontal ? e.scrollingDeltaX : e.scrollingDeltaY))
                precondition(steps.count <= 7)
            }
            precondition(scroll.finished && scroll.next().isEmpty)
            return steps
        }
        precondition(drain(gesture(mirror)) == Array(repeating: -30, count: 5))
        precondition(drain(gesture(mirror, reduced: true)) == [-150])
        mirror.flags = .maskShift
        precondition(drain(gesture(mirror), horizontal: true).reduce(0, +) == -150)
        mirror.flags = .maskAlternate
        precondition(drain(gesture(mirror)) == [-1])
        mirror.flags = []
        settings.speed = 1.5
        settings.reverse = false
        settings.smoothness = .high
        precondition(drain(gesture(mirror)).reduce(0, +) == 315)
        settings.smoothness = .off
        precondition(drain(gesture(mirror)) == [112])
        settings = MouseSettings()
        settings.simulateTrackpad = false
        let pair = gesture(mirror)
        precondition(pair.append(mirror, x: 0, y: -1))
        precondition(drain(pair).reduce(0, +) == -300)
        let burst = gesture(mirror)
        for _ in 0..<40 { precondition(burst.append(mirror, x: 0, y: -1)) }
        precondition(drain(burst).reduce(0, +) == -480)
        let interrupted = gesture(mirror)
        precondition(!interrupted.next().isEmpty)
        precondition(interrupted.append(mirror, x: 0, y: -1))
        precondition(NSEvent(cgEvent: interrupted.next().first!)!.phase.isEmpty)
        precondition(!interrupted.append(mirror, x: 0, y: 1))
        precondition(!interrupted.append(mirror, x: 1, y: 0))
        precondition(!interrupted.matches(.zero, flags: []))
        precondition(!interrupted.matches(mirror.location, flags: .maskShift))
        mirror.setIntegerValueField(.eventTargetUnixProcessID, value: 43)
        precondition(!interrupted.append(mirror, x: 0, y: -1))
        print("PASS  iPhone Mirroring target, plain pixel events, short bounded bursts and interruption")

        settings.simulateTrackpad = true
        mirror.setIntegerValueField(.eventTargetUnixProcessID, value: 42)
        func checkPair(_ pair: [CGEvent], _ phase: NSEvent.Phase) {
            precondition(pair.count == 2 && pair[0].type == .scrollWheel && pair[1].type == MirrorGesture.type)
            let wheel = NSEvent(cgEvent: pair[0])!
            precondition(wheel.hasPreciseScrollingDeltas && wheel.phase == phase && wheel.momentumPhase.isEmpty)
            precondition(pair[0].timestamp > 0)
            precondition(pair[1].timestamp == pair[0].timestamp && pair[0].location == pair[1].location)
            precondition(pair[1].getIntegerValueField(CGEventField(rawValue: 110)!) == 6)
            precondition(pair[1].getIntegerValueField(CGEventField(rawValue: 132)!) ==
                         pair[0].getIntegerValueField(.scrollWheelEventScrollPhase))
            let dx = pair[1].getDoubleValueField(CGEventField(rawValue: 116)!)
            let dy = pair[1].getDoubleValueField(CGEventField(rawValue: 119)!)
            precondition(abs(dx - wheel.scrollingDeltaX * 1.67) < 0.001)
            precondition(abs(dy - wheel.scrollingDeltaY * 1.67) < 0.001)
            precondition(route(pair[0]) == .pass && route(pair[1]) == .pass)
        }
        let pad = MirrorScroll(pid: 42, event: mirror, x: 0, y: -1, settings: settings, reduced: false, now: 1)!
        var stream = [CGEvent]()
        for frame in 0...70 { stream += pad.next(now: 1 + Double(frame) / 60) }
        precondition(stream.allSatisfy {
            $0.getIntegerValueField(.eventSourceUserData) == Wheel.mirrorMarker && $0.timestamp > 0
        })
        precondition(zip(stream, stream.dropFirst()).allSatisfy { $0.timestamp <= $1.timestamp })
        var i = 0, distanceY: CGFloat = 0
        while i + 1 < stream.count && stream[i+1].type == MirrorGesture.type {
            let wheel = NSEvent(cgEvent: stream[i])!
            checkPair([stream[i], stream[i+1]], i == 0 ? .began : (wheel.scrollingDeltaY == 0 ? .ended : .changed))
            distanceY += wheel.scrollingDeltaY
            i += 2
        }
        precondition(i >= 6 && NSEvent(cgEvent: stream[i-2])!.phase == .ended)
        let touchDistance = distanceY
        let coast = stream.dropFirst(i).map { NSEvent(cgEvent: $0)! }
        precondition(coast.count > 3 && coast.first!.momentumPhase == .began && coast.last!.momentumPhase == .ended)
        precondition(coast.dropFirst().dropLast().allSatisfy { $0.momentumPhase == .changed && $0.phase.isEmpty })
        precondition(coast.last!.scrollingDeltaY == 0 && coast[0].scrollingDeltaY < coast[coast.count-2].scrollingDeltaY)
        distanceY += coast.reduce(0) { $0 + $1.scrollingDeltaY }
        precondition(distanceY == -90 && pad.finished && pad.finish().isEmpty)
        let reverse = gesture(mirror)
        checkPair(reverse.next(), .began)
        precondition(reverse.append(mirror, x: 0, y: -1))
        precondition(!reverse.append(mirror, x: 0, y: 1))
        checkPair(reverse.finish(), .ended)
        precondition(reverse.next().isEmpty && reverse.finish().isEmpty)
        let fling = MirrorScroll(pid: 42, event: mirror, x: 0, y: -1, settings: settings, reduced: false, now: 1)!
        checkPair(fling.next(now: 1), .began)
        checkPair(fling.next(now: 1.13), .changed)
        precondition(fling.next(now: 1.18).count == 3)
        precondition(!fling.append(mirror, x: 0, y: -1))
        let stop = fling.finish()
        precondition(stop.count == 1 && NSEvent(cgEvent: stop[0])!.momentumPhase == .ended)
        precondition(fling.finish().isEmpty)
        mirror.flags = .maskShift
        let side = gesture(mirror, reduced: true)
        let immediateSide = side.next()
        precondition(side.finished && immediateSide.count == 4)
        checkPair(Array(immediateSide.prefix(2)), .began)
        checkPair(Array(immediateSide.suffix(2)), .ended)
        precondition(NSEvent(cgEvent: immediateSide[0])!.scrollingDeltaX == -90)
        print("PASS  paired trackpad contact and lift, momentum and interruption, travel \(touchDistance) -> \(distanceY)")

        // Replay discrete wheel ticks independently of the animation timer.
        // Especially cover ticks arriving faster than a 60 Hz display.
        func replay(_ count: Int, gap: Int) -> (travel: Int, first100: Int, contacts: Int) {
            let e = line(1)
            e.setIntegerValueField(.eventTargetUnixProcessID, value: 42)
            e.timestamp = 1_000_000_000
            let pad = MirrorScroll(pid: 42, event: e, x: 0, y: 1, settings: settings,
                                   reduced: false, now: 1)!
            var travel = 0, first100 = 0, starts = 0, lifts = 0, stops = 0, frame = 0
            var beforeLastTick = 0
            for ms in 0...2000 {
                let now = 1 + Double(ms) / 1000
                if ms > 0 && ms % gap == 0 && ms / gap < count {
                    beforeLastTick = travel
                    e.timestamp = UInt64(1000 + ms) * 1_000_000
                    precondition(pad.append(e, x: 0, y: 1, now: now))
                }
                guard ms * 60 >= frame * 1000 else { continue }
                frame += 1
                for event in pad.next(now: now) where event.type == .scrollWheel {
                    let wheel = NSEvent(cgEvent: event)!
                    precondition(wheel.scrollingDeltaY >= 0)
                    if wheel.phase == .began { starts += 1 }
                    if wheel.phase == .ended { lifts += 1 }
                    if !wheel.momentumPhase.isEmpty {
                        precondition(ms >= (count - 1) * gap + 160 && lifts == 1)
                    }
                    if wheel.momentumPhase == .ended { stops += 1 }
                    travel += Int(wheel.scrollingDeltaY)
                    if ms <= 100 { first100 = travel }
                }
            }
            precondition(pad.finished && lifts == 1 && stops == 1)
            precondition(travel - beforeLastTick <= 4096)
            return (travel, first100, starts)
        }
        let steady = replay(4, gap: 120)
        let quick = replay(4, gap: 50)
        let spin = replay(10, gap: 10)
        precondition(steady.contacts == 1 && steady.travel == 365)
        precondition(quick.travel == 391 && quick.first100 > steady.first100)
        precondition(spin.contacts == 1 && spin.first100 > 300 && spin.travel == 1553)
        precondition(replay(90, gap: 1).contacts == 1)
        print("PASS  mirror scroll cadence, contact window and sub-frame accumulation")

        precondition(route(line(12)) == route(line(1)) && route(line(1, x: 1)) == .pass)
        func tick(_ time: Double, _ previous: WheelMotion? = nil, y: Int = 1,
                  flags: CGEventFlags = [], reduced: Bool = false, target: Int64 = 10) -> WheelMotion {
            let e = line(1, flags: flags)
            e.timestamp = UInt64(((time + 1) * 1e9).rounded())
            e.setIntegerValueField(.eventTargetUnixProcessID, value: target)
            return WheelMotion(x: 0, y: y, event: e, settings: settings, now: time,
                               screenSpan: 1080, reduceMotion: reduced, previous: previous)
        }
        var initial = tick(0)
        precondition(initial.distance == 60 && initial.baseTime == 0.18)
        var positions = [Int]()
        var total = 0
        for t in [0.03, 0.06, 0.09, 0.12, 0.15, 0.18, 0.21, 0.30] {
            total += initial.step(at: initial.start + t).y
            positions.append(total)
        }
        precondition(positions.prefix(4) == [10, 20, 30, 40] && positions[5] < 60 && total == 60)
        precondition(initial.step(at: 0.5).y == 0)
        print("PASS  constant-speed onset and damped stop, cumulative pixels: \(positions)")
        func travel(_ times: [Double]) -> Int {
            var last: WheelMotion?
            var sum = 0
            var frame = 1.0 / 120
            for t in times {
                while frame < t {
                    sum += last?.step(at: frame).y ?? 0
                    frame += 1.0 / 120
                }
                var current = tick(t, last)
                sum += current.step(at: t).y
                last = current
            }
            return sum + last!.step(at: times.last! + 1).y
        }
        let slow = travel([0, 0.4, 0.8, 1.2])
        let medium = travel([0, 0.05, 0.10, 0.15])
        let fast = travel([0, 0.01, 0.02, 0.03])
        precondition(slow == 240 && medium == 279 && fast == 420, "Travel \(slow) \(medium) \(fast)")
        precondition(travel([0, 0.001, 0.002, 0.003]) == fast)
        let a = tick(0)
        let b = tick(0.02, a)
        let c = tick(0.10, b)
        precondition(b.baseTime < c.baseTime && c.baseTime < a.baseTime)
        precondition(tick(0.12, c, y: -1).distance == 60)
        precondition(tick(0.12, c, target: 11).distance == 60)
        precondition(tick(0.12, c, flags: .maskAlternate).distance == 1)
        precondition(tick(0.12, c, flags: .maskControl).distance == 459)
        precondition(!a.matches(.zero, flags: []) && a.matches(a.point, flags: .maskAlphaShift))
        precondition(tick(0, reduced: true).baseTime == 0)
        print("PASS  four ticks at 400 / 50 / 10 ms: \(slow) / \(medium) / \(fast) px, reset on reversal, modifier and target changes")
        settings.smoothness = .off
        settings.speed = 1.5
        var immediate = tick(0)
        precondition(immediate.baseTime == 0 && immediate.step(at: 0).y == 45)
        settings.smoothness = .high
        settings.speed = 1
        precondition(tick(0).distance == 90)
        var sustained = tick(0)
        for n in 1...300 {
            _ = sustained.step(at: Double(n - 1) / 1000)
            sustained = tick(Double(n) / 1000, sustained)
            precondition(sustained.distance <= 4096)
        }
        precondition(sustained.step(at: 2).done)
        print("PASS  immediate scroll, speed multiplier, bounded free spin and smooth tail termination")
    }
}
