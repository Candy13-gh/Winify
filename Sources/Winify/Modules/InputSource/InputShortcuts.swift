import Carbon.HIToolbox
import CoreGraphics

enum InputShortcut: String, CaseIterable {
    case toggleABC, sameLanguage, nextLanguage, cycleAll

    static let defaults: Set<Self> = [.toggleABC, .sameLanguage, .nextLanguage]
}

struct InputShortcuts {
    struct Result {
        var action: InputShortcut?
        var consume = false
        var restoreStep = false
    }

    // A modifier pair acts on its down edge. If a third key follows before
    // either modifier is released, restore just this step (e.g. Option-Shift-Tab).
    private var provisional = false
    private var spaceHeld = false
    private var held: CGEventFlags = []
    private var chord: CGEventFlags = []
    private var started: CGEventTimestamp = 0
    private var cancelled = false

    mutating func route(_ type: CGEventType, code: Int, flags: CGEventFlags, time: CGEventTimestamp,
                        repeated: Bool, enabled: Set<InputShortcut>) -> Result {
        if type == .flagsChanged {
            let previous = held
            let action = modifier(code, flags: flags, time: time)
            let restore = provisional && !held.isStrictSubset(of: previous)
            provisional = false
            guard let action, enabled.contains(action) else { return Result(restoreStep: restore) }
            provisional = action == .nextLanguage || action == .sameLanguage
            return Result(action: action)
        }
        if !held.isEmpty { cancelled = true }
        if provisional {
            provisional = false
            return Result(restoreStep: true)
        }
        guard code == kVK_Space else { return Result() }
        if type == .keyUp {
            defer { spaceHeld = false }
            return Result(consume: spaceHeld)
        }
        guard type == .keyDown else { return Result() }
        if repeated { return Result(consume: spaceHeld) }
        let modifiers = flags.intersection([.maskShift, .maskCommand, .maskAlternate, .maskControl, .maskSecondaryFn])
        spaceHeld = enabled.contains(.cycleAll) && modifiers == .maskCommand
        return Result(action: spaceHeld ? .cycleAll : nil, consume: spaceHeld)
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
        let pressed = down.contains(key)
        held = down
        if down.isEmpty {
            defer { chord = []; cancelled = false }
            guard !cancelled, chord == .maskShift, time >= started,
                  time - started <= 350_000_000 else { return nil }
            return .toggleABC
        }
        chord.formUnion(down)
        guard pressed, !cancelled, down == chord else { return nil }
        switch down {
        case [.maskCommand, .maskShift]: return .sameLanguage
        case [.maskAlternate, .maskShift]: return .nextLanguage
        default: return nil
        }
    }
}
