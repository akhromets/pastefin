import AppKit
import CryptoKit

/// One stored pasteboard representation (one UTI of one pasteboard item).
struct Representation: Codable {
    let item: Int      // index of the NSPasteboardItem it belongs to
    let type: String
    let file: String   // blob file name inside the item's folder
    let size: Int
}

enum ClipKind: String, Codable {
    case text, rich, link, image, file
}

final class ClipItem: Codable {
    let id: UUID
    var date: Date
    var pinned: Bool
    var kind: ClipKind { didSet { detected = nil; folded = nil } }
    /// Plain text (truncated) used for search, list and preview. For files: file paths; for images: a description.
    var text: String { didSet { detected = nil; folded = nil } }
    var textLength: Int
    var lineCount: Int
    var hash: String
    var sourceBundleID: String?
    var sourceName: String? { didSet { folded = nil } }
    var imageWidth: Double?
    var imageHeight: Double?
    var reps: [Representation]
    /// Your own label for a pinned item ("SQL: активные заказы"). Searchable.
    var name: String? { didSet { folded = nil } }
    /// When it was pinned: pins are listed in this order, so their ⌘1…⌘9 numbers stay put.
    var pinnedAt: Date?
    /// nil = decide automatically (looks like a password/token); true/false = your choice.
    var secret: Bool? { didSet { folded = nil } }
    /// Text recognised on an image ("" = looked, found nothing). Searchable.
    var ocrText: String? { didSet { folded = nil } }
    /// Last time it was pasted from history. Using something keeps it from being forgotten.
    var usedAt: Date?
    /// Cached result of the secret check: search and drawing ask for it constantly.
    private var detected: Bool?
    /// What search compares, prepared on first use. Folding every text again on each keystroke
    /// stalls the window on a long history. A hidden secret's text never gets in here.
    private var folded: (content: [UInt8], app: [UInt8])?

    private enum CodingKeys: String, CodingKey {
        case id, date, pinned, kind, text, textLength, lineCount, hash, sourceBundleID, sourceName
        case imageWidth, imageHeight, reps, name, pinnedAt, secret, ocrText, usedAt
    }

    static let maxStoredText = 20_000
    static let dots = "••••••••"
    /// Public prefixes that say what a token is for without giving any of it away.
    static let tokenPrefixes = ["github_pat_", "ghp_", "gho_", "ghs_", "glpat-", "sk-", "xoxb-", "xoxp-", "AKIA", "AIza", "eyJ"]

    init(kind: ClipKind, fullText: String, hash: String, source: NSRunningApplication?) {
        id = UUID()
        date = Date()
        pinned = false
        self.kind = kind
        text = ""
        textLength = 0
        lineCount = 0
        self.hash = hash
        sourceBundleID = source?.bundleIdentifier
        sourceName = source?.localizedName
        reps = []
        setText(fullText)
    }

    func setText(_ full: String) {
        text = String(full.prefix(Self.maxStoredText))
        textLength = full.count
        lineCount = full.isEmpty ? 0 : full.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    var isTextual: Bool { kind == .text || kind == .rich || kind == .link }

    /// One-line description of the content.
    var title: String {
        switch kind {
        case .image:
            var t = "Image"
            if let w = imageWidth, let h = imageHeight { t += " \(Int(w))×\(Int(h))" }
            if let line = ocrText?.split(whereSeparator: \.isNewline).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                t += " · «\(line.prefix(60))»"
            }
            return t
        case .file:
            let names = text.split(separator: "\n").map { ($0 as NSString).lastPathComponent }
            if names.count > 1 { return "\(names.count) files: " + names.joined(separator: ", ") }
            return names.first.map { String($0) } ?? "File"
        default:
            let collapsed = text.prefix(400)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            return collapsed.isEmpty ? "(whitespace)" : collapsed
        }
    }

    /// Content title that never shows a secret.
    var safeTitle: String { isSecret ? maskedText : title }

    /// A hidden secret still hints at what it is: a token's public prefix (ghp_, sk-…) or its first characters.
    /// Always the same number of dots, so the length isn't given away; short secrets show less.
    var maskedText: String {
        let s = text.filter { !$0.isWhitespace }
        if let p = Self.tokenPrefixes.first(where: { s.hasPrefix($0) }) { return p + Self.dots }
        let shown = s.count >= 10 ? 2 : s.count >= 6 ? 1 : 0
        return String(s.prefix(shown)) + Self.dots
    }

    /// What the list shows: your name for it, or its (masked if secret) content.
    var listTitle: String {
        if let n = name, !n.isEmpty { return n }
        return safeTitle
    }

    var kindLabel: String {
        switch kind {
        case .text: return "Text"
        case .rich: return "Formatted text"
        case .link: return "Link"
        case .image: return "Image"
        case .file: return lineCount > 1 ? "Files" : "File"
        }
    }

    /// One address and nothing else: not a handle (@mira), a Git remote or a password with an @.
    var isEmail: Bool {
        guard kind == .text, text.utf8.count <= 254 else { return false }
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts.joined().contains(where: { $0.isWhitespace || ":/,;<>".contains($0) }) else { return false }
        let domain = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return domain.count > 1 && !domain.contains("") && domain.last!.count > 1 && domain.last!.allSatisfy(\.isLetter)
    }

    var typeLabel: String { isSecret ? "Hidden" : isEmail ? "Email" : kindLabel }

    /// How long ago it was copied.
    static func age(_ date: Date, now: Date = Date(), spoken: Bool = false) -> String {
        let seconds = now.timeIntervalSince(date)
        return seconds < 5 ? "now" : (spoken ? longAge : shortAge).localizedString(fromTimeInterval: -seconds)
    }
    private static let shortAge = ageFormatter(.short), longAge = ageFormatter(.full)
    private static func ageFormatter(_ style: RelativeDateTimeFormatter.UnitsStyle) -> RelativeDateTimeFormatter {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "en_US")
        f.unitsStyle = style
        return f
    }

    /// What VoiceOver says for a card. Never the text of a hidden item.
    func spoken(rank: Int? = nil, of total: Int = 0, now: Date = Date()) -> String {
        var parts = [String(listTitle.prefix(200)), typeLabel]
        if let sourceName { parts.append("from " + sourceName) }
        parts.append(Self.age(date, now: now, spoken: true))
        if pinned { parts.append("pinned") }
        if let rank { parts.append("selected, number \(rank) of \(total)") }
        return parts.joined(separator: ", ")
    }

    var isSecret: Bool {
        if let secret { return secret }
        if let detected { return detected }
        let found = Self.looksLikeSecret(self)
        detected = found
        return found
    }

    /// Passwords and API tokens: one "word", mixed character classes, or a known token prefix.
    /// Only hides it on screen — it is kept and pastes normally.
    static func looksLikeSecret(_ i: ClipItem) -> Bool {
        i.isTextual && sensitiveText(i.text)
    }

    private static let embedded = try! NSRegularExpression(pattern:
        // Token prefixes must start a word ("disk-usage" is not an sk- key). A value after
        // "bearer" must look like a token. A config assignment (password=…) counts as is;
        // in prose ("Password: Required", "password: follow this link") the value needs a
        // digit, a symbol or an inner capital. A function call is never a value.
        #"(?<![A-Za-z0-9])(?:github_pat_|gh[pousr]_|glpat-|sk-|xox[baprs]-|AKIA|AIza|eyJ)[A-Za-z0-9._-]{12,}"#
        + #"|(?i:\bbearer\s+(?=[A-Za-z0-9._~+/=-]*[0-9])[A-Za-z0-9._~+/=-]{8,})"#
        + #"|(?i:\b(?:access_token|api[_-]?key|password|passwd|client_secret)=["']?)[^\s&"'(),;]{6,}(?![(\w])"#
        + #"|(?i:\b(?:access_token|api[_-]?key|password|client_secret)\s*[:=]\s*["']?)"#
        + #"(?=[^\s&"'(),;]*[0-9!@#$%^*+/._~-]|[^\s&"'(),;]+[A-Z])[^\s&"'(),;]{6,}(?![(\w])"#
        + #"|-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----"#)

    static func sensitiveText(_ text: String) -> Bool {
        if embedded.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { return true }
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (8...200).contains(s.count), !s.contains(where: \.isWhitespace) else { return false }
        if tokenPrefixes.contains(where: { s.hasPrefix($0) }) && s.count >= 16 { return true }
        func matches(_ re: String) -> Bool { s.range(of: re, options: .regularExpression) != nil }
        if s.contains("://") || s.hasPrefix("/") || s.hasPrefix("~") || s.hasPrefix("$") || s.contains("()") { return false }
        if let f = s.first, "{[<(\"'".contains(f) { return false }                                   // JSON, XML, quoted
        if s.contains("\":") || s.contains("=\"") || s.contains("</") { return false }
        if matches(#"^[^@\s]+@[^@\s]+\.[A-Za-z]{2,}$"#) { return false }                       // e-mail
        if matches(#"^[A-Za-z_][\w-]*(\.[A-Za-z_][\w-]*)+$"#) { return false }                // file.ext, a.b.c
        if matches(#"^[0-9a-fA-F]{7,40}$"#) { return false }                                  // git SHA
        if matches(#"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#) { return false } // UUID
        if matches(#"^[\d\s+()./:-]+$"#) { return false }                                     // numbers, dates, phones
        if matches(#"^[\w.-]+:\d{1,5}(/.*)?$"#) { return false }                              // host:port
        let lower = s.contains(where: \.isLowercase)
        let upper = s.contains(where: \.isUppercase)
        let digit = s.contains(where: \.isNumber)
        let symbol = s.contains { !$0.isLetter && !$0.isNumber && $0 != "_" && $0 != "-" }
        let classes = [lower, upper, digit, symbol].filter { $0 }.count
        if classes >= 3 && s.count <= 64 && (digit || symbol) { return true }
        if s.count >= 24 && digit && (lower || upper) && classes >= 2 && !s.contains("_") { return true }   // random-looking token
        return false
    }

    /// Every term must match. "@idea" matches only the source app's name.
    func matches(_ terms: [SearchTerm]) -> Bool {
        if terms.isEmpty { return true }
        let hay = searchable()
        return terms.allSatisfy { SearchTerm.contains($0.appOnly ? hay.app : hay.content, $0.bytes) }
    }

    @discardableResult
    func searchable() -> (content: [UInt8], app: [UInt8]) {
        if let folded { return folded }
        let app = SearchTerm.fold(sourceName ?? "")
        let space = [UInt8(ascii: " ")]
        let content = isSecret ? [] : SearchTerm.fold(text) + space + SearchTerm.fold(ocrText ?? "")
        let hay = (content: content + space + SearchTerm.fold(name ?? "") + space + app, app: app)
        folded = hay
        return hay
    }
}

/// One word of a search, ignoring case and accents.
struct SearchTerm {
    let bytes: [UInt8]
    let appOnly: Bool

    static func parse(_ query: String) -> [SearchTerm] {
        query.split(whereSeparator: \.isWhitespace).map { word in
            let app = word.hasPrefix("@") && word.count > 1
            return SearchTerm(bytes: fold(String(app ? word.dropFirst() : word)), appOnly: app)
        }
    }

    static func fold(_ s: String) -> [UInt8] {
        var s = s
        // Plain ASCII, i.e. most code and English text, needs no Unicode tables.
        let ascii = s.withUTF8 { raw -> [UInt8]? in
            raw.allSatisfy { $0 < 0x80 } ? raw.map { (0x41...0x5A).contains($0) ? $0 | 0x20 : $0 } : nil
        }
        return ascii ?? Array(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .precomposedStringWithCanonicalMapping.utf8)
    }

    static func contains(_ hay: [UInt8], _ needle: [UInt8]) -> Bool {
        hay.withUnsafeBytes { h in
            needle.withUnsafeBytes { n in
                guard let a = h.baseAddress, let b = n.baseAddress else { return n.isEmpty }
                return memmem(a, h.count, b, n.count) != nil
            }
        }
    }
}

enum Hashing {
    static func sha(_ parts: [Data]) -> String {
        var h = SHA256()
        for p in parts { h.update(data: p) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func text(_ s: String) -> String { sha([Data("text".utf8), Data(s.utf8)]) }
}
