import AppKit
import Carbon

/// Global hotkeys via Carbon: no permissions needed, and they match physical keys,
/// so they keep working when the Russian layout is active.
final class HotKeys {
    static let shared = HotKeys()
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: () -> Void] = [:]
    private var installed = false

    /// Returns false if the combination is taken by another app.
    @discardableResult
    func register(id: UInt32, _ spec: HotKeySpec, action: @escaping () -> Void) -> Bool {
        installHandler()
        unregister(id: id)
        actions[id] = action
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x434C_5053), id: id) // 'CLPS'
        let status = RegisterEventHotKey(spec.keyCode, spec.modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs[id] = ref; return true }
        return false
    }

    func unregister(id: UInt32) {
        if let r = refs.removeValue(forKey: id) { UnregisterEventHotKey(r) }
    }

    func unregisterAll() { for id in Array(refs.keys) { unregister(id: id) } }

    fileprivate func fire(_ id: UInt32) { actions[id]?() }

    private func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            DispatchQueue.main.async { HotKeys.shared.fire(hk.id) }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
