import AppKit

extension Notification.Name {
    static let historyChanged = Notification.Name("ClipstackHistoryChanged")
}

/// What the monitor read from the pasteboard, before it becomes a ClipItem.
struct Capture {
    var items: [[(type: String, data: Data)]]
    var kind: ClipKind
    var text: String
    var hash: String
    var source: NSRunningApplication?
    var imageSize: CGSize?
}

final class HistoryStore {
    var trail = CopyTrail()
    private(set) var items: [ClipItem] = []
    var limit: Int { max(20, Settings.shared.historyLimit) }

    let directory: URL
    private var blobs: URL { directory.appendingPathComponent("blobs", isDirectory: true) }
    private var indexURL: URL { directory.appendingPathComponent("index.json") }
    private(set) var loadFailed = false
    private var saveTimer: Timer?

    private var cipher: HistoryCipher?
    private var encryptedMarker: URL { directory.appendingPathComponent(".encrypted-v1") }

    /// CLIPSTACK_DATA_DIR isolates history in development builds only: a release never
    /// lets an environment variable move your history somewhere else.
    #if DEBUG
    private static let developmentDirectory = ProcessInfo.processInfo.environment["CLIPSTACK_DATA_DIR"]
        .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
    #else
    private static let developmentDirectory: URL? = nil
    #endif

    init(directory: URL? = nil, testCipher: HistoryCipher? = nil) {
        if let d = directory {
            self.directory = d
        } else if let dev = Self.developmentDirectory {
            self.directory = dev
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.directory = base.appendingPathComponent("Clipstack", isDirectory: true)
        }
        makePrivateDir(self.directory)
        makePrivateDir(blobs)
        do {
            try load(testCipher: testCipher)
        } catch {
            items = []
            loadFailed = true
        }
    }

    // MARK: - Queries

    enum Scope: Int, CaseIterable {
        case all, pinned, text, links, images, files

        var title: String {
            switch self {
            case .all: return "All"
            case .pinned: return "Pinned"
            case .text: return "Text"
            case .links: return "Links"
            case .images: return "Images"
            case .files: return "Files"
            }
        }

        func includes(_ i: ClipItem) -> Bool {
            switch self {
            case .all: return true
            case .pinned: return i.pinned
            case .text: return i.kind == .text || i.kind == .rich
            case .links: return i.kind == .link
            case .images: return i.kind == .image
            case .files: return i.kind == .file
            }
        }
    }

    /// Everything is listed by when it was copied (pins too, so ⌘1…⌘9 and ⇧⌘V V are pure recency).
    /// The pinned scope lists pins in the order they were pinned, so their numbers stay stable.
    func list(scope: Scope = .all, app: String? = nil, query: String = "") -> [ClipItem] {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let filtered = items.filter { scope.includes($0) && (app == nil || $0.sourceName == app) && $0.matches(terms) }
        if scope == .pinned {
            // Dates are stored to the second, so ties are broken deterministically: order never jumps after a restart.
            return filtered.sorted { a, b in
                if pinKey(a) != pinKey(b) { return pinKey(a) < pinKey(b) }
                if a.date != b.date { return a.date < b.date }
                return a.id.uuidString < b.id.uuidString
            }
        }
        return filtered
    }

    var pins: [ClipItem] { list(scope: .pinned) }

    private func pinKey(_ i: ClipItem) -> Date { i.pinnedAt ?? i.date }

    /// Source apps present in history, most frequent first.
    func apps() -> [String] {
        var counts: [String: Int] = [:]
        for i in items { if let n = i.sourceName { counts[n, default: 0] += 1 } }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    func data(_ item: ClipItem, _ rep: Representation) -> Data? {
        let url = blobs.appendingPathComponent(item.id.uuidString).appendingPathComponent(rep.file)
        return try? cipher?.open(Data(contentsOf: url), context: HistoryCipher.blob(item.id, rep.file))
    }

    /// Full plain text (not truncated), if the item has any.
    func fullText(_ item: ClipItem) -> String {
        if item.kind == .file || item.kind == .image { return item.text }
        if let rep = item.reps.first(where: { $0.item == 0 && $0.type == NSPasteboard.PasteboardType.string.rawValue }),
           let d = data(item, rep), let s = String(data: d, encoding: .utf8) {
            return s
        }
        return item.text
    }

    func image(_ item: ClipItem) -> NSImage? {
        let imageTypes = [NSPasteboard.PasteboardType.png.rawValue, NSPasteboard.PasteboardType.tiff.rawValue,
                          "public.jpeg", "public.heic"]
        for t in imageTypes {
            if let rep = item.reps.first(where: { $0.type == t }), let d = data(item, rep), let img = NSImage(data: d) {
                return img
            }
        }
        return nil
    }

    /// A small copy for tiles and the shelf. Decrypting and decoding the full image on every
    /// redraw stalls the panel; the key changes whenever the item's data does.
    private let thumbnails = NSCache<NSString, NSImage>()

    func thumbnail(_ item: ClipItem, maxSide: CGFloat = 360) -> NSImage? {
        let key = (item.id.uuidString + (item.reps.first?.file ?? "")) as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let full = image(item) else { return nil }
        let size = full.size
        let scale = min(1, maxSide / max(size.width, size.height, 1))
        let target = NSSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        var result = full
        if scale < 1, let rep = full.bitmapImageRepresentation(size: target) {
            // Rendered once here, so later drawing never touches the full image.
            result = NSImage(size: target)
            result.addRepresentation(rep)
        }
        thumbnails.setObject(result, forKey: key)
        return result
    }

    // MARK: - Mutations

    @discardableResult
    func add(_ c: Capture) -> ClipItem? {
        let existing = items.first { $0.hash == c.hash }
        let item = existing ?? ClipItem(kind: c.kind, fullText: c.text, hash: c.hash, source: c.source)
        if existing == nil, let s = c.imageSize {
            item.imageWidth = Double(s.width); item.imageHeight = Double(s.height)
        }
        let before = items
        let old = (item.date, item.sourceBundleID, item.sourceName, item.reps, item.kind)
        guard let reps = writeBlobs(item.id, c.items) else {
            if existing == nil { deleteBlobs(item) }
            return nil
        }
        item.date = Date()
        item.kind = c.kind
        item.sourceBundleID = c.source?.bundleIdentifier ?? item.sourceBundleID
        item.sourceName = c.source?.localizedName ?? item.sourceName
        item.reps = reps
        moveToFront(item)
        let drop = overLimit(bytes: Settings.shared.diskLimitMB * 1024 * 1024)
        items.removeAll { i in drop.contains { $0 === i } }
        guard saveNow() else {
            items = before
            (item.date, item.sourceBundleID, item.sourceName, item.reps, item.kind) = old
            if existing == nil { deleteBlobs(item) } else { discard(item.id, reps) }
            return nil
        }
        discard(item.id, old.3)
        for stale in drop { deleteBlobs(stale) }
        notify()
        return item
    }

    /// Pasted from history: it stays where it is, but counts as used, so it isn't forgotten.
    func markUsed(_ item: ClipItem) {
        item.usedAt = Date()
        scheduleSave()
    }

    /// Short memory: unpinned items you haven't copied or used for a while go away by themselves.
    @discardableResult
    func forgetOld(after interval: TimeInterval? = nil, now: Date = Date()) -> Int {
        let days = Settings.shared.forgetAfterDays
        guard let span = interval ?? (days > 0 ? TimeInterval(days) * 86_400 : nil) else { return 0 }
        let old = items.filter { !$0.pinned && max($0.date, $0.usedAt ?? .distantPast) < now.addingTimeInterval(-span) }
        guard !old.isEmpty else { return 0 }
        let before = items
        items.removeAll { i in old.contains { $0 === i } }
        guard saveNow() else { items = before; return 0 }
        for o in old { deleteBlobs(o) }
        notify()
        return old.count
    }

    func bump(_ item: ClipItem) {
        item.date = Date()
        moveToFront(item)
        changed()
    }

    func togglePin(_ item: ClipItem) {
        item.pinned.toggle()
        item.pinnedAt = item.pinned ? Date() : nil
        changed()
    }

    /// Naming something means you want to keep it: it gets pinned too.
    func rename(_ item: ClipItem, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        item.name = n.isEmpty ? nil : n
        if !item.pinned, item.name != nil { item.pinned = true; item.pinnedAt = Date() }
        changed()
    }

    /// Moves a pin up (-1) or down (+1) among the pins.
    func movePin(_ item: ClipItem, by delta: Int) {
        guard let i = pins.firstIndex(where: { $0 === item }), pins.indices.contains(i + delta) else { return }
        movePin(item, to: i + delta)
    }

    /// Puts a pin at a position in the pinned list (drag & drop).
    func movePin(_ item: ClipItem, to index: Int) {
        var p = pins
        guard let i = p.firstIndex(where: { $0 === item }) else { return }
        p.remove(at: i)
        p.insert(item, at: min(max(0, index), p.count))
        // Re-stamp in the new order, keeping them in the past.
        let base = Date().addingTimeInterval(-Double(p.count))
        for (k, it) in p.enumerated() { it.pinnedAt = base.addingTimeInterval(Double(k)) }
        changed()
    }

    /// Show/hide as a secret (nil = automatic).
    func setSecret(_ item: ClipItem, _ value: Bool?) {
        item.secret = value
        changed()
    }

    func setOCR(_ item: ClipItem, _ text: String) {
        guard items.contains(where: { $0 === item }) else { return }
        item.ocrText = text
        changed()
    }

    /// Replaces the content with plain text you edited. Formatting is dropped.
    @discardableResult
    func updateText(_ item: ClipItem, _ s: String) -> Bool {
        guard items.contains(where: { $0 === item }) else { onWriteError?(); return false }
        let old = (item.reps, item.text, item.textLength, item.lineCount, item.hash, item.kind, item.secret)
        guard let reps = writeBlobs(item.id, [[(NSPasteboard.PasteboardType.string.rawValue, Data(s.utf8))]]) else { return false }
        item.reps = reps
        item.setText(s)
        item.hash = Hashing.text(s)
        if item.secret == false { item.secret = nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains(where: \.isWhitespace), let sc = URL(string: t)?.scheme, ["http", "https"].contains(sc.lowercased()) {
            item.kind = .link
        } else {
            item.kind = .text
        }
        guard saveNow() else {
            (item.reps, item.text, item.textLength, item.lineCount, item.hash, item.kind, item.secret) = old
            discard(item.id, reps)
            return false
        }
        discard(item.id, old.0)
        notify()
        return true
    }

    func imageData(_ item: ClipItem) -> Data? {
        let types = [NSPasteboard.PasteboardType.png.rawValue, NSPasteboard.PasteboardType.tiff.rawValue, "public.jpeg", "public.heic"]
        for t in types {
            if let rep = item.reps.first(where: { $0.type == t }), let d = data(item, rep) { return d }
        }
        return nil
    }

    func remove(_ item: ClipItem) { remove([item]) }

    /// Deletes, but keeps the last deletion for Undo. Its files stay on disk until Undo expires;
    /// if the app quits first, the next launch cleans them up as orphans.
    func remove(_ list: [ClipItem]) {
        purgeUndo()
        let before = items
        undoStash = list.compactMap { i in items.firstIndex { $0 === i }.map { (i, $0) } }.sorted { $0.1 < $1.1 }
        items.removeAll { i in list.contains { $0 === i } }
        guard saveNow() else { items = before; undoStash = []; return }
        notify()
    }

    var canUndoRemove: Bool { !undoStash.isEmpty }

    /// Puts the last deleted items back where they were.
    @discardableResult
    func undoRemove() -> [ClipItem] {
        guard !undoStash.isEmpty else { return [] }
        let before = items
        // Copied again since the delete: put the original (with its pin and name) where the new
        // copy is and drop the copy, so there's never a twin.
        var twins: [ClipItem] = []
        for (item, index) in undoStash {
            if let at = items.firstIndex(where: { $0.hash == item.hash }) {
                twins.append(items[at])
                item.date = max(item.date, items[at].date)
                items[at] = item
            } else {
                items.insert(item, at: min(index, items.count))
            }
        }
        guard saveNow() else { items = before; return [] }
        twins.forEach(deleteBlobs)
        let back = undoStash.map(\.0)
        undoStash = []
        notify()
        return back
    }

    func purgeUndo() {
        if !undoStash.isEmpty { thumbnails.removeAllObjects() }
        for (item, _) in undoStash { deleteBlobs(item) }
        undoStash = []
    }

    func clear(keepPinned: Bool = true) {
        purgeUndo()
        thumbnails.removeAllObjects()
        let before = items
        items.removeAll { !(keepPinned && $0.pinned) }
        guard saveNow() else { items = before; return }
        for i in before where !(keepPinned && i.pinned) { deleteBlobs(i) }
        notify()
    }

    // MARK: - Internals

    private var undoStash: [(ClipItem, Int)] = []

    private func moveToFront(_ item: ClipItem) {
        items.removeAll { $0 === item }
        items.insert(item, at: 0)
    }

    func overLimit(bytes: Int) -> [ClipItem] {
        var count = 0, size = 0
        return items.filter { item in
            guard !item.pinned else { return false }
            count += 1
            size += item.reps.reduce(0) { $0 + $1.size }
            return count > limit || (bytes > 0 && size > bytes)
        }
    }

    private func notify() {
        trail.reconcile(items)
        NotificationCenter.default.post(name: .historyChanged, object: self)
    }

    private func changed() {
        notify()
        scheduleSave()
    }

    var onWriteError: (() -> Void)?

    private func discard(_ id: UUID, _ reps: [Representation]) {
        let dir = blobs.appendingPathComponent(id.uuidString)
        for rep in reps { try? FileManager.default.removeItem(at: dir.appendingPathComponent(rep.file)) }
    }

    // Each generation gets fresh names. The index is the commit point for the entire set.

    private func writeBlobs(_ id: UUID, _ pbItems: [[(type: String, data: Data)]]) -> [Representation]? {
        let dir = blobs.appendingPathComponent(id.uuidString, isDirectory: true)
        makePrivateDir(dir)
        guard let cipher, !loadFailed else { return nil }
        let generation = UUID().uuidString
        var reps: [Representation] = []
        for (i, entries) in pbItems.enumerated() {
            for (j, e) in entries.enumerated() {
                let name = "\(generation)-\(i)-\(j).bin"
                let url = dir.appendingPathComponent(name)
                do {
                    let sealed = try cipher.seal(e.data, context: HistoryCipher.blob(id, name))
                    try sealed.write(to: url, options: .withoutOverwriting)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                    reps.append(Representation(item: i, type: e.type, file: name, size: e.data.count))
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    discard(id, reps)
                    onWriteError?()
                    return nil
                }
            }
        }
        return reps
    }

    private func deleteBlobs(_ item: ClipItem) {
        try? FileManager.default.removeItem(at: blobs.appendingPathComponent(item.id.uuidString))
    }

    private func makePrivateDir(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
    }

    private func load(testCipher: HistoryCipher?) throws {
        let fm = FileManager.default
        guard try blobs.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw HistoryCipher.Failure.invalidFile
        }
        let marked = fm.fileExists(atPath: encryptedMarker.path)
        let raw: Data
        do { raw = try Data(contentsOf: indexURL) }
        catch CocoaError.fileReadNoSuchFile {
            guard !marked, try fm.contentsOfDirectory(atPath: blobs.path).isEmpty else {
                throw HistoryCipher.Failure.invalidFile
            }
            raw = Data("[]".utf8)
        }
        let encrypted = HistoryCipher.encrypted(raw)
        guard !marked || encrypted else { throw HistoryCipher.Failure.invalidFile }
        let vault = try testCipher ?? HistoryCipher.keychain(create: !encrypted)
        cipher = vault
        let json = encrypted ? try vault.open(raw, context: "index") : raw
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        items = try dec.decode([ClipItem].self, from: json)
        guard Set(items.map(\.id)).count == items.count else { throw HistoryCipher.Failure.invalidFile }
        if !encrypted { try migrate(vault) }
        if !marked { try Data().write(to: encryptedMarker, options: .atomic) }
        try cleanup()
    }

    /// Stage verified ciphertext under fresh names. The atomic index replacement
    /// commits the whole migration. A crash before it leaves every original intact.
    private func migrate(_ vault: HistoryCipher) throws {
        var staged: [URL] = []
        var committed = false
        defer { if !committed { for file in staged { try? FileManager.default.removeItem(at: file) } } }
        for item in items {
            let dir = blobs.appendingPathComponent(item.id.uuidString)
            guard (try? dir.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true else {
                throw HistoryCipher.Failure.invalidFile
            }
            item.reps = try item.reps.compactMap { rep in
                guard rep.file.hasSuffix(".bin"), !rep.file.contains("/") else { throw HistoryCipher.Failure.invalidFile }
                let old = dir.appendingPathComponent(rep.file)
                // Older versions could quit between rewriting a blob and saving the index.
                // A missing or stale file costs that one format, never the whole history.
                guard (try? old.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                      let data = try? Data(contentsOf: old) else { return nil }
                let name = UUID().uuidString + ".bin"
                let new = dir.appendingPathComponent(name)
                let context = HistoryCipher.blob(item.id, name)
                try vault.seal(data, context: context).write(to: new, options: .withoutOverwriting)
                staged.append(new)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: new.path)
                guard try vault.open(Data(contentsOf: new), context: context) == data else {
                    throw HistoryCipher.Failure.invalidFile
                }
                return Representation(item: rep.item, type: rep.type, file: name, size: data.count)
            }
        }
        // Text keeps its stored copy; an image or file with nothing left can't be pasted.
        items.removeAll { $0.reps.isEmpty && !$0.isTextual }
        guard saveNow() else { throw HistoryCipher.Failure.invalidFile }
        committed = true
    }

    private func cleanup() throws {
        // Reclaim superseded generations left by a crash between index commit and cleanup.
        for item in items {
            let dir = blobs.appendingPathComponent(item.id.uuidString)
            guard try dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                throw HistoryCipher.Failure.invalidFile
            }
            let live = Set(item.reps.map(\.file))
            for file in try FileManager.default.contentsOfDirectory(atPath: dir.path)
                where file.hasSuffix(".bin") && !live.contains(file) {
                try FileManager.default.removeItem(at: dir.appendingPathComponent(file))
            }
        }
        let known = Set(items.map(\.id.uuidString))
        for dir in try FileManager.default.contentsOfDirectory(atPath: blobs.path) where UUID(uuidString: dir) != nil && !known.contains(dir) {
            try FileManager.default.removeItem(at: blobs.appendingPathComponent(dir))
        }
    }

    /// Read-only integrity check for installations and restores. Never log clipboard data.
    static func verifyHistory() throws {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = base.appendingPathComponent("Clipstack")
        let vault = try HistoryCipher.keychain(create: false)
        let index = try vault.open(Data(contentsOf: root.appendingPathComponent("index.json")), context: "index")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for item in try decoder.decode([ClipItem].self, from: index) {
            let dir = root.appendingPathComponent("blobs/\(item.id)")
            for rep in item.reps {
                let sealed = try Data(contentsOf: dir.appendingPathComponent(rep.file))
                let bytes = try vault.open(sealed, context: HistoryCipher.blob(item.id, rep.file))
                guard bytes.count == rep.size else { throw HistoryCipher.Failure.invalidFile }
            }
        }
    }

    private func scheduleSave() {
        saveTimer?.invalidate()
        // A run-loop timer in common modes also fires while a modal alert or a menu is open.
        let t = Timer(timeInterval: 0.4, repeats: false) { [weak self] _ in self?.saveNow() }
        RunLoop.main.add(t, forMode: .common)
        saveTimer = t
    }

    @discardableResult
    func saveNow() -> Bool {
        guard !loadFailed, let cipher else { return false }
        saveTimer?.invalidate()
        saveTimer = nil
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        do {
            let sealed = try cipher.seal(enc.encode(items), context: "index")
            try sealed.write(to: indexURL, options: .atomic)
        } catch {
            onWriteError?()
            return false
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
        return true
    }
}

private extension NSImage {
    func bitmapImageRepresentation(size: NSSize) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        return rep
    }
}
