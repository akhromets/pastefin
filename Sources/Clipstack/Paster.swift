import AppKit

/// Writes items back to the pasteboard and (when allowed) presses ⌘V for the user.
final class Paster {
    /// Stamped on our synthetic ⌘V so the queue's event tap ignores it.
    static let syntheticMarker: Int64 = 0x436C_6970

    private let store: HistoryStore
    private let monitor: PasteboardMonitor

    init(store: HistoryStore, monitor: PasteboardMonitor) {
        self.store = store
        self.monitor = monitor
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }
    var canAutoPaste: Bool { Settings.shared.autoPaste && Self.isTrusted }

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
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(pbItems)
        monitor.noteOwnWrite()
    }

    func writeText(_ s: String) {
        let pbi = NSPasteboardItem()
        pbi.setString(s, forType: .string)
        pbi.setData(Data(), forType: PasteboardMonitor.ownMarker)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([pbi])
        monitor.noteOwnWrite()
    }

    /// Write, then paste into the frontmost app, or tell the user to press ⌘V.
    func paste(_ item: ClipItem, plain: Bool) {
        // No reordering: positions stay put, so pasting several in a row (⌘3, ⌘2, ⌘1) stays predictable.
        let previous = snapshotForRestore()
        write(item, plain: plain)
        store.markUsed(item)
        finishPaste(restoring: previous)
    }

    func pasteText(_ s: String) {
        let previous = snapshotForRestore()
        writeText(s)
        finishPaste(restoring: previous)
    }

    /// What was on the clipboard before a paste from history, to put it back afterwards.
    private func snapshotForRestore() -> [NSPasteboardItem]? {
        guard canAutoPaste, Settings.shared.restoreClipboard, let items = NSPasteboard.general.pasteboardItems else { return nil }
        var out: [NSPasteboardItem] = []
        var total = 0
        for it in items {
            let copy = NSPasteboardItem()
            for t in it.types {
                if t.rawValue.hasPrefix("com.apple.pasteboard.promised") { continue }
                if PasteboardMonitor.skippedPrefixes.contains(where: { t.rawValue.hasPrefix($0) }) { continue }
                guard let d = it.data(forType: t) else { continue }
                total += d.count
                copy.setData(d, forType: t)
            }
            out.append(copy)
        }
        return total > 0 && total < PasteboardMonitor.maxItemBytes ? out : nil
    }

    private func finishPaste(restoring previous: [NSPasteboardItem]? = nil) {
        if canAutoPaste {
            let ours = NSPasteboard.general.changeCount
            // Let our panel give the key window back to the target app first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { Self.pressCommandV() }
            if let previous {
                // Give slow apps time to read the pasted item, then put back what you had copied —
                // unless something new was copied meanwhile.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    let pb = NSPasteboard.general
                    guard pb.changeCount == ours, let self else { return }
                    previous.first?.setData(Data(), forType: PasteboardMonitor.ownMarker)
                    pb.clearContents()
                    pb.writeObjects(previous)
                    self.monitor.noteOwnWrite()
                }
            }
        } else if Settings.shared.autoPaste {
            HUD.show("Copied — press ⌘V", detail: "Allow Accessibility for auto-paste")
        } else {
            HUD.show("Copied — press ⌘V")
        }
    }

    static func pressCommandV() {
        // A private event source: modifiers the user still holds (e.g. ⌘ from ⌘1) don't leak in.
        let src = CGEventSource(stateID: .privateState)
        let key = KeyNames.pasteKeyCode
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down) else { continue }
            e.flags = .maskCommand
            e.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            e.post(tap: .cghidEventTap)
        }
    }

    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
