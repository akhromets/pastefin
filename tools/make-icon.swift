// Renders the app icon (clipboard with a numbered stack) into an .iconset folder.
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
    NSGradient(colors: [NSColor(calibratedRed: 0.36, green: 0.42, blue: 0.98, alpha: 1),
                        NSColor(calibratedRed: 0.55, green: 0.30, blue: 0.92, alpha: 1)])!.draw(in: bg, angle: -90)
    // three stacked cards
    for i in 0..<3 {
        let k = CGFloat(i)
        let w = s * (0.46 - 0.04 * k), h = s * 0.13
        let r = NSRect(x: s / 2 - w / 2, y: s * (0.27 + 0.17 * k), width: w, height: h)
        NSColor.white.withAlphaComponent(1 - 0.25 * k).setFill()
        NSBezierPath(roundedRect: r, xRadius: h * 0.3, yRadius: h * 0.3).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
