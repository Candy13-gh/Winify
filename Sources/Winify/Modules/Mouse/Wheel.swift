import CoreGraphics
import Foundation
import Carbon.HIToolbox

struct MouseSettings: Codable, Equatable {
    enum Smoothness: String, Codable, CaseIterable {
        case off = "关闭", regular = "标准", high = "柔和"
    }

    enum Action: String, Codable, CaseIterable {
        case zoom = "缩放", horizontal = "横向滚动", precise = "精细滚动", fast = "快速滚动", system = "交给系统"
    }

    // Optional storage keeps settings from older versions decodable.
    private var mirrorGesture: Bool?
    var simulateTrackpad: Bool {
        get { mirrorGesture ?? true }
        set { mirrorGesture = newValue ? nil : false }
    }

    var reverse = true
    var smoothness = Smoothness.regular
    var speed = 1.0
    var command = Action.zoom
    var shift = Action.horizontal
    var option = Action.precise
    var control = Action.fast

    static let modifiers: CGEventFlags = [.maskShift, .maskAlternate, .maskControl, .maskCommand, .maskSecondaryFn]
    func action(_ flags: CGEventFlags) -> Action? {
        switch flags.intersection(Self.modifiers) {
        case []: return nil
        case .maskCommand: return command
        case .maskShift: return shift
        case .maskAlternate: return option
        case .maskControl: return control
        default: return .system
        }
    }
}

enum Wheel {
    static let marker: Int64 = 0x57464D4F555345
    static let mirrorMarker = marker + 1
    enum Output: Equatable {
        case pass
        case zoom(inward: Bool)
        case scroll(x: Int, y: Int)
    }

    // Leave continuous devices, gestures and momentum to macOS.
    static func route(_ event: CGEvent, settings: MouseSettings) -> Output {
        guard event.type == .scrollWheel,
              event.getIntegerValueField(.eventSourceUserData) != marker,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0,
              event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
              event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0,
              event.getIntegerValueField(.scrollWheelEventDeltaAxis3) == 0 else { return .pass }
        let action = settings.action(event.flags)
        guard action != .system else { return .pass }
        // A discrete event represents one input tick. macOS may have already
        // amplified its line count, so use only the sign, never that magnitude.
        func direction(_ points: CGEventField, _ lines: CGEventField) -> Int {
            let value = event.getIntegerValueField(points)
            return Int((value == 0 ? event.getIntegerValueField(lines) : value).signum())
        }
        let vertical = direction(.scrollWheelEventPointDeltaAxis1, .scrollWheelEventDeltaAxis1)
        let horizontal = direction(.scrollWheelEventPointDeltaAxis2, .scrollWheelEventDeltaAxis2)
        guard (vertical == 0) != (horizontal == 0) else { return .pass }
        let sign = settings.reverse ? -1 : 1
        if action == .zoom {
            guard vertical != 0 else { return .pass }
            return .zoom(inward: vertical * sign > 0)
        }
        if horizontal != 0 || action == .horizontal {
            return .scroll(x: (horizontal != 0 ? horizontal : vertical) * sign, y: 0)
        }
        return .scroll(x: 0, y: vertical * sign)
    }

    // Some systems keep the first user-data value on a wheel event, even
    // after another setter call. Supply its final routing tag up front.
    static func pixels(x: Int, y: Int, at point: CGPoint, flags: CGEventFlags,
                       marker: Int64 = Wheel.marker) -> CGEvent? {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                  wheel1: Int32(clamping: y), wheel2: Int32(clamping: x), wheel3: 0) else { return nil }
        event.location = point
        event.flags = flags.subtracting(MouseSettings.modifiers)
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        return event
    }

    static func zoomKeys(inward: Bool) -> [CGEvent]? {
        let key = CGKeyCode(inward ? kVK_ANSI_Equal : kVK_ANSI_Minus)
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return nil }
        for event in [down, up] {
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: marker)
        }
        return [down, up]
    }
}
