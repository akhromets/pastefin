// Generate the macOS icon set and the matching web artwork in one pass.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func render(_ px: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let scale = CGFloat(px) / 1000
    let small = px <= 32
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: scale, y: scale)

    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    func gradient(_ shape: NSBezierPath, _ colors: [Int], angle: CGFloat = -90) {
        NSGradient(colors: colors.map { color($0) })!.draw(in: shape, angle: angle)
    }
    func shadow(_ shape: NSBezierPath, _ offset: CGFloat, _ blur: CGFloat, _ opacity: CGFloat) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -offset * scale),
                          blur: blur * scale, color: color(0x001d58, opacity).cgColor)
        color(0x125395).setFill()
        shape.fill()
        context.restoreGState()
    }
    func rim(_ shape: NSBezierPath, width: CGFloat, alpha: CGFloat) {
        context.saveGState()
        shape.addClip()
        color(0xffffff, alpha).setStroke()
        shape.lineWidth = width * 2
        shape.stroke()
        context.restoreGState()
    }

    // Repeat a continuous curve at each corner of the tile.
    let tile = NSBezierPath()
    tile.move(to: point(500, 900))
    for _ in 0..<4 {
        tile.line(to: point(594, 900))
        tile.curve(to: point(837, 837), controlPoint1: point(730, 900), controlPoint2: point(788, 886))
        tile.curve(to: point(900, 594), controlPoint1: point(886, 788), controlPoint2: point(900, 730))
        var turn = AffineTransform()
        turn.translate(x: 500, y: 500)
        turn.rotate(byDegrees: 90)
        turn.translate(x: -500, y: -500)
        tile.transform(using: turn)
    }
    tile.close()
    shadow(tile, 13, 23, 0.3)
    gradient(tile, [0x38eadc, 0x098fe9, 0x133bbc], angle: -70)
    rim(tile, width: 6, alpha: 0.23)
    context.saveGState()
    tile.addClip()
    defer { context.restoreGState() }

    // A mint sheet peeks out behind the white sheet.
    func paper(x: CGFloat, y: CGFloat, tilt: CGFloat, front: Bool) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: x, y: y)
        context.rotate(by: tilt * .pi / 180)
        let page = NSBezierPath(roundedRect: CGRect(x: -193, y: -235, width: 386, height: 470),
                                xRadius: 59, yRadius: 59)
        shadow(page, 20, 32, 0.36)
        gradient(page, front ? [0xffffff, 0xf5faff, 0xd9eaff] : [0xc2fffa, 0x56f0dc, 0x16c9d8], angle: -67)
        rim(page, width: 6, alpha: 0.65)
        guard front else { return }

        let fin = NSBezierPath()
        fin.move(to: point(-146, -68))
        fin.curve(to: point(62, 152), controlPoint1: point(-35, -30), controlPoint2: point(-83, 101))
        fin.curve(to: point(77, 135), controlPoint1: point(74, 156), controlPoint2: point(82, 150))
        fin.curve(to: point(140, -43), controlPoint1: point(48, 43), controlPoint2: point(76, -4))
        fin.curve(to: point(-146, -68), controlPoint1: point(27, 6), controlPoint2: point(-40, -125))
        fin.close()
        if small {
            context.translateBy(x: 0, y: -28)
            context.scaleBy(x: 1.12, y: 1.17)
        }
        gradient(fin, [0x00bcd4, 0x0064df, 0x1633ae], angle: -66)

        // Below 64 pixels, a separate wave would blur into the fin.
        guard !small else { return }
        let wave = NSBezierPath()
        wave.move(to: point(-140, -104))
        wave.curve(to: point(142, -79), controlPoint1: point(-45, -144), controlPoint2: point(38, -9))
        wave.curve(to: point(-140, -104), controlPoint1: point(39, -58), controlPoint2: point(-24, -196))
        wave.close()
        gradient(wave, [0x00ceca, 0x0084d8], angle: -150)
    }
    if small {
        context.translateBy(x: 500, y: 500)
        context.scaleBy(x: 1.08, y: 1.08)
        context.translateBy(x: -500, y: -500)
    }
    paper(x: 418, y: 545, tilt: 14, front: false)
    paper(x: 562, y: 457, tilt: -7, front: true)
    return bitmap.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
