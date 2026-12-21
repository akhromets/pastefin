import AppKit
import Carbon

/// Small window to edit an item's text (handy for pinned snippets). Doesn't activate Clipstack.
final class EditorController: NSObject, NSWindowDelegate {
    private let store: HistoryStore
    private var panel: KeyPanel!
    private let scroll = NSTextView.scrollableTextView()
    private var textView: NSTextView { scroll.documentView as! NSTextView }
    private var item: ClipItem?

    init(store: HistoryStore) {
        self.store = store
        super.init()
        build()
    }

    func edit(_ item: ClipItem) {
        self.item = item
        panel.title = "Edit: " + (item.name ?? String(item.safeTitle.prefix(40)))
        let mono = item.text.contains("\n") || item.text.contains("{")
        textView.font = mono ? .monospacedSystemFont(ofSize: 12.5, weight: .regular) : .systemFont(ofSize: 13.5)
        textView.string = store.fullText(item)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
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
        textView.textContainerInset = NSSize(width: 6, height: 8)
        scroll.borderType = .noBorder

        let note = NSTextField(labelWithString: "Formatting is removed when you save")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        let cancelBtn = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancelBtn.keyEquivalent = "\u{1b}"
        let saveBtn = NSButton(title: "Save  ⌘S", target: self, action: #selector(save))
        saveBtn.bezelColor = .controlAccentColor
        saveBtn.keyEquivalent = "\r"
        saveBtn.keyEquivalentModifierMask = .command
        let bar = NSStackView(views: [note, NSView(), cancelBtn, saveBtn])
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 10, right: 12)

        let root = NSStackView(views: [scroll, bar])
        root.orientation = .vertical
        root.spacing = 0
        root.alignment = .width
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        panel.contentView = root
    }
}
