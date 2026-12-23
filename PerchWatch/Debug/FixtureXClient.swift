#if DEBUG
import Foundation
import XKit

/// The fixture JSON shipped in `PerchWatch/Debug/Fixtures/`, parsed with XKit's
/// own parsers so the screenshot harness exercises the same code as the app.
struct FixtureLibrary: Sendable {
    /// Focal tweet of `tweet_detail.json` (the "post" screenshot).
    static let postID = "1860000000000000011"
    /// Long post in `home_timeline.json` (clamping / "Show more" screenshot).
    static let longPostID = "1860000000000000040"

    let home: TimelinePage
    let threadJSON: JSON
    let profileJSON: JSON
    let userTweetsJSON: JSON
    let notificationsJSON: JSON
    let badgeJSON: JSON
    let dmJSON: JSON
    let searchJSON: JSON

    /// The logged-in account (v1 `user_by_screen_name.json`).
    let viewer: XUser
    /// The profile opened by the "profile" screenshot: the v2-schema user
    /// (`legacy: null`) from `v2_user.json`, so the screenshot covers R1.
    let profileUser: XUser

    /// First post of the home fixture.
    var firstFeedTweet: XTweet? { home.tweets.first }

    /// The focal post of `tweet_detail.json` (used for replies).
    var focalTweet: XTweet? {
        XParser.thread(threadJSON, focalId: Self.postID).focal
    }

    /// The "post" screenshot opens the focal tweet because it has replies.
    var postTweet: XTweet? { focalTweet ?? firstFeedTweet }

    var longPost: XTweet? {
        home.tweets.first { $0.id == Self.longPostID }
    }

    /// The deliberately very tall photo (aspect ratio < 0.45) in the home fixture.
    var tallMedia: XMedia? {
        home.tweets.flatMap(\.media).first { $0.type == .photo && $0.aspectRatio < 0.45 }
    }

    /// The video in the home fixture (exercises the downloader once opened).
    var videoMedia: XMedia? {
        home.tweets.flatMap(\.media).first { $0.type == .video }
    }

    /// Media viewer pages: tall photo first, then the video.
    var mediaItems: [XMedia] { [tallMedia, videoMedia].compactMap { $0 } }

    // MARK: Loading

    static func load(bundle: Bundle = .main) -> FixtureLibrary? {
        guard let homeJSON = json("home_timeline", bundle: bundle) else { return nil }
        let threadJSON = json("tweet_detail", bundle: bundle) ?? .null
        let viewerJSON = json("user_by_screen_name", bundle: bundle) ?? .null
        // `v2_user.json` is a UserByScreenName response with `legacy: null`.
        let profileJSON = json("v2_user", bundle: bundle) ?? viewerJSON
        let fallback = XUser(id: "1001", name: "Ada Example", screenName: "ada_example")
        let viewer = XParser.userResult(viewerJSON) ?? fallback
        return FixtureLibrary(
            home: XParser.timeline(homeJSON),
            threadJSON: threadJSON,
            profileJSON: profileJSON,
            userTweetsJSON: json("user_tweets", bundle: bundle) ?? .null,
            notificationsJSON: json("notifications", bundle: bundle) ?? .null,
            badgeJSON: json("badge_counts", bundle: bundle) ?? .null,
            dmJSON: json("dm_inbox", bundle: bundle) ?? .null,
            searchJSON: json("search_people", bundle: bundle) ?? .null,
            viewer: viewer,
            profileUser: XParser.userResult(profileJSON) ?? viewer
        )
    }

    private static func json(_ name: String, bundle: Bundle) -> JSON? {
        // XcodeGen adds the JSON files to Copy Bundle Resources (flattened), but
        // keep a subdirectory lookup so moving them into a folder reference works too.
        let url = bundle.url(forResource: name, withExtension: "json")
            ?? bundle.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
            ?? bundle.url(forResource: name, withExtension: "json", subdirectory: "Debug/Fixtures")
        guard let url, let data = try? Data(contentsOf: url), let json = try? JSON(data: data) else {
            return nil
        }
        return json
    }
}

/// `XClient` that serves the bundled fixture JSON and never touches the network.
struct FixtureXClient: XClient {
    let library: FixtureLibrary
    /// `longpost`: put the long post first so it is visible without scrolling.
    var longPostFirst = false

    // MARK: Timelines

    func homeTimeline(_ kind: HomeKind, cursor: String?, context: HomeRequestContext,
                      seenTweetIds: [String]) async throws -> TimelinePage {
        if let run = ImageBench.run { return try await Self.benchPage(kind, run: run, cursor: cursor) }
        let delay = UserDefaults.standard.double(forKey: "PerchFixtureDelay")
        if delay > 0, context == .refresh { try? await Task.sleep(for: .seconds(delay)) }
        guard cursor == nil else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        var items = library.home.items
        // crown-lab: `-PerchFixtureFirst <tweet id>` puts that post first, so a media
        // scenario can open it without scrolling past autoplaying media.
        if let first = UserDefaults.standard.string(forKey: "PerchFixtureFirst"),
           let index = items.firstIndex(where: { $0.tweets.first?.id == first }) {
            items.insert(items.remove(at: index), at: 0)
        }
        if longPostFirst, let long = library.longPost {
            items.removeAll { $0.tweets.first?.id == long.id }
            items.insert(.tweet(long), at: 0)
        }
        return TimelinePage(items: items, topCursor: "fixture-home-top", bottomCursor: nil)
    }

    /// `-PerchImageBench <run>`: 120 posts with their own pictures, 20 to a page, over the
    /// benchmark's slow link. New URLs for every run, so nothing comes from an older one.
    private static func benchPage(_ kind: HomeKind, run: String, cursor: String?) async throws -> TimelinePage {
        guard kind == .forYou else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        let start = cursor.flatMap { Int($0) } ?? 0
        try await Task.sleep(for: .milliseconds(700))          // X's own thinking time
        try await ImageBench.transfer(bytes: 60_000)
        let items = (start..<min(start + 20, 120)).map { i -> TimelineItem in
            var author = XUser(id: "b\(i)", name: "Person \(i)", screenName: "person\(i)")
            author.avatarURL = URL(string: "https://\(ImageBench.host)/\(run)/avatar\(i)_normal.jpg")
            let tall = i % 5 == 2
            let media = i % 4 == 3 ? [] : [XMedia(id: "m\(i)", type: .photo,
                                                  url: URL(string: "https://\(ImageBench.host)/\(run)/photo\(i).jpg")!,
                                                  width: tall ? 900 : 1200, height: tall ? 1600 : 900)]
            return .tweet(XTweet(id: "\(run)-\(i)", text: "Benchmark post number \(i), two lines of text or so.",
                                 author: author, createdAt: Date(), replyCount: [3, 128, 0, 12_400][i % 4],
                                 retweetCount: [1, 0, 45, 9_870][i % 4], likeCount: [7, 2_310, 88, 154_000][i % 4],
                                 media: media))
        }
        return TimelinePage(items: items, topCursor: "bench-top", bottomCursor: start + 20 < 120 ? String(start + 20) : nil)
    }

    func tweetDetail(id: String, cursor: String?) async throws -> ThreadPage {
        guard cursor == nil else { return ThreadPage(focal: nil, ancestors: [], replies: [], bottomCursor: nil) }
        let page = XParser.thread(library.threadJSON, focalId: id)
        if page.focal != nil { return page }
        let fallback = XParser.thread(library.threadJSON, focalId: FixtureLibrary.postID)
        if let tweet = library.home.tweets.first(where: { $0.id == id }) {
            return ThreadPage(focal: tweet, ancestors: [], replies: fallback.replies, bottomCursor: nil)
        }
        return fallback
    }

    func userTweets(userId: String, includeReplies: Bool, cursor: String?) async throws -> TimelinePage {
        guard cursor == nil else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        // The home posts follow, so a profile has a video and a GIF to open (S30).
        var page = XParser.timeline(library.userTweetsJSON)
        let ids = Set(page.items.map(\.id))
        page.items += library.home.items.filter { !ids.contains($0.id) }
        return page
    }

    // crown-lab: Likes / Bookmarks serve the home posts so the pushed lists are long
    // enough to scroll (an empty list cannot show whether the crown reached it).
    func likes(userId: String, cursor: String?) async throws -> TimelinePage {
        // `-PerchFixtureDelay 4`: long enough to look at the loading state.
        let delay = UserDefaults.standard.double(forKey: "PerchFixtureDelay")
        if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
        guard cursor == nil else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        return TimelinePage(items: library.home.items, topCursor: nil, bottomCursor: nil)
    }

    func bookmarks(cursor: String?) async throws -> TimelinePage {
        guard cursor == nil else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        return TimelinePage(items: library.home.items, topCursor: nil, bottomCursor: nil)
    }

    func search(_ query: String, product: SearchProduct, cursor: String?) async throws -> TimelinePage {
        guard cursor == nil else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        return XParser.timeline(library.searchJSON)
    }

    // MARK: Users

    func viewer() async throws -> XUser { library.viewer }

    func user(screenName: String) async throws -> XUser {
        if screenName.caseInsensitiveCompare(library.profileUser.screenName) == .orderedSame {
            return library.profileUser
        }
        let authors = library.home.tweets.map(\.author)
        if let user = authors.first(where: { $0.screenName.caseInsensitiveCompare(screenName) == .orderedSame }) {
            return user
        }
        return library.profileUser
    }

    func user(id: String) async throws -> XUser {
        // `-PerchFixtureBanner YES`: the profile with a banner, taken from the video's still.
        if UserDefaults.standard.bool(forKey: "PerchFixtureBanner") {
            var user = library.home.tweets.map(\.author).first { $0.id == id } ?? library.profileUser
            user.id = "someone-else"       // Ada is the one logged in: her page has no Follow
            user.bannerURL = library.home.tweets.flatMap(\.media).first { $0.type == .video }?.url
            return user
        }
        if UserDefaults.standard.bool(forKey: "PerchFixtureOther") {
            var user = library.home.tweets.map(\.author).first { $0.id == id } ?? library.profileUser
            user.id = "someone-else"
            return user
        }
        if id == library.profileUser.id { return library.profileUser }
        if let user = library.home.tweets.map(\.author).first(where: { $0.id == id }) { return user }
        return library.profileUser
    }

    // MARK: Actions (no-ops: nothing is sent anywhere)

    /// `-PerchFixtureRefuse refused`: X says no to a like; `offline`: it never arrives.
    func setLiked(_ liked: Bool, tweetId: String) async throws {
        switch UserDefaults.standard.string(forKey: "PerchFixtureRefuse") {
        case "refused": throw XError.graphQL(["Not allowed"])
        case "offline": throw XError.network("The Internet connection appears to be offline.")
        default: break
        }
    }
    func setRetweeted(_ retweeted: Bool, tweetId: String) async throws {}
    func setBookmarked(_ bookmarked: Bool, tweetId: String) async throws {}
    func createTweet(text: String, replyTo: String?) async throws -> XTweet? { nil }
    func deleteTweet(id: String) async throws {}
    func setFollowing(_ follow: Bool, userId: String) async throws {}

    // MARK: Notifications

    func notifications(_ kind: NotificationKind, cursor: String?) async throws -> NotificationsPage {
        let delay = UserDefaults.standard.double(forKey: "PerchFixtureDelay")
        if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
        guard cursor == nil else { return NotificationsPage(notifications: [], topCursor: nil, bottomCursor: nil) }
        return XParser.notifications(library.notificationsJSON)
    }

    func badgeCounts() async throws -> XBadgeCounts {
        XParser.badgeCounts(library.badgeJSON)
    }

    func markNotificationsSeen(topCursor: String) async throws {}

    // MARK: DMs

    func dmInbox() async throws -> [DMConversation] {
        DMParser.inbox(library.dmJSON, viewerId: library.viewer.id)
    }

    func dmMessages(conversationId: String) async throws -> (messages: [DMMessage], users: [String: XUser]) {
        DMParser.conversation(library.dmJSON)
    }

    func sendDM(conversationId: String, text: String) async throws {}
}
#endif
