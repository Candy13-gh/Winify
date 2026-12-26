import AppKit

struct WindowLayout {
    // Both values must come from the same WindowServer record. Resolving
    // just the event PID can select a different process after Dock restore.
    struct ServerWindow {
        let owner: pid_t
        let bounds: CGRect
        let normal: Bool

        static func lookup(_ id: CGWindowID) -> Self? {
            guard id != 0,
                  let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
                  let row = list.first, row[kCGWindowNumber as String] as? CGWindowID == id,
                  let owner = row[kCGWindowOwnerPID as String] as? pid_t,
                  let box = row[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: box as CFDictionary) else { return nil }
            let normal = row[kCGWindowLayer as String] as? Int == 0 && row[kCGWindowIsOnscreen as String] as? Bool == true
            return Self(owner: owner, bounds: bounds, normal: normal)
        }
    }

    struct Display {
        let bounds: CGRect
        let visible: CGRect
        let minimumRefreshInterval: TimeInterval

        // Target the fastest interval in the current mode, with a ceiling on
        // cross-process AX writes. Virtual displays may report no valid rate.
        var frameInterval: TimeInterval {
            let fastest = 1.0 / 120
            guard minimumRefreshInterval.isFinite, minimumRefreshInterval > 0,
                  minimumRefreshInterval < 1 else { return fastest }
            return max(fastest, minimumRefreshInterval)
        }
    }

    // AX and CGEvent use the primary screen's top left, AppKit its bottom left.
    static func convert(_ rect: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }

    @MainActor static func displays() -> [Display] {
        let screens = NSScreen.screens
        guard let top = screens.first?.frame.maxY else { return [] }
        return screens.map {
            Display(bounds: convert($0.frame, primaryTop: top),
                    visible: convert($0.visibleFrame, primaryTop: top),
                    minimumRefreshInterval: $0.minimumRefreshInterval)
        }
    }

    static func destination(for frame: CGRect, on screens: [Display]) -> Display? {
        func area(_ screen: Display) -> CGFloat {
            let part = frame.intersection(screen.bounds)
            return part.isEmpty ? 0 : part.width * part.height
        }
        guard let screen = screens.max(by: { area($0) < area($1) }),
              area(screen) > 0, !screen.visible.isEmpty else { return nil }
        return screen
    }

    static func matches(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 &&
        abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }
}

// A system Fill can stop at an app's maximum width or height. Pair the
// actual result with the exact frame we saw before this particular Fill.
final class TileState {
    private var filled: ZoomFrames?
    private var pending: (id: UUID, action: NativeTiling, before: CGRect)?

    func command(frame: CGRect, visible: CGRect, zoomOnly: Bool = false) -> NativeTiling {
        if let pending {
            return pending.action == .fill ? .restore : .fill
        }
        if let filled, WindowLayout.matches(frame, filled.expanded) { return .restore }
        filled = nil
        return NativeTiling.command(frame: frame, visible: visible, zoomOnly: zoomOnly)
    }

    // An external Fill, an in-flight animation or a moved window must keep
    // the system restore path. Never restore onto a disconnected display.
    func restoreTarget(for frame: CGRect, screen: CGRect) -> CGRect? {
        guard pending == nil, let filled, WindowLayout.matches(frame, filled.expanded),
              screen.intersects(filled.original) else { return nil }
        return filled.original
    }

    @discardableResult
    func sent(_ action: NativeTiling, from frame: CGRect) -> UUID {
        let id = UUID()
        pending = (id, action, frame)
        return id
    }

    func settled(_ id: UUID, at frame: CGRect?) {
        guard let pending, pending.id == id else { return }
        self.pending = nil
        guard let frame, !WindowLayout.matches(frame, pending.before) else { return }
        let grew = frame.width > pending.before.width + 2 || frame.height > pending.before.height + 2
        filled = pending.action == .fill && grew ? ZoomFrames(original: pending.before, expanded: frame) : nil
    }
}
