// Regenerate the 1024px master from the same glyph used by the status item.
// swiftc Sources/Winify/Shared/MonitorGlyph.swift Scripts/DrawIcon.swift -o .build/DrawIcon
// .build/DrawIcon Sources/Winify/Assets/Winify.png
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@main
enum DrawIcon {
    static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

    static func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        let components = [16, 8, 0].map { CGFloat((hex >> $0) & 255) / 255 }
        return CGColor(colorSpace: rgb, components: components + [alpha])!
    }

    // The continuous corners and 100px margin match the other Winify tiles.
    static func tile() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 512, y: 100))
        for i in 0..<4 {
            let turn = CGAffineTransform(translationX: 512, y: 512).rotated(by: CGFloat(i) * .pi / 2)
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y).applying(turn) }
            path.addLine(to: point(142, -412))
            path.addCurve(to: point(322, -380), control1: point(230, -412), control2: point(278, -408))
            path.addQuadCurve(to: point(380, -322), control: point(358, -358))
            path.addCurve(to: point(412, -142), control1: point(408, -278), control2: point(412, -230))
            path.addLine(to: point(412, 0))
        }
        path.closeSubpath()
        return path
    }

    static func main() throws {
        let destination = URL(fileURLWithPath: CommandLine.arguments[1])
        let canvas = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                               space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        canvas.translateBy(x: 0, y: 1024)
        canvas.scaleBy(x: 1, y: -1)

        func paint(_ path: CGPath, _ colors: [Int], start: CGPoint, end: CGPoint,
                   shadow: CGColor, offset: CGFloat, blur: CGFloat) {
            canvas.saveGState()
            canvas.setShadow(offset: CGSize(width: 0, height: -offset), blur: blur, color: shadow)
            canvas.beginTransparencyLayer(auxiliaryInfo: nil)
            canvas.addPath(path)
            canvas.clip(using: .evenOdd)
            let gradient = CGGradient(colorsSpace: rgb, colors: colors.map { color($0) } as CFArray, locations: nil)!
            canvas.drawLinearGradient(gradient, start: start, end: end,
                                      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            canvas.endTransparencyLayer()
            canvas.restoreGState()
        }

        let background = tile()
        paint(background, [0xFCFDFF, 0xF1F6FD, 0xE6EFFA],
              start: CGPoint(x: 365, y: 100), end: CGPoint(x: 650, y: 924),
              shadow: color(0x18284A, 0.26), offset: 8, blur: 17)
        canvas.addPath(background)
        canvas.setStrokeColor(color(0x7087A6, 0.38))
        canvas.setLineWidth(2.5)
        canvas.strokePath()

        let scale: CGFloat = 29
        let size = MonitorGlyph.size
        var transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                          tx: 512 - scale * size.width / 2, ty: 533 - scale * size.height / 2)
        let mark = MonitorGlyph.path().copy(using: &transform)!
        paint(mark, [0x0987FF, 0x0072FF, 0x075FEB],
              start: CGPoint(x: 470, y: 272), end: CGPoint(x: 550, y: 794),
              shadow: color(0x14335C, 0.28), offset: 9, blur: 12)

        guard let image = canvas.makeImage(),
              let output = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
    }
}
