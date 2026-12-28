import AppKit
import Carbon

// Finder object specifiers and commands shared by native rename and icon placement.
struct FinderEvents {
    typealias Descriptor = NSAppleEventDescriptor
    let pid: pid_t
    var deadline: TimeInterval? = nil

    func event(_ suite: AEEventClass, _ command: AEEventID) -> Descriptor {
        Descriptor(eventClass: suite, eventID: command, targetDescriptor: Descriptor(processIdentifier: pid),
                   returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    func specifier(_ type: OSType, form: OSType, key: Descriptor,
                   container: Descriptor = .null()) throws -> Descriptor {
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: type), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(Descriptor(enumCode: form), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(key, forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        guard let result = record.coerce(toDescriptorType: DescType(typeObjectSpecifier))
        else { throw CocoaError(.fileReadUnknown) }
        return result
    }

    func property(_ code: OSType, of object: Descriptor = .null()) throws -> Descriptor {
        try specifier(cProperty, form: OSType(formPropertyID), key: Descriptor(typeCode: code), container: object)
    }

    func send(_ request: Descriptor) throws -> Descriptor {
        let remaining = deadline.map { $0 - ProcessInfo.processInfo.systemUptime } ?? 0.5
        guard remaining > 0 else { throw CocoaError(.userCancelled) }
        let reply = try request.sendEvent(options: [.waitForReply, .neverInteract], timeout: min(remaining, 0.5))
        if let code = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value, code != noErr {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(code))
        }
        return reply
    }

    func selectionRequest() throws -> Descriptor {
        let query = event(kAECoreSuite, kAEGetData)
        query.setParam(try property(pSelection), forKeyword: keyDirectObject)
        query.setParam(Descriptor(typeCode: typeFileURL), forKeyword: keyAERequestedType)
        return query
    }

    func get(_ object: Descriptor, as type: DescType? = nil) throws -> Descriptor {
        let query = event(kAECoreSuite, kAEGetData)
        query.setParam(object, forKeyword: keyDirectObject)
        if let type { query.setParam(Descriptor(typeCode: type), forKeyword: keyAERequestedType) }
        guard let value = try send(query).paramDescriptor(forKeyword: keyDirectObject) else { throw CocoaError(.fileReadUnknown) }
        return value
    }

    func set(_ object: Descriptor, to value: Descriptor) throws {
        let request = event(kAECoreSuite, kAESetData)
        request.setParam(object, forKeyword: keyDirectObject)
        request.setParam(value, forKeyword: keyAEData)
        _ = try send(request)
    }
}
