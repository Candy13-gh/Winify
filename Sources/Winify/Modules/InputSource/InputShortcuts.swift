import Carbon.HIToolbox
import CoreGraphics

enum InputShortcut: String, CaseIterable {
    case toggleABC, sameLanguage, nextLanguage, cycleAll

    static let defaults: Set<Self> = [.toggleABC, .sameLanguage, .nextLanguage]
}

// Wait for the last release. A chord can become a longer shortcut at any time,
// including an Option-Shift-Tab that the window switcher will consume.
struct InputShortcuts {
    private var spaceHeld = false
    private var held: CGEventFlags = []
    private var chord: CGEventFlags = []
    private var started: CGEventTimestamp = 0
    private var cancelled = false

    mutating func route(_ type: CGEventType, code: Int, flags: CGEventFlags, time: CGEventTimestamp,
                        repeated: Bool, enabled: Set<InputShortcut>) -> (action: InputShortcut?, consume: Bool) {
        if type == .flagsChanged {
            let action = modifier(code, flags: flags, time: time)
            return (action.flatMap { enabled.contains($0) ? $0 : nil }, false)
        }
        if !held.isEmpty { cancelled = true }
        guard code == kVK_Space else { return (nil, false) }
        if type == .keyUp {
            defer { spaceHeld = false }
            return (nil, spaceHeld)
        }
        guard type == .keyDown else { return (nil, false) }
        if repeated { return (nil, spaceHeld) }
        let modifiers = flags.intersection([.maskShift, .maskCommand, .maskAlternate, .maskControl, .maskSecondaryFn])
        spaceHeld = enabled.contains(.cycleAll) && modifiers == .maskCommand
        return (spaceHeld ? .cycleAll : nil, spaceHeld)
    }

    private mutating func modifier(_ code: Int, flags: CGEventFlags, time: CGEventTimestamp) -> InputShortcut? {
        let down = flags.intersection([.maskShift, .maskCommand, .maskAlternate, .maskControl, .maskSecondaryFn])
        let key: CGEventFlags
        switch code {
        case kVK_Shift, kVK_RightShift: key = .maskShift
        case kVK_Command, kVK_RightCommand: key = .maskCommand
        case kVK_Option, kVK_RightOption: key = .maskAlternate
        default: key = []
        }
        if held.isEmpty { started = time }
        if key.isEmpty || held.symmetricDifference(down) != key { cancelled = true }
        if down.contains(key) {
            if chord.contains(key) { cancelled = true }
            chord.formUnion(key)
        }
        held = down
        guard down.isEmpty else { return nil }
        defer {
            chord = []
            cancelled = false
        }
        guard !cancelled, time >= started, chord.contains(.maskShift) else { return nil }
        switch chord {
        case .maskShift: return time - started <= 350_000_000 ? .toggleABC : nil
        case [.maskCommand, .maskShift]: return .sameLanguage
        case [.maskAlternate, .maskShift]: return .nextLanguage
        default: return nil
        }
    }
}
