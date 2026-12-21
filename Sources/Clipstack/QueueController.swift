import AppKit

/// "Copy A, B, C → each ⌘V pastes the next one."
///
/// While the queue has items, a keyboard event tap sees ⌘V *before* the target app does,
/// swaps the pasteboard to the next item synchronously and lets the keystroke through.
/// No timers, so no "pasted the previous item" races. The tap exists only while the queue is on.
final class QueueController {
    static var shared: QueueController!

    private(set) var items: [ClipItem] = []
    private(set) var cursor = 0
    private(set) var isActive = false

    private let paster: Paster
    var isPanelKey: () -> Bool = { false }
    var onChange: () -> Void = {}

    private var generation = UUID()
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var idleWork: DispatchWorkItem?
    private var pasteKey: CGKeyCode = 9
    static let idleTimeout: TimeInterval = 10 * 60

    init(paster: Paster) { self.paster = paster }

    var remaining: Int { max(0, items.count - cursor) }

    var statusText: String {
        items.isEmpty ? "0" : "\(cursor)/\(items.count)"
    }

    // MARK: - Commands

    func toggle() {
        if isActive {
            stop()
            HUD.show("Queue cancelled")
        } else {
            begin(with: [])
        }
    }

    /// Starts the queue, optionally pre-filled from history. With `pasteFirst` the first item
    /// is pasted right away and the rest follow on each ⌘V.
    func begin(with preset: [ClipItem], pasteFirst: Bool = false) {
        guard Paster.isTrusted else {
            HUD.show("The queue needs Accessibility access", detail: "Settings will open — turn on Pastefin", duration: 3)
            Paster.requestAccessibility()
            return
        }
        guard installTap() else {
            HUD.show("Couldn’t start the queue", detail: "Check Accessibility access for Pastefin", duration: 3)
            return
        }
        generation = UUID()
        items = preset
        cursor = 0
        isActive = true
        touch()
        if pasteFirst, !preset.isEmpty {
            paster.write(items[0], plain: Settings.shared.plainByDefault)
            cursor = 1
            let started = generation
            paster.schedulePaste(stillValid: { [weak self] in
                self?.generation == started && self?.cursor == 1
            }, cancelled: { [weak self] in self?.stop() })
            if items.count > 1 {
                HUD.show("Pasted 1 of \(items.count)", detail: "Next ⌘V: " + items[1].safeTitle, duration: 2)
                onChange()
            } else {
                stop()
            }
            return
        } else if preset.isEmpty {
            let cancel = Settings.shared.queueHotKey.map { "\($0.display) to cancel" } ?? "Cancel from the Pastefin menu"
            HUD.show("Queue: copy things in order", detail: "Then each ⌘V pastes the next · " + cancel, duration: 2.6)
        } else {
            HUD.show("\(preset.count) in queue", detail: "Each ⌘V pastes the next", duration: 2.2)
        }
        onChange()
    }

    func skip() {
        guard isActive, remaining > 0 else { return }
        cursor += 1
        if remaining == 0 { stop(); HUD.show("Queue finished"); return }
        touch()
        onChange()
        HUD.show("Skipped", detail: "Next ⌘V: " + items[cursor].listTitle)
    }

    func rewind() {
        guard isActive, cursor > 0 else { return }
        cursor -= 1
        touch()
        onChange()
        HUD.show("Back one item", detail: "Next ⌘V: " + items[cursor].listTitle)
    }

    private var lastCapture = Date.distantPast

    func stop() {
        isActive = false
        items = []
        cursor = 0
        idleWork?.cancel()
        // Never tear the tap down from inside its own callback.
        DispatchQueue.main.async { [weak self] in self?.removeTap() }
        onChange()
    }

    /// Monitor callback: a new copy happened.
    func captured(_ item: ClipItem) {
        guard isActive else { return }
        // A quick double ⌘C of the same thing is one entry; copying it again later is a deliberate repeat.
        let now = Date()
        defer { lastCapture = now }
        if Settings.shared.doubleCopyPins && items.count > cursor && items.last === item
            && now.timeIntervalSince(lastCapture) < DoubleCopyDetector.window { return }
        items.append(item)
        touch()
        HUD.show("In queue: \(remaining)", detail: item.safeTitle, duration: 1.1)
        onChange()
    }

    // MARK: - ⌘V handling (called from the event tap, on the main run loop)

    fileprivate func handleCommandV() {
        guard isActive, cursor < items.count, !isPanelKey() else { return }
        let item = items[cursor]
        paster.write(item, plain: Settings.shared.plainByDefault)
        cursor += 1
        touch()
        if cursor >= items.count {
            let n = items.count
            stop()
            HUD.show("Queue done ✓", detail: "\(n) pasted", duration: 1.4)
        } else {
            HUD.show("Pasted \(cursor) of \(items.count)", detail: "Next: " + items[cursor].safeTitle, duration: 1.4)
            onChange()
        }
    }

    private func touch() {
        idleWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.isActive else { return }
            self.stop()
            HUD.show("Queue reset", detail: "No activity for 10 minutes", duration: 2)
        }
        idleWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleTimeout, execute: w)
    }

    // MARK: - Event tap

    fileprivate func matches(_ event: CGEvent) -> Bool {
        guard event.getIntegerValueField(.eventSourceUserData) != Paster.syntheticMarker,
              event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
              CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)) == pasteKey else { return false }
        let f = event.flags
        // Our own history hotkey (⇧⌘V by default) is not a paste.
        let hk = Settings.shared.historyHotKey
        if HotKeySpec.carbonModifiers(from: NSEvent.ModifierFlags(rawValue: UInt(f.rawValue))) == hk.modifiers,
           CGKeyCode(hk.keyCode) == CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)) { return false }
        return f.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]) == .maskCommand
    }

    fileprivate func reenableTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    #if !STORE
    private func installTap() -> Bool {
        pasteKey = KeyNames.pasteKeyCode
        if tap != nil { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: queueTapCallback, userInfo: nil) else { return false }
        tap = t
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        tapSource = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    #else
    private func installTap() -> Bool { false }
    #endif
    private func removeTap() {
        guard !isActive else { return }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
    }
}

private func queueTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                              refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let q = QueueController.shared else { return Unmanaged.passUnretained(event) }
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        q.reenableTap()
    } else if type == .keyDown, q.matches(event) {
        q.handleCommandV()   // pasteboard is swapped before the app receives ⌘V
    }
    return Unmanaged.passUnretained(event)
}
