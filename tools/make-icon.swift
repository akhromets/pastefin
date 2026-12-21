// Renders the app icon (paper fin) into an .iconset folder.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.1
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bg = NSBezierPath(roundedRect: rect, xRadius: s * 0.2, yRadius: s * 0.2)
    NSGradient(colors: [NSColor(srgbRed: 0.11, green: 0.81, blue: 0.79, alpha: 1),
                        NSColor(srgbRed: 0.03, green: 0.30, blue: 0.66, alpha: 1)])!.draw(in: bg, angle: -72)
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x*s, y: y*s) }
    let back = NSBezierPath()
    back.move(to: point(0.24, 0.34))
    back.curve(to: point(0.61, 0.78), controlPoint1: point(0.47, 0.42), controlPoint2: point(0.33, 0.68))
    back.curve(to: point(0.75, 0.37), controlPoint1: point(0.56, 0.60), controlPoint2: point(0.59, 0.44))
    back.curve(to: point(0.24, 0.34), controlPoint1: point(0.54, 0.48), controlPoint2: point(0.46, 0.25))
    NSColor.white.setFill()
    back.fill()
    let wave = NSBezierPath()
    wave.move(to: point(0.23, 0.29))
    wave.curve(to: point(0.77, 0.31), controlPoint1: point(0.48, 0.20), controlPoint2: point(0.51, 0.47))
    wave.curve(to: point(0.23, 0.29), controlPoint1: point(0.55, 0.35), controlPoint2: point(0.45, 0.12))
    NSColor(srgbRed: 0.42, green: 1, blue: 0.91, alpha: 1).setFill()
    wave.fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
