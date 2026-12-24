import Foundation

/// What the Watch tells the iPhone: its saved posts, and the ones its owner removed.
public struct SavedIndex: Codable, Sendable {
    public var posts: [SavedPost]
    public var removed: [String]
    public var sentAt: Date

    public init(posts: [SavedPost], removed: [String], sentAt: Date) {
        self.posts = posts; self.removed = removed; self.sentAt = sentAt
    }

    private enum CodingKeys: String, CodingKey { case posts, removed, sentAt }

    /// One post this version cannot read must not cost the others.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        posts = try c.decode([Failable<SavedPost>].self, forKey: .posts).compactMap(\.value)
        removed = (try? c.decode([String].self, forKey: .removed)) ?? []
        sentAt = try c.decode(Date.self, forKey: .sentAt)
    }
}

/// The iPhone's copy of the Watch's saved posts. One way: nothing here changes the Watch.
///
/// A post goes only when its owner removed it, on the Watch or here. One that is merely
/// missing from the Watch's list stays: after a reinstall that list is empty.
public struct SavedCopies: Codable, Sendable, Equatable {
    public private(set) var posts: [SavedPost] = []
    /// Removed on the iPhone only, and when: the Watch goes on listing them.
    public private(set) var hidden: [String: Date] = [:]
    /// The newest list applied; nil: none yet.
    public private(set) var appliedAt: Date?

    public init() {}

    /// False: older than what is here (lists are queued and can arrive late).
    @discardableResult
    public mutating func apply(_ index: SavedIndex) -> Bool {
        if let appliedAt, index.sentAt <= appliedAt { return false }
        appliedAt = index.sentAt
        let removed = Set(index.removed)
        var byID = Dictionary(posts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in removed {
            byID[id] = nil
            hidden[id] = nil
        }
        for post in index.posts where !removed.contains(post.id) {
            if let since = hidden[post.id] {
                // Saved again after it was removed here: wanted again.
                guard post.savedAt > since else { continue }
                hidden[post.id] = nil
            }
            byID[post.id] = byID[post.id].map { Self.merge(post, over: $0) } ?? post
        }
        posts = byID.values.sorted { ($0.savedAt, $0.id) > ($1.savedAt, $1.id) }
        return true
    }

    /// The Watch forgets a file it lost, and X may no longer have it: the copy here stays.
    private static func merge(_ new: SavedPost, over old: SavedPost) -> SavedPost {
        func keep(_ a: String?, _ b: String?) -> String? { a?.isEmpty == false ? a : (b ?? a) }
        var post = new
        post.avatarFile = keep(new.avatarFile, old.avatarFile)
        post.videoFile = keep(new.videoFile, old.videoFile)
        post.posterFile = keep(new.posterFile, old.posterFile)
        post.mediaFiles = (0..<max(new.mediaFiles.count, old.mediaFiles.count)).map { i in
            keep(new.mediaFiles.indices.contains(i) ? new.mediaFiles[i] : nil,
                 old.mediaFiles.indices.contains(i) ? old.mediaFiles[i] : nil) ?? ""
        }
        return post
    }

    public mutating func remove(_ id: String, at date: Date) {
        posts.removeAll { $0.id == id }
        hidden[id] = date
    }

    /// Every file that belongs to a post here. Anything else in the folder can go.
    public var files: Set<String> {
        posts.reduce(into: []) { $0.formUnion($1.possibleFiles); $0.formUnion($1.attachments.map(\.name)) }
    }

    /// What the iPhone loads from X itself, newest post first (owner, 2026-12-24: faster than
    /// from the Watch). A video also when the Watch's small copy is here.
    /// `gone`: names of what X no longer has.
    public func toLoad(having present: Set<String>, gone: Set<String>) -> [SavedPost.Attachment] {
        posts.flatMap(\.attachments).filter { a in
            guard a.url != nil, !present.contains(a.name), !gone.contains(a.name) else { return false }
            return a.kind == .video || !(a.watchFile.map(present.contains) ?? false)
        }
    }

    /// The Watch's files, for what X cannot give.
    public func toAsk(having present: Set<String>, gone: Set<String>) -> [String] {
        posts.flatMap(\.attachments).compactMap { a in
            guard a.url == nil || gone.contains(a.name), !present.contains(a.name),
                  let file = a.watchFile, !present.contains(file) else { return nil }
            return file
        }
    }
}
