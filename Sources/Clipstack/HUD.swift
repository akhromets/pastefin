import AppKit

/// Small transient toast near the bottom of the screen. Never takes focus or clicks.
enum HUD {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    static func show(_ title: String, detail: String? = nil, duration: TimeInterval = 1.6) {
        let p = panel ?? makePanel()
        panel = p
        guard let box = p.contentView?.subviews.first as? NSStackView,
              let t = box.arrangedSubviews.first as? NSTextField,
              let d = box.arrangedSubviews.last as? NSTextField else { return }
        t.stringValue = title
        d.stringValue = detail ?? ""
        d.isHidden = detail == nil
        Speech.say([title, detail].compactMap { $0 }.joined(separator: ". "))

        p.contentView?.layoutSubtreeIfNeeded()
        let fit = box.fittingSize
        let size = NSSize(width: max(210, fit.width + 48), height: fit.height + 24)
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let f = screen?.visibleFrame {
            p.setFrame(NSRect(x: f.midX - size.width / 2, y: f.minY + 90, width: size.width, height: size.height), display: true)
        }
        p.alphaValue = 1
        p.orderFrontRegardless()

        hideWork?.cancel()
        let w = DispatchWorkItem {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
                p.animator().alphaValue = 0
            }, completionHandler: { if p.alphaValue == 0 { p.orderOut(nil) } })
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: w)
    }

    private static func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 50),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let fx = NSVisualEffectView()
        fx.material = .hudWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 16
        fx.layer?.masksToBounds = true
        p.contentView = fx

        let title = NSTextField(labelWithString: "")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.alignment = .center
        let detail = NSTextField(labelWithString: "")
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .quiet
        detail.alignment = .center
        let stack = NSStackView(views: [title, detail])
        stack.orientation = .vertical
        for line in [title, detail] {
            line.lineBreakMode = .byTruncatingTail
            line.widthAnchor.constraint(lessThanOrEqualToConstant: 440).isActive = true
        }
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: fx.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: fx.centerYAnchor),
        ])
        return p
    }
}
