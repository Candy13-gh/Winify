import SwiftUI
import UniformTypeIdentifiers

struct WindowAppIcon: View {
    enum Size: CGFloat { case compact = 16, large = 58 }

    private static let badgeFill = Color(.sRGB, red: 1, green: 189.0 / 255, blue: 46.0 / 255)
    private static let badgeInk = Color(.sRGB, red: 98.0 / 255, green: 62.0 / 255, blue: 6.0 / 255)

    let image: NSImage
    let size: Size
    let minimized: Bool

    static func image(for app: NSRunningApplication) -> NSImage {
        if let image = app.icon { return image }
        if let url = app.bundleURL { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }

    var body: some View {
        if size == .compact && minimized {
            // Match the visible 14 pt artwork inside a 16 pt Dock icon.
            minimizedMark(diameter: 14)
                .frame(width: size.rawValue, height: size.rawValue)
        } else {
            Image(nsImage: image)
                .renderingMode(.original)
                .resizable().interpolation(.high)
                .frame(width: size.rawValue, height: size.rawValue)
                .accessibilityHidden(true)
                .overlay(alignment: .bottomTrailing) {
                    if minimized { minimizedMark(diameter: 18) }
                }
        }
    }

    private func minimizedMark(diameter: CGFloat) -> some View {
        Circle().fill(Self.badgeFill)
            .frame(width: diameter, height: diameter)
            .overlay {
                if size == .compact {
                    Circle().strokeBorder(Self.badgeInk.opacity(0.22), lineWidth: 0.5)
                } else {
                    Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1)
                }
            }
            .overlay(Capsule().fill(Self.badgeInk).frame(width: diameter / 2, height: 2))
            .accessibilityLabel("已最小化")
    }
}
