import AppKit

enum BrandPaths {
    static let colors = [NSColor(srgbRed: 1, green: 0.38, blue: 0.16, alpha: 1),
                         NSColor(srgbRed: 1, green: 0.53, blue: 0.26, alpha: 1),
                         NSColor(srgbRed: 1, green: 0.29, blue: 0.12, alpha: 1)]
    static var shapes: [CGPath] {
        let top = CGMutablePath()
        top.move(to: CGPoint(x: 4, y: 21))
        top.addLine(to: CGPoint(x: 4, y: 8))
        top.addCurve(to: CGPoint(x: 13, y: 3), control1: CGPoint(x: 4, y: 2.2), control2: CGPoint(x: 8.5, y: 0.2))
        top.addLine(to: CGPoint(x: 22, y: 8.3))
        top.closeSubpath()
        let middle = CGMutablePath()
        middle.move(to: CGPoint(x: 4, y: 24.2))
        middle.addLine(to: CGPoint(x: 24.7, y: 9.9))
        middle.addLine(to: CGPoint(x: 33.8, y: 15.2))
        middle.addCurve(to: CGPoint(x: 33.8, y: 24.8), control1: CGPoint(x: 38.5, y: 18), control2: CGPoint(x: 38.5, y: 22))
        middle.addLine(to: CGPoint(x: 31.2, y: 26.3))
        middle.addLine(to: CGPoint(x: 16, y: 18.7))
        middle.closeSubpath()
        let lower = CGMutablePath()
        lower.move(to: CGPoint(x: 4, y: 27.5))
        lower.addLine(to: CGPoint(x: 15.9, y: 21.8))
        lower.addLine(to: CGPoint(x: 28.5, y: 28))
        lower.addLine(to: CGPoint(x: 12.8, y: 37))
        lower.addCurve(to: CGPoint(x: 4, y: 32), control1: CGPoint(x: 8.2, y: 39.6), control2: CGPoint(x: 4, y: 37.2))
        lower.closeSubpath()
        return [top, middle, lower]
    }
}
