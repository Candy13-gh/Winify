import AppKit
import Carbon.HIToolbox

extension AutoQuitTests {
    static func checkInputSources(_ modules: WinifyModules, defaults: UserDefaults) {
        let model = modules.switcher
        precondition(!model.inputEnabled && !model.inputActions.contains(.cycleAll))
        ModuleID.inputSource.setAdded(true, in: modules)
        precondition(ModuleID.added(in: modules) == [.inputSource] && !model.enabled)
        model.inputActions = [.nextLanguage, .cycleAll]
        let saved = Switcher(defaults: defaults)
        precondition(saved.inputEnabled && saved.inputActions == [.nextLanguage, .cycleAll])
        ModuleID.switcher.setAdded(true, in: modules)
        ModuleID.inputSource.setAdded(false, in: modules)
        precondition(model.enabled && !model.inputEnabled)
        ModuleID.switcher.setAdded(false, in: modules)
        model.inputActions = []
        precondition(Switcher(defaults: defaults).inputActions.isEmpty)
        model.inputActions = InputShortcut.defaults

        let abc = KeyboardSource(id: KeyboardSource.abc, primary: "en")
        let us = KeyboardSource(id: "US", primary: "en_US")
        let pinyin = KeyboardSource(id: "Pinyin", primary: "zh-Hans")
        let zhuyin = KeyboardSource(id: "Zhuyin", primary: "zh-Hant")
        let kana = KeyboardSource(id: "Kana", primary: "ja")
        let other = KeyboardSource(id: "Other", primary: "")
        let all = [abc, pinyin, us, zhuyin, kana, other]
        var history = InputHistory()
        precondition(history.target(.toggleABC, from: abc, in: [abc]) == nil)
        precondition(history.target(.toggleABC, from: kana, in: [kana, pinyin]) == nil)
        precondition(history.target(.sameLanguage, from: pinyin, in: [abc, pinyin]) == nil)
        precondition(history.target(.nextLanguage, from: abc, in: [abc, us]) == nil)
        precondition(history.target(.sameLanguage, from: pinyin, in: all) == zhuyin.id)
        precondition(history.target(.sameLanguage, from: us, in: all) == abc.id)
        precondition(history.target(.nextLanguage, from: other, in: all) == nil)
        precondition(history.target(.nextLanguage, from: zhuyin, in: all) == kana.id)
        history.remember(zhuyin)
        history.remember(abc)
        precondition(history.target(.toggleABC, from: abc, in: all) == zhuyin.id)
        precondition(history.target(.nextLanguage, from: abc, in: all) == zhuyin.id)
        precondition(history.target(.toggleABC, from: zhuyin, in: all) == abc.id)
        precondition(history.target(.toggleABC, from: abc, in: [abc, pinyin]) == pinyin.id)
        precondition(history.target(.nextLanguage, from: abc, in: [abc, pinyin]) == pinyin.id)
        history.remember(us)
        precondition(history.target(.nextLanguage, from: kana, in: all) == us.id)
        precondition(history.target(.cycleAll, from: pinyin, in: all) == us.id)
        precondition(history.target(.cycleAll, from: other, in: all) == abc.id)
        print("PASS  input source language groups, ABC, removed sources, full cycle and persisted toggles")

        var keys = InputShortcuts()
        var enabled = Set(InputShortcut.allCases)
        func send(_ code: Int, _ flags: CGEventFlags, _ type: CGEventType = .flagsChanged,
                  time: UInt64 = 10, repeated: Bool = false, restore: Bool = false) -> (InputShortcut?, Bool) {
            let result = keys.route(type, code: code, flags: flags, time: time, repeated: repeated, enabled: enabled)
            precondition(result.restoreStep == restore)
            return (result.action, result.consume)
        }
        func press(_ code: Int, _ flags: CGEventFlags) {
            precondition(send(code, flags) == (nil, false))
        }
        for shift in [kVK_Shift, kVK_RightShift] {
            press(shift, .maskShift)
            precondition(send(shift, []) == (.toggleABC, false))
            press(shift, .maskShift)
            precondition(send(shift, [], time: 500_000_000) == (nil, false))
            let pairs: [(Int, CGEventFlags, InputShortcut)] = [
                (kVK_Option, .maskAlternate, .nextLanguage), (kVK_RightOption, .maskAlternate, .nextLanguage),
                (kVK_Command, .maskCommand, .sameLanguage), (kVK_RightCommand, .maskCommand, .sameLanguage)
            ]
            for (code, flag, action) in pairs {
                let both: CGEventFlags = [flag, .maskShift]
                press(code, flag)
                for _ in 0..<4 {
                    precondition(send(shift, both) == (action, false))
                    press(shift, flag)
                }
                press(code, [])
                press(shift, .maskShift)
                precondition(send(code, both) == (action, false))
                press(code, .maskShift)
                press(shift, [])
                // A longer shortcut undoes only the last of two steps.
                press(code, flag)
                precondition(send(shift, both) == (action, false))
                press(shift, flag)
                precondition(send(shift, both) == (action, false))
                let third = code == kVK_Command ? kVK_ANSI_4 : kVK_Tab
                precondition(send(third, both, .keyDown, restore: true) == (nil, false))
                precondition(send(third, both, .keyUp) == (nil, false))
                press(shift, flag)
                press(shift, both)
                press(shift, flag)
                press(code, [])
            }
        }
        press(kVK_Control, .maskControl)
        press(kVK_Shift, [.maskControl, .maskShift])
        press(kVK_Shift, .maskControl)
        press(kVK_Control, [])
        for event: CGEventType in [.keyDown, .keyUp, .scrollWheel, .leftMouseDown, .rightMouseDown, .leftMouseDragged] {
            press(kVK_Shift, .maskShift)
            precondition(send(0, .maskShift, event) == (nil, false))
            press(kVK_Shift, [])
        }
        // A Tab session already in progress must not switch languages.
        press(kVK_Option, .maskAlternate)
        precondition(send(kVK_Tab, .maskAlternate, .keyDown) == (nil, false))
        press(kVK_Shift, [.maskShift, .maskAlternate])
        press(kVK_Shift, .maskAlternate)
        press(kVK_Option, [])
        press(kVK_Command, .maskCommand)
        for _ in 0..<3 {
            precondition(send(kVK_Space, .maskCommand, .keyDown) == (.cycleAll, true))
            precondition(send(kVK_Space, .maskCommand, .keyUp) == (nil, true))
        }
        precondition(send(kVK_Space, .maskCommand, .keyDown) == (.cycleAll, true))
        precondition(send(kVK_Space, .maskCommand, .keyDown, repeated: true) == (nil, true))
        press(kVK_Command, [])
        precondition(send(kVK_Space, [], .keyUp) == (nil, true))
        for flags: CGEventFlags in [[], .maskControl, .maskAlternate, [.maskShift, .maskCommand]] {
            precondition(send(kVK_Space, flags, .keyDown) == (nil, false))
        }
        enabled = [.nextLanguage]
        precondition(send(kVK_Space, .maskCommand, .keyDown) == (nil, false))
        press(kVK_Shift, .maskShift)
        press(kVK_Shift, [])
        press(kVK_Command, .maskCommand)
        press(kVK_Shift, [.maskCommand, .maskShift])
        press(kVK_Shift, .maskCommand)
        press(kVK_Command, [])
        press(kVK_RightOption, .maskAlternate)
        precondition(send(kVK_Shift, [.maskShift, .maskAlternate]) == (.nextLanguage, false))
        press(kVK_RightOption, .maskShift)
        press(kVK_Shift, [])
        print("PASS  immediate modifier pairs, repeated Shift and Space, no double step and longer shortcuts")
        print("PASS  modifier order, Shift gestures, disabled chords, Tab, mouse and Command-Space routing")
    }
}
