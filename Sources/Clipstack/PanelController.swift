import AppKit
import Carbon

/// A panel that can take keyboard focus without activating Clipstack,
/// so the app you were typing in stays frontmost and receives the paste.
final class KeyPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown || event.type == .flagsChanged, let h = keyHandler, h(event) { return }
        super.sendEvent(event)
    }
}

final class PanelController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate {
    private let store: HistoryStore
    private let paster: Paster
    private let queue: QueueController
    lazy var shelf = Shelf(store: store, paster: paster, queue: queue)
    private let floatButton = NSButton()
    private let seriesButton = NSButton()
    private let pasteButton = NSButton()

    private var panel: KeyPanel!
    private let search = NSTextField()
    private let table = NSTableView()
    private let previewScroll = NSTextView.scrollableTextView()
    private var previewText: NSTextView { previewScroll.documentView as! NSTextView }
    private let previewImage = NSImageView()
    private let meta = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "")
    private let queueBadge = NSTextField(labelWithString: "")
    // Quiet chrome: two tabs, one filter button, one "…" in the preview. Everything else is in the right-click menu.
    private let filterBtn = NSButton()
    private let moreBtn = NSButton()
    private let renameSave = NSButton(title: "Done", target: nil, action: nil)
    private lazy var editor = EditorController(store: store)
    /// The secret currently shown in clear text (until the selection changes or the panel closes).
    private var revealedID: UUID?
    static let rowDragType = NSPasteboard.PasteboardType("dev.local.clipstack.row")

    /// One list: pinned items first (always visible), a hairline, then recent copies.
    private var rows: [ClipItem] = []
    private let undoBtn = NSButton()
    private var undoTimer: Timer?
    private var pinCount = 0
    /// Many pins would push recent copies out of view: past this many, the rest fold into "+N".
    static let collapsedPins = 5
    private var pinsExpanded = false
    private var hiddenPins: [ClipItem] = []
    /// Index of the first recent (unpinned) row.
    private var recentStart: Int { pinCount }
    private var scope: HistoryStore.Scope = .all
    private var appFilter: String?
    /// While set, the search box edits this item's name instead of searching.
    private var renaming: ClipItem?
    private var savedQuery = ""
    /// Optional content-type filter (text / links / images / files) on top of the tab.
    private var kindFilter: HistoryStore.Scope?
    /// ⌘1…⌘9 labels appear only while ⌘ is held.
    private var showNumbers = false
    private var iconCache: [String: NSImage] = [:]
    private let thumbCache = NSCache<NSUUID, NSImage>()
    private let timeFmt: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "en_US")
        f.unitsStyle = .short
        return f
    }()

    var isVisible: Bool { panel?.isVisible ?? false }
    var isKey: Bool { panel?.isKeyWindow ?? false }

    init(store: HistoryStore, paster: Paster, queue: QueueController) {
        self.store = store
        self.paster = paster
        self.queue = queue
        super.init()
        build()
        NotificationCenter.default.addObserver(self, selector: #selector(historyChanged), name: .historyChanged, object: nil)
    }

    // MARK: - Show / hide

    /// Set when the hotkey was pressed again while the panel is open: releasing its modifiers pastes.
    private var pasteOnRelease = false

    /// ⇧⌘V: opens the panel. Pressed again while ⇧⌘ is held, it moves to the next item,
    /// and letting go of ⇧⌘ pastes it (like ⌘Tab). So ⇧⌘V V = the previous copy.
    func hotKeyPressed() {
        guard isVisible else { show(); return }
        moveSelection(1, extend: false)
        pasteOnRelease = true
        if !Self.hotKeyModifiersHeld(NSEvent.modifierFlags) { releasePaste() }
    }

    private static func hotKeyModifiersHeld(_ flags: NSEvent.ModifierFlags) -> Bool {
        let need = Settings.shared.historyHotKey.modifiers
        let have = HotKeySpec.carbonModifiers(from: flags)
        return have & need == need
    }

    private func releasePaste() {
        pasteOnRelease = false
        pasteSelected(invertPlain: false)
    }

    func show() { show(takeFocus: true) }

    /// takeFocus: false is only for debug snapshots: the panel is laid out but never put on screen,
    /// so it can't catch anything you type.
    func show(takeFocus: Bool) {
        pasteOnRelease = false
        renaming = nil
        scope = .all
        pinsExpanded = false
        appFilter = nil
        kindFilter = nil
        showNumbers = false
        updateFilterButton()
        search.stringValue = ""
        reload(keepSelection: false)
        refreshChrome()
        panel.setContentSize(NSSize(width: 760, height: 514))
        let screen = Self.screenOfFrontWindow()
            ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let f = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.minY + f.height * 0.62 - size.height / 2))
        }
        if takeFocus {
            paster.target = PasteTarget.current
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(search)
        } else {
            panel.contentView?.layoutSubtreeIfNeeded()
        }
    }

    /// The screen of the window you're typing in: that's where the paste goes, even if the mouse is on another monitor.
    /// Window bounds from the window list need no permission (only titles would).
    static func screenOfFrontWindow() -> NSScreen? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primary = NSScreen.screens.first else { return nil }
        // Front to back: the app's first normal window is the one in front.
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 50, r.height > 50 else { continue }
            // Window-list coordinates start at the top-left of the main screen; AppKit's at the bottom-left.
            let center = NSPoint(x: r.midX, y: primary.frame.maxY - r.midY)
            return NSScreen.screens.first { NSMouseInRect(center, $0.frame, false) }
        }
        return nil
    }

    func close() {
        store.purgeUndo()
        undoTimer?.invalidate()
        undoBtn.isHidden = true
        pasteOnRelease = false
        renaming = nil
        revealedID = nil
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    #if DEBUG
    /// Debug builds only: render the panel to PNGs for layout checks (no screen-recording permission needed).
    func debugSnapshots(prefix: String) {
        func shot(_ name: String) {
            guard let v = panel.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: prefix + name + ".png"))
        }
        shot("-all")
        if let i = rows.firstIndex(where: { $0.isSecret }) { table.selectRowIndexes([i], byExtendingSelection: false); shot("-secret") }
        if let i = rows.firstIndex(where: { $0.kind == .image }) { table.selectRowIndexes([i], byExtendingSelection: false); shot("-image") }
        table.selectRowIndexes([recentStart], byExtendingSelection: false)
        if rows.indices.contains(recentStart + 1),
           let cell = table.view(atColumn: 0, row: recentStart + 1, makeIfNecessary: true) as? ClipCell {
            cell.setHover(true); shot("-hover"); cell.setHover(false)
        }
        if rows.indices.contains(recentStart + 1) {
            table.selectRowIndexes([recentStart + 1], byExtendingSelection: false)
            deleteSelected(); shot("-undo"); undoDelete(); shot("-undone")
        }
        pinsExpanded = true; reload(keepSelection: false); shot("-expanded"); pinsExpanded = false; reload(keepSelection: false)
        table.selectRowIndexes([0], byExtendingSelection: false); shot("-pinned")
    }
    #endif

    // MARK: - Data

    @objc private func historyChanged() {
        guard isVisible else { return }
        reload(keepSelection: true)
        refreshChrome()
    }

    private func reload(keepSelection: Bool) {
        let selectedIDs = Set(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].id : nil })
        let query = renaming == nil ? search.stringValue : savedQuery
        var pins = store.list(scope: .pinned, app: appFilter, query: query)
        var recent = scope == .pinned ? [] : store.list(scope: .all, app: appFilter, query: query).filter { !$0.pinned }
        if let k = kindFilter { pins = pins.filter(k.includes); recent = recent.filter(k.includes) }
        hiddenPins = []
        if !pinsExpanded, query.isEmpty, scope != .pinned, appFilter == nil, kindFilter == nil,
           pins.count > Self.collapsedPins + 1 {   // folding away a single pin saves nothing
            let extra = pins.dropFirst(Self.collapsedPins)
            if extra.contains(where: { selectedIDs.contains($0.id) }) {
                pinsExpanded = true   // e.g. you just pinned it: don't hide what you're looking at
            } else {
                hiddenPins = Array(extra)
                pins = Array(pins.prefix(Self.collapsedPins))
            }
        }
        rows = pins + recent
        pinCount = pins.count
        table.reloadData()
        table.sizeLastColumnToFit()
        var idx = IndexSet()
        if keepSelection {
            for (i, r) in rows.enumerated() where selectedIDs.contains(r.id) { idx.insert(i) }
        }
        // Start on the newest copy (pins are right above it); when searching, on the best match.
        if idx.isEmpty, !rows.isEmpty { idx.insert(query.isEmpty && recentStart < rows.count ? recentStart : 0) }
        table.selectRowIndexes(idx, byExtendingSelection: false)
        if let f = idx.first { table.scrollRowToVisible(f) }
        updatePreview()
        moreBtn.isHidden = rows.isEmpty || renaming != nil
    }

    private var selectedItems: [ClipItem] {
        table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
    }

    // MARK: - Actions

    private func pasteSelected(invertPlain: Bool) {
        let items = selectedItems
        guard !items.isEmpty else { return }
        if queue.isActive { queue.stop() }
        let plain = Settings.shared.plainByDefault != invertPlain
        close()
        if items.count == 1 {
            paster.paste(items[0], plain: plain)
        } else {
            paster.pasteText(items.map { store.fullText($0) }.joined(separator: "\n"), sensitive: items.contains(where: \.isSecret))
        }
    }

    @objc func floatRecent() {
        let picks = Array(store.items.prefix(4))
        close()
        shelf.show(picks)
    }

    @objc private func floatSelection() {
        let picks = selectedItems
        guard !picks.isEmpty else { return }
        guard picks.count <= 9 else { HUD.show("Select up to 9 items"); return }
        close()
        shelf.show(picks)
    }

    @objc private func useSelection() { pasteSelected(invertPlain: false) }

    @objc private func recentMenu() {
        let menu = NSMenu()
        for count in 2...9 {
            guard let clips = store.trail.last(count, in: store.items) else { break }
            let item = menu.addItem(withTitle: "Last \(count) copies", action: nil, keyEquivalent: "")
            item.submenu = reviewMenu(clips)
        }
        if menu.items.isEmpty { HUD.show("Copy at least two items first"); return }
        menu.popUp(positioning: nil, at: .zero, in: seriesButton)
    }

    private func reviewMenu(_ clips: [ClipItem]) -> NSMenu {
        let menu = NSMenu()
        for (index, clip) in clips.enumerated() {
            let title = String(clip.listTitle.prefix(45))
            let mark = clip.isSecret ? "🔒 " : ""
            menu.addItem(withTitle: "\(index + 1)   \(mark)\(title)", action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())
        let go = menu.addItem(withTitle: "Paste in Order", action: #selector(startReviewed(_:)), keyEquivalent: "\r")
        go.target = self
        go.representedObject = clips.map { ($0.id, $0.hash) }
        return menu
    }

    @objc private func startReviewed(_ sender: NSMenuItem) {
        guard let expected = sender.representedObject as? [(UUID, String)],
              let clips = store.trail.last(expected.count, in: store.items),
              zip(clips, expected).allSatisfy({ $0.id == $1.0 && $0.hash == $1.1 }) else {
            HUD.show("Copies changed", detail: "Review the order again")
            return
        }
        close()
        queue.begin(with: clips, pasteFirst: true)
    }

    private func paste(at index: Int) {
        guard rows.indices.contains(index) else { return }
        table.selectRowIndexes([index], byExtendingSelection: false)
        pasteSelected(invertPlain: false)
    }

    private func copySelected() {
        let items = selectedItems
        guard !items.isEmpty else { return }
        if queue.isActive { queue.stop() }
        close()
        if items.count == 1 {
            paster.write(items[0], plain: Settings.shared.plainByDefault)
        } else {
            paster.writeText(items.map { store.fullText($0) }.joined(separator: "\n"))
        }
        HUD.show(items.count == 1 ? "Copied" : "Copied \(items.count) together")
    }

    /// What ⇧↩ will paste one by one: the selected items, or — with one item selected —
    /// that item and everything copied after it. Always in the order you copied them.
    private var seriesForSelection: [ClipItem] {
        var items = selectedItems
        if items.count == 1, let row = table.selectedRowIndexes.first, row >= recentStart {
            items = Array(rows[recentStart...row])
        } else if items.contains(where: \.pinned) {
            return items   // pins: exactly what you selected, in list order
        }
        return items.sorted { $0.date < $1.date }
    }

    /// Pastes the first item of the series now; each next ⌘V pastes the next one.
    private func pasteSeries() {
        let items = seriesForSelection
        guard !items.isEmpty else { return }
        if queue.isActive { queue.stop() }
        close()
        if items.count == 1 {
            paster.paste(items[0], plain: Settings.shared.plainByDefault)
        } else {
            queue.begin(with: items, pasteFirst: true)
        }
    }

    private func togglePinSelected() {
        for i in selectedItems { store.togglePin(i) }
    }

    private func deleteSelected() {
        let items = selectedItems
        guard !items.isEmpty else { return }
        let first = table.selectedRowIndexes.first ?? 0
        store.remove(items)
        guard store.canUndoRemove else { return }
        offerUndo()
        reload(keepSelection: false)
        if !rows.isEmpty {
            let r = min(first, rows.count - 1)
            table.selectRowIndexes([r], byExtendingSelection: false)
            table.scrollRowToVisible(r)
        }
    }

    // MARK: - Undo delete

    /// A small "Undo Delete" button over the list for a few seconds; ⌘Z does the same while it's there.
    private func offerUndo() {
        undoBtn.isHidden = false
        undoTimer?.invalidate()
        let t = Timer(timeInterval: 6, repeats: false) { [weak self] _ in
            self?.undoBtn.isHidden = true
            self?.store.purgeUndo()
        }
        RunLoop.main.add(t, forMode: .common)
        undoTimer = t
    }

    @objc private func undoDelete() {
        undoTimer?.invalidate()
        undoBtn.isHidden = true
        let back = store.undoRemove()
        reload(keepSelection: false)
        let idx = IndexSet(rows.indices.filter { i in back.contains { $0 === rows[i] } })
        if let f = idx.first {
            table.selectRowIndexes(idx, byExtendingSelection: false)
            table.scrollRowToVisible(f)
        }
    }

    private func moveSelection(_ delta: Int, extend: Bool) {
        guard !rows.isEmpty else { return }
        let sel = table.selectedRowIndexes
        let anchor = delta > 0 ? (sel.last ?? -1) : (sel.first ?? rows.count)
        let next = min(max(anchor + delta, 0), rows.count - 1)
        table.selectRowIndexes([next], byExtendingSelection: extend)
        table.scrollRowToVisible(next)
    }

    @objc private func doubleClicked() {
        if table.clickedRow >= 0 { pasteSelected(invertPlain: false) }
    }

    // MARK: - Keyboard

    private func handleKey(_ e: NSEvent) -> Bool {
        let editor = panel.fieldEditor(false, for: search) as? NSTextView
        if e.type == .flagsChanged {
            if pasteOnRelease, !Self.hotKeyModifiersHeld(e.modifierFlags) { releasePaste() }
            let cmdOnly = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command
            if cmdOnly != showNumbers {
                showNumbers = cmdOnly
                let visible = table.rows(in: table.visibleRect)
                table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)),
                                 columnIndexes: [0])
            }
            return false
        }
        if editor?.hasMarkedText() == true { return false }   // don't break input-method composition
        let hk = Settings.shared.historyHotKey
        if UInt32(e.keyCode) == hk.keyCode, HotKeySpec.carbonModifiers(from: e.modifierFlags) == hk.modifiers {
            hotKeyPressed()   // in case the system delivers the hotkey to the panel itself
            return true
        }
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = f.contains(.command), opt = f.contains(.option), shift = f.contains(.shift), ctrl = f.contains(.control)

        if renaming != nil {
            switch Int(e.keyCode) {
            case kVK_Return, kVK_ANSI_KeypadEnter: finishRename(save: true); return true
            case kVK_Escape: finishRename(save: false); return true
            case kVK_UpArrow, kVK_DownArrow, kVK_Tab, kVK_PageUp, kVK_PageDown: return true
            default:
                if cmd, ![kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_Z].contains(Int(e.keyCode)) { return true }
            }
        }

        if cmd, opt, e.keyCode == UInt16(kVK_UpArrow) || e.keyCode == UInt16(kVK_DownArrow) {
            moveSelectedPin(e.keyCode == UInt16(kVK_UpArrow) ? -1 : 1)
            return true
        }

        switch Int(e.keyCode) {
        case kVK_Tab: return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if shift { pasteSeries() } else { pasteSelected(invertPlain: opt) }
            return true
        case kVK_DownArrow: moveSelection(1, extend: shift); return true
        case kVK_UpArrow: moveSelection(-1, extend: shift); return true
        case kVK_PageDown: moveSelection(8, extend: shift); return true
        case kVK_PageUp: moveSelection(-8, extend: shift); return true
        case kVK_Escape:
            if !search.stringValue.isEmpty {
                search.stringValue = ""
                reload(keepSelection: false)
            } else {
                close()
            }
            return true
        default: break
        }

        guard cmd, !ctrl, !opt else { return false }
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        if let n = digits.firstIndex(of: Int(e.keyCode)) {
            if shift {
                guard let clips = store.trail.last(n + 1, in: store.items) else {
                    HUD.show("Not enough recent copies", detail: "Copy \(n + 1) items without gaps")
                    return true
                }
                if let only = clips.first, clips.count == 1 {
                    close()
                    if queue.isActive { queue.stop() }
                    paster.paste(only, plain: Settings.shared.plainByDefault)
                } else {
                    reviewMenu(clips).popUp(positioning: nil, at: .zero, in: seriesButton)
                }
            } else {
                paste(at: n)
            }
            return true
        }
        switch Int(e.keyCode) {
        case kVK_ANSI_D:
            if shift { floatRecent() } else { floatSelection() }
            return true
        case kVK_ANSI_P: togglePinSelected(); return true
        case kVK_ANSI_R: startRename(); return true
        case kVK_ANSI_E: startEdit(); return true
        case kVK_ANSI_I: toggleReveal(); return true
        case kVK_ANSI_T: showActionsMenu(from: nil); return true
        case kVK_Delete: deleteSelected(); return true
        case kVK_ANSI_C:
            if let ed = editor, ed.selectedRange().length > 0 { return false }  // copying text from the search box
            copySelected(); return true
        case kVK_ANSI_Z where !undoBtn.isHidden && !shift:
            undoDelete(); return true
        case kVK_ANSI_A, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_Z:
            // No main menu in a menu-bar app: route standard editing shortcuts to the search box.
            let sel: Selector = [kVK_ANSI_A: #selector(NSText.selectAll(_:)), kVK_ANSI_V: #selector(NSText.paste(_:)),
                                 kVK_ANSI_X: #selector(NSText.cut(_:)), kVK_ANSI_Z: Selector(("undo:"))][Int(e.keyCode)]!
            return NSApp.sendAction(sel, to: nil, from: self)
        case kVK_ANSI_W: close(); return true
        default: return false
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard renaming == nil else { return }
        reload(keepSelection: false)
    }

    // MARK: - Scopes, app filter, naming

    private func updateFilterButton() {
        let active = kindFilter != nil || appFilter != nil || scope == .pinned
        filterBtn.contentTintColor = active ? .controlAccentColor : .tertiaryLabelColor
        var what: [String] = []
        if scope == .pinned { what.append("pinned only") }
        if let k = kindFilter { what.append(k.title.lowercased()) }
        if let a = appFilter { what.append(a) }
        filterBtn.toolTip = active ? "Filter: " + what.joined(separator: ", ") : "Filter by type and app"
    }

    @objc private func pinnedOnlyChosen() {
        scope = scope == .pinned ? .all : .pinned
        updateFilterButton()
        reload(keepSelection: false)
        panel.makeFirstResponder(search)
    }

    /// One small menu instead of a row of controls: content type + source app.
    @objc private func filterClicked() {
        let menu = NSMenu()
        func item(_ title: String, _ on: Bool, _ sel: Selector, _ obj: Any?) {
            let mi = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            mi.target = self
            mi.state = on ? .on : .off
            mi.representedObject = obj
            menu.addItem(mi)
        }
        item("Pinned Only", scope == .pinned, #selector(pinnedOnlyChosen), nil)
        menu.addItem(.separator())
        item("Everything", kindFilter == nil, #selector(kindChosen(_:)), nil)
        for k in [HistoryStore.Scope.text, .links, .images, .files] { item(k.title, kindFilter == k, #selector(kindChosen(_:)), k.rawValue) }
        menu.addItem(.separator())
        item("All Apps", appFilter == nil, #selector(appChosen(_:)), nil)
        for a in store.apps().prefix(12) {
            item(a, appFilter == a, #selector(appChosen(_:)), a)
            if let bid = store.items.first(where: { $0.sourceName == a })?.sourceBundleID, let img = appIcon(bid)?.copy() as? NSImage {
                img.size = NSSize(width: 16, height: 16)
                menu.items.last?.image = img
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: filterBtn.bounds.height + 4), in: filterBtn)
    }

    @objc private func kindChosen(_ sender: NSMenuItem) {
        kindFilter = (sender.representedObject as? Int).flatMap(HistoryStore.Scope.init(rawValue:))
        updateFilterButton()
        reload(keepSelection: false)
        panel.makeFirstResponder(search)
    }

    @objc private func appChosen(_ sender: NSMenuItem) {
        appFilter = sender.representedObject as? String
        updateFilterButton()
        reload(keepSelection: false)
        panel.makeFirstResponder(search)
    }

    private func startRename() {
        guard selectedItems.count == 1, let it = selectedItems.first else { return }
        renaming = it
        savedQuery = search.stringValue
        search.stringValue = it.name ?? ""
        panel.makeFirstResponder(search)
        search.currentEditor()?.selectAll(nil)
        refreshChrome()
    }

    private func finishRename(save: Bool) {
        guard let it = renaming else { return }
        let newName = search.stringValue
        renaming = nil
        search.stringValue = savedQuery
        if save { store.rename(it, to: newName) }
        refreshChrome()
        reload(keepSelection: true)
    }

    private func moveSelectedPin(_ delta: Int) {
        guard selectedItems.count == 1, let it = selectedItems.first, it.pinned else { return }
        store.movePin(it, by: delta)
    }

    // MARK: - Actions behind the right-click menu and the "…" button

    @objc private func pasteAction() { pasteSelected(invertPlain: false) }
    @objc private func pasteAltAction() { pasteSelected(invertPlain: true) }
    @objc private func seriesAction() { pasteSeries() }
    @objc private func copyAction() { copySelected() }
    @objc private func pinAction() { togglePinSelected() }
    @objc private func renameAction() { startRename() }
    @objc private func editAction() { startEdit() }
    @objc private func deleteAction() { deleteSelected() }
    @objc private func revealAction() { toggleReveal() }
    @objc private func pinUpAction() { moveSelectedPin(-1) }
    @objc private func pinDownAction() { moveSelectedPin(1) }
    @objc private func renameSaveAction() { finishRename(save: true) }
    @objc private func moreAction() { showActionsMenu(from: moreBtn) }

    @objc private func markSecretAction(_ sender: NSMenuItem) {
        guard let it = selectedItems.first else { return }
        store.setSecret(it, sender.tag == 1 ? true : false)
    }

    @objc private func transformAction(_ sender: NSMenuItem) {
        guard let t = sender.representedObject as? Transform, let it = selectedItems.first,
              let out = t.apply(store.fullText(it)) else { return }
        close()
        paster.pasteText(out, sensitive: it.isSecret)
    }

    @objc private func pasteOCRAction() {
        guard let o = selectedItems.first?.ocrText, !o.isEmpty else { return }
        close()
        paster.pasteText(o)
    }

    @objc private func copyOCRAction() {
        guard let o = selectedItems.first?.ocrText, !o.isEmpty else { return }
        close()
        paster.writeText(o)
        HUD.show("Text from image copied")
    }

    private func startEdit() {
        guard selectedItems.count == 1, let it = selectedItems.first, it.isTextual else { return }
        close()
        editor.edit(it)
    }

    private func toggleReveal() {
        guard let it = selectedItems.first, it.isSecret else { return }
        revealedID = revealedID == it.id ? nil : it.id
        updatePreview()
    }

    @objc private func previewClicked() {
        if let it = selectedItems.first, selectedItems.count == 1, it.isSecret { toggleReveal() }
    }

    /// The right-click menu, also behind the "…" button and ⌘T.
    private func buildActionsMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let items = selectedItems
        guard let it = items.first else { return }
        let single = items.count == 1
        func add(_ title: String, _ sel: Selector, key: String = "", mods: NSEvent.ModifierFlags = [], symbol: String? = nil) -> NSMenuItem {
            let mi = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            mi.keyEquivalentModifierMask = mods
            mi.target = self
            if let symbol { mi.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            menu.addItem(mi)
            return mi
        }
        _ = add(single ? "Paste" : "Paste Together (\(items.count))", #selector(pasteAction), key: "\r", symbol: "arrow.down.doc")
        if items.allSatisfy(\.isTextual) {
            _ = add(Settings.shared.plainByDefault ? "Paste with Formatting" : "Paste as Plain Text",
                    #selector(pasteAltAction), key: "\r", mods: .option, symbol: "textformat")
        }
        let n = seriesForSelection.count
        if n > 1 { _ = add("Paste in Order (\(n)) — then ⌘V for each next", #selector(seriesAction), key: "\r", mods: .shift, symbol: "list.number") }
        if single, it.isTextual, it.textLength < 200_000 {
            let ts = Transform.applicable(to: store.fullText(it))
            if !ts.isEmpty {
                let sub = NSMenu()
                for t in ts {
                    let mi = NSMenuItem(title: t.title, action: #selector(transformAction(_:)), keyEquivalent: "")
                    mi.target = self
                    mi.representedObject = t
                    sub.addItem(mi)
                }
                let parent = NSMenuItem(title: "Paste As", action: nil, keyEquivalent: "")
                parent.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: nil)
                parent.submenu = sub
                menu.addItem(parent)
            }
        }
        if single, it.kind == .image, let o = it.ocrText, !o.isEmpty {
            _ = add("Paste Text from Image", #selector(pasteOCRAction), symbol: "text.viewfinder")
            _ = add("Copy Text from Image", #selector(copyOCRAction))
        }
        _ = add("Add to Floating Shelf", #selector(floatSelection), key: "d", mods: .command, symbol: "rectangle.on.rectangle")
        _ = add("Copy Without Pasting", #selector(copyAction), key: "c", mods: .command, symbol: "doc.on.doc")
        menu.addItem(.separator())
        _ = add(it.pinned ? "Unpin" : "Pin", #selector(pinAction), key: "p", mods: .command, symbol: it.pinned ? "pin.slash" : "pin")
        if single {
            _ = add(it.name == nil ? "Name…" : "Rename…", #selector(renameAction), key: "r", mods: .command, symbol: "tag")
            if it.isTextual { _ = add("Edit Text…", #selector(editAction), key: "e", mods: .command, symbol: "pencil") }
            if it.pinned, pinsAreComplete {
                _ = add("Move Up", #selector(pinUpAction), key: String(UnicodeScalar(NSUpArrowFunctionKey)!), mods: [.command, .option])
                _ = add("Move Down", #selector(pinDownAction), key: String(UnicodeScalar(NSDownArrowFunctionKey)!), mods: [.command, .option])
            }
            if it.isTextual {
                if it.isSecret {
                    _ = add(revealedID == it.id ? "Hide" : "Show Hidden", #selector(revealAction), key: "i", mods: .command, symbol: "eye")
                    let mi = add("Not a Password — Don’t Hide", #selector(markSecretAction(_:)))
                    mi.tag = 0
                } else {
                    let mi = add("Hide as Password", #selector(markSecretAction(_:)), symbol: "eye.slash")
                    mi.tag = 1
                }
            }
        }
        menu.addItem(.separator())
        _ = add(single ? "Delete" : "Delete (\(items.count))", #selector(deleteAction), key: String(UnicodeScalar(NSBackspaceCharacter)!), mods: .command, symbol: "trash")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Right-click on a row that isn't selected acts on that row.
        let r = table.clickedRow
        if r >= 0, !table.selectedRowIndexes.contains(r) { table.selectRowIndexes([r], byExtendingSelection: false) }
        buildActionsMenu(menu)
    }

    private func showActionsMenu(from button: NSButton?) {
        let menu = NSMenu()
        buildActionsMenu(menu)
        guard !menu.items.isEmpty else { return }
        if let button {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
        } else if let row = table.selectedRowIndexes.first {
            let rect = table.rect(ofRow: row)
            menu.popUp(positioning: nil, at: NSPoint(x: rect.minX + 40, y: rect.maxY), in: table)
        }
    }

    // MARK: - Drag & drop: drag a row into any app; reorder pins by dragging

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard rows.indices.contains(row), renaming == nil else { return nil }
        let pbi = Self.dragItem(rows[row], store: store)
        pbi.setString(String(row), forType: Self.rowDragType)
        return pbi
    }

    static func dragItem(_ it: ClipItem, store: HistoryStore) -> NSPasteboardItem {
        let pbi = NSPasteboardItem()
        switch it.kind {
        case .image:
            if let d = store.imageData(it), let img = NSImage(data: d), let tiff = img.tiffRepresentation {
                pbi.setData(tiff, forType: .tiff)
                if let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { pbi.setData(png, forType: .png) }
            }
        case .file:
            if let first = it.text.split(separator: "\n").first {
                pbi.setString(URL(fileURLWithPath: String(first)).absoluteString, forType: .fileURL)
            }
        default:
            pbi.setString(store.fullText(it), forType: .string)
        }
        return pbi
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard pinsAreComplete, (info.draggingSource as? NSTableView) === table,
              let s = info.draggingPasteboard.pasteboardItems?.first?.string(forType: Self.rowDragType),
              let from = Int(s), from < pinCount, row <= pinCount else { return [] }
        if dropOperation == .on { tableView.setDropRow(row, dropOperation: .above) }
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard pinsAreComplete,
              let s = info.draggingPasteboard.pasteboardItems?.first?.string(forType: Self.rowDragType),
              let from = Int(s), from < pinCount, row <= pinCount else { return false }
        let it = rows[from]
        store.movePin(it, to: from < row ? row - 1 : row)
        if let i = rows.firstIndex(where: { $0 === it }) { table.selectRowIndexes([i], byExtendingSelection: false) }
        return true
    }

    /// Pins can be reordered only when all of them are on screen (no search or filter hiding some).
    private var pinsAreComplete: Bool { pinCount == store.pins.count && pinCount > 1 }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let v = AlwaysActiveRowView()
        v.hairlineBelow = row == pinCount - 1 && pinCount < rows.count   // separates pins from recent copies
        return v
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: ClipCell.id, owner: nil) as? ClipCell) ?? ClipCell()
        let item = rows[row]
        cell.title.stringValue = item.listTitle
        let named = !(item.name ?? "").isEmpty
        cell.title.font = .systemFont(ofSize: 13, weight: named ? .semibold : (item.kind == .link ? .medium : .regular))
        cell.shortcut.stringValue = showNumbers && row < 9 ? "⌘\(row + 1)" : ""
        cell.pin.isHidden = !item.pinned
        let foldsHere = item.pinned && row == pinCount - 1 && !hiddenPins.isEmpty
        cell.moreBtn.isHidden = !foldsHere
        if foldsHere {
            cell.pin.isHidden = true
            cell.moreCount = hiddenPins.count
            cell.moreBtn.toolTip = "Show \(hiddenPins.count) more pinned: "
                + hiddenPins.prefix(6).map(\.listTitle).joined(separator: ", ") + (hiddenPins.count > 6 ? "…" : "")
            cell.onMore = { [weak self] in
                guard let self else { return }
                self.pinsExpanded = true
                self.reload(keepSelection: true)
            }
        }
        // Pinned items are what you use every day: no one-click delete for them (right-click → Delete still works).
        cell.canDelete = !item.pinned
        cell.onDelete = { [weak self, weak item] in
            guard let self, let item else { return }
            self.store.remove(item)
            self.offerUndo()
        }
        if let p = cell.window?.mouseLocationOutsideOfEventStream {
            cell.setHover(cell.bounds.contains(cell.convert(p, from: nil)))
        } else {
            cell.setHover(false)
        }
        cell.icon.image = icon(for: item)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if renaming != nil { finishRename(save: true) }   // clicking elsewhere keeps what you typed, like Finder
        if let r = revealedID, !selectedItems.contains(where: { $0.id == r }) { revealedID = nil }
        updatePreview()
    }

    private func icon(for item: ClipItem) -> NSImage? {
        if item.kind == .image {
            let key = item.id as NSUUID
            if let t = thumbCache.object(forKey: key) { return t }
            if let img = store.image(item) { thumbCache.setObject(img, forKey: key); return img }
        }
        if item.kind == .file, let first = item.text.split(separator: "\n").first {
            return NSWorkspace.shared.icon(forFile: String(first))
        }
        if let bid = item.sourceBundleID, let img = appIcon(bid) { return img }
        let symbol = item.kind == .link ? "link" : "doc.text"
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    private func appIcon(_ bid: String) -> NSImage? {
        if let c = iconCache[bid] { return c }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { return nil }
        let img = NSWorkspace.shared.icon(forFile: url.path)
        iconCache[bid] = img
        return img
    }

    // MARK: - Preview

    private func updatePreview() {
        let items = selectedItems
        floatButton.isEnabled = !items.isEmpty
        pasteButton.isEnabled = !items.isEmpty
        pasteButton.title = paster.canAutoPaste ? "Paste  ↩" : "Copy  ↩"
        emptyLabel.isHidden = !rows.isEmpty
        if rows.isEmpty {
            if store.items.isEmpty {
                emptyLabel.stringValue = "Nothing here yet.\nCopy something and it will show up here."
            } else if scope == .pinned && search.stringValue.isEmpty && appFilter == nil && kindFilter == nil {
                emptyLabel.stringValue = "Nothing pinned yet.\nRight-click an item → Pin, and it stays on top."
            } else {
                emptyLabel.stringValue = "No matches"
            }
        }
        guard let item = items.first else {
            previewScroll.isHidden = true
            previewImage.isHidden = true
            meta.stringValue = ""
            return
        }
        if items.count > 1 {
            previewImage.isHidden = true
            previewScroll.isHidden = false
            setPreviewText(items.map { $0.isSecret ? $0.maskedText : store.fullText($0) }.joined(separator: "\n"), mono: false)
            meta.stringValue = "\(items.count) selected"
            return
        }
        if item.kind == .image {
            previewScroll.isHidden = true
            previewImage.isHidden = false
            previewImage.image = store.image(item)
        } else {
            previewImage.isHidden = true
            previewScroll.isHidden = false
            // Always our own readable style: the source app's colours (e.g. an IDE's dark theme) can be invisible here.
            if item.isSecret && revealedID != item.id {
                setPreviewText(item.maskedText, mono: true)
                previewText.textStorage?.append(NSAttributedString(string: "\n\nClick to show", attributes: [
                    .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.tertiaryLabelColor]))
            } else {
                setPreviewText(item.text, mono: looksLikeCode(item.text))
            }
            previewText.scrollToBeginningOfDocument(nil)
        }
        meta.stringValue = metaLine(item)

    }

    private func setPreviewText(_ s: String, mono: Bool) {
        let font: NSFont = mono ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 13)
        previewText.textStorage?.setAttributedString(NSAttributedString(string: s, attributes: [
            .font: font, .foregroundColor: NSColor.labelColor,
        ]))
    }

    private func looksLikeCode(_ s: String) -> Bool {
        let sample = s.prefix(2000)
        return sample.contains("{") && sample.contains("\n") || sample.contains("\t") || sample.contains("    ")
            || sample.contains("=>") || sample.contains("();")
    }

    /// Just where it came from and when. Everything else is visible in the preview itself.
    private func metaLine(_ item: ClipItem) -> String {
        var parts: [String] = []
        if let s = item.sourceName { parts.append(s) }
        parts.append(timeFmt.localizedString(for: item.date, relativeTo: Date()))
        if item.lineCount > 1, item.isTextual { parts.append("\(item.lineCount) lines") }
        return parts.joined(separator: " · ")
    }

    private func refreshChrome() {
        renameSave.isHidden = renaming == nil
        if renaming != nil {
            queueBadge.isHidden = true
            search.placeholderString = "Name, e.g. SQL: active orders"
            return
        }
        if queue.isActive {
            queueBadge.isHidden = false
            queueBadge.stringValue = "Queue: \(queue.remaining) left · \(Settings.shared.queueHotKey.display) to cancel"
        } else {
            queueBadge.isHidden = true
        }
        if let pausedUntil = (NSApp.delegate as? AppDelegate)?.monitor.pausedUntil, pausedUntil > Date() {
            search.placeholderString = "Recording paused — search history"
        } else {
            search.placeholderString = "Search"
        }
    }

    // MARK: - Layout

    private func build() {
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 514),
                         styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        // Fixed size: content (a big image, a long line) must never resize or shift the window.
        panel.contentMinSize = NSSize(width: 760, height: 514)
        panel.contentMaxSize = NSSize(width: 760, height: 514)
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(b)?.isHidden = true }
        panel.keyHandler = { [weak self] e in self?.handleKey(e) ?? false }

        let fx = NSVisualEffectView()
        fx.material = .popover
        fx.state = .active
        fx.blendingMode = .behindWindow
        panel.contentView = fx

        // Header
        let glass = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!)
        glass.contentTintColor = .secondaryLabelColor
        glass.symbolConfiguration = .init(pointSize: 16, weight: .regular)
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.font = .systemFont(ofSize: 20)
        search.delegate = self
        search.cell?.isScrollable = true
        search.cell?.wraps = false
        queueBadge.font = .systemFont(ofSize: 11.5, weight: .medium)
        queueBadge.textColor = .controlAccentColor
        queueBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        renameSave.target = self
        renameSave.action = #selector(renameSaveAction)
        renameSave.controlSize = .small
        renameSave.isHidden = true
        renameSave.refusesFirstResponder = true
        filterBtn.image = NSImage(systemSymbolName: "line.3.horizontal.decrease", accessibilityDescription: "Filter")
        filterBtn.isBordered = false
        filterBtn.imagePosition = .imageOnly
        filterBtn.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        filterBtn.target = self
        filterBtn.action = #selector(filterClicked)
        filterBtn.refusesFirstResponder = true
        let header = NSStackView(views: [glass, search, queueBadge, renameSave, filterBtn])
        header.spacing = 10
        header.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)

        // List
        let col = NSTableColumn(identifier: .init("main"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.rowHeight = 32
        table.style = .inset
        table.backgroundColor = .clear
        table.allowsMultipleSelection = true
        table.refusesFirstResponder = true   // typing always goes to the search box
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        let rowMenu = NSMenu()
        rowMenu.delegate = self
        table.menu = rowMenu
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.registerForDraggedTypes([Self.rowDragType])
        table.draggingDestinationFeedbackStyle = .gap
        let listScroll = NSScrollView()
        listScroll.documentView = table
        listScroll.hasVerticalScroller = true
        listScroll.drawsBackground = false
        listScroll.autohidesScrollers = true

        // Preview
        previewText.isEditable = false
        previewText.isSelectable = true
        previewText.drawsBackground = false
        previewText.textContainerInset = NSSize(width: 4, height: 10)
        previewScroll.hasVerticalScroller = true
        previewScroll.drawsBackground = false
        previewScroll.autohidesScrollers = true
        previewImage.imageScaling = .scaleProportionallyDown
        for o in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            previewImage.setContentCompressionResistancePriority(.init(1), for: o)
            previewImage.setContentHuggingPriority(.init(1), for: o)
        }
        previewImage.isHidden = true
        meta.font = .systemFont(ofSize: 11)
        meta.textColor = .secondaryLabelColor
        meta.lineBreakMode = .byTruncatingTail
        meta.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        emptyLabel.font = .systemFont(ofSize: 14)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.maximumNumberOfLines = 3
        emptyLabel.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        // One quiet "…" in the preview corner: the same menu as a right-click on a row.
        moreBtn.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Actions")
        moreBtn.isBordered = false
        moreBtn.imagePosition = .imageOnly
        moreBtn.contentTintColor = .tertiaryLabelColor
        moreBtn.toolTip = "Actions (or right-click an item)"
        moreBtn.target = self
        moreBtn.action = #selector(moreAction)
        moreBtn.refusesFirstResponder = true
        previewScroll.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(previewClicked)))

        let previewBox = NSView()
        for v in [moreBtn, previewScroll, previewImage, meta, emptyLabel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            previewBox.addSubview(v)
        }
        NSLayoutConstraint.activate([
            moreBtn.topAnchor.constraint(equalTo: previewBox.topAnchor, constant: 10),
            moreBtn.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -12),
            previewScroll.topAnchor.constraint(equalTo: previewBox.topAnchor, constant: 8),
            previewScroll.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 8),
            previewScroll.trailingAnchor.constraint(equalTo: moreBtn.leadingAnchor, constant: -4),
            previewScroll.bottomAnchor.constraint(equalTo: meta.topAnchor, constant: -8),
            previewImage.topAnchor.constraint(equalTo: moreBtn.bottomAnchor, constant: 6),
            previewImage.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 14),
            previewImage.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -14),
            previewImage.bottomAnchor.constraint(equalTo: meta.topAnchor, constant: -10),
            meta.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 14),
            meta.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -14),
            meta.bottomAnchor.constraint(equalTo: previewBox.bottomAnchor, constant: -10),
            emptyLabel.centerXAnchor.constraint(equalTo: previewBox.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: previewBox.centerYAnchor),
        ])

        // List on the left (fixed width), preview takes the rest.
        let split = NSView()
        let divider = vline()
        undoBtn.title = "Undo Delete"
        undoBtn.bezelStyle = .inline
        undoBtn.controlSize = .regular
        undoBtn.target = self
        undoBtn.action = #selector(undoDelete)
        undoBtn.toolTip = "⌘Z"
        undoBtn.refusesFirstResponder = true
        undoBtn.isHidden = true
        for v in [listScroll, divider, previewBox, undoBtn] {
            v.translatesAutoresizingMaskIntoConstraints = false
            split.addSubview(v)
        }
        NSLayoutConstraint.activate([
            listScroll.leadingAnchor.constraint(equalTo: split.leadingAnchor),
            listScroll.topAnchor.constraint(equalTo: split.topAnchor, constant: 4),
            listScroll.bottomAnchor.constraint(equalTo: split.bottomAnchor, constant: -4),
            listScroll.widthAnchor.constraint(equalToConstant: 340),
            undoBtn.centerXAnchor.constraint(equalTo: listScroll.centerXAnchor),
            undoBtn.bottomAnchor.constraint(equalTo: listScroll.bottomAnchor, constant: -12),
            divider.leadingAnchor.constraint(equalTo: listScroll.trailingAnchor),
            divider.topAnchor.constraint(equalTo: split.topAnchor),
            divider.bottomAnchor.constraint(equalTo: split.bottomAnchor),
            previewBox.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            previewBox.trailingAnchor.constraint(equalTo: split.trailingAnchor),
            previewBox.topAnchor.constraint(equalTo: split.topAnchor),
            previewBox.bottomAnchor.constraint(equalTo: split.bottomAnchor),
        ])

        // The list/preview area takes all the height; everything else keeps its size.
        split.setContentHuggingPriority(.init(1), for: .vertical)
        split.setContentCompressionResistancePriority(.init(1), for: .vertical)
        let line1 = hline()
        for v in [header, line1] { v.setContentHuggingPriority(.required, for: .vertical) }

        func configure(_ b: NSButton, _ title: String, _ symbol: String, _ action: Selector) {
            b.title = title
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            b.imagePosition = .imageLeading
            b.bezelStyle = .rounded
            b.font = .systemFont(ofSize: 12, weight: .medium)
            b.refusesFirstResponder = true
            b.target = self
            b.action = action
        }
        configure(floatButton, "Add to Shelf  ⌘D", "plus.rectangle.on.rectangle", #selector(floatSelection))
        let recent = NSButton()
        configure(recent, "Float Recent  ⇧⌘D", "macwindow.on.rectangle", #selector(floatRecent))
        recent.toolTip = "Keep the last four items above other windows. Click any item to reuse it."
        configure(seriesButton, "Queue…", "list.number", #selector(recentMenu))
        configure(pasteButton, "Paste  ↩", "return", #selector(useSelection))
        pasteButton.imagePosition = .noImage
        pasteButton.bezelStyle = .rounded
        pasteButton.bezelColor = .controlAccentColor
        let spring = NSView()
        spring.setContentHuggingPriority(.init(1), for: .horizontal)
        let footer = NSStackView(views: [recent, floatButton, spring, seriesButton, pasteButton])
        footer.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 14)
        footer.spacing = 12
        footer.heightAnchor.constraint(equalToConstant: 44).isActive = true
        let root = NSStackView(views: [header, line1, split, hline(), footer])
        root.orientation = .vertical
        root.spacing = 0
        root.alignment = .width
        root.distribution = .fill
        root.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: fx.topAnchor),
            root.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 56),
            split.widthAnchor.constraint(equalTo: root.widthAnchor),
            header.widthAnchor.constraint(equalTo: root.widthAnchor),
        ])
    }

    private func hline() -> NSView {
        let b = NSBox(); b.boxType = .separator; return b
    }
    private func vline() -> NSView {
        let b = NSBox(); b.boxType = .separator
        b.widthAnchor.constraint(equalToConstant: 1).isActive = true
        return b
    }
}

/// Keeps the accent-coloured selection even though the table never becomes first responder.
final class AlwaysActiveRowView: NSTableRowView {
    override var isEmphasized: Bool { get { true } set {} }
    /// A hairline under the last pinned row, separating pins from recent copies.
    var hairlineBelow = false {
        didSet {
            guard hairlineBelow, line.superview == nil else { return }
            line.boxType = .separator
            line.autoresizingMask = [.width, .minYMargin]
            addSubview(line)
            needsLayout = true
        }
    }
    private let line = NSBox()
    override func layout() {
        super.layout()
        line.frame = NSRect(x: 16, y: bounds.maxY - 1, width: bounds.width - 32, height: 1)
    }
}

final class ClipCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("ClipCell")
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")
    let shortcut = NSTextField(labelWithString: "")
    let pin = NSImageView(image: NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")!)
    /// "+3" on the last visible pin when more pins are folded away.
    let moreBtn = NSButton()
    var onMore: (() -> Void)?
    var moreCount = 0 { didSet { styleMore() } }
    /// × that appears while the pointer is over an unpinned row.
    let deleteBtn = NSButton()
    var onDelete: (() -> Void)?
    var canDelete = false { didSet { if !canDelete { setHover(false) } } }
    private var hovering = false

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.init(1), for: .horizontal)   // title stretches, shortcut sits at the right edge
        shortcut.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        shortcut.textColor = .tertiaryLabelColor
        shortcut.setContentCompressionResistancePriority(.required, for: .horizontal)
        pin.symbolConfiguration = .init(pointSize: 10, weight: .regular)
        pin.contentTintColor = .tertiaryLabelColor
        deleteBtn.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Delete")
        deleteBtn.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        deleteBtn.isBordered = false
        deleteBtn.contentTintColor = .tertiaryLabelColor
        deleteBtn.toolTip = "Delete"
        deleteBtn.refusesFirstResponder = true
        deleteBtn.target = self
        deleteBtn.action = #selector(deleteClicked)
        deleteBtn.isHidden = true
        moreBtn.isBordered = false
        moreBtn.refusesFirstResponder = true
        moreBtn.target = self
        moreBtn.action = #selector(moreClicked)
        moreBtn.isHidden = true
        moreBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        let stack = NSStackView(views: [icon, title, pin, moreBtn, shortcut, deleteBtn])
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func deleteClicked() { onDelete?() }
    @objc private func moreClicked() { onMore?() }

    private func styleMore(selected: Bool = false) {
        moreBtn.attributedTitle = NSAttributedString(string: "+\(moreCount)", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: selected ? NSColor.alternateSelectedControlTextColor : NSColor.secondaryLabelColor,
        ])
    }

    func setHover(_ on: Bool) {
        hovering = on && canDelete
        deleteBtn.isHidden = !hovering
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        // activeAlways: the history panel never becomes the active app.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let selected = backgroundStyle == .emphasized
            title.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
            shortcut.textColor = selected ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.75) : .tertiaryLabelColor
            pin.contentTintColor = selected ? .alternateSelectedControlTextColor : .tertiaryLabelColor
            deleteBtn.contentTintColor = selected ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.8) : .tertiaryLabelColor
            styleMore(selected: selected)
        }
    }
}
