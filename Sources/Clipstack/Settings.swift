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
    static let shared = Settings(inMemory: isTestRun)

    /// Self-tests and UI snapshots keep preferences in memory. They start from the defaults
    /// and never change yours, even when run from the installed app.
    static var isTestRun: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["CLIPSTACK_SNAPSHOT"] != nil { return true }
        #endif
        return CommandLine.arguments.contains("--selftest")
    }

    private let inMemory: Bool
    private var memory: [String: Any] = [:]

    init(inMemory: Bool) { self.inMemory = inMemory }

    private func value(_ key: String) -> Any? {
        inMemory ? memory[key] : UserDefaults.standard.object(forKey: key)
    }
    private func set(_ new: Any?, _ key: String) {
        if inMemory { memory[key] = new } else { UserDefaults.standard.set(new, forKey: key) }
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
        get { value("forgetAfterDays") as? Int ?? 7 }
        set { set(newValue, "forgetAfterDays") }
    }

    /// Off: every copy goes into history. On: only copies made with the save shortcut
    /// (or Save Clipboard in the menu) do; ⌘C stays an ordinary clipboard.
    var recordOnlyWithShortcut: Bool {
        get { value("recordOnlyWithShortcut") as? Bool ?? false }
        set { set(newValue, "recordOnlyWithShortcut") }
    }
    var saveHotKey: HotKeySpec {
        get { load("saveHotKey") ?? HotKeySpec(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(cmdKey | shiftKey)) }
        set { save(newValue, "saveHotKey") }
    }

    /// ⌘C twice in a row pins what you copied.
    var doubleCopyPins: Bool {
        get { value("doubleCopyPins") as? Bool ?? true }
        set { set(newValue, "doubleCopyPins") }
    }

    var skipSecrets: Bool {
        get { value("skipSecrets") as? Bool ?? false }
        set { set(newValue, "skipSecrets") }
    }

    /// Unpinned clipboard data kept on disk. 0 = unlimited.
    var diskLimitMB: Int {
        get { value("diskLimitMB") as? Int ?? 0 }
        set { set(newValue, "diskLimitMB") }
    }

    var historyLimit: Int {
        get { value("historyLimit") as? Int ?? 300 }
        set { set(newValue, "historyLimit") }
    }
    var autoPaste: Bool {
        get { value("autoPaste") as? Bool ?? true }
        set { set(newValue, "autoPaste") }
    }
    var plainByDefault: Bool {
        get { value("plainByDefault") as? Bool ?? true }
        set { set(newValue, "plainByDefault") }
    }
    /// After pasting from history, put back what was on the clipboard before.
    var restoreClipboard: Bool {
        get { value("restoreClipboard") as? Bool ?? false }
        set { set(newValue, "restoreClipboard") }
    }
    var ignoredBundleIDs: [String] {
        get { value("ignoredBundleIDs") as? [String] ?? Self.defaultIgnored }
        set { set(newValue, "ignoredBundleIDs") }
    }
    var recordingConsent: Bool? {
        get { value("recordingConsentV2") as? Bool }
        set { set(newValue, "recordingConsentV2") }
    }
    var historyHotKey: HotKeySpec {
        get { load("historyHotKey") ?? HotKeySpec(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | shiftKey)) }
        set { save(newValue, "historyHotKey") }
    }
    /// Optional and unset by default: copying never needs arming, and a global shortcut
    /// shouldn't take a common key combination nobody asked for.
    var queueHotKey: HotKeySpec? {
        get { load("queueHotKey") }
        set { save(newValue, "queueHotKey") }
    }

    private func load(_ key: String) -> HotKeySpec? {
        guard let data = value(key) as? Data else { return nil }
        return try? JSONDecoder().decode(HotKeySpec.self, from: data)
    }
    private func save(_ v: HotKeySpec?, _ key: String) {
        set(v.flatMap { try? JSONEncoder().encode($0) }, key)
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
