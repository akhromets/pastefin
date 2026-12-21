import AppKit
import Carbon

/// A panel that can take keyboard focus without activating Pastefin,
/// so the app you were typing in stays frontmost and receives the paste.
final class KeyPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        // Let the first click both focus the panel and operate the clicked control.
        if event.type == .leftMouseDown && !isKeyWindow { makeKey() }
        if event.type == .keyDown || event.type == .flagsChanged, let h = keyHandler, h(event) { return }
        super.sendEvent(event)
    }
}

final class PanelController: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
    private let store: HistoryStore
    private let paster: Paster
    private let queue: QueueController
    lazy var shelf = Shelf(store: store, paster: paster, queue: queue)
    private lazy var editor = EditorController(store: store)
    private let panel = KeyPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
    private let surface = NSVisualEffectView()
    private let canvas = HistoryCanvas()
    private let scroll = HistoryScroll()
    private let search = NSSearchField()
    private let pins = NSButton()
    private let more = NSButton()
    private let done = NSButton()
    private let batch = NSButton()
    /// The mouse path for ⇧↩: paste the selected clips one after another, in the order picked.
    private let series = NSButton()
    private let undo = NSButton()
    private let empty = NSTextField(labelWithString: "")
    /// The way out of an empty window: start, resume or allow recording.
    private let remedy = NSButton()
    private let preview = NSTextView.scrollableTextView()
    private let image = NSImageView()
    private var chips: [NSButton] = []
    private var rows: [ClipItem] = []
    private var tiles: [Int: HistoryTile] = [:]
    private var picks: [ClipItem] = []
    private var index = 0
    private var pinnedOnly = false
    private var numbers = false
    private var previewing = false
    private var revealedID: UUID?
    private var renaming: ClipItem?
    private var savedQuery = ""
    private var undoTimer: Timer?
    static let undoLife: TimeInterval = 5 * 60
    /// ⌘Z restores what you just deleted, unless you have typed something since.
    private var typedSinceDelete = false
    static let previewLimit = 500_000
    private var pinnedItems: [ClipItem] = []
    private var layingOut = false
    private var available = NSRect(x: 0, y: 0, width: 1440, height: 900)
    private var pitch: CGFloat { 238 }
    private var current: ClipItem? { rows.indices.contains(index) ? rows[index] : nil }
    /// What Return, ⌘C and ⌘⌫ work on: the item you are looking at, or the numbered cards.
    private var selectedItems: [ClipItem] { previewing || picks.isEmpty ? current.map { [$0] } ?? [] : picks }
    private var verb: String { paster.canAutoPaste ? "Paste" : "Copy" }
    private var iconCache: [String: NSImage] = [:]

    var isVisible: Bool { panel.isVisible }
    var isKey: Bool { panel.isKeyWindow }

    init(store: HistoryStore, paster: Paster, queue: QueueController) {
        self.store = store
        self.paster = paster
        self.queue = queue
        super.init()
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        panel.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }
        surface.material = .popover
        surface.state = .active
        panel.contentView = surface
        search.placeholderString = "Search clipboard"
        search.delegate = self
        search.font = .systemFont(ofSize: 14)
        search.focusRingType = .none
        search.setAccessibilityLabel("Search clipboard")
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = canvas
        scroll.contentView.postsBoundsChangedNotifications = true
        empty.alignment = .center
        empty.textColor = .quiet
        let text = preview.documentView as! NSTextView
        text.isEditable = false
        text.font = .systemFont(ofSize: 17)
        text.textContainerInset = NSSize(width: 18, height: 16)
        text.drawsBackground = false
        text.setAccessibilityLabel("Preview")
        preview.drawsBackground = false
        image.imageScaling = .scaleProportionallyDown
        for view in [search, scroll, empty, preview, image] as [NSView] { surface.addSubview(view) }
        func setup(_ b: NSButton, _ title: String, _ action: Selector) {
            b.title = title
            b.target = self
            b.action = action
            b.bezelStyle = .rounded
            surface.addSubview(b)
        }
        setup(pins, "Pinned", #selector(togglePins))
        pins.imagePosition = .imageLeading
        setup(more, "", #selector(moreAction))
        more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "Actions")
        more.isBordered = false
        more.toolTip = "Actions for selection (⌘T)"
        setup(batch, "", #selector(batchAction))
        setup(series, "Paste in Order", #selector(seriesAction))
        series.toolTip = "Paste the selected items one by one, in the order you picked them (⇧↩)"
        setup(done, "Done", #selector(finish))
        setup(undo, "Undo Delete", #selector(undoDelete))
        undo.toolTip = "Bring back what you just deleted (⌘Z)"
        setup(remedy, "", #selector(remedyAction))
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(historyChanged), name: .historyChanged, object: nil)
    }

    func hotKeyPressed() {
        guard isVisible else { show(); return }
        if renaming == nil { move(1) }
    }

    /// What you were looking at, to come back to it from the editor.
    private struct Place { let query: String, pinnedOnly: Bool, previewing: Bool, item: ClipItem?, picks: [ClipItem] }
    private var place: Place {
        Place(query: search.stringValue, pinnedOnly: pinnedOnly, previewing: previewing, item: current, picks: picks)
    }

    func show(takeFocus: Bool = true) { show(at: nil, takeFocus: takeFocus) }

    private func show(at place: Place?, takeFocus: Bool = true) {
        search.stringValue = place?.query ?? ""
        renaming = nil
        pinnedOnly = place?.pinnedOnly ?? false
        previewing = false
        revealedID = nil
        numbers = false
        typedSinceDelete = false
        picks = place?.picks ?? []
        let screen = Self.screenOfFrontWindow() ?? NSScreen.screens.first {
            NSMouseInRect(NSEvent.mouseLocation, $0.frame, false)
        } ?? NSScreen.main
        if let frame = screen?.visibleFrame { available = frame }
        reload(keep: false)
        if let place, let i = rows.firstIndex(where: { $0 === place.item }) {
            index = i
            previewing = place.previewing
            layout()
            revealSelection()
        }
        if takeFocus {
            paster.target = PasteTarget.current
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(search)
            announce(count: true)
        }
    }

    func close() {
        panel.orderOut(nil)
        clearPreview()
        picks = []
        renaming = nil
        search.stringValue = ""
    }

    func windowDidResignKey(_ notification: Notification) {
        guard isVisible else { return }
        keepTypedName()
        close()
    }

    /// Clicking elsewhere keeps a name you typed, as in Finder. Esc drops it.
    private func keepTypedName() {
        guard let item = renaming else { return }
        let name = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != item.name { store.rename(item, to: name) }
    }

    /// Focus stays in the search field, so VoiceOver has to be told which card is current.
    private func announce(count: Bool = false) {
        let total = rows.count == 1 ? "1 item. " : "\(rows.count) items. "
        guard let item = current else { Speech.say(empty.stringValue); return }
        let rank = picks.firstIndex { $0 === item }.map { $0 + 1 }
        Speech.say((count ? total : "") + item.spoken(rank: rank, of: picks.count))
    }

    @objc private func historyChanged() { if isVisible { reload(keep: true) } }

    private func reload(keep: Bool) {
        let old = current
        let query = renaming == nil ? search.stringValue : savedQuery
        pinnedItems = store.pins
        if pinnedItems.isEmpty { pinnedOnly = false }
        rows = store.list(pinnedOnly: pinnedOnly, query: query)
        index = keep ? rows.firstIndex(where: { $0 === old }) ?? min(index, max(0, rows.count - 1)) : 0
        // Numbered cards stay picked while you search for the next one.
        picks.removeAll { pick in !store.items.contains { $0 === pick } }
        if old !== current || !keep { clearPreview() }
        if let item = renaming, !store.items.contains(where: { $0 === item }) {
            renaming = nil
            search.stringValue = savedQuery
        }
        layout()
        revealSelection()
    }

    private func layout(headerOnly: Bool = false) {
        layingOut = true
        defer { layingOut = false; scrolled() }
        let width = min(available.width - 28, 1490)
        let height = min(available.height - 32, (previewing ? 520 : 267))
        let y = available.minY + 14
        panel.setFrame(NSRect(x: available.midX - width/2, y: y, width: width, height: height), display: false)
        let top = height - 50
        let inner = width - 32
        let hideChips = renaming != nil || pinnedOnly || pinnedItems.isEmpty || !search.stringValue.isEmpty
        let editing = renaming != nil
        let paused = (NSApp.delegate as? AppDelegate)?.monitor.isPaused == true
        search.placeholderString = editing ? "Name this item" : paused ? "Recording paused · Search" : "Search clipboard"
        done.isHidden = !previewing && !editing && picks.isEmpty
        done.title = editing ? "Save" : previewing ? "Done" : "Cancel"
        done.frame = NSRect(x: width - 130, y: top, width: 78, height: 32)
        more.frame = NSRect(x: width - 48, y: top, width: 32, height: 32)
        more.isHidden = editing
        // Return works on the numbered cards, so say so whenever that isn't just the card under the cursor.
        // The number counts cards that search has hidden.
        batch.isHidden = editing || previewing || !picks.contains { $0 !== current }
        batch.title = picks.count == 1 ? "\(verb) 1 Selected" :
            picks.allSatisfy(\.isTextual) ? "\(verb) \(picks.count) Together" : "Keep \(picks.count) on Screen"
        batch.frame = NSRect(x: width - 282, y: top, width: 150, height: 32)
        series.isHidden = batch.isHidden || picks.count < 2
        series.frame = NSRect(x: width - 422, y: top, width: 136, height: 32)
        undo.isHidden = !store.canUndoRemove || editing || previewing || !batch.isHidden
        undo.frame = NSRect(x: (done.isHidden ? width - 54 : width - 134) - 118, y: top, width: 114, height: 32)
        let end = !undo.isHidden ? undo.frame.minX - 4 : done.isHidden ? width - 54 : batch.isHidden ? width - 132 : series.isHidden ? width - 284 : width - 424
        pins.isHidden = pinnedItems.isEmpty || editing
        pins.title = pinnedOnly ? "All Items" : "Pinned"
        pins.image = NSImage(systemSymbolName: pinnedOnly ? "chevron.backward" : "pin.fill", accessibilityDescription: nil)
        let searchWidth = min(editing ? 450 : 295, end - 18 - (pins.isHidden ? 0 : 106))
        search.frame = NSRect(x: 16, y: top, width: searchWidth, height: 32)
        pins.frame = NSRect(x: search.frame.maxX + 10, y: top, width: 96, height: 32)
        chips.forEach { $0.removeFromSuperview() }
        chips = []
        if !hideChips {
            var x = pins.frame.maxX + 8
            for item in pinnedItems.prefix(9) {
                let b = NSButton(title: String(item.listTitle.prefix(64)), target: self, action: #selector(usePin(_:)))
                b.bezelStyle = .flexiblePush
                b.isBordered = false
                b.wantsLayer = true
                b.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.065).cgColor
                b.layer?.cornerRadius = 8
                b.font = .systemFont(ofSize: 13, weight: .medium)
                b.cell?.lineBreakMode = .byTruncatingTail
                b.toolTip = item.listTitle
                let size = min(157, b.intrinsicContentSize.width + 20)
                guard x + size <= end else { break }
                b.frame = NSRect(x: x, y: top+2, width: size, height: 28)
                b.tag = chips.count
                chips.append(b)
                surface.addSubview(b)
                x += size + 7
            }
        }
        if headerOnly { return }
        let area = NSRect(x: 14, y: 14, width: inner+4, height: top - 24)
        scroll.frame = area
        let extent = CGFloat(rows.count) * pitch
        canvas.frame = NSRect(x: 0, y: 0, width: max(area.width, extent),
                              height: area.height)
        tiles.values.forEach { $0.removeFromSuperview() }
        tiles = [:]
        empty.isHidden = !rows.isEmpty
        let state = emptyState(paused: paused)
        empty.stringValue = state.text
        remedy.title = state.button ?? ""
        remedy.isHidden = empty.isHidden || state.button == nil
        empty.frame = NSRect(x: 10, y: area.midY - (remedy.isHidden ? 12 : -10), width: width-20, height: 24)
        let wide = remedy.intrinsicContentSize.width + 20
        remedy.frame = NSRect(x: (width - wide) / 2, y: area.midY - 32, width: wide, height: 32)
        scroll.isHidden = previewing
        image.frame = area
        preview.frame = area
        renderPreview()
    }

    private func emptyState(paused: Bool) -> (text: String, button: String?) {
        guard store.items.isEmpty else { return ("No matching items", nil) }
        guard (NSApp.delegate as? AppDelegate)?.monitor.consentGranted == true else {
            return ("Clipboard history is off.", "Start Clipboard History…")
        }
        if ClipboardAccess.current == .denied { return ("macOS doesn’t let Pastefin see new copies.", "Allow Clipboard Access…") }
        return paused ? ("Recording is paused.", "Resume Recording") : ("Copy something to see it here.", nil)
    }

    @objc private func remedyAction() {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        if !app.monitor.consentGranted { close(); app.onboard() }
        else if ClipboardAccess.current == .denied { close(); ClipboardAccess.openSettings() }
        else { app.resumeRecording(); reload(keep: true) }
    }

    private func frame(at i: Int) -> NSRect {
        return NSRect(x: CGFloat(i)*pitch, y: 0, width: pitch-8, height: canvas.frame.height-4)
    }

    private func revealSelection() {
        guard !rows.isEmpty else { return }
        canvas.scrollToVisible(frame(at: index))
        scrolled()
    }

    @objc private func scrolled() {
        guard !layingOut, !previewing else { return }
        let rect = scroll.contentView.bounds
        let start = max(0, Int(rect.minX/pitch)-1)
        let end = min(rows.count, Int(rect.maxX/pitch)+2)
        let visible = start..<max(start, end)
        for key in Array(tiles.keys) where !visible.contains(key) {
            tiles.removeValue(forKey: key)?.removeFromSuperview()
        }
        for i in visible {
            let item = rows[i]
            if tiles[i] == nil {
                let tile = HistoryTile(frame: frame(at: i))
                tile.clip = item
                tile.tag = i
                tile.isBordered = false
                tile.title = ""
                tile.age = ClipItem.age(item.date)
                if let bid = item.sourceBundleID, let icon = appIcon(bid) { tile.sourceIcon = icon }
                else { tile.sourceIcon = NSImage(systemSymbolName: item.visual.symbol, accessibilityDescription: nil) }
                if item.kind == .image, !item.isSecret { tile.picture = store.thumbnail(item) }
                tile.target = self
                tile.action = #selector(choose(_:))
                tile.toolTip = "⌘-click or ⌘S to select several items"
                tile.setAccessibilityHelp(verb + ". " + (tile.toolTip ?? ""))
                tile.dragWriter = { [weak self] in
                    guard let self, self.rows.indices.contains(i), self.rows[i] === item else { return [] }
                    return Self.dragItems(item, store: self.store)
                }
                tile.actions = { [weak self] in self?.contextMenu(for: item) }
                canvas.addSubview(tile)
                tiles[i] = tile
            }
            guard let tile = tiles[i] else { continue }
            tile.rank = picks.firstIndex(where: { $0 === item }).map { $0 + 1 }
            tile.selected = i == index
            tile.picking = !picks.isEmpty
            tile.shortcut = numbers && i < 9 ? "⌘\(i + 1)" : ""
            tile.hint = picks.isEmpty ? verb + " ↩" : "Select ⌘S"
            tile.setAccessibilityLabel(item.spoken(rank: tile.rank, of: picks.count))
            tile.setAccessibilitySelected(tile.selected)
            tile.needsDisplay = true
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
    /// What a dragged card carries: one item, or one for every file.
    static func dragItems(_ it: ClipItem, store: HistoryStore) -> [NSPasteboardItem] {
        if it.kind == .file {
            let type = NSPasteboard.PasteboardType.fileURL
            var urls = it.reps.filter { $0.type == type.rawValue }.compactMap { store.data(it, $0) }.map { String(decoding: $0, as: UTF8.self) }
            if urls.isEmpty { urls = it.text.split(separator: "\n").map { URL(fileURLWithPath: String($0)).absoluteString } }
            return urls.map { url in
                let file = NSPasteboardItem()
                file.setString(url, forType: type)
                return file
            }
        }
        let pbi = NSPasteboardItem()
        switch it.kind {
        case .image:
            if let d = store.imageData(it), let img = NSImage(data: d), let tiff = img.tiffRepresentation {
                pbi.setData(tiff, forType: .tiff)
                if let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { pbi.setData(png, forType: .png) }
            }
        default:
            pbi.setString(store.fullText(it), forType: .string)
        }
        return [pbi]
    }
    private func appIcon(_ bid: String) -> NSImage? {
        if let c = iconCache[bid] { return c }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { return nil }
        let img = NSWorkspace.shared.icon(forFile: url.path)
        iconCache[bid] = img
        return img
    }

    // MARK: - Selection

    func controlTextDidChange(_ obj: Notification) {
        guard renaming == nil else { return }
        typedSinceDelete = true
        reload(keep: false)
        announce(count: true)
    }

    @objc private func togglePins() {
        pinnedOnly.toggle()
        reload(keep: false)
        panel.makeFirstResponder(search)
    }

    @objc private func usePin(_ button: NSButton) {
        guard chips.contains(button), pinnedItems.indices.contains(button.tag) else { return }
        use([pinnedItems[button.tag]])
    }

    @objc private func choose(_ sender: HistoryTile) {
        guard rows.indices.contains(sender.tag), sender.clip === rows[sender.tag], renaming == nil else { return }
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        select(sender.tag, flags: flags)
    }

    private func select(_ i: Int, flags: NSEvent.ModifierFlags) {
        if flags.contains(.command) {
            index = i
            if let n = picks.firstIndex(where: { $0 === rows[i] }) {
                picks.remove(at: n)
                if let last = picks.last, let pos = rows.firstIndex(where: { $0 === last }) { index = pos }
            }
            else { picks.append(rows[i]) }
            layout()
            revealSelection()
        } else if flags.contains(.shift) {
            let range = index <= i ? Array(rows[index...i]) : Array(rows[i...index].reversed())
            picks += range.filter { item in !picks.contains { $0 === item } }
            index = i
            layout()
            revealSelection()
        } else {
            use([rows[i]], alternate: flags.contains(.option))
        }
    }

    private func move(_ delta: Int, extending: Bool = false) {
        guard !rows.isEmpty else { return }
        let from = index
        index = max(0, min(rows.count - 1, index + delta))
        revealedID = nil
        if extending && !previewing {
            let old = rows[from], new = rows[index]
            // Going back over the last card takes it out again.
            if from != index, picks.last === old, picks.contains(where: { $0 === new }) { picks.removeLast() }
            else { for item in [old, new] where !picks.contains(where: { $0 === item }) { picks.append(item) } }
        }
        if !picks.isEmpty { layout(headerOnly: true) }
        renderPreview()
        revealSelection()
        announce()
    }

    /// ⌘S: the keyboard's ⌘-click.
    @objc private func selectAction() {
        guard let item = current, !previewing else { return }
        if let n = picks.firstIndex(where: { $0 === item }) { picks.remove(at: n) } else { picks.append(item) }
        layout()
        revealSelection()
        announce()
    }

    private func use(_ items: [ClipItem], alternate: Bool = false, copy: Bool = false) {
        guard let item = items.first, items.allSatisfy({ clip in store.items.contains { $0 === clip } }) else { return }
        guard items.count == 1 || items.allSatisfy(\.isTextual) else {
            HUD.show("Select text to combine items")
            return
        }
        if queue.isActive { queue.stop() }
        close()
        if items.count > 1 {
            let text = items.map { store.fullText($0) }.joined(separator: "\n")
            items.forEach(store.markUsed)
            if copy { paster.writeText(text, sensitive: items.contains(where: \.isSecret)) }
            else { paster.pasteText(text, sensitive: items.contains(where: \.isSecret)) }
        } else if copy { paster.write(item, plain: Settings.shared.plainByDefault) }
        else { paster.paste(item, plain: Settings.shared.plainByDefault != alternate) }
    }

    @objc func floatRecent() {
        close()
        shelf.show(Array(store.items.prefix(4)))
    }

    @objc private func floatSelection(_ sender: Any?) {
        let items = targets(sender)
        guard items.count <= 9 else { HUD.show("Select up to 9 items"); return }
        close()
        shelf.show(items)
    }

    @objc private func finish() {
        if renaming != nil { finishRename(save: true) }
        else if previewing { togglePreview() }
        else { picks = []; layout(); revealSelection() }
    }

    private func clearPreview() {
        previewing = false
        revealedID = nil
        image.image = nil
        (preview.documentView as? NSTextView)?.string = ""
    }

    @objc private func togglePreview() {
        guard current != nil else { return }
        if previewing { clearPreview() } else { previewing = true }
        layout()
        revealSelection()
    }

    private func renderPreview() {
        image.isHidden = true
        preview.isHidden = true
        guard previewing, let item = current else { return }
        if item.kind == .image && !item.isSecret {
            (preview.documentView as? NSTextView)?.string = ""
            image.image = store.image(item)
            image.isHidden = false
        } else {
            let text = preview.documentView as! NSTextView
            if item.isSecret && revealedID != item.id { text.string = item.maskedText + "\n\nPress ⌘I to reveal" }
            else {
                let full = store.fullText(item)
                text.string = full.utf8.count <= Self.previewLimit || full.count <= Self.previewLimit ? full : full.prefix(Self.previewLimit) +
                    "\n\n… The preview ends here. \(verb) uses all \(full.count.formatted()) characters."
            }
            text.scrollToBeginningOfDocument(nil)
            preview.isHidden = false
        }
    }

    @objc private func revealAction() {
        guard let item = current, item.isSecret else { return }
        revealedID = revealedID == item.id ? nil : item.id
        previewing = true
        layout()
    }

    @objc private func renameAction() {
        guard let item = current else { return }
        clearPreview()
        renaming = item
        savedQuery = search.stringValue
        search.stringValue = item.name ?? ""
        layout()
        panel.makeFirstResponder(search)
        search.currentEditor()?.selectAll(nil)
    }

    private func finishRename(save: Bool) {
        guard let item = renaming else { return }
        renaming = nil
        let name = search.stringValue
        search.stringValue = savedQuery
        if save { store.rename(item, to: name) }
        reload(keep: true)
    }

    @objc private func editAction() {
        guard let item = current, item.isTextual else { return }
        let revealed = revealedID == item.id, from = place
        close()
        editor.edit(item, revealed: revealed) { [weak self] in self?.show(at: from) }
    }

    @objc private func pinAction() {
        guard let item = current else { return }
        store.togglePin(item)
    }

    @objc private func deleteAction(_ sender: Any?) {
        let items = targets(sender)
        guard !items.isEmpty else { return }
        typedSinceDelete = false
        store.remove(items)
        guard store.canUndoRemove else { return }
        offerUndo()
    }
    private func offerUndo() {
        undoTimer?.invalidate()
        // It outlives the window: you can notice a mistake after closing history.
        let t = Timer(timeInterval: Self.undoLife, repeats: false) { [weak self] _ in
            self?.store.purgeUndo()
            if self?.isVisible == true { self?.layout(headerOnly: true) }
        }
        RunLoop.main.add(t, forMode: .common)
        undoTimer = t
        layout(headerOnly: true)
        Speech.say("Deleted. Press ⌘Z to undo.")
    }

    @objc private func undoDelete() {
        let back = store.undoRemove()
        if !store.canUndoRemove { undoTimer?.invalidate() }
        reload(keep: true)
        if let first = back.first, let i = rows.firstIndex(where: { $0 === first }) { index = i }
        revealSelection()
        announce()
    }

    // MARK: - Context menu

    @objc private func batchAction() {
        if picks.count == 1 || picks.allSatisfy(\.isTextual) { pasteAction(nil) }
        else { floatSelection(nil) }
    }

    /// A menu opened on one card works on that card, even while others are numbered.
    private func targets(_ sender: Any?) -> [ClipItem] {
        ((sender as? NSMenuItem)?.representedObject as? ClipItem).map { [$0] } ?? selectedItems
    }
    @objc private func pasteAction(_ sender: Any?) { use(targets(sender)) }
    @objc private func copyAction(_ sender: Any?) { use(targets(sender), copy: true) }
    @objc private func pasteAltAction(_ sender: Any?) { use(targets(sender), alternate: true) }
    @objc private func secretAction() {
        guard let item = current else { return }
        store.setSecret(item, !item.isSecret)
    }
    @objc private func pasteOCRAction() {
        guard let text = current?.ocrText else { return }
        close()
        if queue.isActive { queue.stop() }
        paster.pasteText(text)
    }
    @objc private func movePin(_ sender: NSMenuItem) {
        if let item = current { store.movePin(item, by: sender.tag) }
    }

    @objc private func seriesAction() {
        let items = selectedItems
        guard items.count > 1 else { return }
        close()
        queue.begin(with: items, pasteFirst: paster.canAutoPaste)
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

    /// For the numbered cards when `item` is one of them (or `whole` is set), otherwise just for `item`.
    private func contextMenu(for item: ClipItem, whole: Bool = false) -> NSMenu? {
        guard renaming == nil, let i = rows.firstIndex(where: { $0 === item }) else { return nil }
        index = i
        scrolled()
        let picked = picks.contains { $0 === item }
        let group = !previewing && !picks.isEmpty && (picked || whole) ? picks : [item]
        let menu = NSMenu()
        func add(_ title: String, _ selector: Selector, _ key: String = "",
                 _ flags: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let option = menu.addItem(withTitle: title, action: selector, keyEquivalent: key)
            option.target = self
            option.keyEquivalentModifierMask = flags
            if group.count == 1 { option.representedObject = item }
            return option
        }
        let count = group.count
        if count == 1 || group.allSatisfy(\.isTextual) {
            _ = add(count == 1 ? verb : "\(verb) Together", #selector(pasteAction), "\r", [])
            if paster.canAutoPaste { _ = add("Copy", #selector(copyAction), "c") }
        }
        if count == 1 {
            if item.kind == .rich {
                let style = Settings.shared.plainByDefault ? " with Formatting" : " as Plain Text"
                _ = add(verb + style, #selector(pasteAltAction), "\r", .option)
            }
            _ = add(previewing ? "Close Preview" : "Preview", #selector(togglePreview), " ", [])
            _ = add(item.pinned ? "Unpin" : "Pin", #selector(pinAction), "p")
            _ = add(item.name == nil ? "Name & Pin…" : "Rename…", #selector(renameAction), "r")
            if item.isTextual {
                _ = add("Edit Text…", #selector(editAction), "e")
                if item.isSecret { _ = add(revealedID == item.id ? "Hide" : "Reveal", #selector(revealAction), "i") }
                _ = add(item.isSecret ? "Stop Masking" : "Mask as Password", #selector(secretAction))
            }
            if item.kind == .image, let ocr = item.ocrText, !ocr.isEmpty {
                _ = add(verb + " Text from Image", #selector(pasteOCRAction))
            }
            if pinnedOnly && pinnedItems.count > 1 {
                if item !== pinnedItems.first { add("Move Earlier", #selector(movePin)).tag = -1 }
                if item !== pinnedItems.last { add("Move Later", #selector(movePin)).tag = 1 }
            }
        }
        menu.addItem(.separator())
        if !previewing { _ = add(picked ? "Deselect" : "Select", #selector(selectAction), "s") }
        _ = add("Keep on Screen", #selector(floatSelection), "d")
        if count > 1 { _ = add("Paste in Order", #selector(seriesAction), "\r", .shift) }
        else if store.trail.last(2, in: store.items) != nil {
            let recent = NSMenu()
            for n in 2...9 {
                guard let items = store.trail.last(n, in: store.items) else { break }
                recent.addItem(withTitle: "Last \(n) copies", action: nil, keyEquivalent: "").submenu = reviewMenu(items)
            }
            menu.addItem(withTitle: "Paste in Order", action: nil, keyEquivalent: "").submenu = recent
        }
        menu.addItem(.separator())
        _ = add("Delete", #selector(deleteAction), String(UnicodeScalar(NSBackspaceCharacter)!))
        return menu
    }

    @objc private func moreAction() {
        // One numbered card: its own menu. Several: the menu for all of them.
        let item = picks.count == 1 && rows.contains(where: { $0 === picks[0] }) ? picks[0] : current
        let menu = item.flatMap { contextMenu(for: $0, whole: picks.count > 1) } ?? NSMenu()
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        let settings = menu.addItem(withTitle: "Settings…", action: #selector(settingsAction), keyEquivalent: ",")
        settings.target = self
        menu.popUp(positioning: nil, at: .zero, in: more)
    }

    @objc private func settingsAction() {
        close()
        (NSApp.delegate as? AppDelegate)?.openSettings()
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if e.type == .flagsChanged {
            let show = flags.subtracting(.capsLock) == .command
            if numbers != show { numbers = show; scrolled() }
            return false
        }
        let field = search.currentEditor() as? NSTextView
        if field?.hasMarkedText() == true { return false }
        let code = Int(e.keyCode)
        let cmd = flags.contains(.command)
        let shift = flags.contains(.shift)
        let option = flags.contains(.option)
        let enter = code == kVK_Return || code == kVK_ANSI_KeypadEnter
        if code == kVK_Escape {
            if renaming != nil { finishRename(save: false) }
            else if previewing || !picks.isEmpty { finish() }
            else { close() }
            return true
        }
        if previewing, !preview.isHidden, let text = preview.documentView as? NSTextView,
           panel.firstResponder === text, cmd && !option && !flags.contains(.control) {
            if code == kVK_ANSI_A { text.selectAll(nil); return true }
            if code == kVK_ANSI_C {
                if text.selectedRange().length > 0 { text.copy(nil) }
                return true
            }
        }
        let restores = store.canUndoRemove && renaming == nil && (!typedSinceDelete || field?.undoManager?.canUndo != true)
        if cmd && !option && !flags.contains(.control), let field {
            switch code {
            case kVK_ANSI_A: field.selectAll(nil); return true
            case kVK_ANSI_X: field.cut(nil); return true
            case kVK_ANSI_V: field.paste(nil); return true
            case kVK_ANSI_C where field.selectedRange().length > 0 || renaming != nil: field.copy(nil); return true
            case kVK_ANSI_Z where !restores:
                if shift { field.undoManager?.redo() } else { field.undoManager?.undo() }
                return true
            default: break
            }
        }
        if renaming != nil {
            if enter { finishRename(save: true); return true }
            return false
        }
        if enter {
            if shift && picks.count > 1 && !previewing { seriesAction(); return true }
            if picks.count > 1 && !previewing { batchAction() }
            else { use(selectedItems, alternate: option) }
            return true
        }
        if code == kVK_Space && !cmd && !option && (search.stringValue.isEmpty || shift) {
            togglePreview()
            return true
        }
        if !cmd, !option, !flags.contains(.control) {
            if code == kVK_UpArrow || (code == kVK_LeftArrow && search.stringValue.isEmpty) { move(-1, extending: shift); return true }
            if code == kVK_DownArrow || (code == kVK_RightArrow && search.stringValue.isEmpty) { move(1, extending: shift); return true }
        }
        guard cmd, !option, !flags.contains(.control) else { return false }
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        if !shift, !option, let n = digits.firstIndex(of: code), rows.indices.contains(n) {
            guard !previewing else { return true }
            use([rows[n]])
            return true
        }
        if shift && code != kVK_ANSI_D { return false }
        // These work on one item. With others numbered it would be unclear which.
        if !previewing && picks.contains(where: { $0 !== current }) && [kVK_ANSI_P, kVK_ANSI_E, kVK_ANSI_R, kVK_ANSI_I].contains(code) { return true }
        switch code {
        case kVK_ANSI_F: panel.makeFirstResponder(search); search.currentEditor()?.selectAll(nil)
        case kVK_ANSI_D: if shift { floatRecent() } else { floatSelection(nil) }
        case kVK_ANSI_P: pinAction()
        case kVK_ANSI_R: renameAction()
        case kVK_ANSI_E: editAction()
        case kVK_ANSI_I: revealAction()
        case kVK_ANSI_S: selectAction()
        case kVK_ANSI_T: moreAction()
        case kVK_ANSI_Comma: settingsAction()
        // In the search field ⌘⌫ deletes the typed text; only with nothing left of the caret does it delete clips.
        case kVK_Delete where field.map { $0.selectedRange() == NSRange(location: 0, length: 0) } ?? true: deleteAction(nil)
        case kVK_ANSI_C where (field?.selectedRange().length ?? 0) == 0: copyAction(nil)
        case kVK_ANSI_Z where restores && !shift: undoDelete()
        case kVK_ANSI_W: close()
        default: return false
        }
        return true
    }

    #if DEBUG
    private var samplePrefix = ""

    func debugSnapshots(prefix: String, board: NSPasteboard) {
        samplePrefix = prefix
        func shot(_ suffix: String) { surface.writeSample(prefix + suffix + ".png") }
        shot("")
        togglePreview()
        shot("-preview")
        togglePreview()
        togglePins()
        shot("-pinned")
        togglePins()
        search.stringValue = "cover"
        reload(keep: false)
        shot("-search")
        precondition(rows.count == 2 && board != .general && !paster.canAutoPaste)
        func key(_ code: Int, _ flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "",
                charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(code))!
            panel.sendEvent(event)
        }
        key(kVK_DownArrow)
        let link = rows[1].text
        key(kVK_Return)
        precondition(board.string(forType: .string) == link)
        show(takeFocus: false)
        let second = rows[1].text
        key(kVK_ANSI_2, .command)
        precondition(board.string(forType: .string) == second)
        for _ in 0..<2 {
            show(takeFocus: false)
            let first = rows[0].text
            let change = board.changeCount
            tiles[0]!.performClick(nil)
            precondition(board.changeCount != change && board.string(forType: .string) == first)
        }
        show(takeFocus: false)
        let pin = pinnedItems[0].text
        chips[0].performClick(nil)
        precondition(board.string(forType: .string) == pin)
        show(takeFocus: false)
        select(1, flags: .command)
        select(0, flags: .command)
        select(0, flags: .command)
        precondition(index == 1 && batch.isHidden)
        select(0, flags: .command)
        precondition(!batch.isHidden)
        key(kVK_Space)
        precondition(previewing && batch.isHidden && selectedItems.count == 1, "a preview is about the item you see")
        key(kVK_Space)
        precondition(!previewing && !batch.isHidden && picks.count == 2)
        precondition(!series.isHidden && series.frame.maxX <= batch.frame.minX, "Paste in Order sits next to Together")
        shot("-multiple")
        let combined = rows[1].text + "\n" + rows[0].text
        batch.performClick(nil)
        precondition(board.string(forType: .string) == combined)
        show(takeFocus: false)
        move(rows.count - 1)
        precondition(tiles[index] != nil)
        move(rows.firstIndex(where: { $0.isSecret })! - index)
        key(kVK_Space)
        let text = preview.documentView as! NSTextView
        precondition(!text.string.contains(current!.text))
        let before = board.changeCount
        key(kVK_ANSI_1, .command)
        precondition(previewing && board.changeCount == before)
        precondition(panel.makeFirstResponder(text))
        key(kVK_ANSI_A, .command)
        precondition(text.selectedRange().length == (text.string as NSString).length)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        key(kVK_ANSI_C, .command)
        precondition(previewing && board.changeCount == before)
        key(kVK_ANSI_I, .command)
        precondition(text.string == current!.text)
        key(kVK_RightArrow)
        precondition(revealedID == nil)
        key(kVK_Escape)
        search.stringValue = "unmatched-search-5429"
        reload(keep: false)
        precondition(rows.isEmpty && !empty.isHidden)
        checkSelection({ key($0, $1) }, shot)
        print("History interactions passed")
        search.stringValue = ""
        reload(keep: false)
        print("Visible items:", tiles.values.filter { scroll.contentView.bounds.contains($0.frame) }.count)
    }

    /// Choosing several cards, and nothing getting lost on the way.
    private func checkSelection(_ key: (Int, NSEvent.ModifierFlags) -> Void, _ shot: (String) -> Void) {
        func type(_ s: String) {
            search.stringValue = s
            controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        var said = ""
        Speech.heard = { said = $0 }
        defer { Speech.heard = nil }
        show(takeFocus: false)
        key(kVK_RightArrow, .shift)
        key(kVK_RightArrow, .shift)
        precondition(picks.map(\.id) == rows.prefix(3).map(\.id), "Shift-arrow selects")
        precondition(said.contains("number 3 of 3") && said.contains("from"), "VoiceOver hears the card and its number")
        key(kVK_LeftArrow, .shift)
        precondition(picks.count == 2, "going back deselects")
        key(kVK_RightArrow, [])
        key(kVK_RightArrow, [])
        precondition(picks.count == 2 && index == 3, "an arrow keeps the selection")
        type("cover")
        precondition(picks.count == 2 && rows.count == 2, "searching keeps the selection")
        key(kVK_ANSI_S, .command)
        precondition(picks.count == 3 && batch.title.contains("3"), "items from different searches add up")
        key(kVK_DownArrow, [])
        shot("-selecting")
        precondition(batch.title.hasSuffix("3 Together") && !series.isHidden)
        let menu = contextMenu(for: rows[1])!
        precondition(picks.count == 3 && menu.items.contains { $0.title == "Select" }, "a menu on another card keeps the selection")
        let delete = menu.items.first { $0.title == "Delete" }!
        precondition(targets(delete).map(\.id) == [rows[1].id] && selectedItems.count == 3, "and works on that card alone")
        let x = pins.frame.minX
        key(kVK_Escape, [])
        type("")
        precondition(picks.isEmpty && pins.frame.minX == x, "Pinned stays put while you type")
        key(kVK_ANSI_S, .command)
        precondition(picks.count == 1 && batch.isHidden, "one card under the cursor needs no button")
        type("cover")
        precondition(!batch.isHidden && series.isHidden && batch.title.hasSuffix("1 Selected") && selectedItems[0] !== current,
                     "you can see that Return works on the card you picked, not on this one")
        key(kVK_Escape, [])
        type("")

        show(takeFocus: false)
        move(rows.firstIndex { $0.pinned }!)
        let pin = current!, pinned = store.pins.count
        deleteAction(nil)
        reload(keep: true)   // a visible window does this by itself
        precondition(store.pins.count == pinned - 1 && !undo.isHidden && undo.frame.minY > scroll.frame.maxY, "Undo sits above the cards")
        shot("-undo")
        close()
        show(takeFocus: false)
        precondition(!undo.isHidden, "Undo outlives the window")
        key(kVK_ANSI_Z, .command)
        precondition(store.pins.count == pinned && current === pin && undo.isHidden)

        type("cover")
        key(kVK_DownArrow, [])
        let from = place, edited = current
        close()
        show(at: from, takeFocus: false)
        precondition(search.stringValue == "cover" && index == 1 && current === edited, "the editor returns to the same card and search")
        type("")
        move(rows.firstIndex { $0 === pin }!)

        renameAction()
        search.stringValue = "Kept name"
        keepTypedName()
        precondition(pin.name == "Kept name", "clicking elsewhere keeps the name")
        close()

        let board = NSPasteboard(name: .init("dev.local.clipstack.long.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.setString(String(repeating: "0123456789", count: 3_000), forType: .string)
        let long = store.add(PasteboardMonitor.read(board, source: nil)!)!
        show(takeFocus: false)
        precondition(current === long)
        togglePreview()
        precondition((preview.documentView as! NSTextView).string.count == 30_000, "the preview shows all of a long text")
        close()
        store.remove(long)
        store.purgeUndo()
        show(takeFocus: false)

        let secret = store.items.first { $0.isSecret && $0.name == nil }!
        precondition(!secret.spoken().contains(secret.text), "VoiceOver doesn't read hidden text")
        editor.check(secret, path: samplePrefix + "-editor.png")
        search.stringValue = "unmatched"
        reload(keep: false)
        shot("-nomatch")
        precondition(!more.isHidden, "Settings stay reachable from an empty window")
    }
    #endif
}
