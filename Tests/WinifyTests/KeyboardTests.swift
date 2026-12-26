import Foundation
import IOKit.hidsystem

final class TestKeyboard {
    var info: [String: Any] = ["PrimaryUsagePage": 1, "PrimaryUsage": 6, "Transport": "USB",
        "Product": "USB Keyboard", "ProductID": 12, "VendorID": 23, "LocationID": 45]
    var mappings = [ModifierMap.Pair]()
    var registryID: UInt64 = 1
    var writes = 0
    var writable = true

    func device() -> KeyboardDevice? {
        KeyboardDevice(registryID: registryID, property: { key in
            if key == kIOHIDUserKeyUsageMapKey { return self.mappings as NSArray }
            return self.info[key]
        }, write: {
            self.writes += 1
            guard self.writable else { return false }
            self.mappings = $0
            return true
        })
    }
}

extension AutoQuitTests {
    static func checkKeyboard(_ modules: WinifyModules, defaults: UserDefaults) {
        precondition(!modules.keyboard.enabled)
        ModuleID.keyboard.setAdded(true, in: modules)
        precondition(ModuleID.added(in: modules) == [.keyboard])
        ModuleID.keyboard.setAdded(false, in: modules)
        let usb = TestKeyboard()
        let original = usb.info
        for entry: [String: Any] in [["Built-In": 1], ["VendorID": 0x05AC],
                                    ["VendorID": 0x4C, "Transport": "Bluetooth"],
                                    ["Manufacturer": "Apple Inc."], ["Product": "Magic Keyboard"],
                                    ["Transport": "Virtual"], ["PrimaryUsage": 2],
                                    ["PrimaryUsagePage": 7], ["HIDVirtualDevice": 1]] {
            usb.info = original.merging(entry) { _, value in value }
            precondition(usb.device() == nil)
        }
        usb.info = original
        usb.info["SerialNumber"] = "sample-a"
        let id = usb.device()!.id
        usb.info["LocationID"] = 123
        precondition(usb.device()!.id == id && !id.contains("sample-a"))
        let other = TestKeyboard()
        other.info["SerialNumber"] = "sample-b"
        precondition(other.device()!.id != id)
        other.info["Transport"] = "Bluetooth Low Energy"
        other.registryID = 2
        let extra: ModifierMap.Pair = [ModifierMap.source: 0x700000039, ModifierMap.destination: 0x700000029]
        usb.mappings = [extra]
        var plugged = [usb]
        let hardware = { plugged.compactMap { $0.device() } }
        let model = KeyboardModule(defaults: defaults, devices: hardware)
        model.start()
        precondition(usb.writes == 0)
        model.enabled = true
        precondition(model.ready && usb.mappings == [extra] + ModifierMap.swap)
        let directions = Dictionary(uniqueKeysWithValues: ModifierMap.swap.map {
            ($0[ModifierMap.source]!, $0[ModifierMap.destination]!)
        })
        precondition(directions == [0x7000000E0: 0x7000000E3, 0x7000000E3: 0x7000000E0,
                                    0x7000000E4: 0x7000000E7, 0x7000000E7: 0x7000000E4])
        plugged.append(other)
        model.refresh()
        precondition(usb.writes == 1 && other.mappings == ModifierMap.swap && model.rows.count == 2)
        model.setIncluded(false, id: id)
        precondition(usb.mappings == [extra] && other.writes == 1)
        model.stop()
        precondition(other.mappings.isEmpty)
        let saved = KeyboardModule(defaults: defaults, devices: hardware)
        usb.registryID = 3
        saved.start()
        precondition(!saved.includes(id) && usb.writes == 2 && other.mappings == ModifierMap.swap)
        plugged = [usb]
        saved.refresh()
        precondition(saved.rows.count == 1 && saved.rows[0].status == .excluded)
        usb.info[kIOHIDKeyboardModifierMappingPairsKey] = ModifierMap.swap
        saved.setIncluded(true, id: id)
        precondition(saved.rows[0].status == .conflict && usb.writes == 2)
        usb.info[kIOHIDKeyboardModifierMappingPairsKey] = nil
        usb.mappings = ModifierMap.swap
        saved.refresh()
        saved.enabled = false
        precondition(usb.mappings == ModifierMap.swap && usb.writes == 2)
        usb.mappings = []
        usb.writable = false
        saved.enabled = true
        precondition(!saved.ready && saved.rows[0].status == .failed)
        let attempts = usb.writes
        saved.refresh(periodic: true)
        precondition(usb.writes == attempts)
        usb.writable = true
        saved.refresh()
        precondition(saved.ready && usb.mappings == ModifierMap.swap)
        usb.mappings = []
        saved.refresh()
        precondition(usb.mappings == ModifierMap.swap)
        usb.mappings.append(extra)
        saved.enabled = false
        precondition(usb.mappings == [extra])
        saved.stop()
        print("PASS  external keyboards, left/right Ctrl ↔ Command, hot-plug, exclusions, remap conflicts and cleanup")
    }
}
