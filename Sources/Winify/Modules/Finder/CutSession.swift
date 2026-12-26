import AppKit

// One named pasteboard per Winify session, shared with the Finder extension.
// Store only the change count, never file names or targets. A clipboard manager
// restoring an old set of URLs cannot restore its cut status.
final class CutSession {
    private static let type = NSPasteboard.PasteboardType("io.github.candy13-gh.Winify.cut-count")
    private static let prefix = "io.github.candy13-gh.Winify.cut."
    private let state: NSPasteboard
    private let owner: Bool
    var revision: Int { state.changeCount }
    var name: String { state.name.rawValue }

    init() {
        state = NSPasteboard(name: .init(Self.prefix + UUID().uuidString))
        owner = true
    }

    init?(name: String) {
        guard name.hasPrefix(Self.prefix), UUID(uuidString: String(name.dropFirst(Self.prefix.count))) != nil else { return nil }
        state = NSPasteboard(name: .init(name))
        owner = false
    }

    deinit { if owner { state.releaseGlobally() } }

    func mark(_ count: Int) {
        state.clearContents()
        state.setString(String(count), forType: Self.type)
    }

    func matches(_ count: Int) -> Bool {
        state.string(forType: Self.type) == String(count)
    }

    func cancel() { state.clearContents() }
}
