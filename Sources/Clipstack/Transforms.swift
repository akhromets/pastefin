import Foundation

/// "Paste as…": one-off changes to the text being pasted. The stored item is not modified.
enum Transform: CaseIterable {
    case trim, oneLine, upper, lower, capitalized, jsonPretty, jsonCompact, cleanURL, urlDecode

    var title: String {
        switch self {
        case .trim: return "Trim Whitespace"
        case .oneLine: return "Single Line"
        case .upper: return "UPPERCASE"
        case .lower: return "lowercase"
        case .capitalized: return "Capitalize Each Word"
        case .jsonPretty: return "JSON — Pretty"
        case .jsonCompact: return "JSON — Compact"
        case .cleanURL: return "Link Without Tracking (utm_ etc.)"
        case .urlDecode: return "Decode %20 etc."
        }
    }

    /// Transforms that actually change this text, in menu order.
    static func applicable(to s: String) -> [Transform] {
        allCases.filter { t in
            guard let r = t.apply(s) else { return false }
            return r != s
        }
    }

    /// nil when it doesn't apply (e.g. not JSON).
    func apply(_ s: String) -> String? {
        switch self {
        case .trim: return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case .oneLine:
            return s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.joined(separator: " ")
        case .upper: return s.uppercased()
        case .lower: return s.lowercased()
        case .capitalized: return s.capitalized
        case .jsonPretty: return Self.isJSON(s) ? Self.reformatJSON(s, pretty: true) : nil
        case .jsonCompact: return Self.isJSON(s) ? Self.reformatJSON(s, pretty: false) : nil
        case .cleanURL: return Self.cleanURLs(s)
        case .urlDecode: return s.contains("%") ? s.removingPercentEncoding : nil
        }
    }

    static func isJSON(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("{") || t.hasPrefix("[") else { return false }
        return (try? JSONSerialization.jsonObject(with: Data(t.utf8), options: [.fragmentsAllowed])) != nil
    }

    /// Re-indents JSON keeping key order and string contents exactly as they were.
    static func reformatJSON(_ s: String, pretty: Bool) -> String {
        var out = ""
        var indent = 0
        var inString = false
        var escaped = false
        let pad = { (n: Int) in String(repeating: "  ", count: n) }
        let chars = Array(s.trimmingCharacters(in: .whitespacesAndNewlines))
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                i += 1
                continue
            }
            switch c {
            case "\"": inString = true; out.append(c)
            case " ", "\t", "\n", "\r": break
            case "{", "[":
                // keep empty {} / [] together
                var j = i + 1
                while j < chars.count, chars[j].isWhitespace { j += 1 }
                if j < chars.count, chars[j] == (c == "{" ? "}" : "]") {
                    out.append(c); out.append(chars[j]); i = j
                } else {
                    out.append(c)
                    indent += 1
                    if pretty { out += "\n" + pad(indent) }
                }
            case "}", "]":
                indent -= 1
                if pretty { out += "\n" + pad(max(indent, 0)) }
                out.append(c)
            case ",":
                out.append(c)
                if pretty { out += "\n" + pad(indent) }
            case ":":
                out += pretty ? ": " : ":"
            default: out.append(c)
            }
            i += 1
        }
        return out
    }

    static let trackingParams: Set<String> = ["fbclid", "gclid", "yclid", "dclid", "msclkid", "mc_eid", "mc_cid",
                                              "igshid", "_hsenc", "_hsmi", "ref_src", "si", "spm", "vero_id", "oly_enc_id"]

    static func cleanURLs(_ s: String) -> String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        var result = s
        var changed = false
        let ns = s as NSString
        for m in detector.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            let original = ns.substring(with: m.range)
            guard var comps = URLComponents(string: original), let q = comps.queryItems, !q.isEmpty else { continue }
            let kept = q.filter { !$0.name.lowercased().hasPrefix("utm_") && !trackingParams.contains($0.name.lowercased()) }
            guard kept.count != q.count else { continue }
            comps.queryItems = kept.isEmpty ? nil : kept
            guard let clean = comps.string else { continue }
            result = (result as NSString).replacingCharacters(in: m.range, with: clean)
            changed = true
        }
        return changed ? result : nil
    }
}
