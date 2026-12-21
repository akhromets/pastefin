#if SANDBOX_PROBE && STORE
import AppKit
import Carbon
import CryptoKit
import ServiceManagement
import Security

enum SandboxProbe {
    static func run() -> Never {
        _ = NSApplication.shared
        guard let id = Bundle.main.bundleIdentifier,
              NSHomeDirectory().contains("/Containers/\(id)/Data") else {
            print("FAIL: missing app container")
            exit(1)
        }
        print("Container active. General clipboard revision available:", NSPasteboard.general.changeCount >= 0)
        print("Accessibility:", AXIsProcessTrusted(), "post:", CGPreflightPostEventAccess(),
              "listen:", CGPreflightListenEventAccess())
        print("Login status:", SMAppService.mainApp.status.rawValue)
        let spec = HotKeySpec(keyCode: UInt32(kVK_ANSI_J), modifiers: UInt32(cmdKey | shiftKey | controlKey | optionKey))
        let registered = HotKeys.shared.register(id: 77, spec) {}
        HotKeys.shared.unregister(id: 77)
        print("Register / unregister shortcut:", registered)
        let keyOK = testKey()
        print("Keychain round trip:", keyOK)
        if let name = CommandLine.arguments.last, let id = UUID(uuidString: name) {
            guard roundTrip(id) else { print("Fixture failed"); exit(1) }
        }
        let tests = SelfTest.run()
        fflush(stdout)
        let image = NSImage(size: NSSize(width: 640, height: 120))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        ("PASTEFIN SAMPLE" as NSString).draw(at: NSPoint(x: 24, y: 28),
            withAttributes: [.font: NSFont.systemFont(ofSize: 52), .foregroundColor: NSColor.black])
        image.unlockFocus()
        OCR.recognize(image.tiffRepresentation!) { text in
            let ok = text.uppercased().contains("SAMPLE")
            print("Vision OCR:", ok)
            print(tests && registered && ok && keyOK ? "LAB PASS" : "LAB FAIL")
            exit(tests && registered && ok && keyOK ? 0 : 1)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 65) { print("OCR timeout"); exit(1) }
        NSApp.run()
        exit(1)
    }

    private static func roundTrip(_ id: UUID) -> Bool {
        let pb = NSPasteboard(name: .init("pastefin.fixture." + id.uuidString))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(directory: folder, testCipher: HistoryCipher(key: SymmetricKey(size: .bits256)))
        guard let capture = PasteboardMonitor.read(pb, source: nil), capture.text == "Pastefin sample",
              let item = store.add(capture) else { return false }
        let monitor = PasteboardMonitor(store: store, pasteboard: pb)
        Paster(store: store, monitor: monitor).write(item, plain: false)
        return true
    }

    private static func testKey() -> Bool {
        let service = UUID().uuidString
        defer {
            SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                           kSecAttrAccount: "history-v1"] as CFDictionary)
        }
        do {
            let data = Data("sample".utf8)
            let sealed = try HistoryCipher.keychain(create: true, service: service).seal(data, context: "lab")
            return try HistoryCipher.keychain(create: false, service: service).open(sealed, context: "lab") == data
        } catch { print("Keychain error:", error); return false }
    }
}
#endif
