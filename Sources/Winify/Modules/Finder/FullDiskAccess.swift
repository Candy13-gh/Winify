import AppKit
import Darwin

enum FullDiskAccess {
    static let root = URL(fileURLWithPath: "/", isDirectory: true)
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    @MainActor static func openSettings() -> Bool {
        NSWorkspace.shared.open(settingsURL)
    }

    enum Status: Equatable {
        case granted, denied, unavailable(Int32)
    }

    // macOS 27 removed the old per-user path. Check the system-wide
    // protected file instead. Never read or query the database.
    static func probeURL(majorVersion: Int, home: URL) -> URL {
        let base = majorVersion >= 27 ? root : home
        return base.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db", isDirectory: false)
    }

    static func status() -> Status {
        probe(probeURL(majorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                       home: FileManager.default.homeDirectoryForCurrentUser))
    }

    static func isGranted() -> Bool { status() == .granted }

    static func probe(_ file: URL) -> Status {
        let fd = Darwin.open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            let code = errno
            return code == EPERM || code == EACCES ? .denied : .unavailable(code)
        }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { return .unavailable(errno) }
        return (info.st_mode & S_IFMT) == S_IFREG ? .granted : .unavailable(EINVAL)
    }
}
