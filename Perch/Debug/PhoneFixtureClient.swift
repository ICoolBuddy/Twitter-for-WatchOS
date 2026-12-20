#if DEBUG
import Foundation
import XKit

/// Whole-app states the UI tests and screenshots can launch into with `-PerchState`.
enum PhoneFixtureState: String, Sendable {
    case normal
    case empty
    /// Every request fails like a dropped connection.
    case offline
    /// Every request is rate limited by X.
    case rateLimited
    /// Every request takes several seconds, so loading states are visible.
    case slow
    /// The session is dead: X answers 401 and `AppModel.sessionExpired` is set.
    case expired

    static func parse(_ raw: String?) -> PhoneFixtureState {
        guard let raw else { return .normal }
        let key = raw.lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: " ", with: "")
        switch key {
        case "empty": return .empty
        case "offline", "error": return .offline
        case "ratelimited", "ratelimit": return .rateLimited
        case "slow", "loading": return .slow
        case "expired", "sessionexpired": return .expired
        default: return .normal
        }
    }
}

/// Fixture `XClient` for the iPhone: serves `PhoneFixtureLibrary` and can fail or stall
/// on purpose. Nothing leaves the device; every action is a local no-op.
struct PhoneFixtureClient: XClient {
    let library: PhoneFixtureLibrary
    let state: PhoneFixtureState

    private static let slowDelay: UInt64 = 6_000_000_000

    private func gate() async throws {
        switch state {
        case .offline:
            throw XError.network("The Internet connection appears to be offline.")
        case .rateLimited:
            throw XError.rateLimited(until: Date().addingTimeInterval(300))
        case .expired:
            throw XError.unauthorized
        case .slow:
            try await Task.sleep(nanoseconds: Self.slowDelay)
        case .normal, .empty:
            return
        }
    }

    // MARK: Timelines

    func homeTimeline(_ kind: HomeKind, cursor: String?, context: HomeRequestContext,
                      seenTweetIds: [String]) async throws -> TimelinePage {
        try await gate()
        guard cursor == nil else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        if state == .empty { return TimelinePage(items: [], topCursor: "fixture-home-top", bottomCursor: nil) }
        let items = kind == .forYou ? library.homeItems : library.followingItems
        return TimelinePage(items: items, topCursor: "fixture-home-top", bottomCursor: nil)
    }

    func tweetDetail(id: String, cursor: String?) async throws -> ThreadPage {
        try await gate()
        guard cursor == nil else { return ThreadPage(focal: nil, ancestors: [], replies: [], bottomCursor: nil) }
        if state == .empty { return ThreadPage(focal: nil, ancestors: [], replies: [], bottomCursor: nil) }
        guard let tweet = library.tweet(id: id) else {
            return ThreadPage(focal: library.focalTweet, ancestors: library.threadAncestors,
                              replies: library.threadReplies, bottomCursor: nil)
        }
        let ancestors = tweet.id == library.focalTweet.id ? library.threadAncestors : []
        return ThreadPage(focal: tweet, ancestors: ancestors, replies: library.threadReplies, bottomCursor: nil)
    }

    func userTweets(userId: String, includeReplies: Bool, cursor: String?) async throws -> TimelinePage {
        try await gate()
        guard cursor == nil else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        if state == .empty { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        let tweets = library.tweets(by: userId, includeReplies: includeReplies)
        return TimelinePage(items: tweets.map(TimelineItem.tweet), topCursor: nil, bottomCursor: nil)
    }

    func likes(userId: String, cursor: String?) async throws -> TimelinePage {
        try await gate()
        guard cursor == nil else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        if state == .empty { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        return TimelinePage(items: library.savedItems, topCursor: nil, bottomCursor: nil)
    }

    func bookmarks(cursor: String?) async throws -> TimelinePage {
        try await gate()
        guard cursor == nil else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        if state == .empty { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        return TimelinePage(items: library.savedItems, topCursor: nil, bottomCursor: nil)
    }

    func search(_ query: String, product: SearchProduct, cursor: String?) async throws -> TimelinePage {
        try await gate()
        guard cursor == nil else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        if state == .empty { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        return library.search(query, product: product)
    }

    // MARK: Users

    /// Always answers: the debug session's viewer is installed, and the You header must
    /// stay visible in every state.
    func viewer() async throws -> XUser { library.viewer }

    func user(screenName: String) async throws -> XUser {
        try await gate()
        return library.user(screenName: screenName) ?? library.profileUser
    }

    func user(id: String) async throws -> XUser {
        try await gate()
        return library.user(id: id) ?? library.profileUser
    }

    // MARK: Actions (local no-ops: nothing is sent anywhere)

    func setLiked(_ liked: Bool, tweetId: String) async throws { try await gate() }
    func setRetweeted(_ retweeted: Bool, tweetId: String) async throws { try await gate() }
    func setBookmarked(_ bookmarked: Bool, tweetId: String) async throws { try await gate() }
    func setFollowing(_ follow: Bool, userId: String) async throws { try await gate() }
    func deleteTweet(id: String) async throws { try await gate() }

    func createTweet(text: String, replyTo: String?) async throws -> XTweet? {
        try await gate()
        return XTweet(id: "1889999999999999999", text: text, author: library.viewer,
                      createdAt: Date(), inReplyToStatusId: replyTo)
    }

    // MARK: Notifications

    func notifications(_ kind: NotificationKind, cursor: String?) async throws -> NotificationsPage {
        try await gate()
        guard cursor == nil else { return NotificationsPage(notifications: [], topCursor: nil, bottomCursor: nil) }
        if state == .empty { return NotificationsPage(notifications: [], topCursor: nil, bottomCursor: nil) }
        switch kind {
        case .all:
            return NotificationsPage(notifications: library.notifications,
                                     topCursor: "fixture-notif-top", bottomCursor: nil)
        case .mentions:
            return NotificationsPage(notifications: library.mentions,
                                     topCursor: "fixture-mentions-top", bottomCursor: nil)
        }
    }

    func badgeCounts() async throws -> XBadgeCounts {
        try await gate()
        if state == .empty { return XBadgeCounts(notifications: 0, dms: 0) }
        return library.badge
    }

    func markNotificationsSeen(topCursor: String) async throws { try await gate() }

    // MARK: DMs

    func dmInbox() async throws -> [DMConversation] {
        try await gate()
        return []
    }

    func dmMessages(conversationId: String) async throws -> (messages: [DMMessage], users: [String: XUser]) {
        try await gate()
        return (messages: [], users: [:])
    }

    func sendDM(conversationId: String, text: String) async throws { try await gate() }
}
#endif
