import AppKit

@main
enum IconGenerator {
    static func main() throws {
        let dest = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        for width in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = width * scale
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                let context = NSGraphicsContext(bitmapImageRep: bitmap)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                let c = context.cgContext
                c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
                let base = NSBezierPath(roundedRect: NSRect(x: 88, y: 88, width: 848, height: 848), xRadius: 195, yRadius: 195)
                c.saveGState()
                c.setShadow(offset: CGSize(width: 0, height: -13), blur: 26, color: NSColor.black.withAlphaComponent(0.44).cgColor)
                NSColor.black.setFill()
                base.fill()
                c.restoreGState()
                NSGradient(starting: NSColor(white: 0.21, alpha: 1), ending: NSColor(white: 0.045, alpha: 1))!.draw(in: base, angle: -90)
                NSColor.white.withAlphaComponent(0.2).setStroke()
                base.lineWidth = 5
                base.stroke()
                c.translateBy(x: 234, y: 828)
                c.scaleBy(x: 15.8, y: -15.8)
                for (index, part) in BrandPaths.shapes.enumerated() {
                    c.setFillColor(BrandPaths.colors[index].cgColor)
                    c.addPath(part)
                    c.fillPath()
                }
                NSGraphicsContext.restoreGraphicsState()
                let filename = "icon_\(width)x\(width)" + (scale == 2 ? "@2x" : "") + ".png"
                try bitmap.representation(using: .png, properties: [:])!.write(to: dest.appendingPathComponent(filename))
            }
        }
    }
}
