import AppKit

final class HistoryScroll: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        guard abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
              let doc = documentView else { super.scrollWheel(with: event); return }
        let step = event.hasPreciseScrollingDeltas ? 1.0 : 36.0
        let offset = contentView.bounds.minX - event.scrollingDeltaY * step
        contentView.scroll(to: CGPoint(x: max(0, min(doc.frame.width - contentSize.width, offset)), y: 0))
        reflectScrolledClipView(contentView)
    }
}

final class HistoryCanvas: NSView {
    override var isFlipped: Bool { true }
}

/// Only visible items are materialized. Text and accessibility labels share the same masking rules.
final class HistoryTile: DraggableClipButton {
    var clip: ClipItem!
    var sourceIcon: NSImage?
    var picture: NSImage?
    var age = ""
    var selected = false
    var shortcut = ""
    /// Some cards are numbered, so the cursor alone must not look like one of them.
    var picking = false
    /// What the keyboard does with the card under the cursor.
    var hint = ""
    var rank: Int?
    var actions: (() -> NSMenu?)?
    override var isFlipped: Bool { true }
    override func menu(for event: NSEvent) -> NSMenu? { actions?() }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = actions?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event) }
        else { super.mouseDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 2, dy: 2)
        let radius: CGFloat = 15
        let outline = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let accent = NSColor.controlAccentColor
        let active = rank != nil || selected && !picking
        NSColor.controlBackgroundColor.withAlphaComponent(0.84).setFill()
        outline.fill()
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        var tint = clip.visual.color
        switch clip.sourceBundleID {
        case "com.apple.Notes": tint = .systemYellow
        case "com.apple.MobileSMS": tint = .systemGreen
        case "com.apple.Safari": tint = .systemCyan
        case "com.apple.Terminal": tint = .systemIndigo
        default: break
        }
        let band = NSRect(x: 0, y: 0, width: bounds.width, height: 49)
        tint.withAlphaComponent(0.12).setFill()
        band.fill()
        NSGraphicsContext.restoreGraphicsState()
        if active || over || isHighlighted {
            (active ? accent : NSColor.labelColor).withAlphaComponent(active ? 0.065 : 0.06).setFill()
            outline.fill()
        }
        (active ? accent : selected ? .labelColor.withAlphaComponent(0.55) : .separatorColor.withAlphaComponent(0.45)).setStroke()
        outline.lineWidth = selected && rank != nil ? 3 : active || selected ? 2 : 1
        outline.stroke()
        let w = bounds.width, h = bounds.height
        func label(_ text: String, _ box: NSRect, _ font: NSFont, _ color: NSColor = .labelColor,
                   right: Bool = false, wrap: Bool = false) {
            let style = NSMutableParagraphStyle()
            style.alignment = right ? .right : .left
            style.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
            (text as NSString).draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                    attributes: attrs)
        }
        func drawImage(_ image: NSImage, _ box: NSRect) {
            let size = image.size
            guard size.width > 0, size.height > 0 else { return }
            let scale = min(box.width / size.width, box.height / size.height)
            let width = size.width * scale, height = size.height * scale
            image.draw(in: NSRect(x: box.midX - width/2, y: box.midY - height/2, width: width, height: height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let detail = rank.map { "Selected #\($0)" } ?? (!shortcut.isEmpty ? shortcut : selected ? hint : "")
        let small = NSFont.systemFont(ofSize: 12, weight: .medium)
        let source = clip.sourceName ?? clip.kindLabel
        if let icon = sourceIcon { drawImage(icon, NSRect(x: 13, y: 11, width: 28, height: 28)) }
        label(source, NSRect(x: 46, y: 17, width: w-118, height: 18), .systemFont(ofSize: 13, weight: .semibold))
        label(age, NSRect(x: w-76, y: 18, width: 59, height: 16), .systemFont(ofSize: 11), .quiet, right: true)
        let body = NSRect(x: 16, y: 62, width: w-32, height: h-100)
        if let picture {
            let area = NSRect(x: 3, y: 49, width: w-6, height: h-88)
            drawImage(picture, area)
        } else {
            let code = clip.visual.symbol == "terminal.fill"
            var value = clip.isSecret || clip.name != nil || !clip.isTextual ? clip.listTitle : String(clip.text.prefix(400))
            if clip.kind == .link && !clip.isSecret && clip.name == nil {
                for prefix in ["https://", "http://"] where value.hasPrefix(prefix) {
                    value.removeFirst(prefix.count)
                }
            }
            let font: NSFont = code ? .monospacedSystemFont(ofSize: 13, weight: .regular)
                : .systemFont(ofSize: value.count < 19 ? 19 : 16, weight: value.count < 48 ? .medium : .regular)
            label(value, body, font, clip.isSecret ? .quiet : .labelColor, wrap: true)
        }
        label(clip.pinned ? "Pinned · " + clip.typeLabel : clip.typeLabel, NSRect(x: 17, y: h-32, width: w-108, height: 18), small, .quiet)
        label(detail, NSRect(x: w-92, y: h-32, width: 75, height: 18), small, .accentText, right: true)
    }
}
