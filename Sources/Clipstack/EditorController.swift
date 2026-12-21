import AppKit
import Carbon

/// Small window to edit an item's text (handy for pinned snippets). Doesn't activate Clipstack.
final class EditorController: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private let store: HistoryStore
    private var panel: KeyPanel!
    private let scroll = NSTextView.scrollableTextView()
    private var textView: NSTextView { scroll.documentView as! NSTextView }
    private var item: ClipItem?
    private let note = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")

    func textDidChange(_ notification: Notification) {
        let n = textView.string.count
        count.stringValue = n == 1 ? "1 character" : "\(n.formatted()) characters"
    }

    #if DEBUG
    func snapshot(_ item: ClipItem, path: String) {
        prepare(item)
        panel.contentView?.superview?.writeSample(path)
        cancel()
    }
    #endif

    init(store: HistoryStore) {
        self.store = store
        super.init()
        build()
    }

    func edit(_ item: ClipItem) {
        prepare(item)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
    }

    private func prepare(_ item: ClipItem) {
        self.item = item
        panel.title = "Edit Item"
        textView.undoManager?.removeAllActions()
        let mono = item.visual.symbol == "terminal.fill" || item.text.contains("{")
        textView.font = mono ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 15)
        textView.string = store.fullText(item)
        note.stringValue = item.kind == .rich ? "Saving removes formatting." : ""
        note.isHidden = item.kind != .rich
        textDidChange(Notification(name: NSText.didChangeNotification))
    }

    @objc private func save() {
        guard let current = item, store.updateText(current, textView.string) else { return }
        item = nil
        panel.orderOut(nil)
        HUD.show("Saved")
    }

    @objc private func cancel() {
        item = nil
        panel.orderOut(nil)
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        guard e.type == .keyDown else { return false }
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if e.keyCode == UInt16(kVK_Escape) { cancel(); return true }
        guard f.contains(.command) else { return false }
        switch Int(e.keyCode) {
        case kVK_ANSI_S, kVK_Return: save(); return true
        case kVK_ANSI_W: cancel(); return true
        case kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_Z:
            let sel: Selector = [kVK_ANSI_A: #selector(NSText.selectAll(_:)), kVK_ANSI_C: #selector(NSText.copy(_:)),
                                 kVK_ANSI_V: #selector(NSText.paste(_:)), kVK_ANSI_X: #selector(NSText.cut(_:)),
                                 kVK_ANSI_Z: f.contains(.shift) ? Selector(("redo:")) : Selector(("undo:"))][Int(e.keyCode)]!
            return NSApp.sendAction(sel, to: nil, from: self)
        default: return false
        }
    }

    private func build() {
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
                         styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.contentMinSize = NSSize(width: 490, height: 230)
        textView.delegate = self
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.keyHandler = { [weak self] e in self?.handleKey(e) ?? false }

        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.textContainerInset = NSSize(width: 18, height: 18)
        scroll.borderType = .noBorder

        count.font = .systemFont(ofSize: 12)
        count.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        let cancelBtn = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancelBtn.bezelStyle = .rounded
        cancelBtn.keyEquivalent = "\u{1b}"
        let saveBtn = NSButton(title: "Save", target: self, action: #selector(save))
        saveBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        saveBtn.bezelStyle = .rounded
        saveBtn.bezelColor = .controlAccentColor
        saveBtn.keyEquivalent = "\r"
        saveBtn.keyEquivalentModifierMask = .command
        let bar = NSStackView(views: [count, note, NSView(), cancelBtn, saveBtn])
        bar.edgeInsets = NSEdgeInsets(top: 12, left: 18, bottom: 14, right: 18)

        let rule = NSBox()
        rule.boxType = .separator
        rule.heightAnchor.constraint(equalToConstant: 1).isActive = true
        let root = NSStackView(views: [scroll, rule, bar])
        root.orientation = .vertical
        root.spacing = 0
        root.alignment = .width
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        let base = InsetSurface()
        base.fill = .windowBackgroundColor
        base.radius = 0
        panel.contentView = base
        root.translatesAutoresizingMaskIntoConstraints = false
        base.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: base.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: base.trailingAnchor),
            root.topAnchor.constraint(equalTo: base.topAnchor),
            root.bottomAnchor.constraint(equalTo: base.bottomAnchor),
            bar.widthAnchor.constraint(equalTo: base.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: base.widthAnchor)
        ])
    }
}
