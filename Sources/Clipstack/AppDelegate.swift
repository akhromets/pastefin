import AppKit
import ServiceManagement
import CryptoKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private let updater = Updater()
    let store: HistoryStore = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["CLIPSTACK_SNAPSHOT"] != nil {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            return HistoryStore(directory: dir, testCipher: HistoryCipher(key: SymmetricKey(size: .bits256)))
        }
        #endif
        return HistoryStore()
    }()
    lazy var monitor: PasteboardMonitor = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["CLIPSTACK_SNAPSHOT"] != nil {
            let board = NSPasteboard(name: .init("pastefin.ui." + UUID().uuidString))
            return PasteboardMonitor(store: store, pasteboard: board)
        }
        #endif
        return PasteboardMonitor(store: store)
    }()
    lazy var paster = Paster(store: store, monitor: monitor)
    lazy var queue = QueueController(paster: paster)
    lazy var panel = PanelController(store: store, paster: paster, queue: queue)
    private var statusItem: NSStatusItem!
    private var settings: SettingsWindowController?
    private(set) var hotKeyOK = (history: true, queue: true, save: true)

    private enum HK: UInt32 { case history = 1, queue = 2, save = 3 }
    /// A save shortcut press is waiting for the front app to copy.
    private var pendingSave = false
    /// Say it once per launch; the menu bar keeps showing it.
    private var toldAccessDenied = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if store.loadFailed {
            offerRecovery()
            NSApp.terminate(nil)
            return
        }
        store.onWriteError = {
            HUD.show("Couldn’t save history", detail: "Check free disk space and folder permissions", duration: 4)
        }
        installEditMenu()

        QueueController.shared = queue
        queue.isPanelKey = { [weak self] in self?.panel.isKey ?? false }
        queue.onChange = { [weak self] in self?.updateStatusIcon() }
        monitor.onBreak = { [weak self] in
            if self?.queue.isActive == true {
                self?.queue.stop()
                HUD.show("Paste in Order stopped", detail: "Recording paused or a copy was skipped")
            }
        }
        monitor.onSkippedSecret = { [weak self] in
            let queued = self?.queue.isActive == true
            self?.pendingSave = false
            if queued { self?.queue.stop() }
            HUD.show("Skipped a possible secret", detail: queued ? "Paste in Order stopped · ⌘V pastes the current copy" : "Still available with ⌘V")
        }
        monitor.onSkippedSave = { [weak self] in
            self?.pendingSave = false
            HUD.show("Not saved", detail: "Private copies and ignored apps stay out of history")
        }
        monitor.onAutoResume = { [weak self] in
            HUD.show("Recording resumed")
            self?.updateStatusIcon()
        }
        monitor.onAccessDenied = { [weak self] in
            guard let self else { return }
            self.pendingSave = false
            self.updateStatusIcon()
            guard !self.toldAccessDenied else { return }
            self.toldAccessDenied = true
            HUD.show("macOS blocked the clipboard", detail: "Choose Allow Clipboard Access in the Pastefin menu", duration: 4)
        }
        monitor.recordsEverything = { [weak self] in self?.queue.isActive == true }
        monitor.onCapture = { [weak self] item, twice in
            guard let self else { return }
            // First, because a second ⌘C can be the only one that gets recorded.
            OCR.process(item, store: self.store)
            if self.pendingSave && !twice {
                self.pendingSave = false
                HUD.show("Saved", detail: item.safeTitle, duration: 1.2)
            }
            if twice && Settings.shared.doubleCopyPins {
                if !item.pinned { self.store.togglePin(item) }
                HUD.show("Pinned", detail: item.safeTitle, duration: 1.2)
                return   // the second ⌘C is not a new copy for the queue
            }
            self.queue.captured(item)
        }
        // Short memory: forget old unpinned items now and then.
        store.forgetOld()
        let forget = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.store.forgetOld() }
        RunLoop.main.add(forget, forMode: .common)
        // Make older screenshots searchable too (runs in the background, one by one).
        for item in store.items where item.kind == .image && item.ocrText == nil { OCR.process(item, store: store) }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updater.onChange = { [weak self] in self?.updateStatusIcon() }
        updateStatusIcon()
        NotificationCenter.default.addObserver(forName: .historyChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.queue.isActive && self.queue.items.dropFirst(self.queue.cursor).contains(where: { queued in
                !self.store.items.contains(where: { $0 === queued })
            }) {
                self.queue.stop()
                HUD.show("Paste in Order stopped", detail: "An upcoming item was removed")
            }
            self.updateStatusIcon()
        }

        #if DEBUG
        if let snap = ProcessInfo.processInfo.environment["CLIPSTACK_SNAPSHOT"] {
            NSApp.appearance = NSAppearance(named: CommandLine.arguments.contains("--light") ? .aqua : .darkAqua)
            if store.items.isEmpty { seedSamples() }
            panel.show(takeFocus: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                self.panel.debugSnapshots(prefix: snap, board: self.monitor.pb)
                self.monitor.pb.releaseGlobally()
                self.panel.close()
                self.panel.shelf.show(Array(self.store.items.prefix(4)), offscreen: true)
                self.panel.shelf.snapshot(snap + "-shelf.png")
                // Menu contents as text, settings window as a picture.
                let m = NSMenu(); self.menuNeedsUpdate(m)
                print(m.items.map { $0.isSeparatorItem ? "───" : $0.title + ($0.keyEquivalent.isEmpty ? "" : "  [\($0.keyEquivalent)]") }.joined(separator: "\n"))
                precondition(m.items.contains { $0.title == "Pastefin \(Release.current)" }, "the menu shows the version")
                self.settings = SettingsWindowController(app: self)

                let update = Updater.installPrompt("v9.9.9")
                update.layout()
                precondition(update.informativeText.contains("Always Allow"), "an update warns about the password")
                update.window.contentView?.superview?.writeSample(snap + "-update.png")
                let (alert, _) = self.welcome()
                alert.layout()
                alert.window.contentView?.superview?.writeSample(snap + "-welcome.png")
                let risky = NSAlert.destructive("Remove 12 items now?", "Over the new limit.", button: "Remove")
                risky.layout()
                precondition(risky.buttons[0].keyEquivalent.isEmpty && risky.buttons[1].keyEquivalent == "\u{1b}", "Return never deletes")
                let keys = NSApp.mainMenu!.items.flatMap { $0.submenu?.items ?? [] }
                precondition(keys.contains { $0.keyEquivalent == "w" && $0.action == #selector(NSWindow.performClose(_:)) }, "⌘W closes a window")
                precondition(!self.validateMenuItem(keys.first { $0.keyEquivalent == "q" }!), "⌘Q outside Settings doesn’t quit")
                self.settings?.renderOffscreen()
                self.settings?.samples(snap)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if let v = self.settings?.window?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: snap + "-settings.png"))
                    }
                    try? FileManager.default.removeItem(at: self.store.directory)
                    exit(0)
                }
            }
            return
        }
        #endif

        updater.start()
        monitor.start()
        store.prepareSearch()
        registerHotKeys()
        DispatchQueue.main.async {
            if Settings.shared.recordingConsent == nil { self.onboard() }
        }
    }

    #if DEBUG
    /// Sample items for snapshots, written through a private pasteboard: the real clipboard
    /// (and the real Pastefin recording it) never sees them.
    private func seedSamples() {
        let pb = NSPasteboard(name: .init("dev.local.clipstack.seed.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let samples: [(String, String, String, String?)] = [
            ("Terminal", "Terminal", "ssh deploy@build-01.internal", "Staging"),
            ("Mail", "mail", "hello@example.com", "Work email"),
            ("Xcode", "dt.Xcode", "SELECT * FROM orders WHERE status = 'active';", "Active orders"),
            ("Safari", "Safari", "https://studio.example.com/projects/2026/branding/drafts/cover-blue", nil),
            ("Safari", "Safari", "https://studio.example.com/projects/2026/branding/drafts/cover-green", nil),
            ("Terminal", "Terminal", "Qw7!demo_Secret3", nil),
            ("Terminal", "Terminal", "git switch -c feature/search", nil),
            ("Messages", "MobileSMS", "Mira Chen", nil),
            ("Safari", "Safari", "https://studio.example.com/visit", nil),
            ("Preview", "Preview", "", nil),
            ("Mail", "mail", "mira@example.com", nil),
            ("Notes", "Notes", "Studio visit\nThursday at 3 pm", nil)
        ]
        for (n, sample) in samples.enumerated() {
            let (app, bundle, value, pin) = sample
            pb.clearContents()
            if value.isEmpty {
                let size = NSSize(width: 600, height: 300)
                let image = NSImage(size: size)
                image.lockFocus()
                NSGradient(starting: .systemOrange, ending: .systemPink)?.draw(in: NSRect(origin: .zero, size: size), angle: 90)
                NSColor.white.withAlphaComponent(0.9).setFill()
                NSBezierPath(ovalIn: NSRect(x: 370, y: 122, width: 106, height: 106)).fill()
                for n in 0..<4 {
                    let path = NSBezierPath()
                    path.move(to: .zero)
                    for x in 0...600 {
                        let y = 125 - Double(n)*30 + 45*cos(Double(x)/90 + Double(n)*2)
                        path.line(to: CGPoint(x: Double(x), y: y))
                    }
                    path.line(to: CGPoint(x: 600, y: 0))
                    NSColor(srgbRed: 0.12, green: 0.13, blue: 0.4, alpha: 0.47).setFill()
                    path.fill()
                }
                image.unlockFocus()
                pb.setData(image.tiffRepresentation!, forType: .tiff)
            } else { pb.setString(value, forType: .string) }
            guard let c = PasteboardMonitor.read(pb, source: nil), let it = store.add(c) else { continue }
            it.sourceName = app
            it.sourceBundleID = "com.apple." + bundle
            it.date = Date().addingTimeInterval(TimeInterval(n - samples.count) * 60)
            if let pin { store.rename(it, to: pin); it.pinnedAt = Date().addingTimeInterval(TimeInterval(n)) }
        }
    }
    #endif

    /// Opening the app again from Finder or Spotlight shows history. The menu bar icon can be
    /// hidden behind the notch, and then this is the only way in without the shortcut.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard NSApp.modalWindow == nil else { return false }
        if monitor.consentGranted { openPanel() } else { onboard() }
        return false
    }

    /// History can't be read. Recording stays off, and nothing is deleted whatever you choose.
    private func offerRecovery() {
        let a = NSAlert()
        a.messageText = "Pastefin couldn’t open your history"
        var text = "Recording has stopped to protect your data. Unlock your login keychain, check free space and try again."
        if store.canStartFresh {
            text += "\n\nStart Fresh moves the unreadable history to a separate folder and begins a new one."
        }
        a.informativeText = text + "\n\n" + store.directory.path
        a.addButton(withTitle: "Try Again")
        a.addButton(withTitle: "Quit").keyEquivalent = "\u{1b}"
        a.addButton(withTitle: "Show Data Folder")
        if store.canStartFresh { a.addButton(withTitle: "Start Fresh") }
        NSApp.activate()
        let choice = a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        do {
            switch choice {
            case 0: try Relaunch.afterQuit()
            case 2: NSWorkspace.shared.activateFileViewerSelecting([store.directory])
            case 3:
                try store.setAside()
                try Relaunch.afterQuit()
            default: break
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func applicationWillTerminate(_ notification: Notification) { store.purgeUndo(); store.saveNow() }

    func registerHotKeys() {
        hotKeyOK.history = HotKeys.shared.register(id: HK.history.rawValue, Settings.shared.historyHotKey) { [weak self] in
            self?.monitor.tick()
            self?.panel.hotKeyPressed()
        }
        if let spec = Settings.shared.queueHotKey {
            hotKeyOK.queue = HotKeys.shared.register(id: HK.queue.rawValue, spec) { [weak self] in
                self?.queue.toggle()
            }
        } else {
            HotKeys.shared.unregister(id: HK.queue.rawValue)
            hotKeyOK.queue = true
        }
        if Settings.shared.recordOnlyWithShortcut {
            hotKeyOK.save = HotKeys.shared.register(id: HK.save.rawValue, Settings.shared.saveHotKey) { [weak self] in
                self?.copyAndSave()
            }
        } else {
            HotKeys.shared.unregister(id: HK.save.rawValue)
            hotKeyOK.save = true
        }
        if !hotKeyOK.history || !hotKeyOK.queue || !hotKeyOK.save {
            HUD.show("Couldn’t set the shortcut", detail: "Pick another one in Pastefin Settings", duration: 3)
        }
    }

    // MARK: - Status item

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let symbol: String
        let blocked = monitor.consentGranted && ClipboardAccess.current == .denied
        if blocked { symbol = "exclamationmark.triangle" }
        else if monitor.isPaused { symbol = "pause.circle" }
        else if queue.isActive { symbol = "list.number" }
        else if updater.available != nil { symbol = "arrow.down.circle" }
        else { symbol = "list.clipboard" }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Pastefin")
        button.imagePosition = .imageLeading
        button.title = queue.isActive ? " " + queue.statusText : ""
        button.toolTip = blocked ? "Pastefin: macOS blocks clipboard access" : monitor.isPaused ? "Pastefin: recording paused" : "Pastefin: recording clipboard history"
        button.setAccessibilityLabel(button.toolTip)
    }

    /// The menu-bar menu stays short: history lives in its own window, everything else in Settings.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        updateStatusIcon()
        let hk = Settings.shared.historyHotKey

        let open = item("Open History", #selector(openPanel))
        let key = KeyNames.name(for: hk.keyCode)
        if key.count == 1 {   // show the global shortcut on the right, like a normal menu
            open.keyEquivalent = key.lowercased()
            open.keyEquivalentModifierMask = hk.modifierFlags
        }
        menu.addItem(open)
        if Settings.shared.recordOnlyWithShortcut && monitor.consentGranted && !monitor.isPaused {
            menu.addItem(item("Save Clipboard to History", #selector(saveClipboard)))
        }
        menu.addItem(item(panel.shelf.visible ? "Close Items on Screen" : "Keep Last Four on Screen", #selector(toggleShelf)))
        if queue.isActive {
            if queue.remaining > 0 {
                menu.addItem(item("Skip Next", #selector(skipNext)))
            }
            if queue.cursor > 0 {
                menu.addItem(item("Use Previous Again", #selector(rewindQueue)))
            }
            menu.addItem(item("Stop Pasting in Order (\(queue.remaining) left)", #selector(toggleQueue)))
        }
        if !Paster.isTrusted && Settings.shared.autoPaste {
            menu.addItem(item("Enable Auto-Paste…", #selector(enableAccess)))
        }
        if monitor.consentGranted && ClipboardAccess.current != .allowed {
            menu.addItem(item("Allow Clipboard Access…", #selector(openClipboardAccess)))
        }
        menu.addItem(.separator())
        if !monitor.consentGranted {
            menu.addItem(item("Start Clipboard History…", #selector(onboard)))
        } else if monitor.isPaused {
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
            pause.image = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: nil)
            pause.submenu = sub
            menu.addItem(pause)
        }

        menu.addItem(.separator())
        let s = item("Settings…", #selector(openSettings))
        s.keyEquivalent = ","
        menu.addItem(s)
        menu.addItem(.separator())
        updater.addItems(to: menu)
        let quit = item("Quit Pastefin", #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(.separator())
        menu.addItem(quit)
    }

    /// The save shortcut: copy the selection in the front app and keep it in history.
    /// Without Accessibility it saves what you already copied.
    func copyAndSave() {
        guard monitor.consentGranted, !monitor.isPaused else {
            HUD.show("Recording is paused", detail: "Resume it from the Pastefin menu")
            return
        }
        guard Paster.isTrusted, let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != getpid() else {
            saveClipboard()
            return
        }
        pendingSave = true
        monitor.armForNextCopy()
        Paster.pressCommandC(to: front.processIdentifier)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self, self.pendingSave else { return }
            self.pendingSave = false
            HUD.show("Nothing to save", detail: "Select something first")
        }
    }

    @objc private func saveClipboard() {
        if let item = monitor.saveCurrent() {
            HUD.show("Saved", detail: item.safeTitle, duration: 1.2)
        } else {
            HUD.show("Nothing to save", detail: "The clipboard is empty, private or already from Pastefin")
        }
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: "")
        mi.target = self
        let icons: [Selector: String] = [
            #selector(openPanel): "clipboard", #selector(toggleShelf): "rectangle.on.rectangle",
            #selector(enableAccess): "accessibility", #selector(openClipboardAccess): "hand.raised", #selector(openSettings): "gearshape",
            #selector(resumeRecording): "play.circle", #selector(skipNext): "forward.end",
            #selector(rewindQueue): "backward.end", #selector(toggleQueue): "stop.circle",
            #selector(quit): "power", #selector(saveClipboard): "square.and.arrow.down"
        ]
        if let symbol = icons[action] { mi.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return mi
    }

    // MARK: - Menu actions

    @objc private func skipNext() { queue.skip() }
    @objc private func rewindQueue() { queue.rewind() }
    @objc private func toggleShelf() {
        if panel.shelf.visible { panel.shelf.dismiss() }
        else {
            monitor.tick()
            panel.floatRecent()
        }
    }

    @objc private func openPanel() { DispatchQueue.main.async { self.panel.show() } }
    @objc private func toggleQueue() { queue.toggle() }
    @objc private func enableAccess() { Paster.requestAccessibility() }
    @objc private func openClipboardAccess() { ClipboardAccess.openSettings() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func pauseRecording(_ sender: NSMenuItem) {
        monitor.pause(for: sender.tag == 0 ? nil : TimeInterval(sender.tag))
        HUD.show("Recording paused", detail: sender.tag == 0 ? "Resume from the Pastefin menu" : sender.title.lowercased())
        updateStatusIcon()
    }

    @objc func resumeRecording() {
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
        let pinned = store.items.filter(\.pinned).count
        let a = NSAlert.destructive("Clear unpinned history?",
            "\(store.items.count - pinned) items will be deleted. Pinned items (\(pinned)) are kept. This can’t be undone.", button: "Clear History")
        if a.runModal() == .alertFirstButtonReturn { store.clear(keepPinned: true) }
    }

    // MARK: - Onboarding

    @objc func onboard() {
        guard !monitor.consentGranted else { return }
        NSApp.activate()
        let (alert, atLogin) = welcome()
        let agreed = alert.runModal() == .alertFirstButtonReturn
        monitor.setConsent(agreed)
        monitor.start()
        updateStatusIcon()
        guard agreed, !monitor.isPaused else { return }
        HUD.show("Recording clipboard history", detail: "Open with \(Settings.shared.historyHotKey.display)", duration: 3)
        guard atLogin.state == .on, SMAppService.mainApp.status != .enabled else { return }
        do { try SMAppService.mainApp.register() } catch {
            HUD.show("Couldn’t turn on Open at Login", detail: "Move Pastefin to Applications, then try again in Settings", duration: 4)
        }
    }

    private func welcome() -> (NSAlert, NSButton) {
        let a = NSAlert()
        a.messageText = "Save clipboard history on this Mac?"
        let days = Settings.shared.forgetAfterDays
        let expiry = days == 0 ? "" : "Items you don’t use for \(days == 1 ? "a day" : "\(days) days") are removed. Pin what you want to keep.\n\n"
        a.informativeText = "Pastefin saves what you copy in other apps: text, images and file references. That can include passwords. History is encrypted, and text in images is recognized on this Mac only.\n\n\(expiry)Open history with \(Settings.shared.historyHotKey.display). Pause it from the menu bar, exclude apps in Settings → Privacy."
        a.addButton(withTitle: "Start Clipboard History")
        a.addButton(withTitle: "Not Now").keyEquivalent = "\u{1b}"
        // Without this, history silently stops growing after a restart.
        let atLogin = NSButton(checkboxWithTitle: "Open Pastefin at login", target: nil, action: nil)
        atLogin.state = .on
        atLogin.sizeToFit()
        a.accessoryView = atLogin
        return (a, atLogin)
    }

    @objc private func settingsFromWindow() { openSettings() }
    @objc private func quitFromWindow() { NSApp.terminate(nil) }

    /// ⌘Q belongs to Settings. In history it would quit Pastefin when you mean the app behind it.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(quitFromWindow) || item.action == #selector(settingsFromWindow) else { return true }
        return settings?.window?.isKeyWindow == true
    }

    /// Menu-bar apps have no visible menu, but text fields still need ⌘A/⌘C/⌘V/⌘X/⌘Z.
    private func installEditMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let own = NSMenu(title: "Pastefin")
        own.addItem(withTitle: "Settings…", action: #selector(settingsFromWindow), keyEquivalent: ",").target = self
        own.addItem(withTitle: "Quit Pastefin", action: #selector(quitFromWindow), keyEquivalent: "q").target = self
        appItem.submenu = own
        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = window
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
