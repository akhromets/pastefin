import AppKit

/// Snapshot before the non-activating history panel takes keyboard focus.
struct PasteTarget: Equatable {
    let pid: pid_t
    let window: CGWindowID

    static var current: Self? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid(),
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let front = list.first(where: {
                  $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0
              }), let window = front[kCGWindowNumber as String] as? CGWindowID else { return nil }
        return Self(pid: pid, window: window)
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
    private var pendingRestore: (change: Int, items: [NSPasteboardItem])?

    /// Puts the item on the pasteboard with all its original formats (or only plain text).
    func write(_ item: ClipItem, plain: Bool) {
        let isText = item.kind == .text || item.kind == .rich || item.kind == .link
        if (plain && isText) || item.reps.isEmpty {
            writeText(store.fullText(item))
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
        if pbItems.isEmpty { writeText(store.fullText(item)); return }
        pbItems[0].setData(Data(), forType: PasteboardMonitor.ownMarker)
        let pb = monitor.pb
        pb.clearContents()
        pb.writeObjects(pbItems)
        monitor.noteOwnWrite()
    }

    func writeText(_ s: String) {
        let pbi = NSPasteboardItem()
        pbi.setString(s, forType: .string)
        pbi.setData(Data(), forType: PasteboardMonitor.ownMarker)
        let pb = monitor.pb
        pb.clearContents()
        pb.writeObjects([pbi])
        monitor.noteOwnWrite()
    }

    /// Write, then paste into the frontmost app, or tell the user to press ⌘V.
    func paste(_ item: ClipItem, plain: Bool) {
        // No reordering: positions stay put, so pasting several in a row (⌘3, ⌘2, ⌘1) stays predictable.
        let previous = snapshotForRestore(sensitive: item.isSecret)
        write(item, plain: plain)
        store.markUsed(item)
        finishPaste(restoring: previous)
    }

    func pasteText(_ s: String, sensitive: Bool = false) {
        let previous = snapshotForRestore(sensitive: sensitive || ClipItem.sensitiveText(s))
        writeText(s)
        finishPaste(restoring: previous)
    }

    /// What was on the clipboard before a paste from history, to put it back afterwards.
    private func snapshotForRestore(sensitive: Bool) -> [NSPasteboardItem]? {
        guard canAutoPaste, sensitive || Settings.shared.restoreClipboard else { return nil }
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
        if canAutoPaste {
            let ours = monitor.pb.changeCount
            pendingRestore = previous.map { (ours, $0) }
            // Let our panel give the key window back to the target app first.
            schedulePaste()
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
        } else if Settings.shared.autoPaste {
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
                HUD.show("Paste cancelled", detail: "The active window or clipboard changed")
                return
            }
            Self.pressCommandV(to: destination.pid)
        }
    }

    #if !STORE
    private static func pressCommandV(to pid: pid_t) {
        // A private event source: modifiers the user still holds (e.g. ⌘ from ⌘1) don't leak in.
        let src = CGEventSource(stateID: .privateState)
        let key = KeyNames.pasteKeyCode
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
    static func requestAccessibility() {}
    #endif

}
