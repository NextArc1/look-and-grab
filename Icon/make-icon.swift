// Draws the app icon: an eye that has caught a window. Run with: swift make-icon.swift <folder>
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func gradient(_ colors: [CGColor]) -> CGGradient { CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)! }

func draw(_ c: CGContext) {
    let c0 = CGPoint(x: 512, y: 512)
    // The tile, with the margins macOS icons have.
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0.35))
    c.addPath(tile); c.setFillColor(color(0x1B1464)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(tile); c.clip()
    c.drawLinearGradient(gradient([color(0x5B5BFF), color(0x2A1B8F), color(0x140C4A)]), start: CGPoint(x: 260, y: 924), end: CGPoint(x: 700, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.drawRadialGradient(gradient([color(0x35D6FF, 0.45), color(0x35D6FF, 0)]), startCenter: c0, startRadius: 0, endCenter: c0, endRadius: 430, options: [])

    // The eye.
    let eye = CGMutablePath()
    eye.move(to: CGPoint(x: 176, y: 512))
    eye.addCurve(to: CGPoint(x: 848, y: 512), control1: CGPoint(x: 330, y: 790), control2: CGPoint(x: 694, y: 790))
    eye.addCurve(to: CGPoint(x: 176, y: 512), control1: CGPoint(x: 694, y: 234), control2: CGPoint(x: 330, y: 234))
    eye.closeSubpath()
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: color(0x080430, 0.55))
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    c.addPath(eye); c.setLineJoin(.round); c.setLineWidth(30); c.setStrokeColor(color(0xFFFFFF)); c.setFillColor(color(0xFFFFFF)); c.drawPath(using: .fillStroke)
    c.endTransparencyLayer()
    c.restoreGState()

    // The iris.
    let iris = CGRect(x: 512 - 190, y: 512 - 190, width: 380, height: 380)
    c.saveGState()
    c.addEllipse(in: iris); c.clip()
    c.drawLinearGradient(gradient([color(0x37E0FF), color(0x2F6BFF), color(0x4A22D8)]), start: CGPoint(x: 420, y: 702), end: CGPoint(x: 600, y: 322), options: [])
    c.restoreGState()

    // The window it has caught.
    let window = CGRect(x: 402, y: 426, width: 220, height: 172)
    let shape = CGPath(roundedRect: window, cornerWidth: 28, cornerHeight: 28, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -8), blur: 20, color: color(0x080430, 0.5))
    c.addPath(shape); c.setFillColor(color(0xFFFFFF)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(shape); c.clip()
    c.setFillColor(color(0x1B1464)); c.fill(CGRect(x: window.minX, y: window.maxY - 52, width: window.width, height: 52))
    for (i, hex) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        c.setFillColor(color(hex)); c.fillEllipse(in: CGRect(x: window.minX + 22 + CGFloat(i) * 34, y: window.maxY - 37, width: 22, height: 22))
    }
    c.restoreGState()
    c.restoreGState()
}

let folder = CommandLine.arguments.last!
try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for (name, size) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    draw(c)
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(folder)/icon_\(name).png"))
}
