import Foundation

/// A post kept offline: its JSON and the names of its files in the folder next to it. The
/// Watch makes them; the iPhone holds copies.
public struct SavedPost: Codable, Identifiable, Hashable, Sendable {
    public var tweet: XTweet
    public var savedAt: Date
    public var avatarFile: String?
    /// Parallel to `tweet.displayed.media`; "" for the first video or GIF, which is
    /// `videoFile`. A second one has its file here.
    public var mediaFiles: [String]
    public var videoFile: String?
    /// A still of the video, so the row has a thumbnail with no network. "" = X no
    /// longer has it: not asked for again.
    public var posterFile: String?
    /// Attachment downloads that already failed: a post whose media is gone
    /// (404/403) stops re-downloading on every launch after a few tries.
    public var failedAttempts: Int?
    /// Why an attachment is missing (gone, too large, no room); shown in the row.
    public var problem: String?

    public var id: String { tweet.id }

    public init(tweet: XTweet, savedAt: Date, avatarFile: String? = nil,
                mediaFiles: [String] = [], videoFile: String? = nil, posterFile: String? = nil,
                failedAttempts: Int? = nil, problem: String? = nil) {
        self.tweet = tweet
        self.savedAt = savedAt
        self.avatarFile = avatarFile
        self.mediaFiles = mediaFiles
        self.videoFile = videoFile
        self.posterFile = posterFile
        self.failedAttempts = failedAttempts
        self.problem = problem
    }

    private enum CodingKeys: String, CodingKey {
        case tweet, savedAt, avatarFile, mediaFiles, videoFile, posterFile, failedAttempts, problem
    }

    /// Tolerant decode, on purpose. A field added later (`mediaFiles`) is not in an
    /// older entry; with the synthesised decoder that made the *whole entry*
    /// unreadable, and with every entry unreadable the list came back empty — the
    /// reader saw "all saved posts are gone" and a cold boot changed nothing.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tweet = try c.decode(XTweet.self, forKey: .tweet)
        savedAt = (try? c.decode(Date.self, forKey: .savedAt)) ?? .distantPast
        avatarFile = try? c.decodeIfPresent(String.self, forKey: .avatarFile)
        mediaFiles = (try? c.decode([String].self, forKey: .mediaFiles)) ?? []
        videoFile = try? c.decodeIfPresent(String.self, forKey: .videoFile)
        posterFile = try? c.decodeIfPresent(String.self, forKey: .posterFile)
        failedAttempts = try? c.decodeIfPresent(Int.self, forKey: .failedAttempts)
        problem = try? c.decodeIfPresent(String.self, forKey: .problem)
    }

    /// X is having a moment (too many requests, a server error): says nothing about the file, so
    /// it is asked for again and does not use up one of the attempts.
    public static func isPassing(status: Int) -> Bool { status == 429 || status == 408 || status >= 500 }

    // MARK: Files

    /// The photo, video or GIF of one attachment. nil: it was not saved. The first video
    /// has its own field, everything else is in `mediaFiles`.
    public func file(at index: Int) -> String? {
        let media = tweet.displayed.media
        if media.indices.contains(index), media[index].type != .photo,
           index == media.firstIndex(where: { $0.type != .photo }) {
            return Self.name(videoFile)
        }
        return mediaFiles.indices.contains(index) ? Self.name(mediaFiles[index]) : nil
    }

    /// The still of a video or GIF. A further video's is optional, so it is only a file name.
    public func poster(at index: Int) -> String? {
        let media = tweet.displayed.media
        return index == media.firstIndex(where: { $0.type != .photo })
            ? Self.name(posterFile) : Self.poster(id, index)
    }
    public static func poster(_ id: String, _ index: Int) -> String { "poster-\(id)-\(index).jpg" }

    private static func name(_ name: String?) -> String? { name?.isEmpty == false ? name : nil }

    /// The files this post is known to have.
    public var files: Set<String> {
        Set(([avatarFile, videoFile, posterFile] + mediaFiles.map(Optional.some)).compactMap(Self.name))
    }

    /// Those, and the stills of further videos, which may or may not exist.
    public var possibleFiles: Set<String> {
        files.union(tweet.displayed.media.indices.dropFirst()
            .filter { tweet.displayed.media[$0].type != .photo }.map { Self.poster(id, $0) })
    }

    // MARK: The iPhone's own downloads

    /// One picture or video as the iPhone loads it from X, and the Watch's file of the same.
    public struct Attachment: Hashable, Sendable {
        public enum Kind: Sendable { case avatar, photo, video, gif, poster }
        public let kind: Kind
        /// Its file name on the iPhone; never one the Watch uses.
        public let name: String
        /// nil: X gave no file for it.
        public let url: URL?
        /// nil: the Watch has none (yet).
        public let watchFile: String?
    }

    /// A photo at 2048 px, a video or GIF as X's best MP4: the Watch keeps small ones.
    public func attachment(at index: Int) -> Attachment? {
        let media = tweet.displayed.media
        guard media.indices.contains(index) else { return nil }
        let item = media[index]
        if item.type == .photo {
            return Attachment(kind: .photo, name: "x-\(id)-\(index).jpg", url: item.imageURL(size: "large"),
                              watchFile: file(at: index))
        }
        let best = item.variants.filter { $0.contentType == "video/mp4" }
            .max { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }
        return Attachment(kind: item.type == .gif ? .gif : .video, name: "x-\(id)-\(index).mp4", url: best?.url,
                          watchFile: file(at: index))
    }

    public func posterAttachment(at index: Int) -> Attachment? {
        let media = tweet.displayed.media
        guard media.indices.contains(index), media[index].type != .photo else { return nil }
        return Attachment(kind: .poster, name: "x-\(id)-\(index)-poster.jpg", url: media[index].fullURL,
                          watchFile: poster(at: index))
    }

    public var avatarAttachment: Attachment {
        let author = tweet.displayed.author
        return Attachment(kind: .avatar, name: "x-\(id)-avatar.jpg", url: author.avatarLargeURL ?? author.avatarURL,
                          watchFile: Self.name(avatarFile))
    }

    public var attachments: [Attachment] {
        [avatarAttachment] + tweet.displayed.media.indices.flatMap {
            [posterAttachment(at: $0), attachment(at: $0)].compactMap { $0 }
        }
    }
}
