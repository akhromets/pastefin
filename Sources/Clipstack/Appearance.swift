import AppKit

/// Resolve semantic colours while drawing to follow the current window appearance.
final class InsetSurface: NSView {
    var fill = NSColor.controlBackgroundColor.withAlphaComponent(0.66)
    var radius: CGFloat = 10
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        fill.setFill()
        path.fill()
        NSColor.separatorColor.withAlphaComponent(0.28).setStroke()
        path.stroke()
    }
    func embed(_ content: NSView, x: CGFloat, y: CGFloat) {
        addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: x),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -x),
            content.topAnchor.constraint(equalTo: topAnchor, constant: y),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -y)
        ])
    }
}

extension NSColor {
    /// Small secondary text. The system's secondary colour is too faint at 11 and 12 pt on light cards.
    static let quiet = NSColor(name: nil) { $0.isDark ? .white.withAlphaComponent(0.68) : .black.withAlphaComponent(0.64) }

    /// The accent colour for small text, moved towards black or white until it is easy to read.
    static let accentText = NSColor(name: nil) { look in
        var accent = NSColor.systemBlue
        look.performAsCurrentDrawingAppearance { accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? accent }
        return readable(accent, dark: look.isDark)
    }

    static func readable(_ color: NSColor, dark: Bool) -> NSColor {
        let card = dark ? NSColor(srgbRed: 0.17, green: 0.18, blue: 0.21, alpha: 1) : NSColor(srgbRed: 0.9, green: 0.92, blue: 0.96, alpha: 1)
        for step in 0...10 {
            let c = color.blended(withFraction: CGFloat(step) / 10, of: dark ? .white : .black) ?? color
            if c.contrast(on: card) >= 4.6 { return c }
        }
        return dark ? .white : .black
    }

    /// WCAG contrast ratio, 1 to 21. Small text needs 4.5.
    func contrast(on background: NSColor) -> CGFloat {
        guard let f = usingColorSpace(.sRGB), let b = background.usingColorSpace(.sRGB) else { return 1 }
        func light(_ mix: (NSColor) -> CGFloat) -> CGFloat { mix(f) * f.alphaComponent + mix(b) * (1 - f.alphaComponent) }
        func luminance(_ rgb: [CGFloat]) -> CGFloat {
            let l = rgb.map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        }
        let x = luminance([light(\.redComponent), light(\.greenComponent), light(\.blueComponent)])
        let y = luminance([b.redComponent, b.greenComponent, b.blueComponent])
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension NSAlert {
    /// For something that can't be undone. Return does nothing here: deleting takes a deliberate click.
    static func destructive(_ title: String, _ text: String, button: String) -> NSAlert {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: button)
        a.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        a.buttons[0].hasDestructiveAction = true
        a.buttons[0].keyEquivalent = ""
        return a
    }
}

/// Things VoiceOver wouldn't notice by itself: messages, and the selected card while you type in search.
enum Speech {
    /// Tests listen here.
    static var heard: ((String) -> Void)?

    static func say(_ text: String) {
        heard?(text)
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp.keyWindow ?? NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

extension ClipItem {
    var visual: (symbol: String, color: NSColor) {
        if isSecret { return ("lock.fill", .systemOrange) }
        switch kind {
        case .link: return ("link", .systemBlue)
        case .file: return ("folder.fill", .systemBlue)
        case .image: return ("photo.fill", .systemGreen)
        case .rich: return ("textformat", .systemIndigo)
        case .text:
            let prefix = text.prefix(80)
            if isEmail { return ("envelope.fill", .systemBlue) }
            if ["git ", "docker ", "kubectl ", "npm ", "ssh ", "SELECT ", "curl "].contains(where: prefix.hasPrefix) {
                return ("terminal.fill", .systemIndigo)
            }
            return ("text.alignleft", .systemTeal)
        }
    }
}

#if DEBUG
extension NSView {
    func writeSample(_ path: String) {
        layoutSubtreeIfNeeded()
        guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return }
        cacheDisplay(in: bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
