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

    // MARK: Sharper videos (iPhone only)

    /// X's best file of a video, when that is better than what the Watch keeps (the smallest).
    public struct SharperVideo: Hashable, Sendable {
        public let name: String
        public let url: URL
    }

    public func sharperVideo(at index: Int) -> SharperVideo? {
        let media = tweet.displayed.media
        guard media.indices.contains(index), media[index].type == .video else { return nil }
        let files = media[index].variants.filter { $0.contentType == "video/mp4" && $0.url.scheme == "https" }
        guard let best = files.max(by: { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }),
              best.url != media[index].lowestBitrateMP4 else { return nil }
        return SharperVideo(name: "hd-\(id)-\(index).mp4", url: best.url)
    }

    public var sharperVideos: [SharperVideo] {
        tweet.displayed.media.indices.compactMap(sharperVideo(at:))
    }
}
