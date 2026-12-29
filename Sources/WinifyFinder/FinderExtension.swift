import FinderSync
import AppKit
import os

@objc(WinifyFinder)
final class WinifyFinder: FIFinderSync {
    private let finder = FIFinderSyncController.default()
    private let settings = OSAllocatedUnfairLock(initialState: FinderSettings())
    private let menuPoint = OSAllocatedUnfairLock<CGPoint?>(initialState: nil)
    private let center = DistributedNotificationCenter.default()

    override init() {
        super.init()
        finder.directoryURLs = []
        center.addObserver(self, selector: #selector(update(_:)), name: FinderSettings.update,
                           object: nil, suspensionBehavior: .deliverImmediately)
        center.postNotificationName(FinderSettings.request, object: nil, userInfo: nil, deliverImmediately: true)
    }

    @objc private func update(_ note: Notification) {
        let value = FinderSettings.decode(note.object as? String)
        settings.withLock { $0 = value }
        DispatchQueue.main.async {
            FolderAccess.fullDiskAccess = value.fullDiskAccess && value.active
        }
        if finder.directoryURLs.isEmpty == value.active {
            finder.directoryURLs = value.active ? [URL(fileURLWithPath: "/", isDirectory: true)] : []
        }
    }

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        let value = settings.withLock { $0 }
        menuPoint.withLock { $0 = nil }
        guard value.active else { return nil }
        if kind == .contextualMenuForContainer {
            guard let folder = finder.targetedURL(), folder.isFileURL else { return nil }
            if value.clipboard {
                // Save the invocation point, not the position over the menu item.
                let point = CGEvent(source: nil)?.location
                menuPoint.withLock { $0 = point }
            }
            return Self.menu(value, background: true, target: self)
        }
        if kind == .contextualMenuForItems, value.clipboard,
           let items = finder.selectedItemURLs(), !items.isEmpty, items.allSatisfy(\.isFileURL) {
            return Self.menu(value, background: false, target: self, folder: Self.singleFolder(items) != nil)
        }
        return nil
    }

    private static func singleFolder(_ items: [URL]) -> URL? {
        guard items.count == 1, let url = items.first, url.isFileURL,
              let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
              info.isDirectory == true, info.isPackage != true else { return nil }
        return url
    }

    static func menu(_ value: FinderSettings, background: Bool, target: AnyObject,
                     folder: Bool = false, board: NSPasteboard = .general) -> NSMenu? {
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: Selector?, in parent: NSMenu) -> NSMenuItem {
            let item = parent.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.target = target
            return item
        }
        func addPaste(_ action: Selector) {
            guard value.clipboard else { return }
            let count = board.changeCount
            guard FinderClipboard.canPaste(board, count: count) else { return }
            let item = add("粘贴", "doc.on.clipboard", action, in: menu)
            // Finder forwards the tag to the action, just as it does for templates.
            item.tag = count
        }
        if background {
            if !value.types.isEmpty {
                let root = add("新建文件", "doc.badge.plus", nil, in: menu)
                let sub = NSMenu(title: root.title)
                for (index, type) in value.types.enumerated() {
                    let item = add(type.title, type.symbol, #selector(createFile(_:)), in: sub)
                    item.tag = index + 1
                }
                root.submenu = sub
            }
            addPaste(#selector(pasteFiles(_:)))
            if value.refresh { _ = add("刷新", "arrow.clockwise", #selector(refreshFolder(_:)), in: menu) }
        } else if value.clipboard {
            _ = add("剪切", "scissors", #selector(cutFiles(_:)), in: menu)
            _ = add("复制", "doc.on.doc", #selector(copyFiles(_:)), in: menu)
            if folder { addPaste(#selector(pasteIntoFolder(_:))) }
            _ = add("重命名", "pencil", #selector(renameFiles(_:)), in: menu)
            let remove = add("删除", "trash", #selector(removeFiles(_:)), in: menu)
            // Finder forwards the tag even though the menu lives in another process.
            remove.tag = Int(ProcessInfo.processInfo.systemUptime * 1000)
        }
        return menu.items.isEmpty ? nil : menu
    }

    // Finder's current URLs are only valid during the action callback.
    @objc private func createFile(_ sender: NSMenuItem) {
        let types = settings.withLock { $0.types }
        guard sender.tag > 0, types.indices.contains(sender.tag - 1),
              let folder = finder.targetedURL(), folder.isFileURL else { return }
        let type = types[sender.tag - 1]
        guard type.title == sender.title else { return }
        let time = ProcessInfo.processInfo.systemUptime
        Task { @MainActor in
            do {
                let grant = try await FolderAccess.grants([folder])
                guard self.settings.withLock({ $0.types.contains(type) }) else { return }
                let file = try withExtendedLifetime(grant) { try type.create(in: folder) }
                // Pass the path actually created, including any collision suffix.
                // Editing is optional: the file already exists even if focus changed.
                let request = FolderRequest(purpose: .renameCreatedFile, folders: [folder],
                                            selection: [file], menuUptime: time)
                try? await FolderAccess.requestCommand(request)
            } catch { await FolderAccess.report(error, title: "无法新建文件") }
        }
    }

    @objc private func cutFiles(_ sender: Any?) { store(cutting: true) }
    @objc private func copyFiles(_ sender: Any?) { store(cutting: false) }

    private func store(cutting: Bool) {
        let value = settings.withLock { $0 }
        guard value.clipboard, let session = value.operationSession, let urls = finder.selectedItemURLs(),
              !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return }
        let request = FolderRequest(purpose: cutting ? .finderCut : .finderCopy, folders: [],
                                    pasteboardCount: NSPasteboard.general.changeCount,
                                    selection: urls, sessionName: session)
        Task {
            do { try await FolderAccess.requestCommand(request) }
            catch { await FolderAccess.report(error, title: cutting ? "无法剪切" : "无法复制") }
        }
    }

    @objc private func renameFiles(_ sender: Any?) {
        let value = settings.withLock { $0 }
        guard value.clipboard, let session = value.operationSession,
              let urls = finder.selectedItemURLs(), !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return }
        let request = FolderRequest(purpose: .finderRename, folders: [], selection: urls,
                                    sessionName: session, menuUptime: ProcessInfo.processInfo.systemUptime)
        Task {
            do { try await FolderAccess.requestCommand(request) }
            catch { await FolderAccess.report(error, title: "无法重命名") }
        }
    }

    @objc private func removeFiles(_ sender: NSMenuItem) {
        // Finder may deliver this callback after the user has released Shift.
        let invoked = ProcessInfo.processInfo.systemUptime
        let opened = TimeInterval(sender.tag) / 1000
        let shift = NSEvent.modifierFlags.contains(.shift)
        let value = settings.withLock { $0 }
        guard value.clipboard, let session = value.operationSession, let items = finder.selectedItemURLs(),
              !items.isEmpty, items.allSatisfy(\.isFileURL) else { return }
        Task { @MainActor in
            do {
                try await FolderAccess.requestRemoval(items, permanent: shift, session: session,
                                                      opened: opened, invoked: invoked)
            } catch { await FolderAccess.report(error, title: "无法删除") }
        }
    }

    @objc private func pasteFiles(_ sender: NSMenuItem) {
        guard let folder = finder.targetedURL(), folder.isFileURL else { return }
        paste(folder, selected: false, count: sender.tag)
    }

    @objc private func pasteIntoFolder(_ sender: NSMenuItem) {
        guard let items = finder.selectedItemURLs(), let folder = Self.singleFolder(items) else { return }
        paste(folder, selected: true, count: sender.tag)
    }

    private func paste(_ folder: URL, selected: Bool, count: Int) {
        let value = settings.withLock { $0 }
        guard value.clipboard, let session = value.operationSession else { return }
        let point = menuPoint.withLock { point in
            defer { point = nil }
            return selected ? nil : point
        }
        let request = FolderRequest(purpose: .finderPaste, folders: [folder], pasteboardCount: count,
                                    selection: selected ? [folder] : nil, sessionName: session,
                                    menuUptime: ProcessInfo.processInfo.systemUptime, menuPoint: point)
        Task {
            do { try await FolderAccess.requestCommand(request) }
            catch { await FolderAccess.report(error, title: "无法粘贴") }
        }
    }

    @objc private func refreshFolder(_ sender: Any?) {
        guard settings.withLock({ $0.refresh }), let folder = finder.targetedURL(), folder.isFileURL else { return }
        DispatchQueue.main.async { NSWorkspace.shared.noteFileSystemChanged(folder.path) }
    }
}
