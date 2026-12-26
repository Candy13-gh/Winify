import AppKit

// Dock exposes the same AXURL for all sessions and no process identifier.
// Learn the association from a native activation, not from process order.
struct DockInstances {
    struct Tile: Equatable {
        let element: AXUIElement
        let candidates: Set<NSRunningApplication>

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.candidates == rhs.candidates && CFEqual(lhs.element, rhs.element)
        }
    }

    private var entries: [(Tile, NSRunningApplication)] = []

    func resolve(_ tile: Tile) -> NSRunningApplication? {
        if tile.candidates.count == 1 { return tile.candidates.first }
        return entries.first { $0.0 == tile }?.1
    }

    mutating func learn(_ tile: Tile, previous: NSRunningApplication?, activated: NSRunningApplication) {
        guard previous != activated, tile.candidates.contains(activated), !activated.isTerminated else { return }
        entries.removeAll { CFEqual($0.0.element, tile.element) || $0.1 == activated || $0.1.isTerminated }
        if entries.count >= 32 { entries.removeFirst() }
        entries.append((tile, activated))
    }
}

enum DockTarget {
    case windows(DockWindows)
    case native(DockInstances.Tile)
}
