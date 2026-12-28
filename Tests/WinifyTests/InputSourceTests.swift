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
                  time: UInt64 = 10, repeated: Bool = false) -> (InputShortcut?, Bool) {
            keys.route(type, code: code, flags: flags, time: time, repeated: repeated, enabled: enabled)
        }
        func press(_ code: Int, _ flags: CGEventFlags) {
            precondition(send(code, flags) == (nil, false))
        }
        for shift in [kVK_Shift, kVK_RightShift] {
            press(shift, .maskShift)
            precondition(send(shift, []) == (.toggleABC, false))
            press(shift, .maskShift)
            precondition(send(shift, [], time: 500_000_000) == (nil, false))
            press(kVK_RightCommand, .maskCommand)
            press(shift, [.maskCommand, .maskShift])
            press(kVK_RightCommand, .maskShift)
            precondition(send(shift, []) == (.sameLanguage, false))
            press(shift, .maskShift)
            press(kVK_Option, [.maskAlternate, .maskShift])
            press(shift, .maskAlternate)
            precondition(send(kVK_Option, []) == (.nextLanguage, false))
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
        for (code, flag) in [(kVK_Option, CGEventFlags.maskAlternate), (kVK_Command, .maskCommand)] {
            press(code, flag)
            press(kVK_Shift, [flag, .maskShift])
            precondition(send(kVK_Tab, [flag, .maskShift], .keyDown) == (nil, false))
            press(kVK_Shift, flag)
            press(code, [])
        }
        press(kVK_Command, .maskCommand)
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
        press(kVK_Shift, [.maskShift, .maskAlternate])
        press(kVK_RightOption, .maskShift)
        precondition(send(kVK_Shift, []) == (.nextLanguage, false))
        print("PASS  modifier order, Shift gestures, disabled chords, Tab, mouse and Command-Space routing")
    }
}
