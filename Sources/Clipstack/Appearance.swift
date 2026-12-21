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
            if prefix.contains("@") && !prefix.contains(" ") { return ("envelope.fill", .systemBlue) }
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
