import AppKit
import Carbon
import ServiceManagement
import UniformTypeIdentifiers

/// Button that records a key combination when clicked.
final class HotKeyRecorder: NSButton {
    var spec: HotKeySpec? { didSet { updateTitle() } }
    var onChange: ((HotKeySpec?) -> Void)?
    var onRecording: ((Bool) -> Void)?
    /// An optional shortcut can be cleared with ⌫ while recording.
    private let optional: Bool
    private var monitor: Any?

    init(spec: HotKeySpec?, optional: Bool = false) {
        self.spec = spec
        self.optional = optional
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(startRecording)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        updateTitle()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func updateTitle() { title = spec?.display ?? "None" }

    @objc private func startRecording() {
        guard monitor == nil else { return }
        title = "Press a shortcut…"
        onRecording?(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if e.keyCode == UInt16(kVK_Escape) { self.finish(nil); return nil }
            let mods = HotKeySpec.carbonModifiers(from: flags)
            if self.optional, mods == 0, [kVK_Delete, kVK_ForwardDelete].contains(Int(e.keyCode)) {
                self.finish(nil, clear: true)
                return nil
            }
            // Require ⌘, ⌃ or ⌥ so a plain letter never becomes a global hotkey.
            guard mods & UInt32(cmdKey | controlKey | optionKey) != 0 else { NSSound.beep(); return nil }
            self.finish(HotKeySpec(keyCode: UInt32(e.keyCode), modifiers: mods))
            return nil
        }
    }

    func cancelRecording() {
        if monitor != nil { finish(nil) }
    }

    private func finish(_ new: HotKeySpec?, clear: Bool = false) {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        if new != nil || clear { spec = new; onChange?(new) } else { updateTitle() }
        onRecording?(false)
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let app: AppDelegate
    private var historyRecorder: HotKeyRecorder!
    private var queueRecorder: HotKeyRecorder!
    private let clearQueueKey = NSButton()
    private let recordMode = NSPopUpButton()
    private var saveRecorder: HotKeyRecorder!
    private var saveRow: NSView!
    private let hotKeyStatus = NSTextField(labelWithString: "")
    private let saveStatus = NSTextField(labelWithString: "")
    private let autoPaste = NSSwitch()
    private let plain = NSSwitch()
    private let restore = NSSwitch()
    private var accessRow: NSStackView!
    private let login = NSSwitch()
    private let skipSecrets = NSSwitch()
    private let diskLimit = NSPopUpButton()
    private let limit = NSPopUpButton()
    private let forget = NSPopUpButton()
    private let doubleCopy = NSSwitch()
    private let appsTable = NSTableView()
    private let plusMinus = NSSegmentedControl()
    /// Ignored apps that are installed on this Mac. Others stay in the list silently, in case they're installed later.
    private var shownApps: [(id: String, url: URL)] = []
    private var sections: [NSView] = []
    #if !STORE && !PUBLIC_RELEASE
    private let names = ["General", "History", "Privacy", "Updates"]
    #else
    private let names = ["General", "History", "Privacy"]
    #endif
    private let symbols = ["gearshape", "clock.arrow.circlepath", "hand.raised", "arrow.triangle.2.circlepath"]
    private let account = NSPopUpButton()
    private let result = NSTextField(wrappingLabelWithString: "")
    private let testAccess = NSButton()
    private var request = UUID()
    private let status = NSTextField(labelWithString: "")
    private var identifiers: [NSToolbarItem.Identifier] { names.map { .init($0) } }
    private var axTimer: Timer?

    init(app: AppDelegate) {
        self.app = app
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Pastefin Settings"
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    func present() {
        refresh()
        if window?.toolbar?.selectedItemIdentifier == identifiers.last { loadAccounts() }
        window?.center()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        // Accessibility can be granted while this window is open: reflect it live, no restart needed.
        axTimer?.invalidate()
        axTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refreshAccess() }
    }

    private func stopRecording() {
        historyRecorder.cancelRecording()
        queueRecorder.cancelRecording()
        saveRecorder.cancelRecording()
    }

    func windowDidResignKey(_ notification: Notification) { stopRecording() }
    func windowWillClose(_ notification: Notification) {
        stopRecording()
        axTimer?.invalidate()
    }

    #if DEBUG
    /// For snapshots: fill in and lay out without showing the window or activating the app.
    func renderOffscreen() {
        refresh()
        window?.contentView?.layoutSubtreeIfNeeded()
    }
    #endif

    private func refresh() {
        autoPaste.state = Settings.shared.autoPaste ? .on : .off
        plain.state = Settings.shared.plainByDefault ? .on : .off
        restore.state = Settings.shared.restoreClipboard ? .on : .off
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        skipSecrets.state = Settings.shared.skipSecrets ? .on : .off
        diskLimit.selectItem(withTag: Settings.shared.diskLimitMB)
        limit.selectItem(withTag: Settings.shared.historyLimit)
        if limit.selectedItem == nil { limit.selectItem(withTag: 300) }
        forget.selectItem(withTag: Settings.shared.forgetAfterDays)
        if forget.selectedItem == nil { forget.selectItem(withTag: 7) }
        doubleCopy.state = Settings.shared.doubleCopyPins ? .on : .off
        historyRecorder.spec = Settings.shared.historyHotKey
        queueRecorder.spec = Settings.shared.queueHotKey
        clearQueueKey.isHidden = Settings.shared.queueHotKey == nil
        recordMode.selectItem(withTag: Settings.shared.recordOnlyWithShortcut ? 1 : 0)
        saveRecorder.spec = Settings.shared.saveHotKey
        saveRow.isHidden = !Settings.shared.recordOnlyWithShortcut
        hotKeyStatus.stringValue = app.hotKeyOK.history && app.hotKeyOK.queue ? "" : "That shortcut is taken — pick another"
        saveStatus.stringValue = app.hotKeyOK.save ? "" : "That shortcut is taken — pick another"
        saveStatus.isHidden = saveStatus.stringValue.isEmpty
        hotKeyStatus.isHidden = hotKeyStatus.stringValue.isEmpty
        if !sections.isEmpty && window?.toolbar?.selectedItemIdentifier == identifiers.first { displaySection(0) }
        reloadApps()
        refreshAccess()
    }

    private func refreshAccess() {
        let trusted = Paster.isTrusted
        status.stringValue = trusted && Settings.shared.autoPaste ? "Click a clip to paste it into the active app." : "Click a clip to copy it, then press ⌘V in your app."
        restore.isEnabled = trusted && Settings.shared.autoPaste
        let hide = trusted || !Settings.shared.autoPaste
        guard accessRow.isHidden != hide else { return }
        accessRow.isHidden = hide
        if let current = window?.toolbar?.selectedItemIdentifier, let index = identifiers.firstIndex(of: current) { displaySection(index) }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }
    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let index = identifiers.firstIndex(of: id) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = names[index]
        item.image = NSImage(systemSymbolName: symbols[index], accessibilityDescription: item.label)
        item.target = self
        item.action = #selector(changeSection(_:))
        return item
    }

    @objc private func changeSection(_ item: NSToolbarItem) {
        stopRecording()
        if let index = identifiers.firstIndex(of: item.itemIdentifier) {
            displaySection(index)
            if index == names.count - 1 && window?.isVisible == true { loadAccounts() }
        }
    }

    private func displaySection(_ index: Int) {
        guard let w = window else { return }
        w.toolbar?.selectedItemIdentifier = identifiers[index]
        w.title = names[index]
        if w.contentView !== sections[index] { w.makeFirstResponder(nil) }
        let page = sections[index]
        let size = NSSize(width: 540, height: page.fittingSize.height)
        let top = w.frame.maxY
        if w.contentView !== page { w.contentView = page }
        w.setContentSize(size)
        w.setFrameTopLeftPoint(NSPoint(x: w.frame.minX, y: top))
        page.layoutSubtreeIfNeeded()
    }

    #if DEBUG
    func samples(_ prefix: String) {
        guard let toolbar = window?.toolbar else { preconditionFailure("Missing preferences toolbar") }
        for index in names.indices {
            let item = toolbar.items.first { $0.itemIdentifier == identifiers[index] }!
            changeSection(item)
            precondition(window?.contentView === sections[index] && toolbar.selectedItemIdentifier == identifiers[index])
            window?.contentView?.writeSample(prefix + "-" + names[index] + ".png")
            window?.contentView?.superview?.writeSample(prefix + "-window-" + names[index] + ".png")
        }
        displaySection(0)
        // Exercise recording cancellation without changing global shortcuts or preferences.
        let restoreHistory = historyRecorder.onRecording
        let restoreQueue = queueRecorder.onRecording
        var active = false
        historyRecorder.onRecording = { active = $0 }
        queueRecorder.onRecording = { active = $0 }
        historyRecorder.performClick(nil)
        precondition(active)
        changeSection(toolbar.items[1])
        precondition(!active)
        changeSection(toolbar.items[0])
        queueRecorder.performClick(nil)
        precondition(active)
        windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        precondition(!active)
        historyRecorder.onRecording = restoreHistory
        queueRecorder.onRecording = restoreQueue
    }
    #endif

    #if !STORE && !PUBLIC_RELEASE
    private func populateAccounts(_ logins: [String]) {
        account.removeAllItems()
        account.addItem(withTitle: "Active GitHub CLI Account")
        for login in logins { account.addItem(withTitle: "@" + login) }
        if let saved = Settings.shared.updateLogin {
            if !logins.contains(saved) { account.addItem(withTitle: "@" + saved) }
            account.selectItem(withTitle: "@" + saved)
        }
    }

    private func loadAccounts() {
        let id = UUID()
        request = id
        result.stringValue = "Looking for signed-in accounts…"
        testAccess.isEnabled = false
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let accounts = Result { try Release.accounts() }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request == id else { return }
                self.testAccess.isEnabled = true
                switch accounts {
                case .success(let names):
                    self.populateAccounts(names)
                    self.result.stringValue = names.isEmpty ? "Sign in with gh auth login, then reload." : "Choose an account with access to akhromets/pastefin."
                case .failure(let error): self.result.stringValue = error.localizedDescription
                }
            }
        }
    }

    @objc private func refreshAccounts() { loadAccounts() }

    @objc private func chooseAccount() {
        Settings.shared.updateLogin = account.indexOfSelectedItem > 0 ? String(account.titleOfSelectedItem!.dropFirst()) : nil
        verifyAccess()
    }

    @objc private func verifyAccess() {
        let login = Settings.shared.updateLogin
        let id = UUID()
        request = id
        testAccess.isEnabled = false
        result.stringValue = "Checking access to private releases…"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let access = Result { try Release.checkAccess(login: login) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request == id else { return }
                self.testAccess.isEnabled = true
                switch access {
                case .success: self.result.stringValue = "Private releases are accessible."
                case .failure(let error): self.result.stringValue = error.localizedDescription
                }
            }
        }
    }

    #else
    private func loadAccounts() {}
    #endif
    // MARK: - Actions

    @objc private func clearQueueShortcut() {
        queueRecorder.cancelRecording()
        saveRecorder.cancelRecording()
        Settings.shared.queueHotKey = nil
        app.registerHotKeys()
        refresh()
    }
    @objc private func changeRecordMode() {
        Settings.shared.recordOnlyWithShortcut = recordMode.selectedTag() == 1
        app.registerHotKeys()
        refresh()
    }
    @objc private func toggleAutoPaste() { Settings.shared.autoPaste = autoPaste.state == .on; refreshAccess() }
    @objc private func togglePlain() { Settings.shared.plainByDefault = plain.state == .on }
    @objc private func toggleRestore() { Settings.shared.restoreClipboard = restore.state == .on }
    @objc private func toggleSecrets() { Settings.shared.skipSecrets = skipSecrets.state == .on }
    @objc private func changeDiskLimit() { Settings.shared.diskLimitMB = diskLimit.selectedTag() }
    @objc private func changeLimit() { Settings.shared.historyLimit = limit.selectedTag() }
    @objc private func changeForget() { Settings.shared.forgetAfterDays = forget.selectedTag(); app.store.forgetOld() }
    @objc private func toggleDoubleCopy() { Settings.shared.doubleCopyPins = doubleCopy.state == .on }
    @objc private func privacyPolicy() {
        guard let url = Bundle.main.url(forResource: "PRIVACY", withExtension: "md"),
              let body = try? String(contentsOf: url, encoding: .utf8) else { return }
        let alert = NSAlert()
        alert.messageText = "Pastefin Privacy Policy"
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 440, height: 310)
        let view = scroll.documentView as! NSTextView
        view.isEditable = false
        view.textContainerInset = NSSize(width: 10, height: 10)
        view.font = .systemFont(ofSize: 13)
        view.string = body
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Done")
        alert.runModal()
    }

    @objc private func openAccess() { Paster.requestAccessibility() }
    @objc private func clearHistory() { app.clearHistory() }

    @objc private func toggleLogin() {
        do {
            if login.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
            let a = NSAlert()
            a.messageText = "Couldn’t change Open at Login"
            a.informativeText = "Move Pastefin.app to Applications and try again.\n\n\(error.localizedDescription)"
            a.runModal()
        }
    }

    @objc private func plusMinusClicked() {
        if plusMinus.selectedSegment == 0 { addApp() } else { removeApp() }
    }

    private func addApp() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        var ids = Settings.shared.ignoredBundleIDs
        for url in p.urls {
            if let bid = Bundle(url: url)?.bundleIdentifier, !ids.contains(bid) { ids.append(bid) }
        }
        Settings.shared.ignoredBundleIDs = ids
        reloadApps()
    }

    private func removeApp() {
        let rows = appsTable.selectedRowIndexes
        guard !rows.isEmpty else { return }
        let gone = Set(rows.map { shownApps[$0].id })
        Settings.shared.ignoredBundleIDs.removeAll { gone.contains($0) }
        reloadApps()
    }

    private func reloadApps() {
        shownApps = Settings.shared.ignoredBundleIDs.compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { (id, $0) }
        }
        appsTable.reloadData()
        updatePlusMinus()
    }

    private func updatePlusMinus() { plusMinus.setEnabled(!appsTable.selectedRowIndexes.isEmpty, forSegment: 1) }

    // MARK: - Apps table

    func numberOfRows(in tableView: NSTableView) -> Int { shownApps.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let url = shownApps[row].url
        let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: url.path))
        icon.imageScaling = .scaleProportionallyUpOrDown
        let name = NSTextField(labelWithString: FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: ""))
        name.lineBreakMode = .byTruncatingTail
        let s = NSStackView(views: [icon, name])
        s.spacing = 6
        s.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 18).isActive = true
        return s
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updatePlusMinus() }

    // MARK: - Layout

    private func build() {
        historyRecorder = HotKeyRecorder(spec: Settings.shared.historyHotKey)
        queueRecorder = HotKeyRecorder(spec: Settings.shared.queueHotKey, optional: true)
        historyRecorder.onRecording = { [weak self] recording in
            if recording { self?.queueRecorder.cancelRecording(); self?.saveRecorder.cancelRecording(); HotKeys.shared.unregisterAll() }
            else { self?.app.registerHotKeys() }
        }
        queueRecorder.onRecording = { [weak self] recording in
            if recording { self?.historyRecorder.cancelRecording(); self?.saveRecorder.cancelRecording(); HotKeys.shared.unregisterAll() }
            else { self?.app.registerHotKeys() }
        }
        historyRecorder.onChange = { [weak self] s in
            guard let s else { return }
            Settings.shared.historyHotKey = s; self?.app.registerHotKeys(); self?.refresh()
        }
        queueRecorder.onChange = { [weak self] s in Settings.shared.queueHotKey = s; self?.app.registerHotKeys(); self?.refresh() }
        queueRecorder.toolTip = "Optional: start a queue before copying. Click, then press a shortcut; ⌫ clears it. In History, select clips and click Paste in Order."
        clearQueueKey.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Remove shortcut")
        clearQueueKey.isBordered = false
        clearQueueKey.contentTintColor = .tertiaryLabelColor
        clearQueueKey.toolTip = "Remove this shortcut"
        clearQueueKey.target = self
        clearQueueKey.action = #selector(clearQueueShortcut)
        hotKeyStatus.textColor = .systemRed
        hotKeyStatus.font = .systemFont(ofSize: 11)

        autoPaste.target = self; autoPaste.action = #selector(toggleAutoPaste)
        autoPaste.toolTip = "Otherwise the item is only put on the clipboard and you press ⌘V"
        plain.target = self; plain.action = #selector(togglePlain)
        plain.toolTip = "⌥↩ in History pastes the other way"
        restore.target = self; restore.action = #selector(toggleRestore)
        restore.toolTip = "Off keeps ordinary history picks ready for ⌘V. Hidden items always request restoration after auto-paste."
        login.target = self; login.action = #selector(toggleLogin)

        let accessNote = NSTextField(labelWithString: "Waiting for Accessibility permission")
        accessNote.font = .systemFont(ofSize: 12)
        accessNote.textColor = .secondaryLabelColor
        let accessBtn = NSButton(title: "Open Accessibility Settings…", target: self, action: #selector(openAccess))
        accessBtn.controlSize = .small
        accessRow = NSStackView(views: [accessNote, accessBtn])
        accessRow.spacing = 6
        accessRow.addArrangedSubview(NSView())

        for n in [100, 300, 1000, 5000] {
            limit.addItem(withTitle: "\(n.formatted()) items")
            limit.lastItem?.tag = n
        }
        limit.target = self; limit.action = #selector(changeLimit)
        for (title, days) in [("After 1 day", 1), ("After 7 days", 7), ("After 30 days", 30), ("Never", 0)] {
            forget.addItem(withTitle: title)
            forget.lastItem?.tag = days
        }
        forget.target = self; forget.action = #selector(changeForget)
        forget.toolTip = "Unpinned items you haven’t copied or pasted for this long go away. Pinned items stay."
        skipSecrets.target = self; skipSecrets.action = #selector(toggleSecrets)
        skipSecrets.toolTip = "Applies to new text copies. Existing history and screenshots are kept."
        for n in [0, 256, 512, 1024, 2048] {
            diskLimit.addItem(withTitle: n == 0 ? "Unlimited" : "\(n.formatted()) MB")
            diskLimit.lastItem?.tag = n
        }
        diskLimit.target = self; diskLimit.action = #selector(changeDiskLimit)
        diskLimit.toolTip = "On the next copy, remove oldest unpinned data above this limit. Pins are excluded."
        doubleCopy.target = self; doubleCopy.action = #selector(toggleDoubleCopy)
        doubleCopy.toolTip = "Copy the same thing twice in a row to keep it pinned"
        let clearBtn = NSButton(title: "Clear History…", target: self, action: #selector(clearHistory))
        for (title, tag) in [("Every copy", 0), ("Only with shortcut", 1)] {
            recordMode.addItem(withTitle: title)
            recordMode.lastItem?.tag = tag
        }
        recordMode.target = self; recordMode.action = #selector(changeRecordMode)
        recordMode.toolTip = "Only with shortcut: ⌘C stays an ordinary clipboard, and only what you save goes into history"
        saveRecorder = HotKeyRecorder(spec: Settings.shared.saveHotKey)
        saveRecorder.onRecording = { [weak self] recording in
            if recording { self?.historyRecorder.cancelRecording(); self?.queueRecorder.cancelRecording(); HotKeys.shared.unregisterAll() }
            else { self?.app.registerHotKeys() }
        }
        saveRecorder.onChange = { [weak self] s in
            guard let s else { return }
            Settings.shared.saveHotKey = s; self?.app.registerHotKeys(); self?.refresh()
        }
        saveRecorder.toolTip = "Copies the selection and saves it. Some apps use ⇧⌘C themselves; pick another shortcut if it clashes."
        saveStatus.textColor = .systemRed
        saveStatus.font = .systemFont(ofSize: 11)

        let col = NSTableColumn(identifier: .init("app"))
        col.width = 440
        appsTable.addTableColumn(col)
        appsTable.headerView = nil
        appsTable.rowHeight = 30
        appsTable.setAccessibilityLabel("Ignored apps")
        appsTable.allowsMultipleSelection = true
        appsTable.dataSource = self
        appsTable.delegate = self
        appsTable.style = .plain
        let scroll = NSScrollView()
        scroll.documentView = appsTable
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.widthAnchor.constraint(equalToConstant: 460).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 132).isActive = true
        plusMinus.segmentCount = 2
        plusMinus.setImage(NSImage(named: NSImage.addTemplateName), forSegment: 0)
        plusMinus.setImage(NSImage(named: NSImage.removeTemplateName), forSegment: 1)
        plusMinus.segmentStyle = .smallSquare
        plusMinus.trackingMode = .momentary
        plusMinus.target = self; plusMinus.action = #selector(plusMinusClicked)
        plusMinus.setAccessibilityLabel("Add or remove an ignored app")
        plusMinus.setToolTip("Add an app", forSegment: 0)
        plusMinus.setToolTip("Remove selected apps", forSegment: 1)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor

        func text(_ title: String, note: Bool = false) -> NSTextField {
            let t = NSTextField(labelWithString: title)
            t.font = .systemFont(ofSize: note ? 12 : 13)
            t.textColor = note ? .secondaryLabelColor : .labelColor
            return t
        }
        func row(_ title: String, _ control: NSView) -> NSView {
            control.setAccessibilityLabel(title)
            let r = NSStackView(views: [text(title), NSView(), control])
            r.distribution = .fill
            r.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
            return r
        }
        func column(_ views: [NSView], spacing: CGFloat) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .vertical
            stack.alignment = .leading
            for view in views {
                view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
            stack.spacing = spacing
            return stack
        }
        func group(_ title: String, _ views: [NSView]) -> NSView {
            let heading = text(title)
            heading.font = .systemFont(ofSize: 13, weight: .semibold)
            let box = InsetSurface()
            box.fill = NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white.withAlphaComponent(0.065) : .white.withAlphaComponent(0.85)
            }
            box.embed(column(views, spacing: 8), x: 14, y: 12)
            return column([heading, box], spacing: 7)
        }
        func page(_ groups: [NSView]) -> NSView {
            let base = InsetSurface()
            base.radius = 0
            base.fill = .windowBackgroundColor
            let body = column(groups, spacing: 18)
            body.widthAnchor.constraint(equalToConstant: 488).isActive = true
            base.embed(body, x: 26, y: 22)
            return base
        }
    #if !STORE
        let general = page([
            group("Startup & Pinning", [row("Open at login", login), row("Pin an item by copying it twice", doubleCopy)]),
            group("Keyboard Shortcuts", [row("Open history", historyRecorder), row("Start or stop a paste queue", NSStackView(views: [clearQueueKey, queueRecorder])), hotKeyStatus]),
            group("Pasting", [row("Paste automatically", autoPaste), status, accessRow,
                              row("Paste text without formatting", plain), row("Restore the clipboard after pasting", restore),
                              text("Leave this off to paste the same item again with ⌘V.", note: true)])
        ])
    #else
        let general = page([
            group("Startup & Pinning", [row("Open at login", login), row("Pin an item by copying it twice", doubleCopy)]),
            group("Keyboard Shortcuts", [row("Open history", historyRecorder), hotKeyStatus]),
            group("Pasting", [status, row("Paste text without formatting", plain)])
        ])
    #endif
        #if STORE
        let recording = group("Recording", [row("Record", recordMode),
            text("Only with shortcut: keep a copy with Save Clipboard to History.", note: true)])
        saveRow = NSView()
        #else
        saveRow = row("Copy and save", saveRecorder)
        let recordNote = NSTextField(wrappingLabelWithString: "With Only with shortcut, ⌘C stays an ordinary clipboard. Copy and save with the shortcut, or choose Save Clipboard to History in the menu. Copying the same thing twice still pins it.")
        recordNote.font = .systemFont(ofSize: 12)
        recordNote.textColor = .secondaryLabelColor
        recordNote.preferredMaxLayoutWidth = 430
        let recording = group("Recording", [row("Record", recordMode), saveRow, saveStatus, recordNote])
        #endif
        let history = page([
            recording,
            group("Storage", [row("History size", limit), row("Remove unused items", forget), row("Disk space", diskLimit),
                              text("Pinned items are exempt from these limits.", note: true)]),
            group("Clear History", [row("Remove all unpinned items", clearBtn),
                                    text("Pinned items stay available. You can’t undo this action.", note: true)])
        ])
        let policy = NSButton(title: "Privacy Policy…", target: self, action: #selector(privacyPolicy))
        policy.isHidden = Bundle.main.url(forResource: "PRIVACY", withExtension: "md") == nil
        let privacy = page([
            group("Sensitive Content", [row("Skip likely passwords and tokens", skipSecrets),
                                        text("When off, detected secrets are saved and masked in history.", note: true),
                                        text("Items marked as concealed by other apps are always skipped.", note: true)]),
            group("Ignored Apps", [text("Pastefin skips new copies from these apps.", note: true), scroll,
                                   NSStackView(views: [plusMinus, NSView()])]),
            text("History is encrypted on this Mac. The key is stored in Keychain.", note: true), policy
        ])
        sections = [general, history, privacy]
    #if !STORE && !PUBLIC_RELEASE
        populateAccounts([])
        account.target = self
        account.action = #selector(chooseAccount)
        account.widthAnchor.constraint(lessThanOrEqualToConstant: 310).isActive = true
        result.font = .systemFont(ofSize: 12)
        result.textColor = .secondaryLabelColor
        result.heightAnchor.constraint(equalToConstant: 52).isActive = true
        result.stringValue = "Choose an account with access to akhromets/pastefin."
        testAccess.title = "Test Access"
        testAccess.bezelStyle = .rounded
        testAccess.target = self
        testAccess.action = #selector(verifyAccess)
        let reload = NSButton(title: "Reload Accounts", target: self, action: #selector(refreshAccounts))
        let updates = page([
            group("Private GitHub Releases", [row("Update account", account),
                text("This choice only affects Pastefin. Your terminal account stays active.", note: true),
                result, NSStackView(views: [reload, NSView(), testAccess])]),
            text("Missing an account? Run gh auth login in Terminal, then reload.", note: true)
        ])
        sections.append(updates)
    #endif
        let toolbar = NSToolbar(identifier: "PastefinSettings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window?.toolbarStyle = .preference
        window?.toolbar = toolbar
        window?.standardWindowButton(.toolbarButton)?.isHidden = true
        refresh()
        displaySection(0)
    }
}
