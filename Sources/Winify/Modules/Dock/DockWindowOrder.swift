import AppKit
import ApplicationServices

// Main run loop only. Keep AX identities, never window titles or focus ranks.
final class DockWindowOrder {
    private static let observers = NSMapTable<AXObserver, DockWindowOrder>.weakToWeakObjects()
    private var known: [AXUIElement] = []
    private var created: [AXUIElement] = []
    private var observer: AXObserver?

    func observe(_ app: NSRunningApplication) {
        var ref: AXObserver?
        guard AXObserverCreate(app.processIdentifier, { ref, window, _, _ in
            DockWindowOrder.observers.object(forKey: ref)?.record(window)
        }, &ref) == .success, let ref else { return }
        observer = ref
        Self.observers.setObject(self, forKey: ref)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(ref), .commonModes)
        DispatchQueue.global(qos: .utility).async {
            guard !app.isTerminated else { return }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.15)
            AXObserverAddNotification(ref, root, kAXWindowCreatedNotification as CFString, nil)
        }
    }

    deinit {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }

    private func record(_ element: AXUIElement) {
        // Bound pending notifications even if this app's picker is never opened.
        if created.count >= 256 { created.removeFirst() }
        created.append(element)
    }

    func arrange(_ snapshot: DockWindows) -> DockWindows {
        var remaining = snapshot.windows
        func take(_ element: AXUIElement) -> DockWindows.Window? {
            guard let index = remaining.firstIndex(where: { CFEqual($0.element, element) }) else { return nil }
            return remaining.remove(at: index)
        }
        let retained = known.compactMap(take)
        let recent = created.compactMap(take)
        // Existing windows have no creation timestamp. Use front-to-back for
        // the initial batch and for apps missing creation notifications.
        let windows = recent.reversed() + remaining + retained
        known = windows.map(\.element)
        created.removeAll()
        return DockWindows(app: snapshot.app, root: snapshot.root, icon: snapshot.icon,
                           windows: windows, action: snapshot.action, dockTitle: snapshot.dockTitle)
    }
}
