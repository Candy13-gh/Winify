import AppKit

enum FolderAccess {
    @MainActor static var fullDiskAccess = false

    final class Grant {
        private let scoped: URL
        init(_ url: URL) { scoped = url }
        deinit { scoped.stopAccessingSecurityScopedResource() }
    }

    struct MissingAccess: LocalizedError {
        var errorDescription: String? { "请在 Winify 主窗口点击「！」，开启完全磁盘访问权限。" }
    }

    static func resolve(_ data: Data, folders: [URL]) throws -> [Grant] {
        guard !data.isEmpty else { throw CocoaError(.fileReadNoPermission) }
        let bookmarks = try PropertyListDecoder().decode([Data].self, from: data)
        guard bookmarks.count == folders.count else { throw GrantChannel.Failure.transfer }
        return try zip(bookmarks, folders).map { bookmark, expected in
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI],
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            guard url.isFileURL, url.standardizedFileURL.path == expected.standardizedFileURL.path,
                  url.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
            return Grant(url)
        }
    }

    @MainActor static func grants(_ folders: [URL]) async throws -> [Grant] {
        guard fullDiskAccess else { throw MissingAccess() }
        let request = FolderRequest(purpose: .create, folders: folders)
        let data = try await exchange(request)
        guard fullDiskAccess else { throw MissingAccess() }
        return try resolve(data, folders: folders)
    }

    static func requestRemoval(_ urls: [URL], permanent: Bool, session: String,
                               opened: TimeInterval, invoked: TimeInterval) async throws {
        let request = FolderRequest(purpose: permanent ? .deleteImmediately : .trash, folders: [],
                                    selection: urls, sessionName: session, menuUptime: invoked,
                                    removalMenuOpened: opened)
        guard try await exchange(request) == FolderRequest.accepted else { throw GrantChannel.Failure.transfer }
    }

    struct CommandUnavailable: LocalizedError {
        var errorDescription: String? { "请在访达中重新选择项目或目标位置，再试一次。" }
    }

    static func requestCommand(_ request: FolderRequest) async throws {
        guard try await exchange(request) == FolderRequest.accepted else { throw CommandUnavailable() }
    }

    static func report(_ error: Error, title: String) async {
        let notice = FolderRequest.OperationFailure(title: title, detail: String(error.localizedDescription.prefix(500)))
        let request = FolderRequest(purpose: .reportError, folders: [], failure: notice)
        // Never display a modal alert in Finder Sync, even when the host is unavailable.
        do { _ = try await exchange(request) }
        catch { NSLog("Winify: could not deliver Finder error to host") }
    }

    private static func exchange(_ request: FolderRequest) async throws -> Data {
        let id = UUID()
        let directory = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("tmp", isDirectory: true)
        let path = GrantChannel.path(in: directory, id: id)
        let host = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try await Task.detached(priority: .userInitiated) {
            try GrantChannel.request(PropertyListEncoder().encode(request), path: path, from: host,
                                     awaitingGrant: request.awaitingGrant) {
                DistributedNotificationCenter.default().postNotificationName(
                    FinderSettings.access, object: id.uuidString, userInfo: nil, deliverImmediately: true)
            }
        }.value
    }
}
