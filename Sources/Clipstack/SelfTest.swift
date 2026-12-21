import AppKit
import CryptoKit

/// `Clipstack --selftest`: checks capture filtering and history logic on a private pasteboard
/// and a temporary store, with default preferences. Never touches the real clipboard, your history or settings.
enum SelfTest {
    private static var failures = 0

    private static func check(_ cond: Bool, _ name: String) {
        print((cond ? "  ok   " : "  FAIL ") + name)
        if !cond { failures += 1 }
    }

    static func run() -> Bool {
        let vault = HistoryCipher(key: SymmetricKey(size: .bits256))
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("clipstack-selftest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let pb = NSPasteboard(name: .init("dev.local.clipstack.selftest.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }

        func put(_ pairs: [(NSPasteboard.PasteboardType, Data)]) {
            pb.clearContents()
            let it = NSPasteboardItem()
            for (t, d) in pairs { it.setData(d, forType: t) }
            pb.writeObjects([it])
        }

        ClipboardAccess.probe = { .allowed }
        check(Settings.shared.historyLimit == 300 && Settings.shared.doubleCopyPins && !Settings.shared.skipSecrets,
              "tests start from default preferences, not yours")

        print("Capture filtering")
        put([(.string, Data("hello мир".utf8))])
        let plain = PasteboardMonitor.read(pb, source: nil)
        check(plain?.kind == .text && plain?.text == "hello мир", "plain text is captured")

        put([(.string, Data("secret".utf8)), (.init("org.nspasteboard.ConcealedType"), Data())])
        check(PasteboardMonitor.read(pb, source: nil) == nil, "concealed (password manager) is skipped")

        put([(.string, Data("x".utf8)), (.init("org.nspasteboard.TransientType"), Data())])
        check(PasteboardMonitor.read(pb, source: nil) == nil, "transient is skipped")

        put([(.string, Data("mine".utf8)), (PasteboardMonitor.ownMarker, Data())])
        check(PasteboardMonitor.read(pb, source: nil) == nil, "our own writes are skipped")

        put([(.string, Data("  https://example.com/a?b=1 ".utf8))])
        check(PasteboardMonitor.read(pb, source: nil)?.kind == .link, "URL becomes a link")

        put([(.string, Data("bold".utf8)), (.rtf, Data("{\\rtf1 bold}".utf8))])
        let rich = PasteboardMonitor.read(pb, source: nil)
        check(rich?.kind == .rich && (rich?.items.first?.contains { $0.type == NSPasteboard.PasteboardType.rtf.rawValue } ?? false), "rich text keeps all formats")

        put([(.fileURL, Data(URL(fileURLWithPath: "/tmp/report.pdf").absoluteString.utf8))])
        let file = PasteboardMonitor.read(pb, source: nil)
        check(file?.kind == .file && file?.text == "/tmp/report.pdf", "file URL becomes a file item")

        let img = NSImage(size: NSSize(width: 3, height: 2), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
        put([(.tiff, img.tiffRepresentation!)])
        let image = PasteboardMonitor.read(pb, source: nil)
        check(image?.kind == .image && image?.imageSize?.width ?? 0 >= 3, "image is captured with size")

        print("History")
        let store = HistoryStore(directory: tmp, testCipher: vault)
        put([(.string, Data("first".utf8))]); store.add(PasteboardMonitor.read(pb, source: nil)!)
        put([(.string, Data("second".utf8))]); store.add(PasteboardMonitor.read(pb, source: nil)!)
        put([(.string, Data("first".utf8)), (.html, Data("<b>first</b>".utf8))])
        let again = store.add(PasteboardMonitor.read(pb, source: nil)!)!
        check(store.items.count == 2, "copying the same text again does not duplicate")
        check(store.items.first === again && again.reps.count == 2, "…it moves to the top with the newest formats")

        store.togglePin(store.items[1])  // pin "second"
        check(store.list().map(\.text) == ["first", "second"], "pins stay in time order in «Все» (numbers are pure recency)")
        check(store.list(pinnedOnly: true).map(\.text) == ["second"], "pinned tab lists pins")
        check(store.list(query: "FIR").map(\.text) == ["first"], "search is case-insensitive")
        check(store.list(query: "fi zz").isEmpty, "all search words must match")
        put([(.string, Data("ёлка привет".utf8))]); store.add(PasteboardMonitor.read(pb, source: nil)!)
        check(store.list(query: "ПРИВ").count == 1, "Cyrillic search works")

        store.rename(store.items[0], to: "  Ёлочный текст ")
        check(store.items[0].pinned && store.items[0].name == "Ёлочный текст", "naming trims and pins")
        check(store.list(query: "ёлочный").count == 1, "search finds pin names")
        check(store.list(pinnedOnly: true).map(\.text) == ["second", "ёлка привет"], "new pins go to the end (stable numbers)")
        store.movePin(store.items[0], by: -1)
        check(store.list(pinnedOnly: true).map(\.text) == ["ёлка привет", "second"], "pins can be reordered")
        put([(.string, Data("https://a.example".utf8))]); store.add(PasteboardMonitor.read(pb, source: nil)!)
        check(store.list(query: "@nothing").isEmpty, "@app filters by source app")
        do {
            let found = ClipItem(kind: .text, fullText: "Crème BRÛLÉE recipe", hash: "", source: nil)
            func finds(_ q: String) -> Bool { found.matches(SearchTerm.parse(q)) }
            check(finds("creme brulee") && finds("BRÛLÉE") && !finds("brulees"), "search ignores case and accents")
            found.sourceName = "Safari"
            found.name = "Dessert"
            check(finds("@safari dess") && !finds("@dessert") && !finds("safari2"), "app and name are searchable once set")
            found.ocrText = "ВЕСНА"
            check(finds("весна"), "recognized text is searchable once set")
            found.setText("other words")
            check(finds("other") && !finds("creme"), "search follows edits")
            found.secret = true
            check(!finds("other") && finds("dessert"), "masking removes the text from search")
        }
        let doomed = store.items[0], before = store.items.map(\.id)
        store.remove(doomed)
        check(!store.items.contains { $0 === doomed }, "delete removes the item")
        store.undoRemove()
        check(store.items.map(\.id) == before && store.fullText(doomed) == doomed.text, "undo puts it back in place, with its data")
        store.remove(doomed)
        store.remove(store.items.last!)   // a newer deletion makes the older one final
        check(!FileManager.default.fileExists(atPath: tmp.appendingPathComponent("blobs/\(doomed.id.uuidString)").path),
              "only the last deletion can be undone; older ones are gone from disk")
        store.undoRemove()
        do {
            put([(.string, Data("copied twice".utf8))]); let twin = store.add(PasteboardMonitor.read(pb, source: nil)!)!
            store.remove(twin)
            put([(.string, Data("copied twice".utf8))]); store.add(PasteboardMonitor.read(pb, source: nil)!)
            store.undoRemove()
            check(store.items.filter { $0.hash == twin.hash }.count == 1 && store.items.contains { $0 === twin },
                  "undo after copying it again leaves one copy: the original")
            store.remove(twin)
            store.purgeUndo()
        }
        store.rename(store.items[0], to: "")
        check(store.items[0].name == nil && store.items[0].pinned, "clearing a name keeps the pin")
        check(store.fullText(store.items[0]) == "ёлка привет", "full text is read back from disk")

        store.saveNow()
        let reloaded = HistoryStore(directory: tmp, testCipher: vault)
        check(reloaded.items.count == 3 && reloaded.pins.count == 2, "history and pins survive a restart")
        let perms = (try? FileManager.default.attributesOfItem(atPath: tmp.appendingPathComponent("index.json").path))?[.posixPermissions] as? Int
        check(perms == 0o600, "index file is private (0600)")

        Settings.shared.historyLimit = 20
        for i in 0..<30 { put([(.string, Data("n\(i)".utf8))]); store.add(PasteboardMonitor.read(pb, source: nil)!) }
        check(store.items.filter { !$0.pinned }.count == 20 && store.items.contains { $0.pinned },
              "limit drops the oldest but never pinned")
        let kept30 = store.items.count
        check(store.surplus(count: 25).isEmpty && store.surplus(count: 5).count == 15 && store.items.count == kept30,
              "Settings can count what a lower limit removes without removing it")
        Settings.shared.historyLimit = 300

        store.clear(keepPinned: true)
        check(store.items.count == 2 && store.items.allSatisfy(\.pinned), "clear keeps pinned")

        print("Short memory")
        let memDir = tmp.appendingPathComponent("memory")
        let mem = HistoryStore(directory: memDir, testCipher: vault)
        func text(_ t: String) -> Capture? {
            put([(.string, Data(t.utf8))]); return PasteboardMonitor.read(pb, source: nil)
        }
        let old = mem.add(text("old copy")!)!, used = mem.add(text("old but pasted")!)!, kept = mem.add(text("old but pinned")!)!
        let fresh = mem.add(text("fresh copy")!)!
        let weekAgo = Date().addingTimeInterval(-8 * 86_400)
        for i in [old, used, kept] { i.date = weekAgo }
        mem.togglePin(kept)
        mem.markUsed(used)
        let gone = mem.forgetOld()
        check(gone == 1 && !mem.items.contains { $0 === old }, "unpinned items you haven't touched for a week are forgotten")
        check(mem.items.contains { $0 === used }, "pasting something keeps it")
        check(mem.items.contains { $0 === kept }, "pinned items are never forgotten")
        check(mem.items.contains { $0 === fresh }, "recent copies stay")
        check(!FileManager.default.fileExists(atPath: memDir.appendingPathComponent("blobs/\(old.id.uuidString)").path),
              "forgotten items leave no files behind")

        print("⌘C twice")
        var dc = DoubleCopyDetector()
        let t0 = Date()
        check(!dc.register("a", at: t0), "one copy is just a copy")
        check(dc.register("a", at: t0.addingTimeInterval(0.3)), "the same thing twice quickly pins it")
        check(!dc.register("a", at: t0.addingTimeInterval(0.5)), "a third press doesn't count again")
        check(!dc.register("b", at: t0.addingTimeInterval(2)) && !dc.register("b", at: t0.addingTimeInterval(3.5)),
              "copying the same thing again later is not a double copy")
        check(!dc.register("c", at: t0.addingTimeInterval(5)) && !dc.register("d", at: t0.addingTimeInterval(5.2)),
              "two different things in a row are not a double copy")

        print("Secrets (only hidden on screen)")
        func secret(_ t: String) -> Bool {
            ClipItem.looksLikeSecret(ClipItem(kind: .text, fullText: t, hash: "", source: nil))
        }
        check(secret("Ram3Local!Dev7q"), "a typical password is hidden")
        check(secret("ghp_A1b2C3d4E5f6G7h8I9j0KlMn"), "a GitHub token is hidden")
        check(secret("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc123XYZ"), "a JWT is hidden")
        for t in ["admin@ram.local", "HistoryStore.swift", "https://example.com/a?b=1", "Встреча в четверг",
                  "3f2a9c1", "550e8400-e29b-41d4-a716-446655440000", "+7 (999) 123-45-67", "user_id", "localhost:8080", #"{"id":5,"tags":["a","b"]}"#, #"<b>Hi1!</b>"#] {
            check(!secret(t), "not a secret: \(t)")
        }
        for t in [#"<li class="task-list-item-checkbox">"#, "npm i disk-usage-analyzer", "The bearer instrument is valid",
                  "Forgot password: follow this link", #"password = getenv("DB_PASSWORD")"#, "Ask-the-team-before-merging",
                  "Password: Required"] {
            check(!secret(t), "ordinary text is not a secret: \(t)")
        }
        for t in ["export OPENAI_KEY=sk-proj4AbCdEfGhIjKlMn", "Authorization: Bearer abc123def456ghi789jkl",
                  "password: Hunter2Hunter2", "api_key=9f8e7d6c5b4a3210", "DB_PASSWORD=correcthorse",
                  "password: correctHorseBattery"] {
            check(secret(t), "embedded secret is hidden: \(t.prefix(14))…")
        }
        let cached = ClipItem(kind: .text, fullText: "plain words", hash: "", source: nil)
        check(!cached.isSecret, "cache starts from the check")
        cached.setText("Ram3Local!Dev7q")
        check(cached.isSecret, "editing the text re-runs the secret check")
        let manual = ClipItem(kind: .text, fullText: "Ram3Local!Dev7q", hash: "", source: nil)
        manual.secret = false
        check(!manual.isSecret && manual.listTitle == "Ram3Local!Dev7q", "you can say it's not a secret")
        manual.secret = nil
        check(manual.listTitle == "Ra" + ClipItem.dots, "a hidden secret shows only its first two characters")
        let token = ClipItem(kind: .text, fullText: "ghp_A1b2C3d4E5f6G7h8I9j0KlMn", hash: "", source: nil)
        check(token.listTitle == "ghp_" + ClipItem.dots, "a token shows only its public prefix")
        let short = ClipItem(kind: .text, fullText: "Ab1!xy", hash: "", source: nil)
        short.secret = true
        check(short.listTitle == "A" + ClipItem.dots, "short secrets show less")
        let long = ClipItem(kind: .text, fullText: "Ab1!xyZZ99##qqWW", hash: "", source: nil)
        long.secret = true
        check(long.listTitle.count == short.listTitle.count + 1, "the mask doesn't give the length away")
        manual.name = "Пароль RAM"
        check(manual.listTitle == "Пароль RAM", "a name is shown instead of the mask")

        print("Editing")
        let ed = store.items.first!
        store.updateText(ed, "SELECT 1;")
        check(store.fullText(ed) == "SELECT 1;" && ed.kind == .text && ed.hash == Hashing.text("SELECT 1;"), "edited text is saved as plain text")

        do {
            let same = HistoryStore(directory: tmp.appendingPathComponent("same"), testCipher: vault)
            let first = same.add(text("alpha")!)!, second = same.add(text("beta")!)!
            same.rename(first, to: "Greek")
            same.setSecret(first, true)
            check(same.updateText(second, "alpha") && same.items.count == 1 && same.items[0] === second &&
                  second.pinned && second.name == "Greek" && second.isSecret, "editing into a copy of another item merges them, with pin, name and mask")
            check(!FileManager.default.fileExists(atPath: same.directory.appendingPathComponent("blobs/\(first.id)").path),
                  "the merged item leaves no files behind")
            let other = same.add(text("gamma")!)!
            same.rename(other, to: "Third")
            same.updateText(other, "alpha")
            check(same.items.count == 2, "two pins with the same text both stay")
            let limits = same.add(text("one")!)!
            _ = same.add(text("two")!)
            limits.date = Date().addingTimeInterval(-8 * 86_400)
            check(same.surplus(days: 30).isEmpty && same.trim() == 1 && !same.items.contains { $0 === limits }, "a changed limit applies right away")
        }

        print("Recovery")
        mem.remove(fresh)
        mem.purgeUndo()
        check(!mem.canUndoRemove && !FileManager.default.fileExists(atPath: memDir.appendingPathComponent("blobs/\(fresh.id)").path), "expired undo removes files")
        mem.saveNow()
        let index = memDir.appendingPathComponent("index.json")
        let bad = Data("broken".utf8)
        try! bad.write(to: index)
        let damaged = HistoryStore(directory: memDir, testCipher: vault)
        damaged.saveNow()
        check(damaged.canStartFresh && !mem.canStartFresh, "an unreadable history can be set aside, a working one can't")
        check(damaged.loadFailed && (try? Data(contentsOf: index)) == bad && mem.data(kept, kept.reps[0]) != nil, "invalid index and blobs survive quit")
        try! FileManager.default.removeItem(at: index)
        check(HistoryStore(directory: memDir, testCipher: vault).loadFailed, "missing index with existing blobs blocks recording")

        do {
            let broken = HistoryStore(directory: memDir, testCipher: vault)
            let aside = try! broken.setAside()
            let clean = HistoryStore(directory: memDir, testCipher: vault)
            check(!clean.loadFailed && clean.items.isEmpty, "a new history starts after setting the old one aside")
            check(FileManager.default.fileExists(atPath: aside.appendingPathComponent("blobs/\(kept.id)/\(kept.reps[0].file)").path),
                  "and the old files are kept")
        }

        print("Privacy")
        for value in ["MySecret!123", "curl -H 'Authorization: Bearer demo12345678'",
                      "https://example.com/?access_token=example123", "export X=ghp_example123456789"] {
            let sample = text(value)!
            check(!PasteboardMonitor.shouldRecord(sample, skipSecrets: true), "sensitive copy excluded before storage")
            check(PasteboardMonitor.shouldRecord(sample, skipSecrets: false), "optional capture works")
        }
        check(PasteboardMonitor.shouldRecord(text("let total = price * count")!, skipSecrets: true), "ordinary code survives")
        check(!manual.matches(SearchTerm.parse("Local")) && manual.matches(SearchTerm.parse("RAM")), "secret searchable only by metadata")

        print("Paste destination")
        let target = PasteTarget(pid: 7, window: 10)
        check(target.permits(target, expected: 4, actual: 4), "unchanged destination")
        check(!target.permits(.init(pid: 8, window: 10), expected: 4, actual: 4), "different app cancels paste")
        check(!target.permits(.init(pid: 7, window: 11), expected: 4, actual: 4), "different window cancels paste")
        check(!target.permits(target, expected: 4, actual: 5), "new copy cancels paste")
        check(!target.permits(nil, expected: 4, actual: 4), "unknown target cancels paste")
        let desktop = PasteTarget(pid: 7, window: nil)
        check(desktop.permits(.init(pid: 7, window: nil), expected: 4, actual: 4), "an app without a document window can be pasted into")
        check(!desktop.permits(target, expected: 4, actual: 4), "a window opening meanwhile cancels paste")

        print("Write failures")
        let fm = FileManager.default
        let testDir = tmp.appendingPathComponent("failure")
        let testStore = HistoryStore(directory: testDir, testCipher: vault)
        let original = testStore.add(text("original")!)!
        let oldReps = original.reps.map(\.file)
        var errors = 0
        testStore.onWriteError = { errors += 1 }
        let live = testDir.appendingPathComponent("index.json")
        let backup = testDir.appendingPathComponent("saved.json")
        try! fm.moveItem(at: live, to: backup)
        try! fm.createDirectory(at: live, withIntermediateDirectories: false)
        check(!testStore.updateText(original, "edited"), "failed index commit rejects edit")
        check(testStore.add(text("original")!) == nil, "failed duplicate refresh rejected")
        check(testStore.add(text("another")!) == nil, "failed new capture rejected")
        testStore.clear()
        check(testStore.items.first === original && errors == 4, "clear rolls back and each failure is reported")
        check(original.reps.map(\.file) == oldReps && testStore.fullText(original) == "original", "old files retained")
        try! fm.removeItem(at: live)
        try! fm.moveItem(at: backup, to: live)
        let reopened = HistoryStore(directory: testDir, testCipher: vault)
        check(reopened.items.count == 1 && reopened.fullText(reopened.items[0]) == "original", "previous generation survives restart")
        let blobDir = testDir.appendingPathComponent("blobs")
        let savedDir = testDir.appendingPathComponent("saved")
        try! fm.moveItem(at: blobDir, to: savedDir)
        try! Data([0]).write(to: blobDir)
        check(!testStore.updateText(original, "edited") && errors == 5, "blob failure rejected before commit")
        try! fm.removeItem(at: blobDir)
        try! fm.moveItem(at: savedDir, to: blobDir)
        check(testStore.fullText(original) == "original", "original intact after blob failure")
        let new = testStore.add(text("abc")!)!
        let cap = new.reps.reduce(0) { $0 + $1.size }
        check(testStore.overLimit(bytes: cap).first === original, "disk cap evicts oldest first")
        testStore.togglePin(original)
        check(testStore.overLimit(bytes: cap).isEmpty, "pins excluded from disk cap")

        print("Encrypted storage")
        do {
            // A history left by an older version that quit between writing blobs and saving the index.
            let stale = tmp.appendingPathComponent("stale")
            let note = ClipItem(kind: .text, fullText: "meeting notes", hash: Hashing.text("meeting notes"), source: nil)
            let picture = ClipItem(kind: .image, fullText: "Image", hash: "img", source: nil)
            let keep = ClipItem(kind: .text, fullText: "keep me", hash: Hashing.text("keep me"), source: nil)
            let kept = Data("keep me".utf8)
            note.reps = [Representation(item: 0, type: NSPasteboard.PasteboardType.string.rawValue, file: "0-0.bin", size: 99)]
            picture.reps = [Representation(item: 0, type: NSPasteboard.PasteboardType.png.rawValue, file: "0-0.bin", size: 10)]
            keep.reps = [Representation(item: 0, type: NSPasteboard.PasteboardType.string.rawValue, file: "0-0.bin", size: kept.count)]
            for i in [note, picture, keep] {
                try! fm.createDirectory(at: stale.appendingPathComponent("blobs/\(i.id)"), withIntermediateDirectories: true)
            }
            try! Data("short".utf8).write(to: stale.appendingPathComponent("blobs/\(note.id)/0-0.bin"))
            try! kept.write(to: stale.appendingPathComponent("blobs/\(keep.id)/0-0.bin"))
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            try! enc.encode([note, picture, keep]).write(to: stale.appendingPathComponent("index.json"))
            let opened = HistoryStore(directory: stale, testCipher: vault)
            check(!opened.loadFailed, "a stale blob doesn't stop the app from starting")
            check(opened.items.map(\.id) == [note.id, keep.id] && opened.fullText(opened.items[0]) == "short" &&
                  opened.items[0].reps.first?.size == 5 && opened.fullText(opened.items[1]) == "keep me",
                  "a stale size keeps the file as written; an image with no data left is dropped")
        }
        let legacy = tmp.appendingPathComponent("legacy")
        let legacyIndex = legacy.appendingPathComponent("index.json")
        let password = "DemoOnly!87Secure"
        let pin = ClipItem(kind: .rich, fullText: password, hash: Hashing.text(password), source: nil)
        pin.name = "Synthetic local login"
        pin.pinned = true
        pin.pinnedAt = Date()
        let dir = legacy.appendingPathComponent("blobs/\(pin.id)")
        try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let bytes = Data(password.utf8)
        let html = Data("<b>\(password)</b>".utf8)
        pin.reps = [
            Representation(item: 0, type: NSPasteboard.PasteboardType.string.rawValue, file: "0-0.bin", size: bytes.count),
            Representation(item: 0, type: NSPasteboard.PasteboardType.html.rawValue, file: "0-1.bin", size: html.count)
        ]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let originalIndex = try! encoder.encode([pin])
        try! originalIndex.write(to: legacyIndex)
        let oldText = dir.appendingPathComponent("0-0.bin")
        let oldHTML = dir.appendingPathComponent("0-1.bin")
        try! bytes.write(to: oldText)
        let tampered = String(decoding: originalIndex, as: UTF8.self).replacingOccurrences(of: "0-1.bin", with: "..\\/0-1.bin")
        try! Data(tampered.utf8).write(to: legacyIndex)
        let failed = HistoryStore(directory: legacy, testCipher: vault)
        check(failed.loadFailed && !failed.saveNow() && (try? Data(contentsOf: legacyIndex)) == Data(tampered.utf8) &&
              (try? Data(contentsOf: oldText)) == bytes, "failed migration preserves originals")
        try! originalIndex.write(to: legacyIndex)
        try! html.write(to: oldHTML)
        let migrated = HistoryStore(directory: legacy, testCipher: vault)
        check(!migrated.loadFailed && migrated.pins.first?.id == pin.id && migrated.pins.first?.name == pin.name,
              "migration preserves named pins")
        check(!fm.fileExists(atPath: oldText.path) && !fm.fileExists(atPath: oldHTML.path), "legacy plaintext removed after commit")
        let encryptedIndex = try! Data(contentsOf: legacyIndex)
        check(HistoryCipher.encrypted(encryptedIndex) && encryptedIndex.range(of: bytes) == nil &&
              encryptedIndex.range(of: Data(pin.name!.utf8)) == nil, "index protects labels and content")
        let wrong = HistoryStore(directory: legacy, testCipher: HistoryCipher(key: SymmetricKey(size: .bits256)))
        check(wrong.loadFailed && !wrong.saveNow() && (try? Data(contentsOf: legacyIndex)) == encryptedIndex,
              "unavailable original key cannot overwrite index")
        let restarted = HistoryStore(directory: legacy, testCipher: vault)
        let restored = restarted.pins[0]
        check(restored.isSecret && restored.listTitle == pin.name && restarted.fullText(restored) == password &&
              restarted.data(restored, restored.reps[1]) == html, "secret stays masked, named and pasteable after restart")
        check(restored.reps.allSatisfy { rep in
            let stored = try! Data(contentsOf: dir.appendingPathComponent(rep.file))
            return HistoryCipher.encrypted(stored) && stored.range(of: bytes) == nil
        }, "every representation is encrypted")
        let firstFile = dir.appendingPathComponent(restored.reps[0].file)
        let secondFile = dir.appendingPathComponent(restored.reps[1].file)
        try! Release.swap(firstFile, secondFile)
        check(restarted.data(restored, restored.reps[0]) == nil, "misplaced encrypted representation rejected")
        try! Release.swap(firstFile, secondFile)
        let freshCopy = restarted.add(text(password)!)!
        check(freshCopy === restored && freshCopy.pinned && freshCopy.name == pin.name, "recopy keeps the same pin")
        check(restarted.updateText(freshCopy, "Next!Login74") && restarted.fullText(freshCopy) == "Next!Login74" &&
              freshCopy.isSecret, "encrypted edit survives readback")
        try! originalIndex.write(to: legacyIndex)
        check(HistoryStore(directory: legacy, testCipher: vault).loadFailed, "migrated store refuses plaintext downgrade")

        print("Pastefin sessions")
        let session = HistoryStore(directory: tmp.appendingPathComponent("session"), testCipher: vault)
        let monitor = PasteboardMonitor(store: session, pasteboard: pb)
        let writer = Paster(store: session, monitor: monitor)
        writer.writeText("Ram3Local!Dev7q")
        check(pb.types?.contains(Paster.concealed) == true, "a pasted secret is marked concealed for other clipboard tools")
        writer.writeText("plain words")
        check(pb.types?.contains(Paster.concealed) == false, "ordinary text is pasted unmarked")
        writer.pasteText("correct horse\nuser name", sensitive: true)
        check(pb.types?.contains(Paster.concealed) == true, "pasting together keeps the mark of a manually masked item")
        do {
            let files = ["/tmp/a b.txt", "/tmp/c.txt"].map { URL(fileURLWithPath: $0) }
            pb.clearContents()
            pb.writeObjects(files.map { $0 as NSURL })
            let both = HistoryStore(directory: tmp.appendingPathComponent("files"), testCipher: vault)
            let dragged = PanelController.dragItems(both.add(PasteboardMonitor.read(pb, source: nil)!)!, store: both)
            check(dragged.compactMap { $0.string(forType: .fileURL).flatMap(URL.init(string:))?.path } == files.map(\.path), "dragging a clip of several files carries all of them")
        }

        print("Record only with shortcut")
        do {
            let chosen = HistoryStore(directory: tmp.appendingPathComponent("chosen"), testCipher: vault)
            let picky = PasteboardMonitor(store: chosen, pasteboard: pb)
            picky.explicitOnly = true
            var doubles = 0
            picky.onCapture = { _, twice in if twice { doubles += 1 } }
            func copy(_ value: String) { put([(.string, Data(value.utf8))]); picky.tick() }
            copy("ordinary copy")
            check(chosen.items.isEmpty, "an ordinary ⌘C is not saved")
            picky.armForNextCopy()
            copy("worth keeping")
            check(chosen.items.map(\.text) == ["worth keeping"], "the save shortcut records the next copy")
            copy("after the save")
            check(chosen.items.count == 1, "only that one copy")
            copy("after the save")
            check(chosen.items.first?.text == "after the save" && doubles == 1, "copying twice still saves and pins")
            picky.recordsEverything = { true }
            copy("queued")
            check(chosen.items.first?.text == "queued", "a running queue records every copy")
            picky.recordsEverything = { false }
            put([(.string, Data("already copied".utf8))])
            picky.noteOwnWrite()
            pb.clearContents(); pb.setString("already copied", forType: .string)
            check(picky.saveCurrent()?.text == "already copied", "Save Clipboard keeps what is on the clipboard now")
            picky.tick()
            check(chosen.items.count == 4, "and isn't recorded twice")

            var secrets = 0, skipped = 0
            picky.onSkippedSecret = { secrets += 1 }
            picky.onSkippedSave = { skipped += 1 }
            Settings.shared.skipSecrets = true
            copy("Ram3Local!Dev7q")
            check(secrets == 0, "an ordinary copy of a password says nothing: it was never going to be saved")
            copy("Ram3Local!Dev7q")
            check(secrets == 1 && chosen.items.count == 4, "copying it twice asks to keep it, and the filter says no")
            picky.armForNextCopy()
            copy("Other4Local!Dev7q")
            copy("a later ordinary copy")
            check(secrets == 2 && chosen.items.count == 4, "a refused save doesn't carry over to the next copy")
            Settings.shared.skipSecrets = false
            picky.armForNextCopy()
            put([(.string, Data("private".utf8)), (Paster.concealed, Data())])
            picky.tick()
            copy("another ordinary copy")
            check(skipped == 1 && chosen.items.count == 4, "saving a private copy is refused with a reason")
            var denied = 0
            picky.onAccessDenied = { denied += 1 }
            ClipboardAccess.probe = { .denied }
            pb.clearContents()
            picky.tick()
            ClipboardAccess.probe = { .allowed }
            check(denied == 1, "a refusal by macOS is reported")
        }
        do {
            var resumed = 0
            let timed = PasteboardMonitor(store: session, pasteboard: pb)
            timed.onAutoResume = { resumed += 1 }
            timed.pause(for: -1)
            timed.tick()
            timed.tick()
            check(resumed == 1 && !timed.isPaused, "a timed pause ends once and says so")
        }
        func capture(_ value: String) {
            put([(.string, Data(value.utf8))])
            monitor.tick()
        }
        func recent(_ count: Int) -> [String]? {
            session.trail.last(count, in: session.items)?.map(\.text)
        }
        monitor.setConsent(false)
        capture("before consent")
        monitor.resume()
        capture("after resume without consent")
        monitor.setConsent(true)
        monitor.tick()
        check(session.items.isEmpty, "no capture or backfill before consent")
        for s in ["A", "B", "A"] { capture(s) }
        check(recent(3) == ["A","B","A"] && session.items.count == 2, "repeat without duplicate rows")
        for s in ["X","A","B","A"] { capture(s) }
        check(recent(3) == ["A","B","A"], "unrelated older item never fills a repeat")
        let bClip = session.items.first { $0.text == "B" }!
        session.togglePin(bClip)
        for s in ["X","A","B","C"] { capture(s) }
        check(recent(3) == ["A","B","C"], "recopied pin stays in chronological order")
        let abc = session.trail.last(3, in: session.items)!
        let shelf = Shelf.combine([abc[1],abc[0]], with: [abc[0],abc[2]])
        check(shelf.map(\.text) == ["B","A","C"], "shelf merges picks without duplicates")
        for n in [1,0,1,2] {
            writer.paste(shelf[n], plain: true)
            monitor.tick()
            check(pb.string(forType: .string) == shelf[n].text, "shelf pick can be repeated with no queue")
        }
        check(recent(3) == ["A","B","C"], "writes by Pastefin do not add copy events")
        session.remove(bClip)
        check(recent(2) == nil && recent(1) == ["C"], "deletion breaks a series")
        session.undoRemove()
        check(recent(2) == nil, "undo does not backfill an old series")
        capture("D")
        session.updateText(abc[2], "modified")
        check(recent(2) == nil, "editing cannot silently change an earlier copy")
        put([(.string, Data("protected".utf8)), (.init("org.nspasteboard.ConcealedType"), Data())])
        monitor.tick()
        capture("E")
        check(recent(2) == nil && recent(1) == ["E"], "protected copy breaks the sequence")
        for n in 1...12 { capture("value\(n)") }
        check(recent(10) == nil && recent(9)?.first == "value4", "only nine events retained")
        check(Shelf.combine(session.items, with: []).count == 9, "shelf has nine slots")
        let nextSession = HistoryStore(directory: session.directory, testCipher: vault)
        check(nextSession.trail.last(1, in: nextSession.items) == nil, "restart cannot pull an old item into a series")

        print("Text recognition languages")
        let vision = ["en-US", "fr-FR", "de-DE", "zh-Hans", "zh-Hant", "ru-RU", "uk-UA"]
        check(OCR.pick(["uk-UA", "de-AT"], from: vision) == ["uk-UA", "de-DE", "en-US", "ru-RU"], "your languages come first")
        check(OCR.pick(["zh-Hant-TW", "xx"], from: vision) == ["zh-Hant", "en-US", "ru-RU"], "the right Chinese script; unknown languages are ignored")

        print("Cards and VoiceOver")
        func kind(_ s: String) -> String { ClipItem(kind: .text, fullText: s, hash: "", source: nil).typeLabel }
        check(kind("mira@example.com") == "Email" && kind(" mira.chen+a@mail.example.co ") == "Email", "one address is an email")
        check(["@mira", "git@github.com:akhromets/pastefin.git", "p@ssword", "a@b", "a@b.c", "mira@example.com, x@example.com", "a@@b.com", "hi mira@example.com"]
                .allSatisfy { kind($0) != "Email" }, "handles, Git remotes and passwords are not")
        let moment = Date()
        check(ClipItem.age(moment, now: moment) == "now" && ClipItem.age(moment.addingTimeInterval(1), now: moment) == "now", "a fresh copy says now")
        check(ClipItem.age(moment.addingTimeInterval(-60), now: moment) == "1 min. ago", "older copies say how old they are")
        do {
            let card = ClipItem(kind: .text, fullText: "Studio visit", hash: "", source: nil)
            card.sourceName = "Notes"
            card.pinned = true
            card.date = moment.addingTimeInterval(-120)
            check(card.spoken(rank: 2, of: 3, now: moment) == "Studio visit, Text, from Notes, 2 minutes ago, pinned, selected, number 2 of 3", "VoiceOver hears everything on the card")
            card.secret = true
            check(!card.spoken().contains("Studio") && card.spoken().contains("Hidden"), "but not a hidden text")
        }
        for (look, dark) in [(NSAppearance.Name.aqua, false), (.darkAqua, true)] {
            NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
                let card = NSColor.controlBackgroundColor.usingColorSpace(.sRGB)!
                let quiet = NSColor.quiet.usingColorSpace(.sRGB)!.contrast(on: card)
                check(quiet >= 4.5, "small text is easy to read, \(dark ? "dark" : "light") (\(String(format: "%.1f", quiet)))")
                let accents: [NSColor] = [.systemBlue, .systemPurple, .systemPink, .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemGray]
                check(accents.allSatisfy { NSColor.readable($0, dark: dark).contrast(on: dark ? NSColor(white: 0.18, alpha: 1) : NSColor(white: 0.92, alpha: 1)) >= 4.5 },
                      "with any accent colour, \(dark ? "dark" : "light")")
            }
        }

        print("Updates")
        let feed = Data("""
        [{"tag_name":"v8.0.0","draft":true,"prerelease":false},
         {"tag_name":"v9.0.0","draft":false,"prerelease":true},
         {"tag_name":"v2.10.0","draft":false,"prerelease":false},
         {"tag_name":"v2.9.0","draft":false,"prerelease":false}]
        """.utf8)
        check((try? Release.publicVersion(feed, installed: "2.0.0")) == "v2.10.0", "latest stable public version")
        check(try! Release.publicVersion(feed, installed: "2.10.0") == nil, "no public downgrade")
        check(Release.newer("v1.10.0", than: "1.9.9"), "numeric version order")
        for tag in ["v1.1.0", "v1.0.9", "v1.2.0-rc1", "v2..0", "v02.0.0", "main"] {
            check(!Release.newer(tag, than: "1.1.0"), "reject \(tag)")
        }
        let a = tmp.appendingPathComponent("a"), b = tmp.appendingPathComponent("b")
        try! Data([1]).write(to: a)
        try! Data([2]).write(to: b)
        try! Release.swap(a, b)
        check((try? Data(contentsOf: a)) == Data([2]) && (try? Data(contentsOf: b)) == Data([1]), "atomic exchange retains previous contents")

        print(failures == 0 ? "All checks passed" : "\(failures) check(s) failed")
        return failures == 0
    }
}
