import AppKit
import Carbon
import ServiceManagement
import UniformTypeIdentifiers

/// Button that records a key combination when clicked.
final class HotKeyRecorder: NSButton {
    var spec: HotKeySpec { didSet { updateTitle() } }
    var onChange: ((HotKeySpec) -> Void)?
    var onRecording: ((Bool) -> Void)?
    private var monitor: Any?

    init(spec: HotKeySpec) {
        self.spec = spec
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(startRecording)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        updateTitle()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func updateTitle() { title = spec.display }

    @objc private func startRecording() {
        guard monitor == nil else { return }
        title = "Press a shortcut…"
        onRecording?(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if e.keyCode == UInt16(kVK_Escape) { self.finish(nil); return nil }
            let mods = HotKeySpec.carbonModifiers(from: flags)
            // Require ⌘, ⌃ or ⌥ so a plain letter never becomes a global hotkey.
            guard mods & UInt32(cmdKey | controlKey | optionKey) != 0 else { NSSound.beep(); return nil }
            self.finish(HotKeySpec(keyCode: UInt32(e.keyCode), modifiers: mods))
            return nil
        }
    }

    private func finish(_ new: HotKeySpec?) {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        if let new { spec = new; onChange?(new) } else { updateTitle() }
        onRecording?(false)
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let app: AppDelegate
    private var historyRecorder: HotKeyRecorder!
    private var queueRecorder: HotKeyRecorder!
    private let hotKeyStatus = NSTextField(labelWithString: "")
    private let autoPaste = NSButton(checkboxWithTitle: "Paste right away", target: nil, action: nil)
    private let plain = NSButton(checkboxWithTitle: "Paste text without formatting", target: nil, action: nil)
    private let restore = NSButton(checkboxWithTitle: "Restore my clipboard after pasting", target: nil, action: nil)
    private var accessRow: NSStackView!
    private let login = NSButton(checkboxWithTitle: "Open at login", target: nil, action: nil)
    private let skipSecrets = NSButton(checkboxWithTitle: "Skip likely passwords and tokens", target: nil, action: nil)
    private let diskLimit = NSPopUpButton()
    private let limit = NSPopUpButton()
    private let forget = NSPopUpButton()
    private let doubleCopy = NSButton(checkboxWithTitle: "Press ⌘C twice to pin", target: nil, action: nil)
    private let appsTable = NSTableView()
    private let plusMinus = NSSegmentedControl()
    /// Ignored apps that are installed on this Mac. Others stay in the list silently, in case they're installed later.
    private var shownApps: [(id: String, url: URL)] = []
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
        window?.center()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        // Accessibility can be granted while this window is open: reflect it live, no restart needed.
        axTimer?.invalidate()
        axTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refreshAccess() }
    }

    func windowWillClose(_ notification: Notification) { axTimer?.invalidate() }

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
        hotKeyStatus.stringValue = app.hotKeyOK.history && app.hotKeyOK.queue ? "" : "That shortcut is taken — pick another"
        hotKeyStatus.isHidden = hotKeyStatus.stringValue.isEmpty
        reloadApps()
        refreshAccess()
    }

    private func refreshAccess() {
        let hide = Paster.isTrusted || !Settings.shared.autoPaste
        guard accessRow.isHidden != hide else { return }
        accessRow.isHidden = hide
        fitWindow()
    }

    private func fitWindow() {
        guard let w = window, let c = w.contentView else { return }
        c.layoutSubtreeIfNeeded()
        var f = w.frame
        let size = w.frameRect(forContentRect: NSRect(origin: .zero, size: c.fittingSize)).size
        f.origin.y += f.height - size.height   // keep the top edge in place
        f.size = size
        w.setFrame(f, display: true, animate: w.isVisible)
    }

    // MARK: - Actions

    @objc private func toggleAutoPaste() { Settings.shared.autoPaste = autoPaste.state == .on; refreshAccess() }
    @objc private func togglePlain() { Settings.shared.plainByDefault = plain.state == .on }
    @objc private func toggleRestore() { Settings.shared.restoreClipboard = restore.state == .on }
    @objc private func toggleSecrets() { Settings.shared.skipSecrets = skipSecrets.state == .on }
    @objc private func changeDiskLimit() { Settings.shared.diskLimitMB = diskLimit.selectedTag() }
    @objc private func changeLimit() { Settings.shared.historyLimit = limit.selectedTag() }
    @objc private func changeForget() { Settings.shared.forgetAfterDays = forget.selectedTag(); app.store.forgetOld() }
    @objc private func toggleDoubleCopy() { Settings.shared.doubleCopyPins = doubleCopy.state == .on }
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
        queueRecorder = HotKeyRecorder(spec: Settings.shared.queueHotKey)
        historyRecorder.onRecording = { [weak self] r in r ? HotKeys.shared.unregisterAll() : self?.app.registerHotKeys() }
        queueRecorder.onRecording = historyRecorder.onRecording
        historyRecorder.onChange = { [weak self] s in Settings.shared.historyHotKey = s; self?.app.registerHotKeys(); self?.refresh() }
        queueRecorder.onChange = { [weak self] s in Settings.shared.queueHotKey = s; self?.app.registerHotKeys(); self?.refresh() }
        queueRecorder.toolTip = "Optional: start a queue up front. You can always paste a series later with ⇧↩ in History."
        hotKeyStatus.textColor = .systemRed
        hotKeyStatus.font = .systemFont(ofSize: 11)

        autoPaste.target = self; autoPaste.action = #selector(toggleAutoPaste)
        autoPaste.toolTip = "Otherwise the item is only put on the clipboard and you press ⌘V"
        plain.target = self; plain.action = #selector(togglePlain)
        plain.toolTip = "⌥↩ in History pastes the other way"
        restore.target = self; restore.action = #selector(toggleRestore)
        restore.toolTip = "Off keeps ordinary history picks ready for ⌘V. Hidden items always request restoration after auto-paste."
        login.target = self; login.action = #selector(toggleLogin)

        let accessNote = NSTextField(labelWithString: "Auto-paste needs Accessibility access.")
        accessNote.font = .systemFont(ofSize: 11)
        accessNote.textColor = .secondaryLabelColor
        let accessBtn = NSButton(title: "Allow…", target: self, action: #selector(openAccess))
        accessBtn.controlSize = .small
        accessRow = NSStackView(views: [accessNote, accessBtn])
        accessRow.spacing = 6

        for n in [100, 300, 1000, 5000] {
            limit.addItem(withTitle: "Keep \(n) items")
            limit.lastItem?.tag = n
        }
        limit.target = self; limit.action = #selector(changeLimit)
        for (title, days) in [("Forget after a day", 1), ("Forget after a week", 7), ("Forget after a month", 30), ("Never forget", 0)] {
            forget.addItem(withTitle: title)
            forget.lastItem?.tag = days
        }
        forget.target = self; forget.action = #selector(changeForget)
        forget.toolTip = "Unpinned items you haven’t copied or pasted for this long go away. Pinned items stay."
        skipSecrets.target = self; skipSecrets.action = #selector(toggleSecrets)
        skipSecrets.toolTip = "Applies to new text copies. Existing history and screenshots are kept."
        for n in [0, 256, 512, 1024, 2048] {
            diskLimit.addItem(withTitle: n == 0 ? "No disk limit" : "Up to \(n) MB")
            diskLimit.lastItem?.tag = n
        }
        diskLimit.target = self; diskLimit.action = #selector(changeDiskLimit)
        diskLimit.toolTip = "On the next copy, remove oldest unpinned data above this limit. Pins are excluded."
        doubleCopy.target = self; doubleCopy.action = #selector(toggleDoubleCopy)
        doubleCopy.toolTip = "Copy the same thing twice in a row to keep it pinned"
        let clearBtn = NSButton(title: "Clear History…", target: self, action: #selector(clearHistory))

        let col = NSTableColumn(identifier: .init("app"))
        appsTable.addTableColumn(col)
        appsTable.headerView = nil
        appsTable.rowHeight = 22
        appsTable.allowsMultipleSelection = true
        appsTable.dataSource = self
        appsTable.delegate = self
        appsTable.style = .plain
        let scroll = NSScrollView()
        scroll.documentView = appsTable
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.widthAnchor.constraint(equalToConstant: 300).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 112).isActive = true
        plusMinus.segmentCount = 2
        plusMinus.setImage(NSImage(named: NSImage.addTemplateName), forSegment: 0)
        plusMinus.setImage(NSImage(named: NSImage.removeTemplateName), forSegment: 1)
        plusMinus.segmentStyle = .smallSquare
        plusMinus.trackingMode = .momentary
        plusMinus.target = self; plusMinus.action = #selector(plusMinusClicked)
        let appsNote = NSTextField(labelWithString: "Passwords marked as concealed are never recorded.")
        appsNote.font = .systemFont(ofSize: 11)
        appsNote.textColor = .secondaryLabelColor

        func label(_ s: String) -> NSTextField {
            let l = NSTextField(labelWithString: s); l.alignment = .right; return l
        }
        func small(_ s: String) -> NSTextField {
            let l = NSTextField(labelWithString: s); l.font = .systemFont(ofSize: 11); l.textColor = .secondaryLabelColor; return l
        }
        func row(_ views: [NSView]) -> NSStackView {
            let s = NSStackView(views: views); s.spacing = 8; return s
        }
        func stack(_ views: [NSView], spacing: CGFloat = 6) -> NSStackView {
            let s = NSStackView(views: views); s.orientation = .vertical; s.alignment = .leading; s.spacing = spacing; return s
        }

        let appsStack = stack([scroll, plusMinus, appsNote], spacing: 6)
        appsStack.setCustomSpacing(-1, after: scroll)   // +/− sits right under the list, like in System Settings
        let grid = NSGridView(views: [
            [label("Shortcuts:"), stack([row([historyRecorder, small("history")]),
                                         row([queueRecorder, small("queue")]), hotKeyStatus])],
            [label("Pasting:"), stack([autoPaste, plain, restore, accessRow])],
            [label("History:"), stack([row([limit, forget]), skipSecrets, doubleCopy, row([diskLimit, clearBtn])], spacing: 8)],
            [label("Ignore apps:"), appsStack],
            [NSView(), login],
        ])
        grid.rowSpacing = 18
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        for i in 0..<grid.numberOfRows { grid.row(at: i).yPlacement = .top }
        grid.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -36),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
        ])
        window?.contentView = content
        refresh()
        accessRow.isHidden = Paster.isTrusted || !Settings.shared.autoPaste
        fitWindow()
    }
}
