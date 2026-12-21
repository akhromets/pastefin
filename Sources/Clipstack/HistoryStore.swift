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
    private(set) var items: [ClipItem] = []
    var limit: Int { max(20, Settings.shared.historyLimit) }

    let directory: URL
    private var blobs: URL { directory.appendingPathComponent("blobs", isDirectory: true) }
    private var indexURL: URL { directory.appendingPathComponent("index.json") }
    private var saveTimer: Timer?

    init(directory: URL? = nil) {
        if let d = directory {
            self.directory = d
        } else if let env = ProcessInfo.processInfo.environment["CLIPSTACK_DATA_DIR"], !env.isEmpty {
            self.directory = URL(fileURLWithPath: env, isDirectory: true)
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.directory = base.appendingPathComponent("Clipstack", isDirectory: true)
        }
        makePrivateDir(self.directory)
        makePrivateDir(blobs)
        load()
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
        try? Data(contentsOf: blobs.appendingPathComponent(item.id.uuidString).appendingPathComponent(rep.file))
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

    // MARK: - Mutations

    @discardableResult
    func add(_ c: Capture) -> ClipItem {
        if let existing = items.first(where: { $0.hash == c.hash }) {
            // Same content again: refresh its formats and source, move it to the top. No duplicates.
            deleteBlobs(existing)
            existing.date = Date()
            existing.sourceBundleID = c.source?.bundleIdentifier ?? existing.sourceBundleID
            existing.sourceName = c.source?.localizedName ?? existing.sourceName
            existing.reps = writeBlobs(existing.id, c.items)
            moveToFront(existing)
            changed()
            return existing
        }
        let item = ClipItem(kind: c.kind, fullText: c.text, hash: c.hash, source: c.source)
        if let s = c.imageSize { item.imageWidth = Double(s.width); item.imageHeight = Double(s.height) }
        item.reps = writeBlobs(item.id, c.items)
        items.insert(item, at: 0)
        enforceLimit()
        changed()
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
        for o in old { deleteBlobs(o) }
        items.removeAll { i in old.contains { $0 === i } }
        changed()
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
    func updateText(_ item: ClipItem, _ s: String) {
        deleteBlobs(item)
        item.reps = writeBlobs(item.id, [[(NSPasteboard.PasteboardType.string.rawValue, Data(s.utf8))]])
        item.setText(s)
        item.hash = Hashing.text(s)
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains(where: \.isWhitespace), let u = URL(string: t), let sc = u.scheme, ["http", "https"].contains(sc.lowercased()) {
            item.kind = .link
        } else {
            item.kind = .text
        }
        changed()
    }

    func imageData(_ item: ClipItem) -> Data? {
        let types = [NSPasteboard.PasteboardType.png.rawValue, NSPasteboard.PasteboardType.tiff.rawValue, "public.jpeg", "public.heic"]
        for t in types {
            if let rep = item.reps.first(where: { $0.type == t }), let d = data(item, rep) { return d }
        }
        return nil
    }

    func remove(_ item: ClipItem) { remove([item]) }

    /// Deletes, but keeps the last deletion for Undo. Its files stay on disk until the next deletion;
    /// if the app quits first, the next launch cleans them up as orphans.
    func remove(_ list: [ClipItem]) {
        purgeUndo()
        undoStash = list.compactMap { i in items.firstIndex { $0 === i }.map { (i, $0) } }.sorted { $0.1 < $1.1 }
        items.removeAll { i in list.contains { $0 === i } }
        changed()
    }

    var canUndoRemove: Bool { !undoStash.isEmpty }

    /// Puts the last deleted items back where they were.
    @discardableResult
    func undoRemove() -> [ClipItem] {
        guard !undoStash.isEmpty else { return [] }
        for (item, index) in undoStash { items.insert(item, at: min(index, items.count)) }
        let back = undoStash.map(\.0)
        undoStash = []
        changed()
        return back
    }

    private func purgeUndo() {
        for (item, _) in undoStash { deleteBlobs(item) }
        undoStash = []
    }

    func clear(keepPinned: Bool = true) {
        purgeUndo()
        for i in items where !(keepPinned && i.pinned) { deleteBlobs(i) }
        items.removeAll { !(keepPinned && $0.pinned) }
        changed()
    }

    // MARK: - Internals

    private var undoStash: [(ClipItem, Int)] = []

    private func moveToFront(_ item: ClipItem) {
        items.removeAll { $0 === item }
        items.insert(item, at: 0)
    }

    private func enforceLimit() {
        var unpinned = 0
        var drop: [ClipItem] = []
        for i in items where !i.pinned {
            unpinned += 1
            if unpinned > limit { drop.append(i) }
        }
        for d in drop { deleteBlobs(d) }
        items.removeAll { d in drop.contains { $0 === d } }
    }

    private func changed() {
        NotificationCenter.default.post(name: .historyChanged, object: self)
        scheduleSave()
    }

    private func writeBlobs(_ id: UUID, _ pbItems: [[(type: String, data: Data)]]) -> [Representation] {
        let dir = blobs.appendingPathComponent(id.uuidString, isDirectory: true)
        makePrivateDir(dir)
        var reps: [Representation] = []
        for (i, entries) in pbItems.enumerated() {
            for (j, e) in entries.enumerated() {
                let name = "\(i)-\(j).bin"
                let url = dir.appendingPathComponent(name)
                if FileManager.default.createFile(atPath: url.path, contents: e.data, attributes: [.posixPermissions: 0o600]) {
                    reps.append(Representation(item: i, type: e.type, file: name, size: e.data.count))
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

    private func load() {
        guard let d = try? Data(contentsOf: indexURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let decoded = try? dec.decode([ClipItem].self, from: d) else {
            // Never lose history to a format problem: keep the unreadable file aside and touch nothing else.
            let backup = directory.appendingPathComponent("index.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: indexURL, to: backup)
            return
        }
        items = decoded
        // Drop entries whose blobs vanished, and blobs nobody refers to (e.g. after a crash).
        items.removeAll { item in
            !FileManager.default.fileExists(atPath: blobs.appendingPathComponent(item.id.uuidString).path)
        }
        let known = Set(items.map(\.id.uuidString))
        for dir in (try? FileManager.default.contentsOfDirectory(atPath: blobs.path)) ?? [] where !known.contains(dir) {
            try? FileManager.default.removeItem(at: blobs.appendingPathComponent(dir))
        }
    }

    private func scheduleSave() {
        saveTimer?.invalidate()
        // A run-loop timer in common modes also fires while a modal alert or a menu is open.
        let t = Timer(timeInterval: 0.4, repeats: false) { [weak self] _ in self?.saveNow() }
        RunLoop.main.add(t, forMode: .common)
        saveTimer = t
    }

    func saveNow() {
        saveTimer?.invalidate()
        saveTimer = nil
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let d = try? enc.encode(items) else { return }
        try? d.write(to: indexURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
    }
}
