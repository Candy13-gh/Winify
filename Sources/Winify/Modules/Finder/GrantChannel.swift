import AppKit
import Security
import Darwin

// A temporary bookmark conveys access to its recipient. Never put one in
// distributed notifications, preferences of the host, or a pasteboard.
// Use a short-lived local socket and check the peer against the installed code.
enum GrantChannel {
    enum Failure: LocalizedError {
        case socket, peer, transfer, timeout
        var errorDescription: String? {
            switch self {
            case .socket, .timeout: return "无法连接 Winify，请确认主程序正在运行。"
            case .peer: return "未能验证 Winify 与访达扩展的身份，请检查安装版本。"
            case .transfer: return "未能获取此次操作所需的目录访问权限。"
            }
        }
    }
    static let limit = 4 * 1024 * 1024

    static func path(in directory: URL, id: UUID) -> String {
        directory.appendingPathComponent("wf-" + id.uuidString.prefix(16)).path
    }

    private static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        var address = sockaddr_un()
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.socket }
        address.sun_family = sa_family_t(AF_UNIX)
        let length = MemoryLayout<sockaddr_un>.size
        address.sun_len = UInt8(length)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(length)) }
        }
    }

    private static func verifyExtension(_ fd: Int32, expected: URL) throws {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout.size(ofValue: token))
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else { throw Failure.peer }
        let audit = withUnsafeBytes(of: token) { Data($0) }
        let attributes = [kSecGuestAttributeAudit as String: audit] as CFDictionary
        var guest: SecCode?
        var installed: SecStaticCode?
        var requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess, let guest,
              SecStaticCodeCreateWithPath(expected as CFURL, [], &installed) == errSecSuccess, let installed,
              SecCodeCopyDesignatedRequirement(installed, [], &requirement) == errSecSuccess, let requirement,
              SecCodeCheckValidity(guest, [], requirement) == errSecSuccess else { throw Failure.peer }
    }

    private static func configure(_ fd: Int32) {
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
    }

    static func request(_ data: Data, path: String, from host: URL, awaitingGrant: Bool = false, ready: () -> Void) throws -> Data {
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { throw Failure.socket }
        defer { close(listener) }
        let bound = try withAddress(path) { Darwin.bind(listener, $0, $1) }
        guard bound == 0 else { throw Failure.socket }
        defer { unlink(path) }
        guard chmod(path, 0o600) == 0, listen(listener, 1) == 0 else { throw Failure.socket }
        ready()
        var watch = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        guard poll(&watch, 1, 5000) > 0 else { throw Failure.timeout }
        let client = accept(listener, nil, nil)
        guard client >= 0 else { throw Failure.socket }
        defer { close(client) }
        configure(client)
        // The extension sandbox cannot inspect an arbitrary peer's executable.
        // Require the logged-in user's running host at this exact bundle path.
        var uid: uid_t = 0
        var gid: gid_t = 0
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout.size(ofValue: pid))
        guard getpeereid(client, &uid, &gid) == 0, uid == geteuid(),
              getsockopt(client, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0,
              let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              app.bundleURL?.standardizedFileURL.path == host.standardizedFileURL.path else {
            throw Failure.peer
        }
        try send(data, to: client)
        // The verified host can be waiting on a user answering a system
        // prompt for Desktop, Documents or Downloads. Only extend this read.
        if awaitingGrant {
            var timeout = timeval(tv_sec: 120, tv_usec: 0)
            guard setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout,
                             socklen_t(MemoryLayout.size(ofValue: timeout))) == 0 else { throw Failure.socket }
        }
        return try receive(from: client)
    }

    private static func receive(from client: Int32) throws -> Data {
        var data = Data()
        var bytes = [UInt8](repeating: 0, count: 4096)
        while data.count <= limit {
            let n = read(client, &bytes, bytes.count)
            if n < 0 && errno == EINTR { continue }
            if n < 0 && errno == EAGAIN { throw Failure.timeout }
            guard n >= 0 else { throw Failure.transfer }
            if n == 0 { return data }
            data.append(contentsOf: bytes.prefix(n))
        }
        throw Failure.transfer
    }

    static func respond(path: String, to plugin: URL, reply: (Data) throws -> Data) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.socket }
        defer { close(fd) }
        configure(fd)
        let connected = try withAddress(path) { Darwin.connect(fd, $0, $1) }
        guard connected == 0 else { throw Failure.socket }
        try verifyExtension(fd, expected: plugin)
        let request = try receive(from: fd)
        try send(reply(request), to: fd)
    }

    private static func send(_ data: Data, to fd: Int32) throws {
        guard data.count <= limit else { throw Failure.transfer }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let n = write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                guard n > 0 else { throw Failure.transfer }
                offset += n
            }
        }
        guard shutdown(fd, SHUT_WR) == 0 else { throw Failure.transfer }
    }
}

struct FolderRequest: Codable {
    enum Purpose: String, Codable { case create, renameCreatedFile, finderCopy, finderCut, finderPaste, finderRename, trash, deleteImmediately, reportError }
    let purpose: Purpose
    let folders: [URL]
    var pasteboardCount: Int? = nil
    var selection: [URL]? = nil
    var sessionName: String? = nil
    var menuUptime: TimeInterval? = nil
    var removalMenuOpened: TimeInterval? = nil
    var menuPoint: CGPoint? = nil
    var failure: OperationFailure? = nil
    struct OperationFailure: Codable {
        let title: String
        let detail: String
    }
    var usesNewFileModule: Bool { purpose == .create || purpose == .renameCreatedFile }
    var awaitingGrant: Bool { purpose == .create }
    static let accepted = Data([1])
    static let declined = Data([0])

    // Only the file operation's containing directories need temporary access.
    // No disk-wide security-scoped bookmark is ever passed to the extension.
    func reply(allowedRoot: URL) throws -> Data {
        let root = allowedRoot.standardizedFileURL.pathComponents
        guard purpose == .create, folders.count == 1 else { throw GrantChannel.Failure.transfer }
        let bookmarks = try folders.map { folder -> Data in
            guard folder.isFileURL, folder.host?.isEmpty != false,
                  folder.standardizedFileURL.path != "/",
                  folder.standardizedFileURL.pathComponents.starts(with: root),
                  folder.resolvingSymlinksInPath().pathComponents.starts(with: root) else {
                throw CocoaError(.fileReadNoPermission)
            }
            return try folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        return try PropertyListEncoder().encode(bookmarks)
    }
}
