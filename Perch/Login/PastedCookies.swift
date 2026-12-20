import Foundation
import XKit

/// Parses what people actually copy from a browser: a cookie header
/// (`auth_token=…; ct0=…; twid=…`), one `name=value` per line, or a JSON object
/// (or cookie-list array) from a developer-tools export. Nil when a required value
/// is missing or malformed.
enum PastedCookies {
    static func parse(_ text: String) -> XCredentials? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fields: [String: String]
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            guard let json = jsonFields(trimmed) else { return nil }
            fields = json
        } else {
            fields = headerFields(trimmed)
        }
        guard let auth = fields["auth_token"], let ct0 = fields["ct0"] else { return nil }
        let creds = XCredentials(authToken: auth, ct0: ct0, twid: fields["twid"])
        return creds.looksValid ? creds : nil
    }

    private static func jsonFields(_ text: String) -> [String: String]? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var fields: [String: String] = [:]
        if let dict = object as? [String: Any] {
            for (key, value) in dict {
                if let s = value as? String { fields[key] = s }
            }
            return fields
        }
        if let list = object as? [[String: Any]] {
            for cookie in list {
                guard let name = cookie["name"] as? String else { continue }
                if let value = cookie["value"] as? String { fields[name] = value }
            }
            return fields
        }
        return nil
    }

    private static func headerFields(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        let body = text.replacingOccurrences(of: "Cookie:", with: "", options: [.caseInsensitive])
        for raw in body.components(separatedBy: CharacterSet(charactersIn: ";,\n\r\t")) {
            let pair = raw.trimmingCharacters(in: .whitespaces)
            guard let eq = pair.firstIndex(of: "=") else { continue }
            let key = String(pair[..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(pair[pair.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, !value.isEmpty { fields[key] = value }
        }
        return fields
    }
}
