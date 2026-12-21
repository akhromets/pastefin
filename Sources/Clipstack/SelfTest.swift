import AppKit

/// `Clipstack --selftest`: checks capture filtering and history logic on a private pasteboard
/// and a temporary store. Never touches the real clipboard or your history.
enum SelfTest {
    private static var failures = 0

    private static func check(_ cond: Bool, _ name: String) {
        print((cond ? "  ok   " : "  FAIL ") + name)
        if !cond { failures += 1 }
    }

    static func run() -> Bool {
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
        let store = HistoryStore(directory: tmp)
        put([(.string, Data("first".utf8))]); store.add(PasteboardMonitor.read(pb, source: nil)!)
        put([(.string, Data("second".utf8))]); store.add(PasteboardMonitor.read(pb, source: nil)!)
        put([(.string, Data("first".utf8)), (.html, Data("<b>first</b>".utf8))])
        let again = store.add(PasteboardMonitor.read(pb, source: nil)!)
        check(store.items.count == 2, "copying the same text again does not duplicate")
        check(store.items.first === again && again.reps.count == 2, "…it moves to the top with the newest formats")

        store.togglePin(store.items[1])  // pin "second"
        check(store.list().map(\.text) == ["first", "second"], "pins stay in time order in «Все» (numbers are pure recency)")
        check(store.list(scope: .pinned).map(\.text) == ["second"], "pinned tab lists pins")
        check(store.list(query: "FIR").map(\.text) == ["first"], "search is case-insensitive")
        check(store.list(query: "fi zz").isEmpty, "all search words must match")
        put([(.string, Data("ёлка привет".utf8))]); store.add(PasteboardMonitor.read(pb, source: nil)!)
        check(store.list(query: "ПРИВ").count == 1, "Cyrillic search works")

        store.rename(store.items[0], to: "  Ёлочный текст ")
        check(store.items[0].pinned && store.items[0].name == "Ёлочный текст", "naming trims and pins")
        check(store.list(query: "ёлочный").count == 1, "search finds pin names")
        check(store.list(scope: .pinned).map(\.text) == ["second", "ёлка привет"], "new pins go to the end (stable numbers)")
        store.movePin(store.items[0], by: -1)
        check(store.list(scope: .pinned).map(\.text) == ["ёлка привет", "second"], "pins can be reordered")
        put([(.string, Data("https://a.example".utf8))]); store.add(PasteboardMonitor.read(pb, source: nil)!)
        check(store.list(scope: .links).count == 1 && store.list(scope: .text).allSatisfy { $0.kind != .link }, "type filters")
        check(store.list(query: "@nothing").isEmpty, "@app filters by source app")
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
        store.rename(store.items[0], to: "")
        check(store.items[0].name == nil && store.items[0].pinned, "clearing a name keeps the pin")
        check(store.fullText(store.items[0]) == "ёлка привет", "full text is read back from disk")

        store.saveNow()
        let reloaded = HistoryStore(directory: tmp)
        check(reloaded.items.count == 3 && reloaded.pins.count == 2, "history and pins survive a restart")
        let perms = (try? FileManager.default.attributesOfItem(atPath: tmp.appendingPathComponent("index.json").path))?[.posixPermissions] as? Int
        check(perms == 0o600, "index file is private (0600)")

        Settings.shared.historyLimit = 20
        for i in 0..<30 { put([(.string, Data("n\(i)".utf8))]); store.add(PasteboardMonitor.read(pb, source: nil)!) }
        check(store.items.filter { !$0.pinned }.count == 20 && store.items.contains { $0.pinned },
              "limit drops the oldest but never pinned")
        UserDefaults.standard.removeObject(forKey: "historyLimit")

        store.clear(keepPinned: true)
        check(store.items.count == 2 && store.items.allSatisfy(\.pinned), "clear keeps pinned")

        print("Short memory")
        let memDir = tmp.appendingPathComponent("memory")
        let mem = HistoryStore(directory: memDir)
        func text(_ t: String) -> Capture? {
            put([(.string, Data(t.utf8))]); return PasteboardMonitor.read(pb, source: nil)
        }
        let old = mem.add(text("old copy")!), used = mem.add(text("old but pasted")!), kept = mem.add(text("old but pinned")!)
        let fresh = mem.add(text("fresh copy")!)
        let weekAgo = Date().addingTimeInterval(-8 * 86_400)
        for i in [old, used, kept] { i.date = weekAgo }
        mem.togglePin(kept)
        mem.markUsed(used)
        let gone = mem.forgetOld(after: 7 * 86_400)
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

        print("Paste as…")
        check(Transform.jsonPretty.apply(#"{"b":1,"a":[1,2],"s":"x, y: {z}"}"#) == "{\n  \"b\": 1,\n  \"a\": [\n    1,\n    2\n  ],\n  \"s\": \"x, y: {z}\"\n}",
              "JSON pretty keeps key order and strings intact")
        check(Transform.jsonCompact.apply("{\n  \"a\" : [ 1, 2 ],\n  \"e\": {}\n}") == #"{"a":[1,2],"e":{}}"#, "JSON compact")
        check(Transform.jsonPretty.apply("not json") == nil, "JSON only for JSON")
        check(Transform.cleanURL.apply("see https://x.com/p?id=5&utm_source=tg&fbclid=1 now") == "see https://x.com/p?id=5 now",
              "tracking parameters are removed, others kept")
        check(Transform.oneLine.apply("a\n  b\n\nc") == "a b c", "one line")
        check(Transform.applicable(to: "hello").contains(.upper) && !Transform.applicable(to: "hello").contains(.trim),
              "only transforms that change something are offered")

        print("Editing")
        let ed = store.items.first!
        store.updateText(ed, "SELECT 1;")
        check(store.fullText(ed) == "SELECT 1;" && ed.kind == .text && ed.hash == Hashing.text("SELECT 1;"), "edited text is saved as plain text")

        print(failures == 0 ? "All checks passed" : "\(failures) check(s) failed")
        return failures == 0
    }
}
