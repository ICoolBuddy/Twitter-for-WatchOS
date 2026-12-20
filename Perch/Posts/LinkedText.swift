import SwiftUI

/// Post text with tappable links, @names, #tags and $cashtags. Names and tags become
/// `perch://` links that `AppRouter.handle` opens inside the app.
struct LinkedText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(Self.attributed(text))
            .tint(Theme.accent)
            .fixedSize(horizontal: false, vertical: true)
    }

    private final class Box { let value: AttributedString; init(_ v: AttributedString) { value = v } }
    private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 400
        return c
    }()
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    /// A name or tag starts the text or follows something that is not part of a word, so
    /// e-mail addresses and "C#" stay plain text.
    private static let tagPattern = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_@#$&/.])(@[A-Za-z0-9_]{1,15}(?![A-Za-z0-9_@])|#[\p{L}\p{N}_]*\p{L}[\p{L}\p{N}_]*|\$[A-Za-z]{1,6}(?![A-Za-z0-9_]))"#)

    static func attributed(_ text: String) -> AttributedString {
        if let hit = cache.object(forKey: text as NSString) { return hit.value }
        let result = build(text)
        cache.setObject(Box(result), forKey: text as NSString)
        return result
    }

    /// Cuts the text into plain and linked pieces, left to right.
    private static func build(_ text: String) -> AttributedString {
        let ns = text as NSString
        let whole = NSRange(location: 0, length: ns.length)
        var pieces: [(range: NSRange, url: URL, label: String)] = []

        for m in linkDetector?.matches(in: text, range: whole) ?? [] {
            guard let url = m.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { continue }
            pieces.append((m.range, url, shortLabel(ns.substring(with: m.range))))
        }
        for m in tagPattern?.matches(in: text, range: whole) ?? [] {
            guard !pieces.contains(where: { NSIntersectionRange($0.range, m.range).length > 0 }) else { continue }
            let token = ns.substring(with: m.range)
            var c = URLComponents()
            c.scheme = "perch"
            c.host = token.hasPrefix("@") ? "user" : "search"
            c.path = "/" + (token.hasPrefix("@") ? String(token.dropFirst()) : token)
            guard let url = c.url else { continue }
            pieces.append((m.range, url, token))
        }
        pieces.sort { $0.range.location < $1.range.location }

        var out = AttributedString()
        var position = 0
        for piece in pieces where piece.range.location >= position {
            out += AttributedString(ns.substring(with: NSRange(location: position, length: piece.range.location - position)))
            var linked = AttributedString(piece.label)
            linked.link = piece.url
            out += linked
            position = NSMaxRange(piece.range)
        }
        out += AttributedString(ns.substring(from: position))
        return out
    }

    /// "https://www.example.com/a/very/long/path" reads as "example.com/a/very/long…".
    private static func shortLabel(_ raw: String) -> String {
        var s = raw
        for prefix in ["https://", "http://", "www."] where s.lowercased().hasPrefix(prefix) { s.removeFirst(prefix.count) }
        if s.hasSuffix("/") { s.removeLast() }
        return s.count > 32 ? s.prefix(31) + "…" : s
    }
}
