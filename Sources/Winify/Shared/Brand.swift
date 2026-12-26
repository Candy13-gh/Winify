import SwiftUI

extension Color {
    static let iris = Color(red: 0.33, green: 0.31, blue: 0.92)
}

@MainActor
enum Brand {
    static let appIcon: NSImage = {
        #if SWIFT_PACKAGE
        let url = Bundle.module.url(forResource: "Winify", withExtension: "png")
        #elseif WINIFY_TEST
        let url = URL(fileURLWithPath: "Sources/Winify/Assets/Winify.png") as URL?
        #else
        let url = Bundle.main.url(forResource: "Winify", withExtension: "icns")
        #endif
        return url.flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage
    }()

    // Draw only the monitor and panes. AppKit tints this alpha mask for
    // the menu bar's background and its pressed state.
    static let menuIcon: NSImage = {
        let image = NSImage(size: MonitorGlyph.size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(NSColor.black.cgColor)
            context.addPath(MonitorGlyph.path())
            context.fillPath(using: .evenOdd)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Winify"
        return image
    }()
}
