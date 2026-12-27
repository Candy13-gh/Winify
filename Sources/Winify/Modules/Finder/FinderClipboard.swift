import AppKit

// Menu visibility only needs advertised types, never the actual file contents.
enum FinderClipboard {
    static func containsFiles(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        types.contains(.fileURL) || types.contains(.init("NSFilenamesPboardType")) ||
            types.contains(.init("com.apple.finder.node"))
    }

    static func canPaste(_ board: NSPasteboard, count: Int) -> Bool {
        board.changeCount == count && containsFiles(board.types ?? []) && board.changeCount == count
    }
}
