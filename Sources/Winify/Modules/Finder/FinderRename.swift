import AppKit
import Carbon

// Finder Sync's temporary context selection can differ from Finder's active
// selection. Only ask Finder to enter rename mode after matching every URL.
struct FinderRename {
    typealias Descriptor = NSAppleEventDescriptor
    let urls: [URL]
    let time: TimeInterval
    private let ae: FinderEvents
    private let placement: FinderIconPlacement?
    private let created: Bool

    init?(_ request: FolderRequest, pid: pid_t) {
        guard let time = request.menuUptime, time.isFinite,
              let items = request.selection, !items.isEmpty,
              items.allSatisfy({ $0.isFileURL && $0.host?.isEmpty != false && $0.pathComponents.count > 1 &&
                  !$0.pathComponents.contains("..") && !$0.pathComponents.contains(".") }),
              Set(items.map(\.path)).count == items.count else { return nil }
        switch request.purpose {
        case .finderRename:
            guard request.folders.isEmpty else { return nil }
            created = false
        case .renameCreatedFile:
            guard items.count == 1, request.folders.count == 1,
                  FinderMove.matchesDestination(items[0].deletingLastPathComponent(), folder: request.folders[0])
            else { return nil }
            created = true
        default: return nil
        }
        urls = items
        self.time = time
        ae = FinderEvents(pid: pid)
        placement = created ? FinderIconPlacement(folder: items[0].deletingLastPathComponent(),
                                                   point: request.menuPoint, time: time, pid: pid) : nil
    }

    func matches(_ selection: Descriptor) -> Bool {
        guard selection.numberOfItems == urls.count else { return false }
        var paths = Set(urls.map(\.path))
        for index in 1...urls.count {
            guard let url = selection.atIndex(index)?.fileURLValue, url.isFileURL,
                  paths.remove(url.path) != nil else { return false }
        }
        return paths.isEmpty
    }

    private var createdOnDesktop: Bool {
        created && FinderMove.isDesktop(urls[0].deletingLastPathComponent())
    }

    func appearanceDelay(reduceMotion: Bool) -> Duration {
        created && !createdOnDesktop && !reduceMotion ? .milliseconds(250) : .zero
    }

    func selectRequest() throws -> Descriptor {
        if createdOnDesktop {
            // Finder's select command reveals the file in a separate window.
            // Set selection to the named item of Finder's desktop object instead.
            let desktop = try ae.property(0x6465736B) // 'desk'
            let item = try ae.specifier(cObject, form: OSType(formName),
                                        key: Descriptor(string: urls[0].lastPathComponent), container: desktop)
            let set = ae.event(kAECoreSuite, kAESetData)
            set.setParam(try ae.property(pSelection), forKeyword: keyDirectObject)
            set.setParam(item, forKeyword: keyAEData)
            return set
        }
        let list = Descriptor.list()
        for (index, url) in urls.enumerated() { list.insert(Descriptor(fileURL: url), at: index + 1) }
        let select = ae.event(kAEMiscStandards, kAESelect)
        select.setParam(list, forKeyword: keyDirectObject)
        return select
    }

    func selected() throws -> Bool {
        guard let items = try ae.send(ae.selectionRequest()).paramDescriptor(forKeyword: keyDirectObject)
        else { throw CocoaError(.fileReadUnknown) }
        return matches(items)
    }

    func select() throws { _ = try ae.send(selectRequest()) }

    @MainActor func run(app: NSRunningApplication, root: AXUIElement, valid: () -> Bool) async {
        func active() -> Bool {
            valid() && !app.isTerminated && FinderMove.uninterrupted(since: time)
        }
        // Let the context menu dismiss before resolving the persistent selection.
        try? await Task.sleep(nanoseconds: 55_000_000)
        guard active() else { return }
        do {
            // A new file may not be in Finder's view yet. Select it directly,
            // then wait for Finder to confirm the selection before editing.
            let matched = created ? false : try await Task.detached(priority: .userInitiated) {
                try selected()
            }.value
            guard active() else { return }
            if !app.isActive { app.activate(options: [.activateIgnoringOtherApps]) }
            if !matched {
                try await Task.detached(priority: .userInitiated) { try select() }.value
            }
            // Finder can enable Rename while the new icon is still animating.
            // Wait before looking up the command and rechecking the selection.
            let delay = appearanceDelay(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            let deadline = ContinuousClock.now + delay
            if let placement, active() {
                await Task.detached(priority: .userInitiated) {
                    _ = try? placement.place(urls)
                }.value
            }
            if delay > .zero { try await Task.sleep(until: deadline, clock: .continuous) }
            for _ in 0..<(created ? 14 : 6) {
                guard active() else { return }
                if app.isActive, let item = Self.command(in: root),
                   try await Task.detached(priority: .userInitiated, operation: { try selected() }).value {
                    guard active(), app.isActive else { return }
                    let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
                    if result == .success || result == .cannotComplete { return }
                    break
                }
                try? await Task.sleep(nanoseconds: 35_000_000)
            }
        } catch {
            guard valid(), !created else { return }
            if (error as NSError).code == Int(errAEEventNotPermitted) {
                FinderNotice.show("无法重命名", "请在「隐私与安全性 → 自动化」中允许 Winify 控制访达。")
                return
            }
        }
        if !created && active() { FinderNotice.show("无法重命名", "请检查访达中的选中项目是否可以重命名。") }
    }

    static func isRename(identifier: String?, title: String?) -> Bool {
        if identifier == "cmdRename:" || identifier == "OPI-Bm-bCw" { return true }
        guard identifier?.hasSuffix(":") != true, let title else { return false }
        return ["重新命名", "重命名", "重新命名…", "Rename", "Rename…"].contains(title) ||
            title.hasPrefix("Rename “") || title.hasPrefix("给“") && title.hasSuffix("”重新命名") ||
            title.hasSuffix("个项目重新命名…") || title.hasPrefix("Rename ") && title.hasSuffix(" Items…")
    }

    private static func command(in root: AXUIElement) -> AXUIElement? {
        func attribute(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success else { return nil }
            return value
        }
        guard let bar = attribute(root, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let menus = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement],
              menus.indices.contains(2),
              let file = (attribute(menus[2], kAXChildrenAttribute) as? [AXUIElement])?.first,
              let items = attribute(file, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        for item in items.prefix(48) {
            if isRename(identifier: attribute(item, kAXIdentifierAttribute) as? String,
                        title: attribute(item, kAXTitleAttribute) as? String),
               attribute(item, kAXEnabledAttribute) as? Bool == true { return item }
        }
        return nil
    }
}
