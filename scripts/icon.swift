import AppKit

// Rebuild the app icon at each native pixel size. All coordinates use a 1024 pt canvas.
let directory = URL(fileURLWithPath: ".build/AppIcon.iconset")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
func color(_ hex: Int, alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    defer { NSGraphicsContext.restoreGraphicsState() }
    let factor = CGFloat(pixels) / 1024
    ctx.cgContext.scaleBy(x: factor, y: factor)
    func shadow(_ blur: CGFloat, _ y: CGFloat, _ opacity: CGFloat) {
        let s = NSShadow()
        s.shadowColor = color(0x001d22, alpha: opacity)
        s.shadowOffset = NSSize(width: 0, height: y * factor)
        s.shadowBlurRadius = blur * factor
        s.set()
    }
    func plate(_ r: CGRect, _ radius: CGFloat, _ colors: [NSColor], _ line: CGFloat, _ edge: NSColor) {
        let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        shadow(32, -19, 0.28)
        colors.last!.setFill()
        p.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: colors)!.draw(in: p, angle: -75)
        edge.setStroke()
        p.lineWidth = line
        p.stroke()
    }
    plate(
        CGRect(x: 101, y: 101, width: 822, height: 822), 192,
        [color(0x6ad2be), color(0x158e80), color(0x004a4c)], 5, color(0xe5fff6, alpha: 0.35))
    plate(
        CGRect(x: 220, y: 391, width: 471, height: 339), 62,
        [color(0xbdfcea), color(0x52cdb0)], 19, color(0xf0fffb, alpha: 0.84))
    plate(
        CGRect(x: 339, y: 279, width: 475, height: 343), 62,
        [color(0xeffff8), color(0xb7e6d9)], 20, .white)
    if pixels >= 48 {
        for x in [393, 431, 469] {
            color(0x277968, alpha: 0.7).setFill()
            NSBezierPath(ovalIn: CGRect(x: x, y: 554, width: 22, height: 22)).fill()
        }
    }
    let arrow = NSBezierPath()
    arrow.move(to: CGPoint(x: 547, y: 499))
    for (x, y) in [(760, 377), (662, 355), (626, 263)] { arrow.line(to: CGPoint(x: x, y: y)) }
    arrow.close()
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 19
    color(0x004647).set()
    arrow.fill()
    arrow.stroke()
    ctx.flushGraphics()
    return bitmap.representation(using: .png, properties: [:])!
}
for n in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
        try draw(n * scale).write(to: directory.appending(path: name))
    }
}
