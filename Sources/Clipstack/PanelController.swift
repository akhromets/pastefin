import AppKit
import Carbon

/// A panel that can take keyboard focus without activating Clipstack,
/// so the app you were typing in stays frontmost and receives the paste.
final class KeyPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        // A retained panel has returned keyboard focus to the destination.
        // Let the first click both focus the panel and operate the clicked control.
        if event.type == .leftMouseDown && !isKeyWindow { makeKey() }
        if event.type == .keyDown || event.type == .flagsChanged, let h = keyHandler, h(event) { return }
        super.sendEvent(event)
    }
}

private final class HistoryTable: NSTableView {
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = row(at: point)
        if index >= 0, let view = rowView(atRow: index, makeIfNecessary: false) as? AlwaysActiveRowView,
           view.heading != nil, point.y < rect(ofRow: index).minY + AlwaysActiveRowView.headingHeight { return }
        super.mouseDown(with: event)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class PanelController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate {
    private let store: HistoryStore
    private let paster: Paster
    private let queue: QueueController
    lazy var shelf = Shelf(store: store, paster: paster, queue: queue)
    private let modeBar = NSStackView()
    private let modeTitle = NSTextField(labelWithString: "")
    private let cancelButton = NSButton()
    private enum SelectionGoal { case sequence, floating }
    private var goal: SelectionGoal?
    private var picking: Bool { goal != nil }
    private var keeping = false
    private let selectButton = NSButton()
    private let previewButton = NSButton()
    private let cardsButton = NSButton()
    private let dismissButton = NSButton()
    private let previewBox = InsetSurface()
    private let divider = NSBox()
    private var listWidth: NSLayoutConstraint!
    private var fullWidth: NSLayoutConstraint!
    private var previewEdge: NSLayoutConstraint!
    private var picks: [ClipItem] = []
    private let layoutDefaults: UserDefaults
    private enum LayoutKey {
        static let pins = "history.expandedPins"
        static let cards = "history.largeRows"
        static let preview = "history.previewPane"
    }
    private var cards = false
    private var previewing = false
    private let hint = NSTextField(labelWithString: "")
    private let seriesButton = NSButton()
    private let floatButton = NSButton()

    private var panel: KeyPanel!
    private let search = NSTextField()
    private let table = HistoryTable()
    private let previewScroll = NSTextView.scrollableTextView()
    private var previewText: NSTextView { previewScroll.documentView as! NSTextView }
    private let previewImage = NSImageView()
    private let previewTitle = NSTextField(labelWithString: "")
    private let meta = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "")
    private let queueBadge = NSTextField(labelWithString: "")
    // History toolbar and contextual actions.
    private let filterBtn = NSButton()
    private let moreBtn = NSButton()
    private let renameSave = NSButton(title: "Done", target: nil, action: nil)
    private lazy var editor = EditorController(store: store)
    /// The secret currently shown in clear text (until the selection changes or the panel closes).
    private var revealedID: UUID?
    static let rowDragType = NSPasteboard.PasteboardType("dev.local.clipstack.row")

    /// Section headings share their first row so shortcuts still address the same items.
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
    private var suppressRowAction = false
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

    init(store: HistoryStore, paster: Paster, queue: QueueController, layoutDefaults: UserDefaults = .standard) {
        self.layoutDefaults = layoutDefaults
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
        if !isKey {
            paster.target = PasteTarget.current
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(search)
            return
        }
        if picking { return }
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
        pinsExpanded = layoutDefaults.bool(forKey: LayoutKey.pins)
        previewing = layoutDefaults.bool(forKey: LayoutKey.preview)
        cards = layoutDefaults.bool(forKey: LayoutKey.cards)
        applyCardStyle()
        appFilter = nil
        kindFilter = nil
        showNumbers = false
        updateFilterButton()
        search.stringValue = ""
        reload(keepSelection: false)
        refreshChrome()
        resizePanel()
        if !rows.isEmpty { table.scrollRowToVisible(0) }
        if table.selectedRow >= 0 { table.scrollRowToVisible(table.selectedRow) }
        let screen = Self.screenOfFrontWindow()
            ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let f = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: max(f.minY, min(f.maxY - size.height, f.minY + f.height * 0.62 - size.height / 2))))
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
        keeping = false
        previewing = false
        previewButton.state = .off
        goal = nil
        picks.removeAll()
        panel.orderOut(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        paster.target = PasteTarget.current
    }

    func windowDidResignKey(_ notification: Notification) {
        guard keeping else {
            if isVisible { close() }
            return
        }
        pasteOnRelease = false
        revealedID = nil
        showNumbers = false
        redrawRows()
        updatePreview()
    }

    private func returnFocusAfterPick() {
        if !isKey { paster.target = PasteTarget.current }
        guard keeping else { close(); return }
        revealedID = nil
        // Return keyboard focus to the destination without reactivating Pastefin.
        if isKey {
            panel.orderOut(nil)
            panel.orderFront(nil)
        }
        updatePreview()
    }

    private func resizePanel() {
        let old = panel.frame
        previewButton.state = previewing ? .on : .off
        previewButton.toolTip = previewing ? "Hide preview pane" : "Show preview pane"
        previewButton.layer?.backgroundColor = previewing ? NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor : nil
        previewButton.contentTintColor = previewing ? .controlAccentColor : .secondaryLabelColor
        let width: CGFloat = previewing ? 860 : 540
        previewBox.isHidden = !previewing
        divider.isHidden = !previewing
        fullWidth.isActive = false
        previewEdge.isActive = previewing
        listWidth.isActive = previewing
        fullWidth.isActive = !previewing
        panel.setContentSize(NSSize(width: width, height: 540))
        if let screen = panel.screen {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: max(area.minX, min(old.minX, area.maxX - width)), y: old.minY))
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        table.sizeLastColumnToFit()
    }

    @objc private func togglePreview() {
        layoutDefaults.set(!previewing, forKey: LayoutKey.preview)
        changePreview()
    }

    // Revealing a secret or entering repeat mode affects only the current session.
    private func changePreview() {
        previewing.toggle()
        revealedID = nil
        resizePanel()
        updatePreview()
    }

    @objc private func toggleCards() {
        cards.toggle()
        layoutDefaults.set(cards, forKey: LayoutKey.cards)
        let selection = table.selectedRowIndexes
        applyCardStyle()
        table.reloadData()
        table.selectRowIndexes(selection, byExtendingSelection: false)
        if table.selectedRow >= 0 { table.scrollRowToVisible(table.selectedRow) }
    }

    private func applyCardStyle() {
        cardsButton.state = cards ? .on : .off
        cardsButton.toolTip = cards ? "Show compact list" : "Show larger thumbnails and details"
        cardsButton.layer?.backgroundColor = cards ? NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor : nil
        cardsButton.contentTintColor = cards ? .controlAccentColor : .secondaryLabelColor
        table.rowHeight = cards ? 84 : 36
    }

    @objc private func dismissPanel() { close() }

    @objc private func pasteOptions() {
        pasteOptionsMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: selectButton.bounds.height + 5), in: selectButton)
    }

    private func pasteOptionsMenu() -> NSMenu {
        let menu = NSMenu()
        let automatic = paster.canAutoPaste
        func option(_ title: String, _ detail: String, _ symbol: String, _ action: Selector, key: String = "") {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            if #available(macOS 14.4, *) { item.subtitle = detail }
            else { item.toolTip = detail }
        }
        option("Keep History Open", automatic ? "Click any item to paste it as often as you like." : "Click an item to copy it, then press ⌘V in your app.",
               "macwindow.on.rectangle", #selector(toggleKeeping), key: "k")
        option("Open a Small Window…", "Choose up to 9 items to reuse above other windows.",
               "rectangle.on.rectangle", #selector(chooseFloating))
    #if !STORE
        option("Paste in Order…", Paster.isTrusted ? (automatic ? "Paste the first item now, then press ⌘V for each next item." : "Choose the order, then press ⌘V for each item.") : "Choose a sequence. Requires Accessibility access.",
               "list.number", #selector(togglePicking), key: "l")
    #endif
        return menu
    }

    @objc private func toggleKeeping() {
        if picking { endSelection() }
        keeping.toggle()
        if keeping && previewing { changePreview() }
        updatePreview()
    }

    @objc private func chooseFloating() { beginSelection(.floating) }

    @objc private func togglePicking() {
        if picking { endSelection() } else { beginSelection(.sequence) }
    }

    private func beginSelection(_ purpose: SelectionGoal) {
        goal = purpose
        picks.removeAll()
        reload(keepSelection: true)
        updatePreview()
    }

    @objc private func endSelection() {
        goal = nil
        picks.removeAll()
        reload(keepSelection: true)
        updatePreview()
    }

    private func pick(_ item: ClipItem) {
        if let index = picks.firstIndex(where: { $0.id == item.id }) { picks.remove(at: index) }
        else if goal == .floating && picks.count == 9 { HUD.show("Choose up to 9 items"); return }
        else { picks.append(item) }
        redrawRows()
        updatePreview()
    }

    private func redrawRows() {
        let visible = table.rows(in: table.visibleRect)
        guard visible.length > 0 else { return }
        table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)), columnIndexes: [0])
    }

    #if DEBUG
    /// Debug builds only: render the panel to PNGs for layout checks (no screen-recording permission needed).
    func debugSnapshots(prefix: String) {
        func shot(_ name: String) {
            panel.contentView?.layoutSubtreeIfNeeded()
            guard let v = panel.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: prefix + name + ".png"))
        }
        shot("-all")
        for index in [0, recentStart] where rows.indices.contains(index) {
            let rect = table.rect(ofRow: index)
            let point = table.convert(NSPoint(x: 44, y: rect.minY + 12), to: nil)
            let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                         timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                         eventNumber: 1, clickCount: 1, pressure: 1)!
            table.mouseDown(with: down)
            precondition(table.selectedRow == recentStart)
            let payload = tableView(table, pasteboardWriterForRow: index) as? NSPasteboardItem
            precondition(payload?.string(forType: .string) == store.fullText(rows[index]))
        }
        if let sample = rows.first { editor.snapshot(sample, path: prefix + "-editor.png") }

        toggleKeeping(); shot("-repeat"); toggleKeeping()
        chooseFloating()
        for row in [6,7] where rows.indices.contains(row) { pick(rows[row]) }
        shot("-float")
        endSelection()
        // Exercise AppKit dispatch. Calling the selectors directly misses NSButton state changes.
        cardsButton.performClick(nil)
        precondition(cards && cardsButton.state == .on && table.rowHeight == 84)
        shot("-cards")
        cardsButton.performClick(nil)
        precondition(!cards && cardsButton.state == .off && table.rowHeight == 36)
        previewButton.performClick(nil)
        precondition(previewing && !previewBox.isHidden && panel.frame.width == 860)
        previewButton.performClick(nil)
        precondition(!previewing && previewBox.isHidden && panel.frame.width == 540)
        #if !STORE
        togglePicking()
        for row in [7,6,8] where rows.indices.contains(row) { pick(rows[row]) }
        if rows.indices.contains(8) { table.selectRowIndexes([8], byExtendingSelection: false) }
        shot("-multi")
        togglePicking()
        #endif
        togglePreview()
        table.scrollRowToVisible(0)
        shot("-preview")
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
        // Exercise both directions through real buttons and a fresh panel instance.
        if !hiddenPins.isEmpty {
            func foldControl(_ controller: PanelController) -> NSButton {
                let row = Self.collapsedPins - 1
                let cell = controller.table.view(atColumn: 0, row: row, makeIfNecessary: true) as! ClipCell
                precondition(!cell.moreBtn.isHidden)
                return cell.moreBtn
            }
            foldControl(self).performClick(nil)
            precondition(pinsExpanded && hiddenPins.isEmpty)
            shot("-expanded")
            cardsButton.performClick(nil)
            close()
            let next = PanelController(store: store, paster: paster, queue: queue, layoutDefaults: layoutDefaults)
            next.show(takeFocus: false)
            precondition(next.pinsExpanded && next.cards && next.previewing && next.revealedID == nil)
            foldControl(next).performClick(nil)
            next.cardsButton.performClick(nil)
            next.previewButton.performClick(nil)
            next.close()
            show(takeFocus: false)
            precondition(!pinsExpanded && !hiddenPins.isEmpty && !cards && !previewing)
            print("PASS layout persistence and collapse")
        }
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
            if keepSelection && extra.contains(where: { selectedIDs.contains($0.id) }) {
                pinsExpanded = true   // e.g. you just pinned it: don't hide what you're looking at
            } else {
                hiddenPins = Array(extra)
                pins = Array(pins.prefix(Self.collapsedPins))
            }
        }
        if picking { picks.removeAll { pick in !store.items.contains(where: { $0 === pick }) } }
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
        if !keepSelection && !rows.isEmpty { table.scrollRowToVisible(0) }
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
        returnFocusAfterPick()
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
        let picks = picking ? self.picks : selectedItems
        guard !picks.isEmpty else { return }
        guard picks.count <= 9 else { HUD.show("Select up to 9 items"); return }
        close()
        shelf.show(picks)
    }

    @objc private func recentMenu() {
        let menu = NSMenu()
        for count in 2...9 {
            guard let clips = store.trail.last(count, in: store.items) else { break }
            let item = menu.addItem(withTitle: "Last \(count) copies", action: nil, keyEquivalent: "")
            item.submenu = reviewMenu(clips)
        }
        if menu.items.isEmpty { HUD.show("Copy at least two items first"); return }
        menu.popUp(positioning: nil, at: .zero, in: search)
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
        if !isKey { paster.target = PasteTarget.current }
        close()
        queue.begin(with: clips, pasteFirst: paster.canAutoPaste)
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
        returnFocusAfterPick()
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
        if picking { return picks }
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
        if goal == .sequence && !Paster.isTrusted { Paster.requestAccessibility(); return }
        let items = seriesForSelection
        guard !items.isEmpty, !picking || items.count > 1 else { return }
        if !isKey { paster.target = PasteTarget.current }
        if queue.isActive { queue.stop() }
        close()
        if items.count == 1 {
            paster.paste(items[0], plain: Settings.shared.plainByDefault)
        } else {
            queue.begin(with: items, pasteFirst: paster.canAutoPaste)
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

    @objc private func clicked() {
        let row = table.clickedRow
        guard !suppressRowAction, rows.indices.contains(row) else { return }
        if picking { pick(rows[row]); return }
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        guard flags.intersection([.command, .shift, .control]).isEmpty, selectedItems.count == 1 else { return }
        if !previewing && renaming == nil { pasteSelected(invertPlain: flags.contains(.option)) }
    }

    @objc private func doubleClicked() {
        if previewing && !picking && table.clickedRow >= 0 { pasteSelected(invertPlain: false) }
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
        case kVK_Tab: return false
        case kVK_Space where !cmd && !ctrl && !opt && renaming == nil && (search.stringValue.isEmpty || shift):
            togglePreview(); return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if goal == .floating && shift { floatSelection() }
            else if picking && !shift {
                if let item = selectedItems.first { pick(item) }
            } else if shift {
                #if STORE
                return false
                #else
                pasteSeries()
                #endif
            } else { pasteSelected(invertPlain: opt) }
            return true
        case kVK_DownArrow: moveSelection(1, extend: shift); return true
        case kVK_UpArrow: moveSelection(-1, extend: shift); return true
        case kVK_PageDown: moveSelection(8, extend: shift); return true
        case kVK_PageUp: moveSelection(-8, extend: shift); return true
        case kVK_Escape:
            close()
            return true
        default: break
        }

        guard cmd, !ctrl, !opt else { return false }
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        if let n = digits.firstIndex(of: Int(e.keyCode)) {
            if shift {
                #if STORE
                return false
                #else
                guard let clips = store.trail.last(n + 1, in: store.items) else {
                    HUD.show("Not enough recent copies", detail: "Copy \(n + 1) items without gaps")
                    return true
                }
                if let only = clips.first, clips.count == 1 {
                    close()
                    if queue.isActive { queue.stop() }
                    paster.paste(only, plain: Settings.shared.plainByDefault)
                } else {
                    reviewMenu(clips).popUp(positioning: nil, at: .zero, in: search)
                }
                #endif
            } else if picking {
                if rows.indices.contains(n) { pick(rows[n]) }
            } else {
                paste(at: n)
            }
            return true
        }
        switch Int(e.keyCode) {
        case kVK_ANSI_F: panel.makeFirstResponder(search); search.currentEditor()?.selectAll(nil); return true
        case kVK_ANSI_K: toggleKeeping(); return true
        #if !STORE
        case kVK_ANSI_L: togglePicking(); return true
        #endif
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
        if !previewing { changePreview() }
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
        let verb = paster.canAutoPaste ? "Paste" : "Copy"
        _ = add(single ? verb : "\(verb) Together (\(items.count))", #selector(pasteAction), key: "\r", symbol: "arrow.down.doc")
        if items.allSatisfy(\.isTextual) {
            _ = add(Settings.shared.plainByDefault ? "Paste with Formatting" : "Paste as Plain Text",
                    #selector(pasteAltAction), key: "\r", mods: .option, symbol: "textformat")
        }
        _ = add("Keep Last Four on Screen", #selector(floatRecent), key: "d", mods: [.command, .shift])
        #if !STORE
        _ = add("Recent Copies in Order…", #selector(recentMenu))
        let n = seriesForSelection.count
        if goal != .floating && n > 1 { _ = add("Paste in Order (\(n)) — then ⌘V for each next", #selector(seriesAction), key: "\r", mods: .shift, symbol: "list.number") }
        #endif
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
        _ = add("Keep Selected Items on Screen", #selector(floatSelection), key: "d", mods: .command, symbol: "rectangle.on.rectangle")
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

    private func heading(at index: Int) -> String? {
        if index == 0 && pinCount > 0 { return "Pinned" }
        if index == pinCount { return search.stringValue.isEmpty ? "Recent" : "Matches" }
        return nil
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        tableView.rowHeight + (heading(at: row) == nil ? 0 : AlwaysActiveRowView.headingHeight)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let v = AlwaysActiveRowView()
        v.outlineOnly = picking
        v.heading = heading(at: row)
        return v
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: ClipCell.id, owner: nil) as? ClipCell) ?? ClipCell()
        let item = rows[row]
        cell.offset.constant = heading(at: row) == nil ? 0 : AlwaysActiveRowView.headingHeight / 2
        cell.age.stringValue = !cards && !item.pinned && !picking && !showNumbers ? timeFmt.localizedString(for: item.date, relativeTo: Date()) : ""
        cell.title.stringValue = item.listTitle
        let named = !(item.name ?? "").isEmpty
        cell.title.font = .systemFont(ofSize: 13, weight: named ? .semibold : (item.kind == .link ? .medium : .regular))
        let rank = picks.firstIndex { $0.id == item.id }
        cell.shortcut.stringValue = showNumbers && row < 9 ? "⌘\(row + 1)" : ""
        cell.configureChoice(picking: picking, rank: rank, numbered: goal == .sequence)
        cell.actionTitle = picking || showNumbers ? "" : (paster.canAutoPaste ? "Paste  ↩" : "Copy  ↩")
        cell.onUse = { [weak self, weak item] in
            guard let self, let item, !self.picking, self.selectedItems.contains(where: { $0 === item }) else { return }
            self.pasteSelected(invertPlain: false)
        }
        cell.shortcut.textColor = picking ? .labelColor : .secondaryLabelColor
        cell.setAccessibilityLabel([item.listTitle, rank.map { "Selected, number \($0 + 1)" }].compactMap { $0 }.joined(separator: ", "))
        cell.setCard(cards, detail: cards ? metaLine(item) : "")
        cell.pin.isHidden = !item.pinned
        let canCollapse = pinsExpanded && pinCount > Self.collapsedPins + 1 && search.stringValue.isEmpty &&
            scope == .all && appFilter == nil && kindFilter == nil
        let foldsHere = item.pinned && (canCollapse ? row == Self.collapsedPins - 1 :
            (row == pinCount - 1 && !hiddenPins.isEmpty))
        cell.moreBtn.isHidden = !foldsHere
        if foldsHere {
            cell.pin.isHidden = true
            cell.moreCount = hiddenPins.count
            cell.moreBtn.toolTip = canCollapse ? "Show fewer pinned items" : "Show \(hiddenPins.count) more pinned: "
                + hiddenPins.prefix(6).map(\.listTitle).joined(separator: ", ") + (hiddenPins.count > 6 ? "…" : "")
            cell.onMore = { [weak self] in
                guard let self else { return }
                self.pinsExpanded = !canCollapse
                self.layoutDefaults.set(self.pinsExpanded, forKey: LayoutKey.pins)
                self.reload(keepSelection: !canCollapse)
            }
        }
        // Pinned items are what you use every day: no one-click delete for them (right-click → Delete still works).
        cell.canDelete = !item.pinned && !picking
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
        cell.tint = cell.icon.image?.isTemplate == true ? item.visual.color : nil
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if renaming != nil {
            suppressRowAction = true
            DispatchQueue.main.async { [weak self] in self?.suppressRowAction = false }
            finishRename(save: true)
        }
        if let r = revealedID, !selectedItems.contains(where: { $0.id == r }) { revealedID = nil }
        updatePreview()
    }

    private func icon(for item: ClipItem) -> NSImage? {
        if item.isSecret { return NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Hidden") }
        if item.kind == .image {
            let key = item.id as NSUUID
            if let t = thumbCache.object(forKey: key) { return t }
            if let img = store.image(item) { thumbCache.setObject(img, forKey: key); return img }
        }
        if item.kind == .file, let first = item.text.split(separator: "\n").first {
            return NSWorkspace.shared.icon(forFile: String(first))
        }
        if let bid = item.sourceBundleID, let img = appIcon(bid) { return img }
        let symbol = item.visual.symbol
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
        let automatic = paster.canAutoPaste
        modeBar.isHidden = !picking && !keeping
        selectButton.isHidden = picking || keeping || renaming != nil
        seriesButton.isHidden = goal != .sequence
        floatButton.isHidden = goal != .floating
        seriesButton.isEnabled = !Paster.isTrusted || picks.count >= 2
        floatButton.isEnabled = !picks.isEmpty
        floatButton.title = "Open Small Window"
        cancelButton.title = picking ? "Cancel" : "Done"
        cancelButton.action = picking ? #selector(endSelection) : #selector(dismissPanel)
        switch goal {
        case .sequence:
            modeTitle.stringValue = picks.count < 2 ? "Click items in the order you want" : "\(picks.count) items selected in order"
            hint.stringValue = !Paster.isTrusted ? "Requires Accessibility access for Pastefin." :
                (automatic ? "Press ⌘V for each remaining item." : "Press ⌘V once per item in your app.")
            seriesButton.title = Paster.isTrusted ? (automatic ? "Paste first" : "Start sequence") : "Enable access…"
        case .floating:
            modeTitle.stringValue = "Choose items to keep on screen  ·  \(picks.count) of 9"
            hint.stringValue = "Click any of them later, in any order."
        case nil:
            modeTitle.stringValue = "History stays open"
            let click = previewing ? "Double-click" : "Click"
            hint.stringValue = automatic ? "\(click) any item to paste it again. Done closes history." :
                "\(click) to copy, then press ⌘V in your app."
        }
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
        guard previewing, let item = items.first else {
            previewText.string = ""
            previewImage.image = nil
            previewScroll.isHidden = true
            previewImage.isHidden = true
            previewTitle.stringValue = ""
            meta.stringValue = ""
            return
        }
        if items.count > 1 {
            previewImage.isHidden = true
            previewScroll.isHidden = false
            setPreviewText(items.map { $0.isSecret ? $0.maskedText : store.fullText($0) }.joined(separator: "\n"), mono: false)
            previewTitle.stringValue = "Selection"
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
        let action = automatic ? "Double-click a row to paste" : "Double-click a row to copy"
        previewTitle.stringValue = [item.isSecret ? "Hidden" : item.kindLabel, item.sourceName].compactMap { $0 }.joined(separator: "  ·  ")
        meta.stringValue = picking ? metaLine(item) : action + "  ·  " + timeFmt.localizedString(for: item.date, relativeTo: Date())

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
        selectButton.isHidden = keeping || picking || renaming != nil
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
            search.placeholderString = "Search history"
        }
    }

    // MARK: - Layout

    private func build() {
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                         styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        // Only the preview toggle changes the width.
        panel.contentMinSize = NSSize(width: 540, height: 540)
        panel.contentMaxSize = NSSize(width: 860, height: 540)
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
        search.font = .systemFont(ofSize: 14)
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
        func iconButton(_ b: NSButton, _ image: String, _ label: String, _ sel: Selector) {
            b.image = NSImage(systemSymbolName: image, accessibilityDescription: label)
            b.imagePosition = .imageOnly
            b.setAccessibilityLabel(label)
            b.toolTip = label
            b.isBordered = false
            b.refusesFirstResponder = true
            b.target = self
            b.action = sel
        }
        iconButton(cardsButton, "photo.on.rectangle", "Large thumbnails", #selector(toggleCards))
        iconButton(previewButton, "sidebar.right", "Preview pane", #selector(togglePreview))
        iconButton(dismissButton, "xmark.circle", "Close (Esc)", #selector(dismissPanel))
        for b in [filterBtn, cardsButton, previewButton, dismissButton, moreBtn] {
            b.widthAnchor.constraint(equalToConstant: 28).isActive = true
            b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        }
        for b in [cardsButton, previewButton] {
            b.setButtonType(.pushOnPushOff)
            b.isBordered = true
            b.bezelStyle = .accessoryBarAction
            b.showsBorderOnlyWhileMouseInside = true
            b.wantsLayer = true
            b.layer?.cornerRadius = 6
        }
        cardsButton.alternateImage = NSImage(systemSymbolName: "photo.fill.on.rectangle.fill", accessibilityDescription: nil)
        previewButton.alternateImage = NSImage(systemSymbolName: "sidebar.right.fill", accessibilityDescription: nil)
        search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        search.setContentHuggingPriority(.init(1), for: .horizontal)
        let field = InsetSurface()
        field.fill = .labelColor.withAlphaComponent(0.055)
        let input = NSStackView(views: [glass, search, renameSave, filterBtn])
        input.spacing = 6
        field.embed(input, x: 9, y: 3)
        field.setContentHuggingPriority(.init(1), for: .horizontal)
        search.setAccessibilityLabel("Search clipboard history")
        let header = NSStackView(views: [field, cardsButton, previewButton, selectButton, dismissButton])
        header.spacing = 6
        header.setCustomSpacing(12, after: field)
        header.setCustomSpacing(10, after: previewButton)
        queueBadge.alignment = .center
        queueBadge.heightAnchor.constraint(equalToConstant: 24).isActive = true
        header.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)

        // List
        let col = NSTableColumn(identifier: .init("main"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.rowHeight = 36
        table.style = .inset
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.allowsMultipleSelection = true
        table.refusesFirstResponder = true   // typing always goes to the search box
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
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
        previewText.textContainerInset = NSSize(width: 12, height: 12)
        previewScroll.hasVerticalScroller = true
        previewScroll.drawsBackground = false
        previewScroll.autohidesScrollers = true
        previewImage.imageScaling = .scaleProportionallyDown
        for o in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            previewImage.setContentCompressionResistancePriority(.init(1), for: o)
            previewImage.setContentHuggingPriority(.init(1), for: o)
        }
        previewImage.isHidden = true
        meta.font = .systemFont(ofSize: 12)
        meta.textColor = .labelColor.withAlphaComponent(0.72)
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

        previewBox.fill = .textBackgroundColor.withAlphaComponent(0.36)
        previewBox.radius = 0
        previewBox.isHidden = true
        previewTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        previewTitle.lineBreakMode = .byTruncatingTail
        previewTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for v in [moreBtn, previewScroll, previewImage, meta, previewTitle] {
            v.translatesAutoresizingMaskIntoConstraints = false
            previewBox.addSubview(v)
        }
        NSLayoutConstraint.activate([
            moreBtn.topAnchor.constraint(equalTo: previewBox.topAnchor, constant: 10),
            moreBtn.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -12),
            previewTitle.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 18),
            previewTitle.trailingAnchor.constraint(equalTo: moreBtn.leadingAnchor, constant: -6),
            previewTitle.centerYAnchor.constraint(equalTo: moreBtn.centerYAnchor),
            previewScroll.topAnchor.constraint(equalTo: moreBtn.bottomAnchor, constant: 2),
            previewScroll.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 8),
            previewScroll.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -8),
            previewScroll.bottomAnchor.constraint(equalTo: meta.topAnchor, constant: -8),
            previewImage.topAnchor.constraint(equalTo: moreBtn.bottomAnchor, constant: 6),
            previewImage.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 14),
            previewImage.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -14),
            previewImage.bottomAnchor.constraint(equalTo: meta.topAnchor, constant: -10),
            meta.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 14),
            meta.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -14),
            meta.bottomAnchor.constraint(equalTo: previewBox.bottomAnchor, constant: -10),

        ])

        // Expand the list across the panel until the user asks for a preview.
        let split = NSView()
        divider.boxType = .separator
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        divider.isHidden = true
        fullWidth = listScroll.trailingAnchor.constraint(equalTo: split.trailingAnchor)
        previewEdge = previewBox.trailingAnchor.constraint(equalTo: split.trailingAnchor)
        listWidth = listScroll.widthAnchor.constraint(equalToConstant: 390)
        undoBtn.title = "Undo Delete"
        undoBtn.bezelStyle = .inline
        undoBtn.controlSize = .regular
        undoBtn.target = self
        undoBtn.action = #selector(undoDelete)
        undoBtn.toolTip = "⌘Z"
        undoBtn.refusesFirstResponder = true
        undoBtn.isHidden = true
        for v in [listScroll, divider, previewBox, undoBtn, emptyLabel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            split.addSubview(v)
        }
        NSLayoutConstraint.activate([
            listScroll.leadingAnchor.constraint(equalTo: split.leadingAnchor),
            listScroll.topAnchor.constraint(equalTo: split.topAnchor, constant: 4),
            listScroll.bottomAnchor.constraint(equalTo: split.bottomAnchor, constant: -4),
            fullWidth,
            emptyLabel.centerXAnchor.constraint(equalTo: listScroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: listScroll.centerYAnchor),
            undoBtn.centerXAnchor.constraint(equalTo: listScroll.centerXAnchor),
            undoBtn.bottomAnchor.constraint(equalTo: listScroll.bottomAnchor, constant: -12),
            divider.leadingAnchor.constraint(equalTo: listScroll.trailingAnchor),
            divider.topAnchor.constraint(equalTo: split.topAnchor),
            divider.bottomAnchor.constraint(equalTo: split.bottomAnchor),
            previewBox.leadingAnchor.constraint(equalTo: divider.trailingAnchor),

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
        configure(selectButton, "Paste Options", "chevron.down", #selector(pasteOptions))
        selectButton.imagePosition = .imageTrailing
        selectButton.symbolConfiguration = .init(pointSize: 10, weight: .medium)
        selectButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        configure(seriesButton, "Paste first", "return", #selector(seriesAction))
        configure(floatButton, "Show items", "rectangle.on.rectangle", #selector(floatSelection))
        configure(cancelButton, "Cancel", "xmark", #selector(endSelection))
        for b in [seriesButton, floatButton, cancelButton] {
            b.imagePosition = .noImage
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        seriesButton.bezelColor = .controlAccentColor
        floatButton.bezelColor = .controlAccentColor
        modeTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        let explanation = NSStackView(views: [modeTitle, hint])
        explanation.orientation = .vertical
        explanation.alignment = .leading
        explanation.spacing = 2
        explanation.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        modeBar.orientation = .horizontal
        modeBar.distribution = .fill
        modeBar.spacing = 8
        modeBar.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 14)
        let spring = NSView()
        spring.setContentHuggingPriority(.init(1), for: .horizontal)
        for v in [explanation, spring, cancelButton, seriesButton, floatButton] { modeBar.addArrangedSubview(v) }
        modeBar.heightAnchor.constraint(equalToConstant: 56).isActive = true
        modeBar.isHidden = true
        let root = NSStackView(views: [header, queueBadge, line1, modeBar, split])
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
            header.heightAnchor.constraint(equalToConstant: 62),
            split.widthAnchor.constraint(equalTo: root.widthAnchor),
            header.widthAnchor.constraint(equalTo: root.widthAnchor),
        ])
    }

    private func hline() -> NSView {
        let b = NSBox(); b.boxType = .separator; return b
    }

}

/// Keeps the accent-coloured selection even though the table never becomes first responder.
final class AlwaysActiveRowView: NSTableRowView {
    var outlineOnly = false { didSet { needsDisplay = true } }
    static let headingHeight: CGFloat = 26
    var heading: String?
    override var interiorBackgroundStyle: NSView.BackgroundStyle { outlineOnly ? .normal : super.interiorBackgroundStyle }
    override var isEmphasized: Bool { get { true } set {} }
    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard let heading else { return }
        let y = isFlipped ? 7 : bounds.height - 22
        (heading as NSString).draw(at: NSPoint(x: 21, y: y), withAttributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor.withAlphaComponent(0.72)
        ])
    }
    override func drawSelection(in dirtyRect: NSRect) {
        var area = bounds.insetBy(dx: 9, dy: 1)
        if heading != nil {
            area.size.height -= Self.headingHeight
            if isFlipped { area.origin.y += Self.headingHeight }
        }
        let path = NSBezierPath(roundedRect: area, xRadius: 8, yRadius: 8)
        if outlineOnly {
            NSColor.controlAccentColor.setStroke()
            path.stroke()
        } else {
            NSColor.selectedContentBackgroundColor.setFill()
            path.fill()
        }
    }
}

final class ClipCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("ClipCell")
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")
    let age = NSTextField(labelWithString: "")
    private(set) var offset: NSLayoutConstraint!
    var tint: NSColor? { didSet { icon.contentTintColor = backgroundStyle == .emphasized && tint != nil ? .white : tint } }
    let shortcut = NSTextField(labelWithString: "")
    private let choice = NSTextField(labelWithString: "")
    private let useButton = NSButton()
    var onUse: (() -> Void)?
    var actionTitle = "" { didSet { updateAction() } }

    private func updateAction() {
        age.isHidden = backgroundStyle == .emphasized || age.stringValue.isEmpty
        useButton.title = actionTitle
        useButton.isHidden = actionTitle.isEmpty || backgroundStyle != .emphasized
    }

    @objc private func useClicked() { onUse?() }

    func configureChoice(picking: Bool, rank: Int?, numbered: Bool) {
        choice.isHidden = !picking
        choice.stringValue = rank.map { numbered ? String($0 + 1) : "✓" } ?? ""
        choice.layer?.backgroundColor = rank == nil ? nil : NSColor.controlAccentColor.cgColor
        choice.layer?.borderWidth = rank == nil || backgroundStyle == .emphasized ? 1 : 0
        choice.layer?.borderColor = (backgroundStyle == .emphasized ? NSColor.white : NSColor.secondaryLabelColor).cgColor
    }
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
        pin.contentTintColor = .labelColor.withAlphaComponent(0.65)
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
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .labelColor.withAlphaComponent(0.72)
        detail.lineBreakMode = .byTruncatingTail
        let labels = NSStackView(views: [title, detail])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 4
        labels.setContentHuggingPriority(.init(1), for: .horizontal)
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        choice.wantsLayer = true
        choice.layer?.cornerRadius = 10
        choice.alignment = .center
        choice.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        choice.textColor = .white
        choice.widthAnchor.constraint(greaterThanOrEqualToConstant: 16).isActive = true
        choice.heightAnchor.constraint(equalToConstant: 20).isActive = true
        useButton.target = self
        useButton.action = #selector(useClicked)
        useButton.isBordered = false
        useButton.refusesFirstResponder = true
        useButton.font = .systemFont(ofSize: 12, weight: .medium)
        useButton.contentTintColor = .white
        useButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        age.font = .systemFont(ofSize: 11.5)
        age.textColor = .labelColor.withAlphaComponent(0.72)
        age.setContentCompressionResistancePriority(.required, for: .horizontal)
        let stack = NSStackView(views: [choice, icon, labels, spacer, age, pin, moreBtn, shortcut, useButton, deleteBtn])
        offset = stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            iconSize,
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            offset,
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private let detail = NSTextField(labelWithString: "")
    private lazy var iconSize = icon.widthAnchor.constraint(equalToConstant: 20)
    func setCard(_ enabled: Bool, detail value: String) {
        iconSize.constant = enabled ? 62 : 20
        detail.isHidden = !enabled
        detail.stringValue = value
        title.maximumNumberOfLines = enabled ? 2 : 1
        title.lineBreakMode = .byTruncatingTail
    }

    @objc private func deleteClicked() { onDelete?() }
    @objc private func moreClicked() { onMore?() }

    private func styleMore(selected: Bool = false) {
        moreBtn.attributedTitle = NSAttributedString(string: moreCount == 0 ? "Show Less" : "+\(moreCount) more", attributes: [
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
            updateAction()
            icon.contentTintColor = selected && tint != nil ? .white : tint
            choice.layer?.borderWidth = selected || choice.stringValue.isEmpty ? 1 : 0
            choice.layer?.borderColor = (selected ? NSColor.white : NSColor.secondaryLabelColor).cgColor
            title.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
            detail.textColor = selected ? .alternateSelectedControlTextColor : .labelColor.withAlphaComponent(0.72)
            shortcut.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
            pin.contentTintColor = selected ? .alternateSelectedControlTextColor : .labelColor.withAlphaComponent(0.65)
            deleteBtn.contentTintColor = selected ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.8) : .tertiaryLabelColor
            styleMore(selected: selected)
        }
    }
}
