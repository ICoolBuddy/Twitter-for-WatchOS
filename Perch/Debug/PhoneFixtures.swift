#if DEBUG
import Foundation
import XKit

/// Rich iPhone fixtures, built in Swift (no bundled JSON): every post shape the
/// design spec names, with friendly realistic text. Images come from
/// picsum.photos by seed so every run shows the same pictures.
/// DEBUG only (`#if DEBUG`; also excluded from Release by project.yml).
struct PhoneFixtureLibrary: Sendable {
    let viewer: XUser
    let profileUser: XUser
    let users: [XUser]

    /// For You items, in feed order.
    let homeItems: [TimelineItem]
    /// Following items: posts of the accounts the viewer follows.
    let followingItems: [TimelineItem]

    /// The post `-PerchOpen post` shows, with its ancestor and replies.
    let focalTweet: XTweet
    let threadAncestors: [XTweet]
    let threadReplies: [TimelineItem]

    let notifications: [XNotification]
    let mentions: [XNotification]
    let badge: XBadgeCounts

    let galleryMedia: [XMedia]
    let galleryTweet: XTweet

    /// Every tweet that can be opened, searched or shown on a profile.
    let allTweets: [XTweet]
    /// Timeline rows used by Likes and Bookmarks.
    let savedItems: [TimelineItem]

    static let standard = PhoneFixtureLibrary.make()

    func user(screenName: String) -> XUser? {
        users.first { $0.screenName.caseInsensitiveCompare(screenName) == .orderedSame }
    }

    func user(id: String) -> XUser? {
        users.first { $0.id == id }
    }

    func tweet(id: String) -> XTweet? {
        allTweets.first { $0.id == id }
    }

    func tweets(by userId: String, includeReplies: Bool) -> [XTweet] {
        var seen = Set<String>()
        let authored = allTweets.filter {
            ($0.author.id == userId || $0.displayed.author.id == userId)
                && (includeReplies || $0.inReplyToStatusId == nil)
        }
        return authored.filter { seen.insert($0.displayed.id).inserted }
    }

    func search(_ query: String, product: SearchProduct) -> TimelinePage {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return TimelinePage(items: [], topCursor: nil, bottomCursor: nil) }
        let posts = matchingPosts(q)
        let people = users.filter { matches($0, q) }
        switch product {
        case .people:
            return TimelinePage(items: people.map(TimelineItem.user), topCursor: nil, bottomCursor: nil)
        case .top:
            let mixed = Array(posts.prefix(4)).map(TimelineItem.tweet) + people.prefix(2).map(TimelineItem.user)
            return TimelinePage(items: mixed, topCursor: nil, bottomCursor: nil)
        case .latest:
            return TimelinePage(items: posts.map(TimelineItem.tweet), topCursor: nil, bottomCursor: nil)
        case .media:
            let withMedia = posts.filter { !$0.displayed.media.isEmpty }
            return TimelinePage(items: withMedia.map(TimelineItem.tweet), topCursor: nil, bottomCursor: nil)
        }
    }

    private func matchingPosts(_ q: String) -> [XTweet] {
        var seen = Set<String>()
        return allTweets.filter { t in
            let shown = t.displayed
            guard seen.insert(shown.id).inserted else { return false }
            return shown.text.lowercased().contains(q)
                || shown.author.name.lowercased().contains(q)
                || shown.author.screenName.lowercased().contains(q)
        }
    }

    private func matches(_ user: XUser, _ q: String) -> Bool {
        user.name.lowercased().contains(q)
            || user.screenName.lowercased().contains(q)
            || user.bio.lowercased().contains(q)
    }
}

extension PhoneFixtureLibrary {
    /// Stable ids for the posts the UI tests and `-PerchOpen` refer to.
    enum IDs {
        static let focal = tweet(2)
        static let ancestor = tweet(100)

        static func tweet(_ n: Int) -> String { "18800000000000000" + String(format: "%02d", n) }
        static func reply(_ n: Int) -> String { "1880000000000000" + String(format: "%03d", n) }
    }

    private static func picsum(_ seed: String, _ width: Int, _ height: Int) -> URL {
        URL(string: "https://picsum.photos/seed/perch-\(seed)/\(width)/\(height)")!
    }

    private static func ago(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSinceNow: -seconds)
    }

    private static func photo(_ seed: String, _ width: Int, _ height: Int, alt: String) -> XMedia {
        XMedia(id: "media-\(seed)", type: .photo, url: picsum(seed, width, height),
               width: width, height: height, altText: alt)
    }

    private static func make() -> PhoneFixtureLibrary {
        let now = Date()

        let ada = XUser(
            id: "1001", name: "Ada Example", screenName: "ada_example",
            avatarURL: picsum("ada", 200, 200), bannerURL: picsum("ada-banner", 1500, 500),
            bio: "Making small tools and tending a balcony garden. Tea, type and long walks.",
            location: "Cluj-Napoca", followersCount: 1284, followingCount: 312, postsCount: 842,
            isVerified: true, following: false, createdAt: now.addingTimeInterval(-6 * 365 * 86_400))
        let mira = XUser(
            id: "2001", name: "Mira Solano", screenName: "mirasolano",
            avatarURL: picsum("mira", 200, 200), bannerURL: picsum("mira-banner", 1500, 500),
            bio: "Illustrator and gardener. Drawing small things with care. Studio notes: https://example.com/mira-studio #illustration",
            location: "Lisbon", followersCount: 4820, followingCount: 190, postsCount: 1203,
            isVerified: true, following: false, createdAt: now.addingTimeInterval(-9 * 365 * 86_400))
        let jonas = XUser(
            id: "2002", name: "Jonas Pine", screenName: "jonaspine",
            avatarURL: picsum("jonas", 200, 200),
            bio: "Coffee, code and long walks by the river.",
            location: "Porto", followersCount: 618, followingCount: 240, postsCount: 310,
            isVerified: false, following: true, createdAt: now.addingTimeInterval(-4 * 365 * 86_400))
        let layla = XUser(
            id: "2003", name: "ليلى المنصور", screenName: "layla_almansour",
            avatarURL: picsum("layla", 200, 200),
            bio: "أكتب عن الكتب والقهوة وهدوء الصباح.",
            location: "Amman", followersCount: 940, followingCount: 145, postsCount: 522,
            isVerified: false, following: true, createdAt: now.addingTimeInterval(-5 * 365 * 86_400))
        let noam = XUser(
            id: "2004", name: "נועם לוי", screenName: "noam_levi",
            avatarURL: picsum("noam", 200, 200),
            bio: "כותב על עיצוב, ערים וכל מה שביניהם.",
            location: "Tel Aviv", followersCount: 512, followingCount: 208, postsCount: 274,
            isVerified: false, following: true, createdAt: now.addingTimeInterval(-3 * 365 * 86_400))
        let maxi = XUser(
            id: "2005", name: "Maximiliana del Carmen Fernández de la Vega",
            screenName: "maximiliana_fernandez_de_la_vega",
            avatarURL: picsum("maxi", 200, 200),
            bio: "Textile designer, letterpress enthusiast and collector of very long book titles.",
            location: "Valencia", followersCount: 205, followingCount: 401, postsCount: 96,
            isVerified: false, following: false, createdAt: now.addingTimeInterval(-2 * 365 * 86_400))

        let users = [ada, mira, jonas, layla, noam, maxi]

        // 1 photo, plain friendly text.
        let gardenPhoto = photo("garden", 1200, 900,
                                alt: "Cherry tomatoes ripening on a sunny balcony")
        let garden = XTweet(
            id: IDs.tweet(1),
            text: "Tiny garden update: the first tomatoes on the balcony are finally turning red. Three plants, one very patient watering can. 🍅",
            author: ada, createdAt: ago(35 * 60), replyCount: 4, retweetCount: 12, likeCount: 86,
            quoteCount: 1, bookmarkCount: 9, viewCount: 4200, media: [gardenPhoto], lang: "en")

        // 4 photos, verified author, a reply to the ancestor thread.
        let studioMedia = [
            photo("studio-1", 900, 900, alt: "Morning light on a wooden drawing desk"),
            photo("studio-2", 900, 900, alt: "A cup of black coffee beside a sketchbook"),
            photo("studio-3", 900, 900, alt: "Paintbrushes resting in a glass jar"),
            photo("studio-4", 900, 900, alt: "A potted fern on the studio windowsill"),
        ]
        let studio = XTweet(
            id: IDs.focal,
            text: "Morning light through the studio window, and a fresh page waiting. What are you making today?",
            author: mira, createdAt: ago(2 * 3600), replyCount: 14, retweetCount: 28, likeCount: 212,
            quoteCount: 3, bookmarkCount: 31, viewCount: 9800, media: studioMedia,
            inReplyToScreenName: noam.screenName, inReplyToStatusId: IDs.ancestor,
            conversationId: IDs.ancestor, lang: "en")

        // 3 photos.
        let riverMedia = [
            photo("river-1", 1000, 750, alt: "A misty river at dawn seen from a footbridge"),
            photo("river-2", 1000, 750, alt: "A heron standing in shallow water"),
            photo("river-3", 1000, 750, alt: "Sunlight breaking through trees along the towpath"),
        ]
        let river = XTweet(
            id: IDs.tweet(3),
            text: "Three shots from yesterday's walk along the river. The fog finally lifted around noon.",
            author: jonas, createdAt: ago(5 * 3600), replyCount: 2, retweetCount: 6, likeCount: 37,
            bookmarkCount: 4, viewCount: 1700, media: riverMedia, lang: "en")

        // 2 photos, Arabic.
        let bookMedia = [
            photo("books-1", 900, 1200, alt: "A stack of novels beside a cup of coffee"),
            photo("books-2", 900, 1200, alt: "An open book on a sunlit table"),
        ]
        let books = XTweet(
            id: IDs.tweet(4),
            text: "القراءة في الصباح الباكر تجعل اليوم كله أهدأ. ما الكتاب الذي تقرؤه الآن؟ ☕️📚",
            author: layla, createdAt: ago(7 * 3600), replyCount: 6, retweetCount: 11, likeCount: 74,
            bookmarkCount: 12, viewCount: 3300, media: bookMedia, lang: "ar")

        // Hebrew text.
        let hebrew = XTweet(
            id: IDs.tweet(5),
            text: "מחפש המלצות למסעדה קטנה ושקטה בעיר. משהו עם אור טבעי ואוכל פשוט.",
            author: noam, createdAt: ago(9 * 3600), replyCount: 3, retweetCount: 1, likeCount: 19,
            viewCount: 800, lang: "he")

        // Repost: Mira reposts Jonas's post.
        let repostedOriginal = XTweet(
            id: IDs.tweet(60),
            text: "The best debugging tool is a walk around the block. Came back and saw the bug in two minutes.",
            author: jonas, createdAt: ago(12 * 3600), replyCount: 9, retweetCount: 18, likeCount: 120,
            viewCount: 5400, lang: "en")
        let repost = XTweet(
            id: IDs.tweet(6), text: "", author: mira, createdAt: ago(11 * 3600),
            retweetedTweet: repostedOriginal, lang: "en")

        // Quote post: Ada quotes Mira.
        let quotedOriginal = XTweet(
            id: IDs.tweet(70),
            text: "A short reminder: the draft doesn't have to be good, it just has to exist.",
            author: mira, createdAt: ago(2 * 24 * 3600), replyCount: 18, retweetCount: 54,
            likeCount: 320, bookmarkCount: 44, viewCount: 12400, lang: "en")
        let quote = XTweet(
            id: IDs.tweet(7),
            text: "This is exactly why I keep a paper notebook next to the keyboard. 📝",
            author: ada, createdAt: ago(20 * 3600), replyCount: 2, retweetCount: 5, likeCount: 41,
            bookmarkCount: 3, viewCount: 2600, quotedTweet: quotedOriginal, lang: "en")

        // Long text (> 280 characters).
        let longText = """
        A small note on making things slowly:

        The best projects I have kept were never the ones that arrived in a burst. They grew a little each morning, in the quiet hour before the house woke up. A sketch here, a paragraph there, one more line of code written and then left alone to settle.

        If you are working on something long today, you do not need to finish it. You only need to give it the next small, honest step — and then make the step again tomorrow. That is the whole method. There is no secret beyond the returning.
        """
        let longPost = XTweet(
            id: IDs.tweet(8), text: longText, author: mira, createdAt: ago(26 * 3600),
            replyCount: 11, retweetCount: 23, likeCount: 140, bookmarkCount: 27, viewCount: 7100, lang: "en")

        // Links, hashtag and mention.
        let links = XTweet(
            id: IDs.tweet(9),
            text: "New notes up: https://example.com/balcony-garden and a short thread on #containergardening. Thanks @mirasolano for the seed swap!",
            author: ada, createdAt: ago(30 * 3600), replyCount: 3, retweetCount: 7, likeCount: 22,
            bookmarkCount: 8, viewCount: 1900, lang: "en")

        // Emoji sequences (ZWJ family, flag, skin tone).
        let emoji = XTweet(
            id: IDs.tweet(10),
            text: "Family dinner tonight 👨‍👩‍👧‍👦 🏳️‍🌈 ✨ and a quick wave to everyone 👋🏽",
            author: noam, createdAt: ago(34 * 3600), replyCount: 1, retweetCount: 2, likeCount: 44,
            viewCount: 1100, lang: "en")

        // Very long author name and handle.
        let longNames = XTweet(
            id: IDs.tweet(11),
            text: "A quiet reminder that long names deserve room to breathe in every layout. Also: the letterpress is finally working again.",
            author: maxi, createdAt: ago(40 * 3600), replyCount: 5, retweetCount: 4, likeCount: 61,
            viewCount: 2300, lang: "en")

        // Video (poster from picsum; a public HLS sample stream when played).
        let videoMedia = XMedia(
            id: "media-rain-video", type: .video, url: picsum("rain-poster", 1280, 720),
            width: 1280, height: 720, altText: "Raindrops running down a green canvas awning",
            variants: [XVideoVariant(
                url: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/master.m3u8")!,
                bitrate: nil, contentType: "application/x-mpegURL")])
        let videoPost = XTweet(
            id: IDs.tweet(12), text: "A thirty-second clip of rain on the awning. Sound on. 🌧️",
            author: mira, createdAt: ago(46 * 3600), replyCount: 7, retweetCount: 12, likeCount: 95,
            bookmarkCount: 14, viewCount: 6100, media: [videoMedia], lang: "en")

        // Conversation (a self-thread drawn connected).
        let tea1 = XTweet(
            id: IDs.tweet(13), text: "A tiny thread on making tea without overthinking it. 🧵",
            author: jonas, createdAt: ago(24 * 3600), replyCount: 2, likeCount: 33, conversationId: IDs.tweet(13),
            lang: "en")
        let tea2 = XTweet(
            id: IDs.tweet(131), text: "1. Warm the cup first. It sounds fussy; it takes ten seconds.",
            author: jonas, createdAt: ago(24 * 3600 - 60), likeCount: 12, conversationId: IDs.tweet(13), lang: "en")
        let tea3 = XTweet(
            id: IDs.tweet(132), text: "2. Let the water rest for a minute after boiling. Green tea forgives you.",
            author: jonas, createdAt: ago(24 * 3600 - 120), likeCount: 18, conversationId: IDs.tweet(13), lang: "en")

        // Thread ancestor and replies for the focal post.
        let question = XTweet(
            id: IDs.ancestor, text: "What is everyone working on this morning?",
            author: noam, createdAt: ago(4 * 3600), replyCount: 22, retweetCount: 3, likeCount: 48,
            viewCount: 3100, lang: "en")
        let adaReply = XTweet(
            id: IDs.reply(14), text: "I'm in! I'll bring the lemon cake. 🍋",
            author: ada, createdAt: ago(40 * 60), replyCount: 1, likeCount: 14, viewCount: 620,
            inReplyToScreenName: mira.screenName, inReplyToStatusId: studio.id,
            conversationId: IDs.ancestor, lang: "en")
        let bridgePhoto = photo("reply-bridge", 1200, 800, alt: "A misty river and a stone bridge")
        let jonasReply = XTweet(
            id: IDs.reply(15), text: "A small postcard from the river walk. The fog lifted just as I reached the bridge.",
            author: jonas, createdAt: ago(25 * 60), replyCount: 2, retweetCount: 1, likeCount: 21,
            viewCount: 980, media: [bridgePhoto], inReplyToScreenName: mira.screenName,
            inReplyToStatusId: studio.id, conversationId: IDs.ancestor, lang: "en")
        let laylaReply = XTweet(
            id: IDs.reply(16), text: "صباح الخير! أعمل على فصل جديد من رواية قصيرة. ☕️",
            author: layla, createdAt: ago(15 * 60), likeCount: 9, viewCount: 410,
            inReplyToScreenName: mira.screenName, inReplyToStatusId: studio.id,
            conversationId: IDs.ancestor, lang: "ar")

        let homeItems: [TimelineItem] = [
            .tweet(garden),
            .tweet(studio),
            .tweet(river),
            .tweet(books),
            .tweet(hebrew),
            .tweet(repost),
            .tweet(quote),
            .tweet(longPost),
            .tweet(links),
            .tweet(emoji),
            .tweet(longNames),
            .tweet(videoPost),
            .conversation([tea1, tea2, tea3]),
        ]
        let followingItems = homeItems.filter { item in
            switch item {
            case .tweet(let t):
                return t.displayed.author.following || t.author.id == ada.id
            case .conversation(let tweets):
                return tweets.first?.author.following ?? false
            case .user:
                return false
            }
        }

        let allTweets: [XTweet] = [
            garden, studio, river, books, hebrew, repostedOriginal, repost,
            quotedOriginal, quote, longPost, links, emoji, longNames, videoPost,
            tea1, tea2, tea3, question, adaReply, jonasReply, laylaReply,
        ]

        let notifications: [XNotification] = [
            XNotification(id: "notif-1", text: "Mira Solano liked your post", icon: "heart_icon",
                          date: ago(4 * 60), users: [mira], tweet: garden, isUnread: true),
            XNotification(id: "notif-2", text: "Jonas Pine and Noam Levi liked your post", icon: "heart_icon",
                          date: ago(20 * 60), users: [jonas, noam], tweet: garden, isUnread: true),
            XNotification(id: "notif-3", text: "Mira Solano replied to your post", icon: "reply_icon",
                          date: ago(3600), users: [mira], tweet: studio, isUnread: false),
            XNotification(id: "notif-4", text: "Layla Al-Mansour mentioned you", icon: "reply_icon",
                          date: ago(3 * 3600), users: [layla], tweet: books, isUnread: false),
            XNotification(id: "notif-5", text: "Jonas Pine reposted your post", icon: "retweet_icon",
                          date: ago(5 * 3600), users: [jonas], tweet: garden, isUnread: false),
            XNotification(id: "notif-6", text: "Mira Solano followed you", icon: "follow_icon",
                          date: ago(9 * 3600), users: [mira], tweet: nil, isUnread: false),
            XNotification(id: "notif-7", text: "Noam Levi starred your post", icon: "star_icon",
                          date: ago(24 * 3600), users: [noam], tweet: garden, isUnread: false),
        ]
        let mentions = notifications.filter { ($0.icon ?? "").contains("reply") || $0.text.contains("mentioned") }

        let gallery = PhoneFixtureLibrary(
            viewer: ada,
            profileUser: mira,
            users: users,
            homeItems: homeItems,
            followingItems: followingItems,
            focalTweet: studio,
            threadAncestors: [question],
            threadReplies: [.tweet(adaReply), .tweet(jonasReply), .tweet(laylaReply)],
            notifications: notifications,
            mentions: mentions,
            badge: XBadgeCounts(notifications: 3, dms: 0),
            galleryMedia: studioMedia + [videoMedia],
            galleryTweet: studio,
            allTweets: allTweets,
            savedItems: [.tweet(garden), .tweet(studio), .tweet(river), .tweet(quote), .tweet(videoPost)]
        )
        return gallery
    }
}
#endif
