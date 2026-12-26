import CoreGraphics

// Shared by the menu template and the full-size application artwork.
// The screen and panes both center on (9.5, 6.5) in top-left coordinates.
enum MonitorGlyph {
    static let size = CGSize(width: 19, height: 18)

    static func path() -> CGPath {
        let shape = CGMutablePath()
        shape.addRoundedRect(in: CGRect(x: 0, y: 0, width: 19, height: 14),
                             cornerWidth: 2.25, cornerHeight: 2.25)
        shape.addRoundedRect(in: CGRect(x: 1.5, y: 1.5, width: 16, height: 10),
                             cornerWidth: 0.9, cornerHeight: 0.9)
        // The stem meets the base exactly, so even-odd filling leaves no gap.
        shape.addRect(CGRect(x: 8, y: 14, width: 3, height: 2.5))
        shape.addRoundedRect(in: CGRect(x: 5, y: 16.5, width: 9, height: 1.5),
                             cornerWidth: 0.75, cornerHeight: 0.75)
        for x in [6, 10] {
            for y in [3, 7] {
                shape.addRect(CGRect(x: x, y: y, width: 3, height: 3))
            }
        }
        return shape
    }
}
