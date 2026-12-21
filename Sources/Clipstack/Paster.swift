import AppKit

/// Snapshot before the non-activating history panel takes keyboard focus.
struct PasteTarget: Equatable {
    let pid: pid_t
    /// The app's front document window. Nil when it has none, e.g. the Finder desktop,
    /// a launcher panel or a menu bar popover: those are still valid targets.
    let window: CGWindowID?

    static var current: Self? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { return nil }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let front = list.first {
            $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0
        }
        return Self(pid: pid, window: front?[kCGWindowNumber as String] as? CGWindowID)
    }

    func permits(_ active: Self?, expected: Int, actual: Int) -> Bool {
        active == self && expected == actual
    }
}

/// Writes items back to the pasteboard and (when allowed) presses ⌘V for the user.
final class Paster {
    /// Stamped on our synthetic ⌘V so the queue's event tap ignores it.
    static let syntheticMarker: Int64 = 0x436C_6970

    var target: PasteTarget?
    private let store: HistoryStore
    private let monitor: PasteboardMonitor

    init(store: HistoryStore, monitor: PasteboardMonitor) {
        self.store = store
        self.monitor = monitor
    }

    #if !STORE
    static var isTrusted: Bool { AXIsProcessTrusted() }
    #else
    static var isTrusted: Bool { false }
    #endif
    var canAutoPaste: Bool { monitor.pb == .general && Settings.shared.autoPaste && Self.isTrusted }
    /// Auto-paste needs somewhere to paste. Without a target (Pastefin itself was in front)
    /// the item just stays on the clipboard.
    private var willAutoPaste: Bool { canAutoPaste && target != nil }
    private var pendingRestore: (change: Int, items: [NSPasteboardItem])?

    /// Puts the item on the pasteboard with all its original formats (or only plain text).
    func write(_ item: ClipItem, plain: Bool) {
        // Copying or pasting it again counts as use, so short memory keeps it.
        store.markUsed(item)
        let isText = item.kind == .text || item.kind == .rich || item.kind == .link
        if (plain && isText) || item.reps.isEmpty {
            writeText(store.fullText(item), sensitive: item.isSecret)
            return
        }
        var byIndex: [Int: NSPasteboardItem] = [:]
        for rep in item.reps {
            guard let d = store.data(item, rep) else { continue }
            let pbi = byIndex[rep.item] ?? NSPasteboardItem()
            pbi.setData(d, forType: NSPasteboard.PasteboardType(rep.type))
            byIndex[rep.item] = pbi
        }
        let pbItems = byIndex.keys.sorted().compactMap { byIndex[$0] }
        if pbItems.isEmpty { writeText(store.fullText(item), sensitive: item.isSecret); return }
        put(pbItems, sensitive: item.isSecret)
    }

    func writeText(_ s: String, sensitive: Bool = false) {
        let pbi = NSPasteboardItem()
        pbi.setString(s, forType: .string)
        put([pbi], sensitive: sensitive || ClipItem.sensitiveText(s))
    }

    /// Secrets go out the way password managers write them: marked concealed and kept
    /// on this Mac, so other clipboard tools and Universal Clipboard leave them alone.
    private func put(_ items: [NSPasteboardItem], sensitive: Bool) {
        items[0].setData(Data(), forType: PasteboardMonitor.ownMarker)
        if sensitive { items[0].setData(Data(), forType: Self.concealed) }
        let pb = monitor.pb
        if sensitive { pb.prepareForNewContents(with: .currentHostOnly) } else { pb.clearContents() }
        pb.writeObjects(items)
        monitor.noteOwnWrite()
    }

    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    /// Write, then paste into the frontmost app, or tell the user to press ⌘V.
    func paste(_ item: ClipItem, plain: Bool) {
        // No reordering: positions stay put, so pasting several in a row (⌘3, ⌘2, ⌘1) stays predictable.
        let previous = snapshotForRestore(sensitive: item.isSecret)
        write(item, plain: plain)
        finishPaste(restoring: previous)
    }

    func pasteText(_ s: String, sensitive: Bool = false) {
        let previous = snapshotForRestore(sensitive: sensitive || ClipItem.sensitiveText(s))
        writeText(s)
        finishPaste(restoring: previous)
    }

    /// What was on the clipboard before a paste from history, to put it back afterwards.
    private func snapshotForRestore(sensitive: Bool) -> [NSPasteboardItem]? {
        guard willAutoPaste, sensitive || Settings.shared.restoreClipboard else { return nil }
        if let pendingRestore, pendingRestore.change == monitor.pb.changeCount { return pendingRestore.items }
        guard let items = monitor.pb.pasteboardItems else { return [] }
        var out: [NSPasteboardItem] = []
        var total = 0
        for it in items {
            let copy = NSPasteboardItem()
            for t in it.types {
                if t.rawValue.hasPrefix("com.apple.pasteboard.promised") { continue }
                if PasteboardMonitor.skippedPrefixes.contains(where: { t.rawValue.hasPrefix($0) }) { continue }
                guard let d = it.data(forType: t) else { continue }
                total += d.count
                if total >= PasteboardMonitor.maxItemBytes { return sensitive ? [] : nil }
                copy.setData(d, forType: t)
            }
            out.append(copy)
        }
        return total > 0 ? out : []
    }

    private func finishPaste(restoring previous: [NSPasteboardItem]? = nil) {
        guard monitor.pb == .general else { return }
        if willAutoPaste {
            let ours = monitor.pb.changeCount
            pendingRestore = previous.map { (ours, $0) }
            // Let our panel give the key window back to the target app first.
            // If the paste can't go ahead, keep the item on the clipboard for a manual ⌘V.
            schedulePaste(cancelled: { [weak self] in
                if self?.pendingRestore?.change == ours { self?.pendingRestore = nil }
            })
            if let previous {
                // Give slow apps time to read the pasted item, then put back what you had copied —
                // unless something new was copied meanwhile.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    guard let self, self.pendingRestore?.change == ours else { return }
                    self.pendingRestore = nil
                    let pb = self.monitor.pb
                    guard pb.changeCount == ours else { return }
                    previous.first?.setData(Data(), forType: PasteboardMonitor.ownMarker)
                    pb.clearContents()
                    if !previous.isEmpty { pb.writeObjects(previous) }
                    self.monitor.noteOwnWrite()
                }
            }
        } else if Settings.shared.autoPaste && !Self.isTrusted {
            HUD.show("Copied — press ⌘V", detail: "Allow Accessibility for auto-paste")
        } else {
            HUD.show("Copied — press ⌘V")
        }
    }

    func schedulePaste(stillValid: @escaping () -> Bool = { true }, cancelled: @escaping () -> Void = {}) {
        let expected = monitor.pb.changeCount
        let destination = target
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            guard stillValid() else { return }
            let pb = self.monitor.pb
            guard let destination, destination.permits(PasteTarget.current, expected: expected, actual: pb.changeCount),
                  pb.types?.contains(PasteboardMonitor.ownMarker) == true else {
                cancelled()
                HUD.show("Copied — press ⌘V", detail: "The active window or clipboard changed")
                return
            }
            Self.pressCommandV(to: destination.pid)
        }
    }

    #if !STORE
    private static func pressCommandV(to pid: pid_t) { pressCommand(KeyNames.pasteKeyCode, to: pid) }
    /// The save shortcut: copy the selection in the front app, so it can be recorded.
    static func pressCommandC(to pid: pid_t) { pressCommand(KeyNames.copyKeyCode, to: pid) }

    private static func pressCommand(_ key: CGKeyCode, to pid: pid_t) {
        // A private event source: modifiers the user still holds (e.g. ⌘ from ⌘1, ⇧ from ⇧⌘C) don't leak in.
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down) else { continue }
            e.flags = .maskCommand
            e.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            e.postToPid(pid)
        }
    }

    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    #else
    private static func pressCommandV(to pid: pid_t) {}
    static func pressCommandC(to pid: pid_t) {}
    static func requestAccessibility() {}
    #endif

}
