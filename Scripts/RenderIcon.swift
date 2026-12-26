import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
enum RenderIcon {
    static func main() throws {
        let master = URL(fileURLWithPath: CommandLine.arguments[1])
        let target = URL(fileURLWithPath: CommandLine.arguments[2])
        guard let source = CGImageSourceCreateWithURL(master as CFURL, nil),
              let original = CGImageSourceCreateImageAtIndex(source, 0, nil),
              original.width == 1024, original.height == 1024 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // The approved artwork already includes macOS icon margins.
        for base in [16, 32, 128, 256, 512] {
            for scale in 1...2 {
                let side = base * scale
                let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
                let file = target.appendingPathComponent(name)
                if side == original.width {
                    try FileManager.default.copyItem(at: master, to: file)
                    continue
                }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: side
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                      image.width == side, image.height == side,
                      let output = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
                else { throw CocoaError(.fileWriteUnknown) }
                CGImageDestinationAddImage(output, image, nil)
                guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
            }
        }
    }
}
