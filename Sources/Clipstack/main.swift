import AppKit
import ServiceManagement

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
