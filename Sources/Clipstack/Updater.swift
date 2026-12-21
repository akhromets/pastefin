import AppKit
import CryptoKit

enum Release {
    static let repository = "akhromets/pastefin"
    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    static let publicKey = Bundle.main.object(forInfoDictionaryKey: "ClipstackUpdateKey") as? String ?? ""

    static func newer(_ tag: String, than installed: String) -> Bool {
        guard tag.first == "v" else { return false }
        func parts(_ s: String) -> [Int]? {
            let numbers = s.components(separatedBy: ".").compactMap(Int.init)
            guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }),
                  numbers.map(String.init).joined(separator: ".") == s else { return nil }
            return numbers
        }
        guard let a = parts(String(tag.dropFirst())), let b = parts(installed) else { return false }
        return b.lexicographicallyPrecedes(a)
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static func run(_ path: String, _ args: [String], failure: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure(failure) }
    }

    // Only called from a worker queue or the command-line check. Do not use
    // shared cookies or credential storage.
    private final class Response: @unchecked Sendable {
        let done = DispatchSemaphore(value: 0)
        var result: Result<Data, Error> = .failure(Failure("GitHub did not respond."))
    }

    private static func fetch(_ path: String) throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = 120
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let response = Response()
        session.dataTask(with: URL(string: path)!) { data, reply, error in
            defer { response.done.signal() }
            if let error { response.result = .failure(error); return }
            guard let http = reply as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.scheme == "https", let data, data.count <= 64 << 20 else {
                response.result = .failure(Failure("Couldn’t fetch a public release from GitHub."))
                return
            }
            response.result = .success(data)
        }.resume()
        response.done.wait()
        return try response.result.get()
    }

    static func publicVersion(_ data: Data, installed: String) throws -> String? {
        struct Entry: Decodable { let tag_name: String; let draft: Bool; let prerelease: Bool }
        return try JSONDecoder().decode([Entry].self, from: data)
            .filter { !$0.draft && !$0.prerelease && newer($0.tag_name, than: installed) }
            .map(\.tag_name).max { newer($1, than: String($0.dropFirst())) }
    }

    static func latest() throws -> String? {
        try publicVersion(fetch("https://api.github.com/repos/\(repository)/releases?per_page=100"), installed: current)
    }

    static func download(_ version: String, into folder: URL) throws -> URL {
        let name = "Pastefin-\(version).zip"
        for file in [name + ".sig", name] {
            let data = try fetch("https://github.com/\(repository)/releases/download/v\(version)/\(file)")
            try data.write(to: folder.appendingPathComponent(file), options: .withoutOverwriting)
        }
        return try verify(folder.appendingPathComponent(name), version: version, into: folder)
    }

    static func verify(_ archive: URL, version: String, into folder: URL) throws -> URL {
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: publicKey) ?? Data())
        let signature = try Data(contentsOf: archive.appendingPathExtension("sig"))
        guard key.isValidSignature(signature, for: try Data(contentsOf: archive)) else {
            throw Failure("The release signature does not match this installation.")
        }
        try run("/usr/bin/ditto", ["-x", "-k", archive.path, folder.path], failure: "Could not unpack the update.")
        let candidate = folder.appendingPathComponent("Pastefin.app")
        try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", candidate.path],
                failure: "Invalid app signature.")
        guard let bundle = Bundle(url: candidate), bundle.bundleIdentifier == "dev.local.clipstack",
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version,
              bundle.object(forInfoDictionaryKey: "ClipstackUpdateKey") as? String == publicKey else {
            throw Failure("Unexpected application, release key or version.")
        }
        return candidate
    }

    static func swap(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 else {
            throw Failure("Could not exchange the apps. Check write access to your Applications folder.")
        }
    }
}

enum Relaunch {
    /// Opens the app again as soon as this process has quit.
    static func afterQuit(_ app: URL = Bundle.main.bundleURL) throws {
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep .2; done; exec /usr/bin/open "$2""#, "restart", String(getpid()), app.path]
        try launcher.run()
    }
}

final class Updater: NSObject {
    var onChange: () -> Void = {}
    private var busy: String? { didSet { onChange() } }
    private(set) var available: String? { didSet { onChange() } }
    private let defaults = UserDefaults.standard
    private var automatic: Bool { defaults.bool(forKey: "dailyUpdateChecks") }

    func start() {
        checkIfDue()
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
    }

    private func checkIfDue() {
        guard automatic, busy == nil, Date().timeIntervalSince1970 - defaults.double(forKey: "lastUpdateCheck") >= 86400 else { return }
        check(manual: false)
    }

    func addItems(to menu: NSMenu) {
        menu.addItem(.sectionHeader(title: "Pastefin \(Release.current)"))
        let title = busy ?? available.map { "Update to \($0)…" } ?? "Check for Updates…"
        let check = menu.addItem(withTitle: title, action: busy == nil ? #selector(clicked) : nil, keyEquivalent: "")
        check.target = self
        check.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        let daily = menu.addItem(withTitle: "Check Daily for Updates", action: #selector(toggleDaily), keyEquivalent: "")
        daily.target = self
        daily.state = automatic ? .on : .off
    }

    @objc private func toggleDaily() {
        defaults.set(!automatic, forKey: "dailyUpdateChecks")
        if automatic { check(manual: false) }
    }

    @objc private func clicked() {
        if let available { offer(available) } else { check(manual: true) }
    }

    private func check(manual: Bool) {
        guard busy == nil else { return }
        busy = "Checking for Updates…"
        defaults.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try Release.latest() }
            DispatchQueue.main.async {
                self.busy = nil
                switch result {
                case .success(let tag):
                    self.available = tag
                    guard manual else { return }
                    if let tag { self.offer(tag) }
                    else { self.alert("Pastefin is up to date", "You’re running Pastefin \(Release.current).") }
                case .failure(let error):
                    if manual { self.alert("Couldn’t check for updates", error.localizedDescription) }
                }
            }
        }
    }

    private func alert(_ title: String, _ message: String) {
        NSApp.activate()
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.addButton(withTitle: "OK")
        a.runModal()
    }

    /// Without an Apple Team ID, Keychain trusts one exact build, so macOS asks again after every update.
    static func installPrompt(_ tag: String) -> NSAlert {
        let a = NSAlert()
        a.messageText = "Install Pastefin \(tag)?"
        a.informativeText = "Installed version \(Release.current). Save any snippet edits first. Pastefin will verify the download and restart.\n\nmacOS will then ask for your login password, so the new version can use “Clipstack History”, the key to your saved items. Enter it and choose Always Allow."
        a.addButton(withTitle: "Install and Restart")
        a.addButton(withTitle: "Later")
        return a
    }

    private func offer(_ tag: String) {
        let app = Bundle.main.bundleURL
        let parent = app.deletingLastPathComponent()
        if app.resolvingSymlinksInPath().path.contains("/Cellar/") {
            alert("Update with Homebrew", "Pastefin \(tag) is available. Run brew upgrade akhromets/tap/pastefin in Terminal, then reopen Pastefin.")
            return
        }
        let userApps = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        guard [userApps.path, "/Applications"].contains(parent.path),
              FileManager.default.isWritableFile(atPath: parent.path) else {
            alert("Install in a writable Applications folder", "Move Pastefin to ~/Applications, then open it there.")
            return
        }
        guard app.path == parent.appendingPathComponent("Pastefin.app").path else {
            alert("Rename the app to Pastefin.app", "Updates replace Pastefin.app in \(parent.lastPathComponent). Rename this copy, open it again and check for updates.")
            return
        }
        NSApp.activate()
        guard Self.installPrompt(tag).runModal() == .alertFirstButtonReturn else { return }
        busy = "Installing \(tag)…"
        let folder = parent.appendingPathComponent(".clipstack-\(UUID())")
        DispatchQueue.global(qos: .utility).async {
            let result = Result {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                return try Release.download(String(tag.dropFirst()), into: folder)
            }
            DispatchQueue.main.async {
                defer { try? FileManager.default.removeItem(at: folder) }
                do {
                    let candidate = try result.get()
                    try Release.swap(candidate, app)
                    do { try Relaunch.afterQuit(app) }
                    catch { try Release.swap(candidate, app); throw error }
                    // The deferred cleanup never runs once the app quits: remove the old copy now.
                    try? FileManager.default.removeItem(at: folder)
                    NSApp.terminate(nil)
                } catch {
                    self.busy = nil
                    self.available = nil
                    self.alert("Update failed", error.localizedDescription)
                }
            }
        }
    }
}
