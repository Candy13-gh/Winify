import CryptoKit
import Foundation
import IOKit.hidsystem

enum ModifierMap {
    typealias Pair = [String: UInt64]
    static let source = kIOHIDKeyboardModifierMappingSrcKey
    static let destination = kIOHIDKeyboardModifierMappingDstKey

    // HID usage page 7, left/right Control and GUI (Win/Command).
    static let swap: [Pair] = [(0xE0, 0xE3), (0xE4, 0xE7)].flatMap { left, right in
        let control = 0x700000000 | UInt64(left)
        let command = 0x700000000 | UInt64(right)
        return [[source: control, destination: command], [source: command, destination: control]]
    }

    static func affectsModifiers(_ pair: Pair) -> Bool {
        swap.contains { $0[source] == pair[source] }
    }

    static func read(_ value: Any?) -> [Pair]? {
        guard let value else { return [] }
        guard let pairs = value as? [Pair],
              pairs.allSatisfy({ $0[source] != nil && $0[destination] != nil }) else { return nil }
        return pairs
    }
}

struct KeyboardDevice {
    let registryID: UInt64
    let id: String
    let name: String
    let connection: String
    let systemMappings: [ModifierMap.Pair]?
    let read: () -> [ModifierMap.Pair]?
    let write: ([ModifierMap.Pair]) -> Bool

    // Enumerate services only. Never open a keyboard or subscribe to input reports.
    static func connected() -> [KeyboardDevice]? {
        let client = IOHIDEventSystemClientCreateSimpleClient(nil)
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient],
              !services.isEmpty else { return nil }
        return services.compactMap { service in
            guard IOHIDServiceClientConformsTo(service, 1, 6) != 0,
                  let registryID = IOHIDServiceClientGetRegistryID(service) as? NSNumber else { return nil }
            return KeyboardDevice(registryID: registryID.uint64Value, property: {
                IOHIDServiceClientCopyProperty(service, $0 as CFString)
            }, write: { mappings in
                withExtendedLifetime(client) {
                    IOHIDServiceClientSetProperty(service, kIOHIDUserKeyUsageMapKey as CFString, mappings as CFArray)
                }
            })
        }
    }

    init?(registryID: UInt64, property: @escaping (String) -> Any?,
          write: @escaping ([ModifierMap.Pair]) -> Bool) {
        func number(_ key: String) -> Int? { (property(key) as? NSNumber)?.intValue }
        func text(_ key: String) -> String {
            (property(key) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let transport = text("Transport").lowercased()
        let bluetooth = transport.hasPrefix("bluetooth")
        let product = text("Product")
        let vendor = number("VendorID") ?? 0
        guard number("PrimaryUsagePage") == 1, number("PrimaryUsage") == 6,
              (number("Built-In") ?? 0) == 0, (number("HIDVirtualDevice") ?? 0) == 0,
              (number("VirtualHIDevice") ?? 0) == 0, bluetooth || transport == "usb",
              vendor != 0x05AC, !(bluetooth && vendor == 0x004C),
              !text("Manufacturer").lowercased().hasPrefix("apple"),
              !product.lowercased().hasPrefix("apple "), !product.localizedCaseInsensitiveContains("Magic Keyboard"),
              !product.localizedCaseInsensitiveContains("virtual") else { return nil }

        self.registryID = registryID
        name = product.isEmpty ? "外接键盘" : product
        connection = bluetooth ? "蓝牙" : "USB"
        // Remember exclusions across reconnects without saving a raw serial number.
        let serial = text("SerialNumber")
        let location = number("LocationID") ?? 0
        let token = serial.isEmpty || serial.allSatisfy({ $0 == "0" }) ? "port:\(location)" : "serial:\(serial)"
        let identity = "\(transport):\(vendor):\(number("ProductID") ?? 0):\(token)"
        id = Data(SHA256.hash(data: Data(identity.utf8))).base64EncodedString()
        systemMappings = ModifierMap.read(property(kIOHIDKeyboardModifierMappingPairsKey))
        read = { ModifierMap.read(property(kIOHIDUserKeyUsageMapKey)) }
        self.write = write
    }
}
