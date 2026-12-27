import AppKit

struct FileTransfer {
    let sources: [URL]
    let folder: URL
    let moving: Bool

    enum Failure: LocalizedError {
        case recursive, invalid
        var errorDescription: String? {
            switch self {
            case .recursive: return "不能把文件夹粘贴到它自己或它的子文件夹中。"
            case .invalid: return "剪贴板中的文件已变更或不再可用。"
            }
        }
    }

    @discardableResult func run(feedback: (FinderSound) -> Void) throws -> [MovedItem] {
        let files = FileManager.default
        guard folder.isFileURL, !sources.isEmpty else { throw Failure.invalid }
        let destination = folder.resolvingSymlinksInPath().standardizedFileURL
        // Validate the entire selection before moving the first item.
        var sourcePaths = Set<String>()
        for source in sources {
            guard source.isFileURL, source.standardizedFileURL.path != "/",
                  files.fileExists(atPath: source.path) else { throw Failure.invalid }
            let resolved = source.resolvingSymlinksInPath().standardizedFileURL
            if destination.pathComponents.starts(with: resolved.pathComponents) { throw Failure.recursive }
            var relation = FileManager.URLRelationship.other
            if (try? files.getRelationship(&relation, ofDirectoryAt: resolved, toItemAt: destination)) != nil,
               relation != .other { throw Failure.recursive }
            guard sourcePaths.insert(source.standardizedFileURL.path).inserted else { throw Failure.invalid }
        }
        for source in sources {
            var parent = source.standardizedFileURL.deletingLastPathComponent()
            while parent.path != "/" {
                if sourcePaths.contains(parent.path) { throw Failure.recursive }
                let next = parent.deletingLastPathComponent()
                if next == parent { break }
                parent = next
            }
        }
        var moved = [MovedItem]()
        for source in sources {
            if moving && source.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == destination.path {
                continue
            }
            let name = source.lastPathComponent
            let ext = (name as NSString).pathExtension
            let base = (name as NSString).deletingPathExtension
            var target = folder.appendingPathComponent(name, isDirectory: false)
            var index = 2
            while files.fileExists(atPath: target.path) {
                let numbered = base + " (\(index))" + (ext.isEmpty ? "" : "." + ext)
                target = folder.appendingPathComponent(numbered, isDirectory: false)
                index += 1
                if index > 10000 { throw CocoaError(.fileWriteFileExists) }
            }
            if moving {
                let parent = try MovedItem.Identity(source.deletingLastPathComponent())
                try files.moveItem(at: source, to: target)
                moved.append(try MovedItem(original: source, parent: parent, target: target,
                                           identity: MovedItem.Identity(target)))
            } else { try files.copyItem(at: source, to: target) }
        }
        // Moving within the same folder is a no-op.
        if !moving || !moved.isEmpty { feedback(.paste) }
        return moved
    }
}

struct MovedItem {
    typealias Identity = FileIdentity

    enum Failure: LocalizedError {
        case changed, occupied
        var errorDescription: String? {
            switch self {
            case .changed: return "移动的项目或原文件夹已变更，无法安全地移回。"
            case .occupied: return "原位置已有同名项目，无法移回。"
            }
        }
    }

    let original: URL
    let parent: Identity
    let target: URL
    let identity: Identity

    private func validate() throws {
        guard try Identity(target) == identity,
              try Identity(original.deletingLastPathComponent()) == parent else { throw Failure.changed }
        var info = stat()
        guard lstat(original.path, &info) != 0, errno == ENOENT else { throw Failure.occupied }
    }

    static func restore(_ items: [Self]) throws {
        // Check the entire batch before moving anything, including numbered destinations.
        for item in items { try item.validate() }
        for item in items.reversed() {
            try item.validate()
            try FileManager.default.moveItem(at: item.target, to: item.original)
        }
    }
}

// A clipboard change, Winify restart or module shutdown cancels a pending
// cut. Never treat external pasteboard metadata as permission to move files.
@MainActor final class FileClipboard {
    private var cut: (count: Int, paths: [String])?
    private var lastMove: (token: UUID, items: [MovedItem])?
    private var busy = false
    private var session: CutSession?
    func join(_ name: String?) {
        guard name != session?.name else { return }
        cut = nil
        lastMove = nil
        session = name.flatMap(CutSession.init(name:))
    }

    private let board: NSPasteboard

    init(board: NSPasteboard = .general) { self.board = board }
    func cancelCut() {
        cut = nil
        session?.cancel()
    }

    private func isCut(_ count: Int, urls: [URL]) -> Bool {
        if let session { return session.matches(count) }
        return cut?.count == count && cut?.paths == urls.map(\.path)
    }

    func write(_ urls: [URL], cutting: Bool) throws {
        guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return }
        cancelCut()
        board.clearContents()
        guard board.writeObjects(urls as [NSURL]) else { throw FileTransfer.Failure.invalid }
        if cutting {
            if let session { session.mark(board.changeCount) }
            else { cut = (board.changeCount, urls.map(\.path)) }
        }
    }

    func transfer(to folder: URL) throws -> FileTransfer {
        guard let urls = board.readObjects(forClasses: [NSURL.self],
                  options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else {
            throw FileTransfer.Failure.invalid
        }
        let moving = isCut(board.changeCount, urls: urls)
        return FileTransfer(sources: urls, folder: folder, moving: moving)
    }

    func paste(to folder: URL, expectedCount: Int) async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let current = session
        let count = board.changeCount
        guard count == expectedCount, let kind = PasteContent.available(on: board) else { return }
        if kind != .files {
            guard let payload = PasteContent.read(from: board, count: count) else { return }
            let grants = try await FolderAccess.grants([folder], purpose: .paste)
            defer { withExtendedLifetime(grants) {} }
            guard session === current, board.changeCount == count else { return }
            cancelCut()
            lastMove = nil
            try await payload.save(in: folder)
            return
        }
        let job = try transfer(to: folder)
        guard board.changeCount == count else { return }
        if board.name == .general, let current, FolderAccess.fullDiskAccess,
           try await FolderAccess.requestFinderPaste(to: folder, count: count, moving: job.moving, session: current.name) {
            lastMove = nil
            return
        }
        guard current === session, count == board.changeCount,
              isCut(count, urls: job.sources) == job.moving else { return }
        let parents = Set(job.sources.map { $0.deletingLastPathComponent() })
        let grants = try await FolderAccess.grants(Array(parents.union([folder])), purpose: .paste)
        defer { withExtendedLifetime(grants) {} }
        guard current === session, count == board.changeCount,
              isCut(count, urls: job.sources) == job.moving else { return }
        cancelCut()
        lastMove = nil
        let moved = try await Task.detached(priority: .userInitiated) {
            try job.run(feedback: { $0.play() })
        }.value
        if job.moving && board.changeCount == count { board.clearContents() }
        NSWorkspace.shared.noteFileSystemChanged(folder.path)
        guard !moved.isEmpty, let current, current === session else { return }
        let token = UUID()
        lastMove = (token, moved)
        do { try await FolderAccess.registerUndo(token) }
        catch {
            lastMove = nil
            NSLog("Winify: move succeeded but undo registration failed")
        }
    }

    func undo(_ token: UUID) async throws {
        guard !busy, let move = lastMove, move.token == token, let current = session else { return }
        lastMove = nil
        busy = true
        defer { busy = false }
        let parents = Set(move.items.flatMap { [$0.target.deletingLastPathComponent(), $0.original.deletingLastPathComponent()] })
        let grants = try await FolderAccess.grants(Array(parents), purpose: .paste)
        defer { withExtendedLifetime(grants) {} }
        guard current === session else { return }
        try await Task.detached(priority: .userInitiated) { try MovedItem.restore(move.items) }.value
        for parent in parents { NSWorkspace.shared.noteFileSystemChanged(parent.path) }
    }
}
