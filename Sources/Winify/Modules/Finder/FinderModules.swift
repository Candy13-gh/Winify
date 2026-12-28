import FinderSync
import os
import SwiftUI

final class FinderModules: ObservableObject {
    private let log = Logger(subsystem: "io.github.candy13-gh.Winify", category: "FinderKeys")
    private let defaults: UserDefaults
    private let center = DistributedNotificationCenter.default()
    private var running = false
    private let keys = FinderKeys()
    private var session: String?
    private var reported = false
    private var nextDiskCheck: TimeInterval = 0
    var removalInProgress = false

    func acceptsOperation(_ name: String) -> Bool {
        running && clipboard && canOperate && session == name && AXIsProcessTrusted() && FullDiskAccess.isGranted()
    }

    @Published private(set) var diskStatus: FullDiskAccess.Status = .denied
    var diskGranted: Bool { diskStatus == .granted }
    @Published private(set) var trusted = false
    @Published private(set) var listening = false
    var canCreate: Bool { extensionEnabled && diskGranted }
    var canOperate: Bool { canCreate && trusted && listening }

    @Published var newFile: Bool {
        didSet { defaults.set(newFile, forKey: "newFile.enabled"); refresh(force: true) }
    }
    @Published var clipboard: Bool {
        didSet { defaults.set(clipboard, forKey: "clipboard.enabled"); refresh(force: true) }
    }
    @Published var refreshMenu: Bool {
        didSet { defaults.set(refreshMenu, forKey: "refresh.enabled"); publish() }
    }
    @Published private(set) var types: [NewFileType]
    @Published private(set) var extensionEnabled = false

    var settings: FinderSettings {
        let operations = clipboard && canOperate
        return FinderSettings(types: newFile && canCreate ? types : [], clipboard: operations,
                              refresh: refreshMenu && extensionEnabled, operationSession: operations ? session : nil,
                              fullDiskAccess: diskGranted)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        newFile = defaults.bool(forKey: "newFile.enabled")
        clipboard = defaults.bool(forKey: "clipboard.enabled")
        refreshMenu = defaults.bool(forKey: "refresh.enabled")
        if let data = defaults.data(forKey: "newFile.types"),
           let saved = try? JSONDecoder().decode([NewFileType].self, from: data), NewFileType.valid(saved) {
            types = saved
        } else {
            var initial = NewFileType.defaults
            if defaults.string(forKey: "newFile.type") == "csv", let csv = NewFileType.custom("csv", title: "CSV 文件") {
                initial.append(csv)
            }
            types = initial
        }
    }

    func setTypes(_ list: [NewFileType]) {
        guard NewFileType.valid(list), let data = try? JSONEncoder().encode(list) else { return }
        types = list
        defaults.set(data, forKey: "newFile.types")
        publish()
    }

    func start() {
        guard !running else { return }
        running = true
        center.addObserver(self, selector: #selector(requested(_:)), name: FinderSettings.request,
                           object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(folderRequested(_:)), name: FinderSettings.access,
                           object: nil, suspensionBehavior: .deliverImmediately)
        refresh(force: true)
    }

    func refresh(force: Bool = false, periodic: Bool = false) {
        guard running else { return }
        let previous = settings
        // Recheck immediately on activation and module changes. While no
        // Winify windows are visible, avoid polling protected paths every tick.
        let now = ProcessInfo.processInfo.systemUptime
        if !periodic || now >= nextDiskCheck || NSApp.windows.contains(where: { $0.isVisible && $0.title == "权限管理" }) {
            nextDiskCheck = now + 30
            let disk: FullDiskAccess.Status = (newFile || clipboard) ? FullDiskAccess.status() : .denied
            if disk != diskStatus || !reported {
                log.notice("Full Disk Access: \(String(describing: disk), privacy: .public)")
                diskStatus = disk
            }
        }
        let available = FIFinderSyncController.isExtensionEnabled
        if available != extensionEnabled { extensionEnabled = available }
        let granted = AXIsProcessTrusted()
        if trusted != granted || !reported {
            log.notice("Accessibility granted: \(granted, privacy: .public)")
            reported = true
            trusted = granted
        }
        var active = false
        if clipboard && canCreate && granted {
            if session == nil { session = UUID().uuidString }
            if let session { active = keys.start(session) }
        } else {
            keys.stop()
            session = nil
        }
        if listening != active {
            log.notice("Finder keyboard tap active: \(active, privacy: .public)")
            listening = active
        }
        if force || settings != previous { publish() }
    }

    #if WINIFY_TEST
    func previewExtension(granted: Bool = false, available: Bool = true, disk: Bool? = nil) {
        extensionEnabled = available
        diskStatus = (disk ?? granted) ? .granted : .denied
        listening = granted && available && diskGranted
        trusted = granted
    }
    #endif

    // The notification is only a rendezvous ID. Accept folder paths exclusively
    // from the signed, embedded extension after verifying the live process.
    @objc private func folderRequested(_ note: Notification) {
        guard let value = note.object as? String, let id = UUID(uuidString: value),
              running, (newFile && canCreate) || (clipboard && canOperate),
              let plugins = Bundle.main.builtInPlugInsURL else { return }
        let plugin = plugins.appendingPathComponent("WinifyFinder.appex")
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/io.github.candy13-gh.Winify.Finder/Data/tmp", isDirectory: true)
        let path = GrantChannel.path(in: directory, id: id)
        let create = newFile && canCreate, operations = clipboard && canOperate
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            try? GrantChannel.respond(path: path, to: plugin) { data in
                let request = try PropertyListDecoder().decode(FolderRequest.self, from: data)
                if request.purpose != .reportError {
                    guard (request.usesNewFileModule ? create : operations), FullDiskAccess.isGranted()
                    else { throw GrantChannel.Failure.peer }
                }
                switch request.purpose {
                case .reportError:
                    guard let error = request.failure, request.folders.isEmpty else { return FolderRequest.declined }
                    DispatchQueue.main.async { FinderNotice.show(error.title, error.detail) }
                    return FolderRequest.accepted
                case .trash, .deleteImmediately:
                    guard request.folders.isEmpty, let selection = request.selection,
                          !selection.isEmpty, let name = request.sessionName else { return FolderRequest.declined }
                    // A confirmation can stay open indefinitely. Acknowledge the
                    // authenticated request without holding the socket open.
                    let queued = DispatchQueue.main.sync { [weak self] in
                        guard let self, self.acceptsOperation(name), !self.removalInProgress else { return false }
                        Task { @MainActor in
                            await self.removeSelection(selection, permanent: request.purpose == .deleteImmediately,
                                                       sessionName: name)
                        }
                        return true
                    }
                    return queued ? FolderRequest.accepted : FolderRequest.declined
                case .finderCopy, .finderCut, .finderPaste, .finderRename:
                    guard let name = request.sessionName else { return FolderRequest.declined }
                    let queued = DispatchQueue.main.sync { [weak self] in
                        guard let self, self.acceptsOperation(name), !self.removalInProgress else { return false }
                        return self.keys.enqueue(request)
                    }
                    return queued ? FolderRequest.accepted : FolderRequest.declined
                case .renameCreatedFile:
                    // This is part of New File, independent of the clipboard session.
                    let queued = DispatchQueue.main.sync { [weak self] in
                        self?.editCreatedFile(request) == true
                    }
                    return queued ? FolderRequest.accepted : FolderRequest.declined
                case .create:
                    return try request.reply(allowedRoot: FullDiskAccess.root)
                }
            }
        }
    }

    private func editCreatedFile(_ request: FolderRequest) -> Bool {
        guard running, newFile, canCreate, !removalInProgress,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first,
              let job = FinderRename(request, pid: app.processIdentifier),
              FinderMove.uninterrupted(since: job.time) else { return false }
        guard trusted else {
            if !FinderMove.isDesktop(request.folders[0]) {
                NSWorkspace.shared.activateFileViewerSelecting(job.urls)
            }
            return true
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.06)
        Task { @MainActor [weak self] in
            await job.run(app: app, root: root) {
                guard let self else { return false }
                return self.running && self.newFile && self.canCreate && self.trusted && !self.removalInProgress
            }
        }
        return true
    }

    @objc private func requested(_ note: Notification) { publish() }

    private func publish() {
        guard running else { return }
        center.postNotificationName(FinderSettings.update, object: settings.message,
                                    userInfo: nil, deliverImmediately: true)
    }

    func stop() {
        guard running else { return }
        center.removeObserver(self)
        running = false
        keys.stop()
        session = nil
        center.postNotificationName(FinderSettings.update, object: "off", userInfo: nil, deliverImmediately: true)
    }
}
