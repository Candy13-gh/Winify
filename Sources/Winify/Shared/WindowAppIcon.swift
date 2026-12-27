import SwiftUI
import UniformTypeIdentifiers

struct WindowAppIcon: View {
    enum Size: CGFloat { case compact = 16, large = 58 }

    let image: NSImage
    let size: Size
    let minimized: Bool

    static func image(for app: NSRunningApplication) -> NSImage {
        if let image = app.icon { return image }
        if let url = app.bundleURL { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }

    var body: some View {
        Image(nsImage: image)
            .renderingMode(.original)
            .resizable().interpolation(.high)
            .frame(width: size.rawValue, height: size.rawValue)
            .accessibilityHidden(true)
            .overlay(alignment: .bottomTrailing) {
                if minimized {
                    let compact = size == .compact
                    let diameter: CGFloat = compact ? 10 : 18
                    Circle().fill(Color(white: 0.34))
                        .frame(width: diameter, height: diameter)
                        .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1))
                        .overlay(Capsule().fill(.white).frame(width: diameter / 2, height: compact ? 1.5 : 2))
                        .offset(x: compact ? 2 : 0, y: compact ? 2 : 0)
                        .accessibilityLabel("已最小化")
                }
            }
    }
}
