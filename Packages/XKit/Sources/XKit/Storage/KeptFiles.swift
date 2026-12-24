import Foundation

/// Which files a size-limited folder gives up: the ones used longest ago.
public enum KeptFiles {
    public struct File: Equatable, Sendable {
        public var name: String
        public var size: Int64
        public var lastUsed: Date
        public init(name: String, size: Int64, lastUsed: Date) {
            self.name = name; self.size = size; self.lastUsed = lastUsed
        }
    }

    /// The names to delete so that `incoming` more bytes fit in `limit`.
    public static func toRemove(_ files: [File], limit: Int64, incoming: Int64 = 0) -> [String] {
        var total = files.reduce(Int64(0)) { $0 + $1.size } + incoming
        var out: [String] = []
        for file in files.sorted(by: { $0.lastUsed < $1.lastUsed }) where total > limit {
            out.append(file.name)
            total -= file.size
        }
        return out
    }

    /// A media id as a file name: nothing that could leave the folder.
    public static func name(for id: String) -> String? {
        let safe = id.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return safe.isEmpty || safe != id ? nil : safe + ".mp4"
    }
}

/// Puts a fresh page over a stored list whose order X decides (likes, bookmarks, notifications).
public enum StoredList {
    /// `fresh` is the truth down to where it ends: what the store has above that row and X no
    /// longer sends was removed elsewhere. Below it the stored rows stay. Nothing in common
    /// means posts are missing in between: only the fresh page is shown.
    ///
    /// Where it ends = the last fresh row that is stored. Not the deepest stored row that is
    /// fresh: an old post that is liked again moves to the top, and everything stored above its
    /// old place would be lost.
    public static func merge<Item: Identifiable>(_ stored: [Item], with fresh: [Item]) -> [Item] {
        let ids = Set(fresh.map(\.id))
        var place: [Item.ID: Int] = [:]
        for (i, item) in stored.enumerated() { place[item.id] = i }
        guard let last = fresh.reversed().lazy.compactMap({ place[$0.id] }).first else { return fresh }
        return fresh + stored[(last + 1)...].filter { !ids.contains($0.id) }
    }
}
