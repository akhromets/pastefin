import AppKit
import Carbon

/// Small window to edit an item's text (handy for pinned snippets). Doesn't activate Pastefin.
final class EditorController: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private let store: HistoryStore
    private var panel: KeyPanel!
    private let scroll = NSTextView.scrollableTextView()
    private var textView: NSTextView { scroll.documentView as! NSTextView }
    private var item: ClipItem?
    private let note = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let cancelBtn = NSButton()
    private let saveBtn = NSButton()
    /// Stands in for the text of a hidden item until you ask to see it.
    private var cover: NSStackView!
    private var original = ""
    private var warned = false
    /// Goes back to where the editor was opened from, unless you have moved on to another window.
    private var goBack: (() -> Void)?
    private var hidden: Bool { !cover.isHidden }
    private var dirty: Bool { item != nil && !hidden && textView.string != original }

    func textDidChange(_ notification: Notification) {
        let n = textView.string.count
        count.stringValue = n == 1 ? "1 character" : "\(n.formatted()) characters"
        warned = false
        cancelBtn.title = "Cancel"
        note.stringValue = item?.kind == .rich ? "Saving removes formatting." : ""
        note.isHidden = note.stringValue.isEmpty
    }

    init(store: HistoryStore) {
        self.store = store
        super.init()
        build()
    }

    func edit(_ item: ClipItem, revealed: Bool = false, goBack: (() -> Void)? = nil) {
        if dirty {
            // Another item must not replace text you haven't saved.
            if self.item !== item { warn("Save or discard this text first.") }
            panel.makeKeyAndOrderFront(nil)
            self.goBack = goBack
            return
        }
        prepare(item, hidden: item.isSecret && !revealed)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        self.goBack = goBack
        panel.makeFirstResponder(textView)
    }

    private func prepare(_ item: ClipItem, hidden: Bool) {
        self.item = item
        cover.isHidden = !hidden
        panel.title = "Edit Item"
        textView.undoManager?.removeAllActions()
        let mono = item.visual.symbol == "terminal.fill" || item.text.contains("{")
        textView.font = mono ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 15)
        // A hidden text stays out of the window altogether, its length included.
        original = hidden ? "" : store.fullText(item)
        textView.string = original
        textView.isEditable = !hidden
        saveBtn.isEnabled = !hidden
        count.isHidden = hidden
        textDidChange(Notification(name: NSText.didChangeNotification))
    }

    @objc private func reveal() {
        guard let item else { return }
        prepare(item, hidden: false)
        panel.makeFirstResponder(textView)
    }

    @objc private func save() {
        guard !hidden, let current = item, store.updateText(current, textView.string) else { return }
        // Back in history the card itself shows the new text.
        if goBack == nil { HUD.show("Saved") } else { Speech.say("Saved") }
        finish()
    }

    @objc private func cancel() {
        if mayDiscard() { finish() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancel()
        return false   // finish() has closed it, or your changes are still here
    }

    private func finish() {
        item = nil
        original = ""
        textView.string = ""
        textView.undoManager?.removeAllActions()
        let back = goBack
        goBack = nil
        panel.orderOut(nil)
        back?()
    }

    func windowDidResignKey(_ notification: Notification) { goBack = nil }

    /// The first Esc only warns when there is something to lose.
    private func mayDiscard() -> Bool {
        guard dirty, !warned else { return true }
        warn("Not saved. Press Esc again to discard.")
        return false
    }

    private func warn(_ text: String) {
        warned = true
        note.stringValue = text
        note.isHidden = false
        cancelBtn.title = "Discard"
        Speech.say(text)
    }

    #if DEBUG
    func check(_ secret: ClipItem, path: String) {
        let text = store.fullText(secret)
        prepare(secret, hidden: true)
        panel.contentView?.superview?.writeSample(path)
        precondition(textView.string.isEmpty && !saveBtn.isEnabled && count.isHidden, "a hidden item opens covered")
        reveal()
        precondition(textView.string == text && saveBtn.isEnabled && !hidden)
        precondition(!dirty && mayDiscard(), "nothing to lose yet")
        textView.string += "!"
        cancel()
        precondition(item === secret && textView.string == text + "!" && cancelBtn.title == "Discard", "the first Esc keeps your text")
        var returned = 0
        goBack = { returned += 1 }
        cancel()
        precondition(returned == 1 && goBack == nil, "Esc goes back to history, once")
        precondition(item == nil && textView.string.isEmpty && store.fullText(secret) == text, "the second one discards it")
    }
    #endif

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
        count.textColor = .quiet
        note.font = .systemFont(ofSize: 11)
        note.textColor = .quiet
        cancelBtn.title = "Cancel"
        cancelBtn.target = self
        cancelBtn.action = #selector(cancel)
        cancelBtn.bezelStyle = .rounded
        cancelBtn.keyEquivalent = "\u{1b}"
        saveBtn.title = "Save"
        saveBtn.target = self
        saveBtn.action = #selector(save)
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
        let label = NSTextField(labelWithString: "This item is hidden.")
        label.textColor = .quiet
        cover = NSStackView(views: [label, NSButton(title: "Show and Edit", target: self, action: #selector(reveal))])
        cover.orientation = .vertical
        cover.spacing = 10
        cover.isHidden = true
        cover.translatesAutoresizingMaskIntoConstraints = false
        base.addSubview(cover)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: base.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: base.trailingAnchor),
            root.topAnchor.constraint(equalTo: base.topAnchor),
            root.bottomAnchor.constraint(equalTo: base.bottomAnchor),
            bar.widthAnchor.constraint(equalTo: base.widthAnchor),
            cover.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            cover.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            scroll.widthAnchor.constraint(equalTo: base.widthAnchor)
        ])
    }
}
