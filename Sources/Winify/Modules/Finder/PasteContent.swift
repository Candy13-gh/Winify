import AppKit
import ImageIO
import UniformTypeIdentifiers

// Inspect only the advertised types while building the menu. Reading the
// actual contents is reserved for an explicit paste action.
enum PasteContent {
    case files, text, image

    var symbol: String {
        switch self {
        case .files: return "doc.on.clipboard"
        case .text: return "doc.text"
        case .image: return "photo"
        }
    }

    private static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff, .init(UTType.jpeg.identifier), .init(UTType.heic.identifier),
        .init(UTType.webP.identifier), .init(UTType.gif.identifier), .init(UTType.bmp.identifier)
    ]

    static func available(on board: NSPasteboard) -> Self? {
        let types = board.types ?? []
        if types.contains(.fileURL) || types.contains(.init("NSFilenamesPboardType")) ||
            types.contains(.init("com.apple.finder.node")) { return .files }
        guard !types.contains(.init("org.nspasteboard.ConcealedType")) else { return nil }
        if imageTypes.contains(where: types.contains) { return .image }
        return types.contains(.string) ? .text : nil
    }

    enum Payload: Sendable {
        case text(String), image(Data)

        func write(in folder: URL, feedback: (FinderSound) -> Void) throws -> URL {
            let file: URL
            switch self {
            case .text(let text): file = try NewFileType.saveText(text, in: folder)
            case .image(let data): file = try NewFileType.savePNG(PasteContent.png(data), in: folder)
            }
            feedback(.paste)
            return file
        }

        func save(in folder: URL) async throws {
            try await Task.detached(priority: .userInitiated) {
                _ = try write(in: folder, feedback: { $0.play() })
            }.value
            await MainActor.run { NSWorkspace.shared.noteFileSystemChanged(folder.path) }
        }
    }

    static func read(from board: NSPasteboard, count: Int) -> Payload? {
        guard count == board.changeCount, let kind = available(on: board) else { return nil }
        switch kind {
        case .files: return nil
        case .text:
            guard let text = board.string(forType: .string), !text.isEmpty,
                  count == board.changeCount else { return nil }
            return .text(text)
        case .image:
            let types = board.types ?? []
            for type in imageTypes where types.contains(type) {
                guard count == board.changeCount else { return nil }
                if let data = board.data(forType: type), !data.isEmpty, count == board.changeCount {
                    return .image(data)
                }
            }
            return nil
        }
    }

    // ImageIO runs off the main thread. Leave native PNG bytes intact, and
    // render the first frame of other formats at its original pixel size.
    private static func png(_ data: Data) throws -> Data {
        let invalid = CocoaError(.fileReadCorruptFile)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { throw invalid }
        if CGImageSourceGetType(source) as String? == UTType.png.identifier { return data }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw invalid }
        let result = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(result, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return result as Data
    }
}
