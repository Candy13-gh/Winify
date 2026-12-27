import AppKit
import AudioToolbox

// Only the verified Finder extension supplies the selection. Freeze the
// identities before confirmation and check again before touching any item.
struct FileRemoval {
    enum Sound: String {
        case moveToTrash = "move to trash"
        case emptyTrash = "empty trash"

        var url: URL {
            URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/finder")
                .appendingPathComponent(rawValue).appendingPathExtension("aif")
        }

        func play() {
            // Leave the system's UI sound preference in control. Missing sound
            // resources on a different macOS version must not fail a deletion.
            var id: SystemSoundID = 0
            guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == noErr else { return }
            AudioServicesPlaySystemSoundWithCompletion(id) { [id] in
                AudioServicesDisposeSystemSoundID(id)
            }
        }
    }

    enum Failure: LocalizedError {
        case invalid, changed
        var errorDescription: String? {
            switch self {
            case .invalid: return "无法删除所选项目。请检查选择中是否包含磁盘或无效路径。"
            case .changed: return "所选项目已发生变化，请重新选择后再试。"
            }
        }
    }

    private struct Entry {
        let url: URL
        let identity: FileIdentity
        let parent: FileIdentity

        init(_ item: URL) throws {
            guard item.isFileURL, item.host?.isEmpty != false,
                  item.pathComponents.count > 1,
                  !item.pathComponents.contains(".."), !item.pathComponents.contains(".") else { throw Failure.invalid }
            // Strip a directory's trailing slash so lstat never follows a final symlink.
            url = URL(fileURLWithPath: item.path, isDirectory: false)
            identity = try FileIdentity(url)
            parent = try FileIdentity(url.deletingLastPathComponent())
            guard identity.device == parent.device else { throw Failure.invalid }
        }

        func validate() throws {
            guard (try? FileIdentity(url)) == identity,
                  (try? FileIdentity(url.deletingLastPathComponent())) == parent else { throw Failure.changed }
        }
    }

    private let entries: [Entry]
    let permanent: Bool

    init(_ urls: [URL], permanent: Bool) throws {
        guard !urls.isEmpty else { throw Failure.invalid }
        entries = try urls.map(Entry.init)
        self.permanent = permanent
        let paths = Set(entries.map { $0.url.path })
        guard paths.count == entries.count else { throw Failure.invalid }
        for entry in entries {
            var parent = entry.url.deletingLastPathComponent()
            while parent.path != "/" {
                guard !paths.contains(parent.path) else { throw Failure.invalid }
                parent.deleteLastPathComponent()
            }
        }
    }

    @MainActor func confirmation() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        let subject = entries.count == 1 ? "所选项目" : "这 \(entries.count) 个项目"
        alert.messageText = permanent ? "确定彻底删除\(subject)吗？" : "确定将\(subject)移至废纸篓吗？"
        let names = entries.prefix(4).map { "「" + $0.url.lastPathComponent + "」" }.joined(separator: "、")
        let detail = permanent ? "项目将被永久删除，不会移至废纸篓。此操作无法撤销。" : "清倒废纸篓前，可以从中取回所选项目。"
        alert.informativeText = detail + "\n\n" + names + (entries.count > 4 ? "等" : "")
        let cancel = alert.addButton(withTitle: "取消")
        cancel.keyEquivalent = "\r"
        let delete = alert.addButton(withTitle: permanent ? "彻底删除" : "移至废纸篓")
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        alert.window.collectionBehavior.insert(.moveToActiveSpace)
        alert.window.level = .modalPanel
        return alert
    }

    @MainActor func confirmRemoval() async -> Bool {
        let alert = confirmation()
        let window = alert.window
        if NSApp.isHidden { NSApp.unhide(nil) }
        // Finder may still be winding down menu tracking. Give activation a
        // chance to finish before starting AppKit's modal event loop.
        if !NSApp.isActive {
            // This is a user-invoked confirmation in a background accessory
            // app. Cooperative activation can leave Finder as the key app.
            NSApp.activate(ignoringOtherApps: true)
            for _ in 0..<12 {
                if NSApp.isActive || Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: 15_000_000)
            }
        }
        guard !Task.isCancelled else { return false }
        RunLoop.main.perform(inModes: [.modalPanel]) { [weak window] in
            MainActor.assumeIsolated {
                guard let window, NSApp.modalWindow === window else { return }
                window.makeKeyAndOrderFront(nil)
                if !NSApp.isActive {
                    window.orderFrontRegardless()
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
        return alert.runModal() == .alertSecondButtonReturn
    }

    func run(confirmed: Bool, feedback: (Sound) -> Void, trash: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }) throws {
        guard confirmed else { return }
        for entry in entries { try entry.validate() }
        for entry in entries {
            try entry.validate()
            if permanent {
                try FileManager.default.removeItem(at: entry.url)
            } else {
                try trash(entry.url)
            }
        }
        feedback(permanent ? .emptyTrash : .moveToTrash)
    }
}

@MainActor enum FinderFocus {
    static func restore(_ original: NSRunningApplication?) {
        // Never pull the user out of another app they switched to during deletion.
        guard let original, !original.isTerminated, NSApp.isActive, NSApp.modalWindow == nil else { return }
        if #available(macOS 14, *) {
            NSApp.yieldActivation(to: original)
            original.activate(from: .current, options: [])
        } else {
            original.activate(options: [.activateIgnoringOtherApps])
        }
    }
}

extension FinderModules {
    @MainActor func removeSelection(_ urls: [URL], permanent: Bool, sessionName: String) async {
        guard canRemove(sessionName), !removalInProgress else { return }
        removalInProgress = true
        let front = NSWorkspace.shared.frontmostApplication
        let finder = front?.bundleIdentifier == "com.apple.finder" ? front : nil
        defer {
            removalInProgress = false
            FinderFocus.restore(finder)
        }
        do {
            let job = try await Task.detached(priority: .userInitiated) {
                try FileRemoval(urls, permanent: permanent)
            }.value
            guard canRemove(sessionName) else { return }
            let confirmed = await job.confirmRemoval()
            guard confirmed, canRemove(sessionName) else { return }
            invalidateMove()
            try await Task.detached(priority: .userInitiated) {
                try job.run(confirmed: confirmed, feedback: { $0.play() })
            }.value
        } catch {
            FinderNotice.show(permanent ? "无法彻底删除" : "无法移至废纸篓", error.localizedDescription)
        }
    }
}
