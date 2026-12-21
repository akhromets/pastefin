import AppKit
import ServiceManagement

#if SANDBOX_PROBE
if CommandLine.arguments.contains("--sandbox-probe") { SandboxProbe.run() }
#endif

if CommandLine.arguments.contains("--paste-status") {
    print("Auto-paste:", Settings.shared.autoPaste && Paster.isTrusted ? "enabled" : "manual")
    print("Restore ordinary copies:", Settings.shared.restoreClipboard)
    exit(0)
}

if CommandLine.arguments.contains("--verify-history") {
    do {
        try HistoryStore.verifyHistory()
        print("Encrypted history verified")
        exit(0)
    } catch { print("History verification failed"); exit(1) }
}

#if !STORE
if CommandLine.arguments.contains("--check-updates") {
    do { print(try Release.latest() ?? "No newer release"); exit(0) }
    catch { print(error.localizedDescription); exit(1) }
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--verify-update" {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try Release.verify(URL(fileURLWithPath: CommandLine.arguments[2]), version: Release.current, into: folder)
    } catch { print(error.localizedDescription); exit(1) }
    print("Verified release archive")
    exit(0)
}

#endif
if CommandLine.arguments.contains("--selftest") {
    exit(SelfTest.run() ? 0 : 1)
}

// `Clipstack --login-item on|off|status`: the same switch as "Open at login" in Settings, from a terminal.
if let i = CommandLine.arguments.firstIndex(of: "--login-item") {
    let arg = CommandLine.arguments.dropFirst(i + 1).first ?? "status"
    do {
        switch arg {
        case "on": try SMAppService.mainApp.register()
        case "off": try SMAppService.mainApp.unregister()
        default: break
        }
    } catch {
        print("Couldn’t change it: \(error.localizedDescription)")
        exit(1)
    }
    print("Open at login:", SMAppService.mainApp.status == .enabled ? "on" : "off")
    exit(0)
}

// One instance only: two would record every copy twice.
if let bid = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: bid).count > 1 {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
