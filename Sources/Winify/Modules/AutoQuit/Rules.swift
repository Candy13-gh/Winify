import Foundation

struct AppRule: Identifiable, Codable, Equatable {
    let id: String
    let path: String
    var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }

    static func nameOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        let order = lhs.name.localizedStandardCompare(rhs.name)
        return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
    }

    init?(url: URL) {
        let app = url.resolvingSymlinksInPath().standardizedFileURL
        guard let bundleID = Bundle(url: app)?.bundleIdentifier,
              !QuitRules.protected.contains(bundleID) else { return nil }
        id = bundleID
        path = app.path
    }
}

struct QuitRules: Codable, Equatable {
    enum Mode: String, Codable { case include, exclude }
    static let protected: Set<String> = [
        "io.github.candy13-gh.Winify", "com.apple.finder", "com.apple.dock",
        "com.apple.loginwindow", "com.apple.Spotlight", "com.apple.notificationcenterui"
    ]
    static let delayRange = 0...5000

    var enabled = false
    var delay = 300
    var mode = Mode.include
    var included = [AppRule]()
    var excluded = [AppRule]()
    var current: [AppRule] {
        get { mode == .include ? included : excluded }
        set {
            if mode == .include { included = newValue } else { excluded = newValue }
        }
    }

    mutating func add(_ apps: [AppRule]) {
        var ids = Set(current.map(\.id))
        let additions = apps.filter { ids.insert($0.id).inserted }
        guard !additions.isEmpty else { return }
        current = (current + additions).sorted(by: AppRule.nameOrder)
    }

    func allows(_ id: String) -> Bool {
        !Self.protected.contains(id) && (current.contains { $0.id == id } == (mode == .include))
    }

    static func clamp(_ value: Int) -> Int { min(delayRange.upperBound, max(delayRange.lowerBound, value)) }
}

// A token belongs to a single transition from a visible window to no windows.
// Reopening, pausing or starting a newer countdown invalidates even an in-flight AX read.
struct Countdown {
    private var ticket: UUID?

    mutating func start() -> UUID {
        let id = UUID()
        ticket = id
        return id
    }

    mutating func cancel() { ticket = nil }
    func isCurrent(_ id: UUID) -> Bool { id == ticket }

    mutating func finish(_ id: UUID, remaining: Int?) -> Bool {
        guard isCurrent(id) else { return false }
        ticket = nil
        return remaining == 0
    }
}
