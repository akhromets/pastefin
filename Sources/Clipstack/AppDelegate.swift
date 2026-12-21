import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = HistoryStore()
    lazy var monitor = PasteboardMonitor(store: store)
    lazy var paster = Paster(store: store, monitor: monitor)
    lazy var queue = QueueController(paster: paster)
    lazy var panel = PanelController(store: store, paster: paster, queue: queue)
    private var statusItem: NSStatusItem!
    private var settings: SettingsWindowController?
    private(set) var hotKeyOK = (history: true, queue: true)

    private enum HK: UInt32 { case history = 1, queue = 2 }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu()

        QueueController.shared = queue
        queue.isPanelKey = { [weak self] in self?.panel.isKey ?? false }
        queue.onChange = { [weak self] in self?.updateStatusIcon() }
        monitor.onCapture = { [weak self] item, twice in
            guard let self else { return }
            if twice && Settings.shared.doubleCopyPins {
                if !item.pinned { self.store.togglePin(item) }
                HUD.show("Pinned", detail: item.safeTitle, duration: 1.2)
                return   // the second ⌘C is not a new copy for the queue
            }
            self.queue.captured(item)
            OCR.process(item, store: self.store)
        }
        // Short memory: forget old unpinned items now and then.
        store.forgetOld()
        let forget = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.store.forgetOld() }
        RunLoop.main.add(forget, forMode: .common)
        // Make older screenshots searchable too (runs in the background, one by one).
        for item in store.items where item.kind == .image && item.ocrText == nil { OCR.process(item, store: store) }
        monitor.start()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusIcon()
        NotificationCenter.default.addObserver(forName: .historyChanged, object: nil, queue: .main) { [weak self] _ in
            self?.updateStatusIcon()
        }

        #if DEBUG
        if let snap = ProcessInfo.processInfo.environment["CLIPSTACK_SNAPSHOT"] {
            if store.items.isEmpty { seedSamples() }
            panel.show(takeFocus: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                self.panel.debugSnapshots(prefix: snap)
                self.panel.close()
                // Menu contents as text, settings window as a picture.
                let m = NSMenu(); self.menuNeedsUpdate(m)
                print(m.items.map { $0.isSeparatorItem ? "───" : $0.title + ($0.keyEquivalent.isEmpty ? "" : "  [\($0.keyEquivalent)]") }.joined(separator: "\n"))
                self.settings = SettingsWindowController(app: self)
                self.settings?.window?.appearance = NSAppearance(named: .aqua)   // the snapshot has no window backdrop
                self.settings?.present()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if let v = self.settings?.window?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: snap + "-settings.png"))
                    }
                    exit(0)
                }
            }
            return
        }
        #endif

        registerHotKeys()
        if !Settings.shared.onboarded { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.onboard() } }
    }

    #if DEBUG
    /// Sample items for snapshots, written through a private pasteboard: the real clipboard
    /// (and the real Clipstack recording it) never sees them.
    private func seedSamples() {
        let pb = NSPasteboard(name: .init("dev.local.clipstack.seed.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let samples = ["SELECT * FROM orders WHERE status = 'active';", "docker compose up -d --build",
                       "https://shop.example.com/item?id=7&utm_source=tg", "Qw7!demo_Secret3",
                       "ghp_Zz9Yy8Xx7Ww6Vv5Uu4Tt3Ss2", "Meeting moved to Thursday, 3 pm"]
        for (n, t) in samples.enumerated() {
            pb.clearContents()
            pb.setString(t, forType: .string)
            guard let c = PasteboardMonitor.read(pb, source: nil) else { continue }
            let it = store.add(c)
            it.date = Date().addingTimeInterval(TimeInterval(n - samples.count) * 60)
            if n < 2 { store.togglePin(it) }
            if n == 0 { store.rename(it, to: "SQL: active orders") }
        }
    }
    #endif

    func applicationWillTerminate(_ notification: Notification) { store.saveNow() }

    func registerHotKeys() {
        hotKeyOK.history = HotKeys.shared.register(id: HK.history.rawValue, Settings.shared.historyHotKey) { [weak self] in
            self?.panel.hotKeyPressed()
        }
        hotKeyOK.queue = HotKeys.shared.register(id: HK.queue.rawValue, Settings.shared.queueHotKey) { [weak self] in
            self?.queue.toggle()
        }
        if !hotKeyOK.history || !hotKeyOK.queue {
            HUD.show("Couldn’t set the shortcut", detail: "Pick another one in Clipstack Settings", duration: 3)
        }
    }

    // MARK: - Status item

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let symbol: String
        if monitor.isPaused { symbol = "pause.circle" }
        else if queue.isActive { symbol = "list.number" }
        else { symbol = "list.clipboard" }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Clipstack")
        button.imagePosition = .imageLeading
        button.title = queue.isActive ? " " + queue.statusText : ""
        button.toolTip = monitor.isPaused ? "Clipstack: recording paused" : "Clipstack"
    }

    /// The menu-bar menu stays short: history lives in its own window, everything else in Settings.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let hk = Settings.shared.historyHotKey

        let open = item("Open History", #selector(openPanel))
        let key = KeyNames.name(for: hk.keyCode)
        if key.count == 1 {   // show the global shortcut on the right, like a normal menu
            open.keyEquivalent = key.lowercased()
            open.keyEquivalentModifierMask = hk.modifierFlags
        }
        menu.addItem(open)
        if queue.isActive {
            menu.addItem(item("Cancel Queue (\(queue.remaining) left)", #selector(toggleQueue)))
        }
        if !Paster.isTrusted && Settings.shared.autoPaste {
            menu.addItem(item("Enable Auto-Paste…", #selector(enableAccess)))
        }

        menu.addItem(.separator())
        if monitor.isPaused {
            var t = "Resume Recording"
            if let p = monitor.pausedUntil, p != .distantFuture {
                let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none
                t += " (paused until \(f.string(from: p)))"
            }
            menu.addItem(item(t, #selector(resumeRecording)))
        } else {
            let pause = NSMenuItem(title: "Pause Recording", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for (title, secs) in [("For 10 Minutes", 600), ("For 1 Hour", 3600), ("Until I Resume", 0)] {
                let mi = item(title, #selector(pauseRecording(_:)))
                mi.tag = secs
                sub.addItem(mi)
            }
            pause.submenu = sub
            menu.addItem(pause)
        }

        menu.addItem(.separator())
        let s = item("Settings…", #selector(openSettings))
        s.keyEquivalent = ","
        menu.addItem(s)
        let quit = item("Quit Clipstack", #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: "")
        mi.target = self
        return mi
    }

    // MARK: - Menu actions

    @objc private func openPanel() { DispatchQueue.main.async { self.panel.show() } }
    @objc private func toggleQueue() { queue.toggle() }
    @objc private func enableAccess() { Paster.requestAccessibility() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func pauseRecording(_ sender: NSMenuItem) {
        monitor.pause(for: sender.tag == 0 ? nil : TimeInterval(sender.tag))
        HUD.show("Recording paused", detail: sender.tag == 0 ? "Resume from the Clipstack menu" : sender.title.lowercased())
        updateStatusIcon()
        if sender.tag > 0 {
            let until = monitor.pausedUntil
            DispatchQueue.main.asyncAfter(deadline: .now() + TimeInterval(sender.tag) + 0.3) { [weak self] in
                guard let self else { return }
                if self.monitor.pausedUntil == until, until != nil {   // not changed by the user meanwhile
                    self.monitor.resume()
                    HUD.show("Recording resumed")
                }
                self.updateStatusIcon()
            }
        }
    }

    @objc private func resumeRecording() {
        monitor.resume()
        HUD.show("Recording resumed")
        updateStatusIcon()
    }

    @objc func openSettings() {
        if settings == nil { settings = SettingsWindowController(app: self) }
        settings?.present()
    }

    /// Asked from Settings; pinned items always stay.
    func clearHistory() {
        NSApp.activate()
        let a = NSAlert()
        a.messageText = "Clear history?"
        let pinned = store.items.filter(\.pinned).count
        a.informativeText = "\(store.items.count - pinned) items will be deleted. Pinned items (\(pinned)) are kept. This can’t be undone."
        a.addButton(withTitle: "Clear")
        a.addButton(withTitle: "Cancel")
        a.buttons[0].hasDestructiveAction = true
        if a.runModal() == .alertFirstButtonReturn { store.clear(keepPinned: true) }
    }

    // MARK: - Onboarding

    private func onboard() {
        Settings.shared.onboarded = true
        NSApp.activate()
        let a = NSAlert()
        a.messageText = "Clipstack lives in the menu bar"
        a.informativeText = """
        Copy as usual — nothing to switch on beforehand.

        \(Settings.shared.historyHotKey.display) — history. Hold \(Settings.shared.historyHotKey.modifiersDisplay) and press V again to go back one item; let go to paste. ⌘1…⌘9 paste the Nth item.

        Copied several things? Press \(Settings.shared.historyHotKey.display), pick the earliest one and press ⇧↩: it’s pasted, and each next ⌘V pastes the next one in order. Or ⇧⌘3 for the last three.

        Right-click any item for all actions.

        To press ⌘V for you and to paste in order, Clipstack needs Accessibility access. Without it everything still works: the item goes to the clipboard and you press ⌘V.

        Passwords from password managers and Keychain are not recorded. History stays on this Mac.
        """
        a.addButton(withTitle: "Enable Auto-Paste")
        a.addButton(withTitle: "Later")
        if a.runModal() == .alertFirstButtonReturn { Paster.requestAccessibility() }
    }

    /// Menu-bar apps have no visible menu, but text fields still need ⌘A/⌘C/⌘V/⌘X/⌘Z.
    private func installEditMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }
}
