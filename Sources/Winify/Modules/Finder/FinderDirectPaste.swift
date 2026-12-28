import AppKit
import Carbon

// Finder's Edit menu acts on the focused view. For a background context
// menu, address the destination reported by the signed extension directly.
struct FinderDirectPaste {
    let files: [URL]
    let destination: URL
    let move: Bool
    let pid: pid_t

    static func files(on board: NSPasteboard, count: Int) -> [URL]? {
        guard board.changeCount == count, let items = board.pasteboardItems, !items.isEmpty,
              let urls = board.readObjects(forClasses: [NSURL.self],
                                           options: [.urlReadingFileURLsOnly: true]) as? [URL],
              urls.count == items.count, board.changeCount == count else { return nil }
        return urls
    }

    // Leave collisions, same-folder duplicates, links and cross-volume moves
    // to the interactive Finder command. Never split a multi-item operation.
    func canAddressDirectly() -> Bool {
        guard !files.isEmpty, destination.isFileURL, destination.host?.isEmpty != false || destination.host?.lowercased() == "localhost",
              destination.standardizedFileURL.path != "/", !destination.pathComponents.contains(".."),
              let target = try? FileIdentity(destination) else { return false }
        var directory = stat()
        guard lstat(destination.path, &directory) == 0, directory.st_mode & S_IFMT == S_IFDIR else { return false }
        var names = Set<String>()
        for file in files {
            guard file.isFileURL, file.host?.isEmpty != false, file.pathComponents.count > 1,
                  !file.pathComponents.contains(".."), !file.pathComponents.contains("."),
                  names.insert(file.lastPathComponent.lowercased()).inserted else { return false }
            var info = stat()
            guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK,
                  !move || info.st_dev == target.device else { return false }
            let output = destination.appendingPathComponent(file.lastPathComponent, isDirectory: false)
            guard lstat(output.path, &info) != 0, errno == ENOENT else { return false }
        }
        return true
    }

    private var eventID: AEEventID { AEEventID(move ? kAEMove : kAEClone) }

    func available() -> Bool {
        guard canAddressDirectly() else { return false }
        let finder = NSAppleEventDescriptor(processIdentifier: pid)
        let status = AEDeterminePermissionToAutomateTarget(finder.aeDesc, AEEventClass(kAECoreSuite), eventID, false)
        // Sending the first real command may bring up the system consent dialog.
        return status == noErr || status == errAEEventWouldRequireUserConsent
    }

    func event() -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kAECoreSuite), eventID: eventID,
            targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        let items = NSAppleEventDescriptor.list()
        for (i, url) in files.enumerated() {
            items.insert(NSAppleEventDescriptor(fileURL: url), at: i + 1)
        }
        event.setParam(items, forKeyword: AEKeyword(keyDirectObject))
        event.setParam(NSAppleEventDescriptor(fileURL: destination), forKeyword: AEKeyword(keyAEInsertHere))
        event.setParam(NSAppleEventDescriptor(boolean: false), forKeyword: AEKeyword(keyAEReplacing))
        return event
    }

    // A timeout can occur after Finder has started transferring files.
    // Report the result without ever reissuing the operation as a keystroke.
    func send() -> Int {
        do {
            let reply = try event().sendEvent(options: [.waitForReply, .neverInteract], timeout: 120)
            return Int(reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0)
        } catch {
            return (error as NSError).code
        }
    }
}
