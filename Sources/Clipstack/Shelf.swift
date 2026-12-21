import AppKit

/// A small set of reusable copies. Clicking a row must leave the destination
/// window and its insertion point in charge of keyboard input.
private final class ShelfPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

class DraggableClipButton: NSButton, NSDraggingSource {
    var dragWriter: (() -> [NSPasteboardItem])?

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let start = event.locationInWindow
        isHighlighted = true
        defer { isHighlighted = false; needsDisplay = true }
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            guard self.window === window else { return }
            if next.type == .leftMouseUp {
                if bounds.contains(convert(next.locationInWindow, from: nil)) {
                    _ = sendAction(action, to: target)
                }
                return
            }
            let point = next.locationInWindow
            guard hypot(point.x - start.x, point.y - start.y) > 4 else { continue }
            guard let writers = dragWriter?(), !writers.isEmpty, let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return }
            cacheDisplay(in: bounds, to: rep)
            let preview = NSImage(size: bounds.size)
            preview.addRepresentation(rep)
            // One picture for the card, whatever number of files it carries.
            let items = writers.enumerated().map { n, writer in
                let item = NSDraggingItem(pasteboardWriter: writer)
                item.setDraggingFrame(bounds, contents: n == 0 ? preview : nil)
                return item
            }
            beginDraggingSession(with: items, event: next, source: self)
            return
        }
    }

    var over = false { didSet { needsDisplay = true } }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { over = true }
    override func mouseExited(with event: NSEvent) { over = false }
}

private final class ShelfRow: DraggableClipButton {
    var thumbnail: NSImage?
    var symbol = "doc.text"
    var accent = NSColor.systemTeal
    var actionText = ""
    var detail = ""

    override func draw(_ dirtyRect: NSRect) {

        (isHighlighted ? accent.withAlphaComponent(0.28) : over ? accent.withAlphaComponent(0.15) :
            NSColor.labelColor.withAlphaComponent(0.05)).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        let tile = NSRect(x: 8, y: 9, width: 30, height: 30)
        accent.withAlphaComponent(0.14).setFill()
        NSBezierPath(roundedRect: tile, xRadius: 7, yRadius: 7).fill()
        if let thumbnail {
            let scale = min(28 / thumbnail.size.width, 28 / thumbnail.size.height)
            let w = thumbnail.size.width * scale, h = thumbnail.size.height * scale
            thumbnail.draw(in: NSRect(x: tile.midX-w/2, y: tile.midY-h/2, width: w, height: h),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let tinted = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { [accent] r in
                icon.draw(in: r)
                accent.setFill()
                r.fill(using: .sourceIn)
                return true
            }
            tinted.draw(in: tile.insetBy(dx: 7, dy: 7), from: .zero, operation: .sourceOver,
                        fraction: 1, respectFlipped: true, hints: nil)
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        func line(_ text: String, _ y: CGFloat, _ font: NSFont, _ color: NSColor) {
            (text as NSString).draw(in: NSRect(x: 47, y: y, width: bounds.width-57, height: 18),
                                    withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        }
        line(title, 7, .systemFont(ofSize: 13, weight: .medium), .labelColor)
        line(over ? actionText : detail, 25, .systemFont(ofSize: 12, weight: over ? .medium : .regular), over ? .labelColor : .labelColor.withAlphaComponent(0.8))
    }
}

final class Shelf: NSObject {
    private let store: HistoryStore
    private let paster: Paster
    private let queue: QueueController
    private var clips: [ClipItem] = []
    private let window = ShelfPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
    private let surface = NSVisualEffectView()
    var visible: Bool { window.isVisible }

    init(store: HistoryStore, paster: Paster, queue: QueueController) {
        self.store = store
        self.paster = paster
        self.queue = queue
        super.init()
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        surface.material = .popover
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 16
        surface.layer?.masksToBounds = true
        window.contentView = surface
        NotificationCenter.default.addObserver(self, selector: #selector(reconcile), name: .historyChanged, object: nil)
    }

    @objc func dismiss() {
        window.orderOut(nil)
        clips.removeAll()
        surface.subviews = []
    }

    @objc private func reconcile() {
        guard !clips.isEmpty else { return }
        clips.removeAll { clip in !store.items.contains { $0 === clip } }
        if clips.isEmpty { dismiss() } else { layout() }
    }

    static func combine(_ selection: [ClipItem], with existing: [ClipItem]) -> [ClipItem] {
        var seen = Set<UUID>()
        return Array((selection + existing).filter { seen.insert($0.id).inserted }.prefix(9))
    }

    func show(_ selection: [ClipItem], offscreen: Bool = false) {
        guard !selection.isEmpty else { HUD.show("Copy something first"); return }
        clips = Self.combine(selection, with: clips)
        layout()
        if offscreen { return }
        if !visible, let screen = PanelController.screenOfFrontWindow() ?? NSScreen.main {
            let f = screen.visibleFrame
            window.setFrameTopLeftPoint(NSPoint(x: f.maxX-window.frame.width-18, y: f.maxY-24))
        }
        window.orderFrontRegardless()
    }

    @objc private func choose(_ sender: NSButton) {
        guard clips.indices.contains(sender.tag) else { return }
        if queue.isActive { queue.stop() }
        paster.target = PasteTarget.current
        paster.paste(clips[sender.tag], plain: Settings.shared.plainByDefault)
    }

    @objc private func remove(_ sender: NSButton) {
        guard clips.indices.contains(sender.tag) else { return }
        clips.remove(at: sender.tag)
        if clips.isEmpty { dismiss() } else { layout() }
    }

    private func layout() {
        let h = CGFloat(82 + clips.count * 54)
        let top = window.frame.maxY
        window.setFrame(NSRect(x: window.frame.minX, y: top-h, width: 324, height: h), display: false)
        surface.subviews = []
        func label(_ title: String, y: CGFloat, header: Bool) {
            let view = NSTextField(labelWithString: title)
            view.font = .systemFont(ofSize: header ? 14 : 12, weight: header ? .semibold : .regular)
            view.textColor = header ? .labelColor : .labelColor.withAlphaComponent(0.8)
            view.frame = NSRect(x: 15, y: y, width: 275, height: 19)
            surface.addSubview(view)
        }
        func button(_ symbol: String, _ title: String, _ action: Selector, _ y: CGFloat, _ index: Int) {
            let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: title)!, target: self, action: action)
            b.frame = NSRect(x: 288, y: y, width: 28, height: 28)
            b.tag = index
            b.toolTip = title
            b.isBordered = false
            b.contentTintColor = .labelColor.withAlphaComponent(0.72)
            b.symbolConfiguration = .init(pointSize: 12, weight: .medium)
            surface.addSubview(b)
        }
        label("Kept on Screen  ·  \(clips.count)", y: h-33, header: true)
        button("xmark.circle.fill", "Close", #selector(dismiss), h-37, 0)
        for (i, clip) in clips.enumerated() {
            let row = ShelfRow(frame: NSRect(x: 10, y: h-95-CGFloat(i*54), width: 276, height: 48))
            row.isBordered = false
            row.title = clip.listTitle
            row.dragWriter = { [weak store, weak clip] in
                guard let store, let clip, store.items.contains(where: { $0 === clip }) else { return [] }
                return PanelController.dragItems(clip, store: store)
            }
            row.toolTip = "Drag to insert · Drag the header to move this window"
            row.tag = i
            row.target = self
            row.action = #selector(choose(_:))
            row.detail = clip.isSecret ? "Hidden" : clip.sourceName ?? clip.kindLabel
            row.actionText = paster.canAutoPaste ? "Click to paste" : "Click to copy"
            row.symbol = clip.visual.symbol
            row.accent = clip.visual.color
            if clip.kind == .image && !clip.isSecret { row.thumbnail = store.thumbnail(clip) }
            row.setAccessibilityHelp(row.actionText)
            row.setAccessibilityLabel(clip.listTitle)
            surface.addSubview(row)
            button("minus", "Remove from this window", #selector(remove(_:)), row.frame.midY-14, i)
        }
        label(paster.canAutoPaste ? "Click to paste or drag into another app" : "Click to copy, then paste with ⌘V", y: 9, header: false)
        window.invalidateShadow()
    }

    #if DEBUG
    func snapshot(_ path: String) {
        surface.layoutSubtreeIfNeeded()
        if let rep = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) {
            surface.cacheDisplay(in: surface.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        dismiss()
    }
    #endif
}
