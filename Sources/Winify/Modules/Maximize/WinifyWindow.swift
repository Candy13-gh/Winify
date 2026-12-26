import AppKit

// AppKit already knows the exact local title-bar button. Do not enter the
// accessibility client/server path for any of Winify's own windows.
@MainActor
final class WinifyWindow: NSWindow {
    var maximizeEnabled: () -> Bool = { false }
    private var trackingGreen = false
    private let tile = TileState()

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            trackingGreen = false
            if maximizeEnabled(), NativeTiling.available(on: self), event.modifierFlags.intersection([.shift, .control, .option, .command, .function]).isEmpty,
               hitsGreen(event.locationInWindow) {
                trackingGreen = true
                if !NSApp.isActive {
                    if #available(macOS 14, *) { NSApp.activate() }
                    else { NSApp.activate(ignoringOtherApps: true) }
                }
                makeKeyAndOrderFront(nil)
                return
            }
        case .leftMouseUp where trackingGreen:
            trackingGreen = false
            if maximizeEnabled(), hitsGreen(event.locationInWindow) { toggleSize() }
            return
        default: break
        }
        super.sendEvent(event)
    }

    private func hitsGreen(_ point: CGPoint) -> Bool {
        guard styleMask.contains(.resizable), !styleMask.contains(.fullScreen), attachedSheet == nil,
              let button = standardWindowButton(.zoomButton), button.isEnabled, !button.isHiddenOrHasHiddenAncestor
        else { return false }
        return button.bounds.contains(button.convert(point, from: nil))
    }

    private func toggleSize() {
        guard let screen else { return }
        let before = frame
        let command = tile.command(frame: before, visible: screen.visibleFrame)
        if command == .restore, let original = tile.restoreTarget(for: before, screen: screen.frame) {
            let id = tile.sent(.restore, from: before)
            setFrame(original, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            tile.settled(id, at: frame)
            return
        }
        guard command.perform(on: self) else { return }
        let id = tile.sent(command, from: before)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self else { return }
            self.tile.settled(id, at: self.frame)
        }
    }
}
