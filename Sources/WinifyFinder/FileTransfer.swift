import AppKit

// Finder normally chooses the name. For direct copies, read the user's
// localized duplicate suffixes, even if the extension itself runs in English.
struct FinderCopyName {
    let first: String
    let numbered: String

    static let current: Self = {
        let finder = Bundle(path: "/System/Library/CoreServices/Finder.app")
        let language = Bundle.preferredLocalizations(from: finder?.localizations ?? [],
                                                      forPreferences: Locale.preferredLanguages).first
        let strings = language.flatMap { finder?.resourceURL?.appendingPathComponent($0 + ".lproj") }
            .flatMap(Bundle.init(url:))
        let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
        let fallback = chinese ? Self(first: "_副本", numbered: "_副本^=0") : Self(first: " copy", numbered: " copy ^=0")
        func suffix(_ key: String) -> String? {
            guard let value = strings?.localizedString(forKey: key, value: nil, table: "LocalizableMerged"),
                  value.hasPrefix("^=1"), !value.contains("/"), value.count > 3 else { return nil }
            return String(value.dropFirst(3))
        }
        guard let first = suffix("N4_V1"), let numbered = suffix("N4_V2"),
              numbered.contains("^=0") else { return fallback }
        return Self(first: first, numbered: numbered)
    }()

    func name(_ original: String, isFolder: Bool, index: Int) -> String {
        let ext = isFolder ? "" : (original as NSString).pathExtension
        let stem = ext.isEmpty ? original : (original as NSString).deletingPathExtension
        let suffix = index == 1 ? first : numbered.replacingOccurrences(of: "^=0", with: String(index))
        return stem + suffix + (ext.isEmpty ? "" : "." + ext)
    }
}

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

    @discardableResult func run(feedback: (FinderSound) -> Void) throws -> [PastedItem] {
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
        var pasted = [PastedItem]()
        let destinationID = try FileIdentity(folder)
        for source in sources {
            if moving && source.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == destination.path {
                continue
            }
            let name = source.lastPathComponent
            let ext = (name as NSString).pathExtension
            let base = (name as NSString).deletingPathExtension
            var target = folder.appendingPathComponent(name, isDirectory: false)
            var index = 1
            let info = try source.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isFolder = info.isDirectory == true && info.isPackage != true
            while files.fileExists(atPath: target.path) {
                guard index < 10000 else { throw CocoaError(.fileWriteFileExists) }
                let numbered = moving
                    ? base + " (\(index + 1))" + (ext.isEmpty ? "" : "." + ext)
                    : FinderCopyName.current.name(name, isFolder: isFolder, index: index)
                target = folder.appendingPathComponent(numbered, isDirectory: false)
                index += 1
            }
            let action: PastedItem.Action
            if moving {
                action = .move(source, try FileIdentity(source.deletingLastPathComponent()))
                try files.moveItem(at: source, to: target)
            } else {
                try files.copyItem(at: source, to: target)
                action = .copy(try PastedItem.CopyStamp(target))
            }
            pasted.append(try PastedItem(action: action, target: target, parent: destinationID,
                                         identity: FileIdentity(target)))
        }
        if !pasted.isEmpty { feedback(.paste) }
        return pasted
    }
}

struct PastedItem {
    struct CopyStamp: Equatable {
        let size: off_t
        let seconds: Int
        let nanos: Int

        init(_ url: URL) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw Failure.changed }
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    enum Action {
        case move(URL, FileIdentity)
        case copy(CopyStamp)
    }

    enum Failure: LocalizedError {
        case changed, occupied
        var errorDescription: String? {
            switch self {
            case .changed: return "项目或所在文件夹已变更，无法安全撤销粘贴。"
            case .occupied: return "原位置已有同名项目，无法移回。"
            }
        }
    }

    let action: Action
    let target: URL
    let parent: FileIdentity
    let identity: FileIdentity

    var folders: [URL] {
        var result = [target.deletingLastPathComponent()]
        if case .move(let source, _) = action { result.append(source.deletingLastPathComponent()) }
        return result
    }

    private func validate() throws {
        guard try FileIdentity(target) == identity,
              try FileIdentity(target.deletingLastPathComponent()) == parent else { throw Failure.changed }
        switch action {
        case .copy(let stamp):
            guard try CopyStamp(target) == stamp else { throw Failure.changed }
        case .move(let source, let originalParent):
            guard try FileIdentity(source.deletingLastPathComponent()) == originalParent else { throw Failure.changed }
            var info = stat()
            guard lstat(source.path, &info) != 0, errno == ENOENT else { throw Failure.occupied }
        }
    }

    static func restore(_ items: [Self], trash: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }) throws {
        // Validate the whole batch first. Undoing a copy never touches the
        // source and never permanently deletes anything if trash is unavailable.
        for item in items { try item.validate() }
        for item in items.reversed() {
            try item.validate()
            switch item.action {
            case .move(let source, _): try FileManager.default.moveItem(at: item.target, to: source)
            case .copy: try trash(item.target)
            }
        }
    }
}

// A clipboard change, Winify restart or module shutdown cancels a pending
// cut. Never treat external pasteboard metadata as permission to move files.
@MainActor final class FileClipboard {
    private var cut: (count: Int, paths: [String])?
    private var lastPaste: (token: UUID, items: [PastedItem])?
    private var busy = false
    private var session: CutSession?
    func join(_ name: String?) {
        guard name != session?.name else { return }
        cut = nil
        lastPaste = nil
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
            lastPaste = nil
            try await payload.save(in: folder)
            return
        }
        let job = try transfer(to: folder)
        guard board.changeCount == count else { return }
        if board.name == .general, let current, FolderAccess.fullDiskAccess,
           try await FolderAccess.requestFinderPaste(to: folder, count: count, moving: job.moving, session: current.name) {
            lastPaste = nil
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
        lastPaste = nil
        let pasted = try await Task.detached(priority: .userInitiated) {
            try job.run(feedback: { $0.play() })
        }.value
        if job.moving && board.changeCount == count { board.clearContents() }
        NSWorkspace.shared.noteFileSystemChanged(folder.path)
        guard !pasted.isEmpty, let current, current === session else { return }
        let token = UUID()
        lastPaste = (token, pasted)
        do { try await FolderAccess.registerUndo(token) }
        catch {
            lastPaste = nil
            NSLog("Winify: paste succeeded but undo registration failed")
        }
    }

    func undo(_ token: UUID) async throws {
        guard !busy, let paste = lastPaste, paste.token == token, let current = session else { return }
        lastPaste = nil
        busy = true
        defer { busy = false }
        let parents = Set(paste.items.flatMap(\.folders))
        let grants = try await FolderAccess.grants(Array(parents), purpose: .paste)
        defer { withExtendedLifetime(grants) {} }
        guard current === session else { return }
        try await Task.detached(priority: .userInitiated) { try PastedItem.restore(paste.items) }.value
        for parent in parents { NSWorkspace.shared.noteFileSystemChanged(parent.path) }
    }
}
