import Foundation

/// The part of a file a server sent: `bytes 0-1048575/37230206`.
public struct ContentRange: Equatable, Sendable {
    public let start: Int64
    public let end: Int64
    /// The whole file; nil when the server does not say (`*`).
    public let total: Int64?

    public var count: Int64 { end - start + 1 }

    /// nil for anything that is not a range of bytes.
    public init?(_ header: String?) {
        guard let header, header.lowercased().hasPrefix("bytes ") else { return nil }
        let halves = header.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
        guard halves.count == 2 else { return nil }
        let ends = halves[0].split(separator: "-", omittingEmptySubsequences: false)
            .map { Int64($0.trimmingCharacters(in: .whitespaces)) }
        guard ends.count == 2, let start = ends[0], let end = ends[1], start >= 0, end >= start, end < .max else { return nil }
        let size = halves[1].trimmingCharacters(in: .whitespaces)
        if size == "*" {
            total = nil
        } else {
            guard let all = Int64(size), all > end else { return nil }
            total = all
        }
        self.start = start
        self.end = end
    }
}
