import SwiftUI
import AppKit

enum Layout: Int, CaseIterable {
    case quick, inspect, cards
    var label: String { ["Quick List", "Preview", "Card Strip"][rawValue] }
    var icon: String { ["list.bullet", "rectangle.split.2x1", "rectangle.stack"][rawValue] }
}

struct Clip: Identifiable {
    enum Kind: String { case text = "Text", link = "Link", code = "Code", email = "Email", image = "Image", hidden = "Hidden" }
    let id: Int
    let kind: Kind
    let text: String
    let source: String
    let ago: String
    var title: String { kind == .hidden ? "Local test login" : text }
    var safe: String { kind == .hidden ? "••••••••" : text }
    var appIcon: NSImage { Icons.apps[source] ?? NSApp.applicationIconImage }
    init(_ id: Int, _ kind: Kind, _ text: String, _ source: String, _ ago: String) {
        self.id = id; self.kind = kind; self.text = text; self.source = source; self.ago = ago
    }
}

enum Icons {
    static let apps: [String: NSImage] = {
        var result: [String: NSImage] = [:]
        for name in ["Safari","Notes","Mail","Messages","Terminal","Preview","Xcode"] {
            let path = ["/System/Applications/","/Applications/","/System/Applications/Utilities/"]
                .map { $0 + name + ".app" }.first(where: FileManager.default.fileExists(atPath:))
            if let path { result[name] = NSWorkspace.shared.icon(forFile: path) }
        }
        return result
    }()
}

let samples: [Clip] = [
    Clip(0, .link, "https://tideline.example", "Safari", "Just now"),
    Clip(1, .email, "mira@tideline.example", "Mail", "1 min ago"),
    Clip(2, .text, "Mira Chen", "Messages", "2 min ago"),
    Clip(3, .image, "North Cove · 1440 × 900", "Preview", "6 min ago"),
    Clip(4, .code, "git log --oneline -12", "Terminal", "11 min ago"),
    Clip(5, .text, "Can we move the studio visit to Thursday? I’ll bring the first print proofs.", "Notes", "18 min ago"),
    Clip(6, .hidden, "DemoOnly!73", "Terminal", "25 min ago"),
    Clip(7, .code, "SELECT id, name, email\nFROM contacts\nWHERE active = true\nORDER BY name;", "Xcode", "32 min ago"),
    Clip(8, .text, "Tideline Studio", "Notes", "Yesterday"),
    Clip(9, .link, "https://docs.example/design", "Safari", "Yesterday")
]

final class Session: ObservableObject {
    static let fields = ["Name", "Email", "Website"]
    @Published var layout = Layout.quick
    @Published var dark = true
    @Published var target = 0
    @Published var values = Array(repeating: [Int](), count: 3)
    @Published var selected = 0
    @Published var pins = Set([4,6])
    @Published var onlyPins = false
    @Published var query = ""
    @Published var reveal = false
    @Published var picking = false
    @Published var picks = [Int]()
    @Published var floating = [Int]()
    @Published var queue = [Int]()
    @Published var last: Int? = nil
    @Published var history = true
    @Published var inserted = false
    var focusSearch: (() -> Void)?
    var active: Clip { samples[selected] }
    var results: [Clip] {
        let terms = query.split(whereSeparator: { $0.isWhitespace })
        return samples.filter { item in
            (!onlyPins || pins.contains(item.id)) && terms.allSatisfy { word in
                [item.title,item.source,item.kind.rawValue].joined(separator:" ").localizedCaseInsensitiveContains(String(word))
            }
        }
    }
    var next: Int? { queue.first ?? last }
    var field: String { Self.fields[target] }
    var persistent: Bool { layout == .cards }
    var showPicker: Bool { history || (persistent && floating.isEmpty && queue.isEmpty) }

    func switchTo(_ option: Layout) {
        layout = option
        openHistory()
    }
    func reset() {
        pins = [4,6]; values = Array(repeating: [], count: 3)
        target = 0; queue = []; last = nil; inserted = false
        openHistory()
    }
    func openHistory() {
        query = ""; onlyPins = false; selected = 0; reveal = false
        history = true; picking = false; picks = []; floating = []; queue = []
        focusSearch?()
    }
    func filterChanged() {
        selected = results.first?.id ?? 0
        reveal = false
    }
    func focus(_ id: Int) { selected = id; reveal = false }
    func move(_ n: Int) {
        guard let idx = results.firstIndex(where: { $0.id == selected }) else { return }
        focus(results[min(max(0, idx+n),results.count-1)].id)
    }
    func togglePin(_ id: Int) {
        if pins.contains(id) { pins.remove(id) } else { pins.insert(id) }
        if onlyPins { filterChanged() }
    }
    func pick(_ id: Int) {
        focus(id)
        if let i = picks.firstIndex(of: id) { picks.remove(at:i) }
        else { picks.append(id) }
    }
    func togglePicking() {
        picking.toggle(); picks = []; reveal = false
    }
    func choose(_ id: Int, immediate: Bool = false) {
        if picking { pick(id); return }
        focus(id)
        if immediate || persistent || layout == .quick { paste(id) }
    }
    func chooseField(_ i: Int) {
        target = i; inserted = false
    }
    func keepOpen() {
        guard !picks.isEmpty else { return }
        floating = picks; history = false; picking = false; queue = []; picks = []; reveal = false
    }
    func startQueue() {
        guard picks.count >= 2 else { return }
        let first = picks[0]
        queue = Array(picks.dropFirst())
        picking = false; picks = []; history = false; floating = []
        insert(first)
    }
    func paste(_ id: Int) {
        queue = []; history = false; picking = false; picks = []
        insert(id)
    }
    private func insert(_ id: Int) {
        values[target].append(id)
        last = samples[id].kind == .hidden ? nil : id
        reveal = false; inserted = true
    }
    func again() {
        if !queue.isEmpty { insert(queue.removeFirst()) }
        else if let last { insert(last) }
    }
    func escape() {
        if picking { togglePicking() }
        else if !query.isEmpty && showPicker { query = ""; filterChanged() }
        else if !queue.isEmpty { queue = [] }
        else if !floating.isEmpty { floating = []; openHistory() }
        else if !persistent { history ? (history = false) : openHistory(); reveal = false }
    }
    func handle(_ event: NSEvent) -> Bool {
        let f = event.modifierFlags.intersection([.command,.control,.option,.shift])
        if f == .command {
            switch event.keyCode {
            case 18,19,20: switchTo(Layout(rawValue: Int(event.keyCode)-18)!); return true
            case 9: again(); return true
            case 40: if picking { keepOpen() }; return true
            case 15: reset(); return true
            case 35: if showPicker && !results.isEmpty { togglePin(selected) }; return true
            case 34: if showPicker && active.kind == .hidden && !results.isEmpty { reveal.toggle() }; return true
            case 3: if !showPicker { openHistory() }; focusSearch?(); return true
            default: break
            }
        }
        if event.keyCode == 48 && (f.isEmpty || f == .shift) {
            chooseField((target + (f == .shift ? 2 : 1)) % 3); return true
        }
        if picking && f == .shift && event.keyCode == 36 { startQueue(); return true }
        guard f.isEmpty else { return false }
        if event.keyCode == 53 { escape(); return true }
        guard showPicker else { return false }
        switch event.keyCode {
        case 123,124:
            guard persistent && query.isEmpty else { return false }
            move(event.keyCode == 123 ? -1 : 1); return true
        case 125: move(1); return true
        case 126: move(-1); return true
        case 36,76:
            if !results.isEmpty { choose(selected, immediate:true) }
            return true
        default: return false
        }
    }
}

func testSession() {
    for layout in Layout.allCases {
        let s = Session()
        s.switchTo(layout)
        s.choose(1)
        if layout == .inspect {
            precondition(s.values[0].isEmpty && s.selected == 1)
            s.choose(1, immediate: true)
        }
        s.again()
        precondition(s.values[0] == [1,1])
        s.chooseField(2); s.again()
        precondition(s.values[2] == [1])
        s.reset(); s.togglePicking()
        [2,1,0].forEach(s.pick)
        s.startQueue()
        precondition(s.queue == [1,0])
        s.chooseField(1); s.again(); s.chooseField(2); s.again()
        precondition(s.values == [[2],[1],[0]] && s.queue.isEmpty)
        s.reset(); s.togglePicking(); [0,2].forEach(s.pick); s.keepOpen()
        s.paste(0); s.paste(2); s.paste(0)
        precondition(s.floating == [0,2] && s.values[0] == [0,2,0])
        s.reset(); s.query = "DemoOnly"; precondition(s.results.isEmpty)
        s.query = "mira mail"; s.filterChanged(); precondition(s.selected == 1)
        s.paste(6); precondition(s.last == nil)
        func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
            precondition(s.handle(key))
        }
        press(15, .command); press(125); press(125); press(36); press(48); press(9,.command)
        precondition(s.values == [[2],[2],[]])
        press(15,.command); s.togglePicking(); press(126); press(36); press(125); press(36); press(36,.shift)
        precondition(s.queue == [1] && s.values[0] == [0])
        press(53); precondition(s.queue.isEmpty)
        print("PASS",layout.label)
    }
}
