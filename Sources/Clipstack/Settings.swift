import AppKit
import Carbon

struct HotKeySpec: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32   // Carbon modifier mask (cmdKey, controlKey, optionKey, shiftKey)

    var display: String { modifiersDisplay + KeyNames.name(for: keyCode) }

    var modifiersDisplay: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        if modifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        return f
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }
}

final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard

    /// Only the login is persisted. GitHub CLI manages the credentials.
    var updateLogin: String? {
        get { d.string(forKey: "updateGitHubLogin") }
        set { d.set(newValue, forKey: "updateGitHubLogin") }
    }

    static let defaultIgnored = [
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.lastpass.LastPass",
        "com.dashlane.dashlanephonefinal",
        "in.sinew.Enpass-Desktop",
    ]

    /// Unpinned items are forgotten this many days after they were last copied or used. 0 = never.
    var forgetAfterDays: Int {
        get { d.object(forKey: "forgetAfterDays") as? Int ?? 7 }
        set { d.set(newValue, forKey: "forgetAfterDays") }
    }

    /// ⌘C twice in a row pins what you copied.
    /// Off: every copy goes into history. On: only copies made with the save shortcut
    /// (or Save Clipboard in the menu) do; ⌘C stays an ordinary clipboard.
    var recordOnlyWithShortcut: Bool {
        get { d.bool(forKey: "recordOnlyWithShortcut") }
        set { d.set(newValue, forKey: "recordOnlyWithShortcut") }
    }
    var saveHotKey: HotKeySpec {
        get { load("saveHotKey") ?? HotKeySpec(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(cmdKey | shiftKey)) }
        set { save(newValue, "saveHotKey") }
    }

    var doubleCopyPins: Bool {
        get { d.object(forKey: "doubleCopyPins") as? Bool ?? true }
        set { d.set(newValue, forKey: "doubleCopyPins") }
    }

    var skipSecrets: Bool {
        get { d.bool(forKey: "skipSecrets") }
        set { d.set(newValue, forKey: "skipSecrets") }
    }

    var diskLimitMB: Int {
        get { d.integer(forKey: "diskLimitMB") }
        set { d.set(newValue, forKey: "diskLimitMB") }
    }

    var historyLimit: Int {
        get { d.object(forKey: "historyLimit") as? Int ?? 300 }
        set { d.set(newValue, forKey: "historyLimit") }
    }
    var autoPaste: Bool {
        get { d.object(forKey: "autoPaste") as? Bool ?? true }
        set { d.set(newValue, forKey: "autoPaste") }
    }
    var plainByDefault: Bool {
        get { d.object(forKey: "plainByDefault") as? Bool ?? true }
        set { d.set(newValue, forKey: "plainByDefault") }
    }
    /// After pasting from history, put back what was on the clipboard before.
    var restoreClipboard: Bool {
        get { d.bool(forKey: "restoreClipboard") }
        set { d.set(newValue, forKey: "restoreClipboard") }
    }
    var ignoredBundleIDs: [String] {
        get { d.stringArray(forKey: "ignoredBundleIDs") ?? Self.defaultIgnored }
        set { d.set(newValue, forKey: "ignoredBundleIDs") }
    }
    var recordingConsent: Bool? {
        get { d.object(forKey: "recordingConsentV2") as? Bool }
        set { d.set(newValue, forKey: "recordingConsentV2") }
    }
    var historyHotKey: HotKeySpec {
        get { load("historyHotKey") ?? HotKeySpec(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | shiftKey)) }
        set { save(newValue, "historyHotKey") }
    }
    /// Optional and unset by default: copying never needs arming, and a global shortcut
    /// shouldn't take a common key combination nobody asked for.
    var queueHotKey: HotKeySpec? {
        get { load("queueHotKey") }
        set { if let newValue { save(newValue, "queueHotKey") } else { d.removeObject(forKey: "queueHotKey") } }
    }

    private func load(_ key: String) -> HotKeySpec? {
        guard let data = d.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(HotKeySpec.self, from: data)
    }
    private func save(_ v: HotKeySpec, _ key: String) {
        d.set(try? JSONEncoder().encode(v), forKey: key)
    }
}

/// Layout-independent names for key codes (we always show Latin labels, like macOS menus do).
enum KeyNames {
    static let table: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
        kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
        kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫",
        kVK_ANSI_Grave: "`", kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[",
        kVK_ANSI_RightBracket: "]", kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",",
        kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/", kVK_ANSI_Backslash: "\\",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
    static func name(for code: UInt32) -> String { table[Int(code)] ?? "#\(code)" }

    /// The key code that types "v" in the current ASCII-capable layout (handles Dvorak/Colemak).
    /// Russian and other non-Latin layouts fall back to their Latin companion, which is what ⌘-shortcuts use.
    static func keyCode(for char: Character, fallback: CGKeyCode) -> CGKeyCode {
        guard let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return fallback }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        let target = String(char).lowercased()
        return data.withUnsafeBytes { raw -> CGKeyCode in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return fallback }
            for code in 0..<128 {
                var dead: UInt32 = 0
                var len = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let err = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                         OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
                if err == noErr, len > 0, String(utf16CodeUnits: chars, count: len) == target {
                    return CGKeyCode(code)
                }
            }
            return fallback
        }
    }

    static var pasteKeyCode: CGKeyCode { keyCode(for: "v", fallback: CGKeyCode(kVK_ANSI_V)) }
    static var copyKeyCode: CGKeyCode { keyCode(for: "c", fallback: CGKeyCode(kVK_ANSI_C)) }
}
