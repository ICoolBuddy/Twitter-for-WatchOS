import Foundation
import SwiftUI
import XKit
#if os(watchOS)
import WatchKit
#endif

/// A relative timestamp that stays true while the row is on screen (a plain
/// `Text(RelativeTime.short(date))` froze at "3m" for as long as it was visible).
struct RelativeTimeText: View {
    let date: Date
    var prefix: String = ""

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            Text(prefix + RelativeTime.short(date))
        }
    }
}

/// Navigation destinations shared by both apps.
/// Navigation payload whose identity is its id. `Route` values are NavigationLink
/// values (Hashable): hashing a whole post/user meant the route changed whenever a like
/// count or follower count did, while the link sat in the view tree.
struct IdentifiedRoute<Value: Identifiable>: Hashable {
    let value: Value
    init(_ value: Value) { self.value = value }
    static func == (l: Self, r: Self) -> Bool { l.value.id == r.value.id }
    func hash(into h: inout Hasher) { h.combine(value.id) }
}

/// The pages of the Watch's Settings.
enum SettingsPage: String, Hashable {
    case display, feed, notifications, battery, sound, account, debug
}

enum Route: Hashable {
    case post(IdentifiedRoute<XTweet>)
    /// A post only known by its id (tapped on the watch face, no longer stored).
    case postId(String)
    case user(String)          // screen name
    case userId(String)
    /// A user's posts as a feed (notification digests such as "new posts from @x").
    case userFeed(IdentifiedRoute<XUser>)
    case notifications
    case search
    case bookmarks
    case likes
    case saved
    /// One saved post (by tweet id): a route like every other pushed screen, so the
    /// corner back, the swipe and the system chevron all pop the same stack.
    case savedPost(String)
    /// Saved videos played as one.
    case playlist
    case settings
    case settingsPage(SettingsPage)
    case debugLog
    case playbackLog
    case profileMe
}

/// Sizes and fonts. The Watch feed follows the Parrot look: big 19 pt text,
/// 44 pt avatars, no grey platters; the iPhone keeps a denser list style.
enum Metrics {
    #if os(watchOS)
    static let avatar: CGFloat = 44
    static let mediaMaxHeight: CGFloat = 260
    static let imagePixels = 450
    static let nameFont: Font = .system(size: 17, weight: .bold)
    static let metaFont: Font = .system(size: 15)
    static let bodyFont: Font = .system(size: 19)
    static let actionFont: Font = .system(size: 16)
    static let mediaCorner: CGFloat = 12
    static let horizontalPadding: CGFloat = 4
    #else
    static let avatar: CGFloat = 40
    static let mediaMaxHeight: CGFloat = 260
    static let imagePixels = 900
    static let nameFont: Font = .subheadline.weight(.semibold)
    static let metaFont: Font = .caption
    static let bodyFont: Font = .body
    static let actionFont: Font = .system(size: 15)
    static let mediaCorner: CGFloat = 10
    static let horizontalPadding: CGFloat = 16
    #endif
}

struct TweetHeader: View {
    let tweet: XTweet
    var avatarSize: CGFloat = Metrics.avatar
    var nameFont: Font = Metrics.nameFont
    var metaFont: Font = Metrics.metaFont
    /// A saved copy of the avatar (Saved posts): shown instead of asking the network.
    var localAvatar: URL? = nil
    #if os(watchOS)
    @AppStorage(PerchSettings.textScale) private var storedScale = 1.0

    private var textScale: CGFloat {
        CGFloat(storedScale)
    }

    private var watchNameFont: Font {
        .system(size: 17 * textScale, weight: .bold)
    }

    private var watchMetaFont: Font {
        .system(size: 15 * textScale)
    }
    #endif

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if let localAvatar {
                RemoteImage(url: localAvatar, maxPixel: Int(avatarSize * 2.5))
                    .frame(width: avatarSize, height: avatarSize)
                    .clipShape(Circle())
                    .accessibilityHidden(true)
            } else {
                Avatar(user: tweet.author, size: avatarSize)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Text(tweet.author.name)
                        .font(headerNameFont)
                        .lineLimit(1)
                    if tweet.author.isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.blue)
                            .accessibilityLabel("Verified")
                    }
                }
                HStack(spacing: 3) {
                    Text("@" + tweet.author.screenName).lineLimit(1).truncationMode(.tail)
                    if let d = tweet.createdAt {
                        RelativeTimeText(date: d, prefix: "· ")
                            .lineLimit(1)
                            .fixedSize()
                            .layoutPriority(1)
                    }
                }
                .font(headerMetaFont)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var headerNameFont: Font {
        #if os(watchOS)
        return watchNameFont
        #else
        return nameFont
        #endif
    }

    private var headerMetaFont: Font {
        #if os(watchOS)
        return watchMetaFont
        #else
        return metaFont
        #endif
    }
}

/// A post in the iPhone fallback list: repost banner, header, text, first media,
/// quote, counts. The Watch uses `FeedPostView` instead.
struct TweetRow: View {
    let tweet: XTweet
    var showCounts = true
    var lineLimit: Int? = nil

    var body: some View {
        let t = tweet.displayed
        VStack(alignment: .leading, spacing: 4) {
            if tweet.isRetweet {
                Label("\(tweet.author.name) reposted", systemImage: "arrow.2.squarepath")
                    .font(Metrics.metaFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if t.isTombstone {
                Text(t.tombstoneText ?? "Unavailable")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                TweetHeader(tweet: t)
                if let to = t.inReplyToScreenName, t.inReplyToStatusId != nil {
                    Text("Replying to @\(to)")
                        .font(Metrics.metaFont)
                        .foregroundStyle(.secondary)
                }
                if !t.text.isEmpty {
                    Text(t.text)
                        .font(Metrics.bodyFont)
                        .lineLimit(lineLimit)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let m = t.media.first {
                    MediaThumb(media: m, extraCount: t.media.count - 1)
                }
                if let q = t.quotedTweet?.value {
                    QuotedTweetView(tweet: q)
                }
                if showCounts { CountsRow(tweet: t) }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Full-width media. On the Watch the height follows the media's own aspect
/// ratio with no cap (a tall screenshot is shown in full); on the iPhone tall
/// media is capped so the list stays scrollable.
struct MediaThumb: View {
    let media: XMedia
    var extraCount = 0
    var maxHeight: CGFloat? = nil
    /// A locally saved copy of this media, preferred over the network.
    var localURL: URL? = nil
    /// How much room the saved video takes, beside its length.
    var size: String? = nil

    private var ratio: CGFloat {
        #if os(watchOS)
        return max(0.05, CGFloat(media.aspectRatio))
        #else
        return max(0.75, min(CGFloat(media.aspectRatio), 2.2))
        #endif
    }

    /// "0:34" on a video, "GIF" on a GIF: they looked the same.
    private var length: String? {
        let parts = [ownLength, media.type == .photo ? nil : size].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var ownLength: String? {
        if media.type == .gif { return "GIF" }
        guard media.type == .video, let seconds = media.duration, seconds > 0 else { return nil }
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    private var cap: CGFloat? {
        #if os(watchOS)
        // Absurdly tall images (long screenshots) would otherwise be many screens
        // high: scale them to fit, centred, and keep the aspect. Normal phone
        // screenshots (ratio >= 0.45) stay full width. Callers that asked for a
        // small cap (quotes, notifications) keep it.
        if maxHeight == nil, media.aspectRatio < 0.45 {
            return WKInterfaceDevice.current().screenBounds.height * 1.3
        }
        return maxHeight
        #else
        return maxHeight ?? Metrics.mediaMaxHeight
        #endif
    }

    #if os(watchOS)
    /// Same URL + decode size the prefetcher warms, so the feed hits the memory cache. A
    /// capped thumbnail (quote, notification: 80–90 pt tall) decodes smaller: the feed
    /// size of a tall screenshot is up to 1400 px, megabytes of the 24 MB cache. Same URL,
    /// so the disk cache is still shared.
    private var image: (url: URL, maxPixel: Int) {
        ImageLoader.feedImage(for: media, cappedAt: maxHeight)
    }
    #else
    /// Tall images (screenshots) are shown full width, so their long side needs far more
    /// pixels than a landscape photo: use X's 1200 px "medium" and decode at width / ratio.
    private var isTall: Bool { media.aspectRatio < 0.9 }
    private var image: (url: URL, maxPixel: Int) {
        let pixels = isTall
            ? min(1400, Int(Double(Metrics.imagePixels) / max(media.aspectRatio, 0.3)))
            : Metrics.imagePixels
        return (isTall ? media.fullURL : media.feedURL, pixels)
    }
    #endif

    var body: some View {
        RemoteImage(url: localURL ?? image.url, placeholderURL: media.previewURL,
                    maxPixel: localURL != nil ? 600 : image.maxPixel)
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: cap)
            .clipShape(RoundedRectangle(cornerRadius: Metrics.mediaCorner))
            .overlay(alignment: .center) {
                if media.type != .photo {
                    Image(systemName: "play.circle")
                        .font(.system(size: 44))
                        .foregroundStyle(.white)
                        .shadow(radius: 3)
                        .accessibilityLabel("Video")
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let length {
                    Text(length)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(6)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if extraCount > 0 {
                    Text("+\(extraCount)")
                        .font(.caption2.bold())
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(4)
                }
            }
            .accessibilityLabel(media.altText ?? (media.type == .photo ? "Image" : "Video"))
    }
}

/// Stands in for a picture in lists when Settings > Photos is "Hidden".
struct HiddenMediaLabel: View {
    let media: XMedia

    var body: some View {
        Label(media.type == .photo ? "Photo" : media.type == .gif ? "GIF" : "Video",
              systemImage: media.type == .photo ? "photo" : "play.rectangle")
            .foregroundStyle(.secondary)
    }
}

struct QuotedTweetView: View {
    let tweet: XTweet
    /// Settings > Photos "Hidden", in lists: the picture is named, not shown.
    var hidesMedia = false

    // The text size setting covers the quoted post too.
    #if os(watchOS)
    @AppStorage(PerchSettings.textScale) private var storedScale = 1.0
    private var nameFont: Font { .system(size: 15 * storedScale, weight: .semibold) }
    private var metaFont: Font { .system(size: 14 * storedScale) }
    private var textFont: Font { .system(size: 15 * storedScale) }
    @AppStorage(PerchSettings.boldText) private var boldText = false
    #else
    private var nameFont: Font { Metrics.metaFont.weight(.semibold) }
    private var metaFont: Font { Metrics.metaFont }
    private var textFont: Font { .footnote }
    private let boldText = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if tweet.isTombstone {
                // Deleted: there is no author to name ("Unavailable @unavailable").
                Text(tweet.tombstoneText ?? "").font(textFont).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 3) {
                    Text(tweet.author.name).font(nameFont).lineLimit(1)
                    Text("@" + tweet.author.screenName).font(metaFont).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(tweet.text).font(textFont).fontWeight(boldText ? .semibold : nil).lineLimit(4)
                if let m = tweet.media.first {
                    if hidesMedia {
                        HiddenMediaLabel(media: m).font(metaFont)
                    } else {
                        MediaThumb(media: m, maxHeight: ImageLoader.quotedMediaHeight)
                    }
                }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.4), lineWidth: 1))
    }
}

/// Non-interactive counts, used by the iPhone fallback list.
struct CountsRow: View {
    let tweet: XTweet
    @EnvironmentObject private var posts: PostStateStore

    var body: some View {
        let s = posts.state(for: tweet)
        HStack(spacing: 0) {
            count("bubble.left", tweet.replyCount, active: false, color: .blue)
            count("arrow.2.squarepath", s.retweetCount, active: s.retweeted, color: .green)
            count(s.liked ? "heart.fill" : "heart", s.likeCount, active: s.liked, color: .pink)
            if s.bookmarked {
                Image(systemName: "bookmark.fill").foregroundStyle(.blue)
            }
        }
        .font(Metrics.metaFont)
        .foregroundStyle(.secondary)
    }

    private func count(_ icon: String, _ n: Int, active: Bool, color: Color) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon)
            Text(n > 0 ? n.compact : "")
        }
        .foregroundStyle(active ? color : Color.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The Parrot-style action row: reply / repost / like / bookmark, four evenly
/// spaced quarters with the glyph and count centred in each. Reply opens the
/// system text input directly (`TextFieldLink`) and reports "Sent" / "Failed"
/// inline — no sheet. Like and repost are optimistic (via `PostStateStore`).
struct PostActionRow: View {
    let tweet: XTweet

    // Not AppModel: observing it re-rendered every visible row on unrelated changes
    // (badge, busy message). The store carries the client.
    @EnvironmentObject private var posts: PostStateStore
    /// The Text size setting covers the whole post, its actions included.
    @AppStorage(PerchSettings.textScale) private var storedScale = 1.0
    private var scale: CGFloat { CGFloat(storedScale) }

    @AppStorage(PerchSettings.showCounts) private var showCounts = true
    @State private var sendingReply = false
    @State private var replyStatus: String?
    private static let sendingText = "Sending…"
    @State private var statusToken = 0
    /// The text of a reply that failed, kept so it can be sent again instead of
    /// making the reader dictate it twice.
    @State private var failedReply: String?
    /// A stored draft over the limit: no retry can succeed, so it is shown as a
    /// discardable "not sent" notice.
    @State private var tooLongMessage: String?
    /// Why, in X's words when there are any.
    @State private var failedReason: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Goes up when a tap switches something on: the symbol bounces once. Never for fresh
    /// data from X.
    @State private var bounces: [String: Int] = [:]
    /// Replies sent from this row (the count from X lags behind).
    @State private var sentReplies = 0
    /// X's count when the first of them was sent. A refreshed count already has them.
    @State private var countBeforeReplies = 0
    private var shownReplyCount: Int {
        sentReplies == 0 ? tweet.replyCount : max(tweet.replyCount, countBeforeReplies + sentReplies)
    }
    /// The post page reloads its thread after a reply lands (the new reply is not in
    /// the page it already has).
    var onReplySent: (() -> Void)? = nil

    var body: some View {
        let s = posts.state(for: tweet)
        VStack(spacing: 2) {
            // Equal gaps between the four, whatever their numbers: each button is as wide
            // as what it shows. (Four equal columns, with a fixed box for every number,
            // left a visible hole after a short count and around the bookmark.)
            HStack(spacing: 0) {
                replyButton
                Spacer(minLength: 4)
                repostButton(s)
                Spacer(minLength: 4)
                likeButton(s)
                Spacer(minLength: 4)
                bookmarkButton(s)
            }
            .font(Metrics.actionFont)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)

            if let failedReply, !sendingReply {
                VStack(spacing: 4) {
                    Text(failedReason ?? "Reply not sent.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                    HStack(spacing: 8) {
                        smallButton("Send again") { send(failedReply) }
                        smallButton("Discard") {
                            DraftStore.clear(replyTo: tweet.id)
                            self.failedReply = nil
                            failedReason = nil
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            } else if let tooLongMessage, !sendingReply {
                HStack(spacing: 6) {
                    Text(tooLongMessage)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    smallButton("Discard") {
                        DraftStore.clear(replyTo: tweet.id)
                        self.tooLongMessage = nil
                    }
                }
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            } else if let replyStatus {
                Text(replyStatus)
                    .font(.caption2)
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
                    .accessibilityLabel(replyStatus)
            }
        }
        .onAppear(perform: loadDraft)
        // Sent from another row for this post, which is gone: its end is news here.
        .onReceive(DraftStore.sendEnded) { id in
            guard id == tweet.id, !sendingReply else { return }
            replyStatus = nil
            loadDraft()
        }
    }

    private func loadDraft() {
        guard !sendingReply else { return }
        if DraftStore.isSending(replyTo: tweet.id) {
            failedReply = nil
            replyStatus = Self.sendingText
            return
        }
        // The row was off the screen when the send ended.
        if replyStatus == Self.sendingText { replyStatus = nil }
        let saved = DraftStore.failed(replyTo: tweet.id)
        tooLongMessage = saved.flatMap(TweetText.tooLong)
        failedReply = tooLongMessage == nil ? saved : nil
        failedReason = saved == nil ? nil : DraftStore.reason(replyTo: tweet.id)
    }

    private func smallButton(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassPlatter(Capsule())
                .tallTarget()
        }
        .buttonStyle(.swipeSafe)
    }

    private func bounce(_ name: String, on: Bool) {
        if on, !reduceMotion { bounces[name, default: 0] += 1 }
    }

    @ViewBuilder
    private var replyButton: some View {
        #if os(watchOS)
        TextFieldLink(prompt: Text("Reply"), label: {
            glyph("bubble.left", active: false, color: .secondary, count: shownReplyCount)
        }, onSubmit: { text in
            send(text)
        })
        .buttonStyle(.swipeSafe)
        // Also while another row sends one for this post: what was dictated here was lost.
        .disabled(sendingReply || replyStatus == Self.sendingText)
        .accessibilityLabel("Reply")
        .accessibilityValue(shownReplyCount > 0 ? "\(shownReplyCount)" : "")
        #else
        // TextFieldLink is watchOS-only and the iPhone has no reply composer: show the
        // count, not a button that does nothing.
        glyph("bubble.left", active: false, color: .secondary, count: shownReplyCount)
            .accessibilityLabel("\(shownReplyCount) replies")
        #endif
    }

    private func repostButton(_ s: PostStateStore.State) -> some View {
        Button {
            bounce("repost", on: !s.retweeted)
            posts.toggleRetweet(tweet)
        } label: {
            glyph("arrow.2.squarepath", active: s.retweeted, color: .green, count: s.retweetCount, bounce: bounces["repost"])
        }
        .buttonStyle(.swipeSafe)
        .accessibilityLabel(s.retweeted ? "Undo repost" : "Repost")
        .accessibilityValue(s.retweetCount > 0 ? "\(s.retweetCount)" : "")
    }

    private func likeButton(_ s: PostStateStore.State) -> some View {
        Button {
            bounce("like", on: !s.liked)
            posts.toggleLike(tweet)
        } label: {
            glyph(s.liked ? "heart.fill" : "heart", active: s.liked, color: .pink, count: s.likeCount, bounce: bounces["like"])
        }
        .buttonStyle(.swipeSafe)
        .accessibilityLabel(s.liked ? "Unlike" : "Like")
        .accessibilityValue(s.likeCount > 0 ? "\(s.likeCount)" : "")
    }

    private func bookmarkButton(_ s: PostStateStore.State) -> some View {
        Button {
            bounce("bookmark", on: !s.bookmarked)
            posts.toggleBookmark(tweet)
        } label: {
            glyph(s.bookmarked ? "bookmark.fill" : "bookmark", active: s.bookmarked, color: .blue, count: nil, bounce: bounces["bookmark"])
        }
        .buttonStyle(.swipeSafe)
        .accessibilityLabel(s.bookmarked ? "Remove bookmark" : "Bookmark")
    }

    private func glyph(_ name: String, active: Bool, color: Color, count: Int?, bounce: Int? = nil) -> some View {
        // Part of the gap on each side belongs to the button too (sideways only), more of
        // it where there is no number: about 40 pt to hit, with the same gaps to look at.
        let reach: CGFloat = showCounts && (count ?? 0) > 0 ? 8 : 12
        return HStack(spacing: 4) {
            Image(systemName: name)
                .font(.system(size: 17 * scale))
                .symbolEffect(.bounce, value: bounce ?? 0)
                .fixedSize()
                .frame(height: 19 * scale)
            if showCounts, let count, count > 0 {
                // Shrinks when the row is full (four long counts, large text) instead of
                // overlapping the next button.
                Text(count.compact)
                    .font(.system(size: 12 * scale, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(reduceMotion ? .identity : .numericText(value: Double(count)))
                    .animation(.easeOut(duration: 0.25), value: count)
            }
        }
        .foregroundStyle(active ? color : Color.secondary)
        .frame(height: 44)
        .padding(.horizontal, reach)
        .contentShape(Rectangle())
        .padding(.horizontal, -reach)
    }

    /// Sends the reply right away; the keyboard/dictation is the system one opened
    /// by `TextFieldLink`. The result is a small label under the row for ~2 s.
    private func send(_ text: String) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !sendingReply, let client = posts.client else { return }
        let replyTo = tweet.id
        guard !DraftStore.isSending(replyTo: replyTo) else { return }
        if let why = TweetText.tooLong(body) {
            replyStatus = nil
            failedReply = nil
            tooLongMessage = why
            DraftStore.saveFailed(body, replyTo: replyTo)
            return
        }
        tooLongMessage = nil
        let account = DraftStore.account
        DraftStore.saveFailed(body, replyTo: replyTo, account: account)   // until it lands
        DraftStore.began(replyTo: replyTo, account: account)
        failedReply = nil
        sendingReply = true
        statusToken += 1
        let token = statusToken
        replyStatus = Self.sendingText
        Task {
            do {
                _ = try await client.createTweet(text: body, replyTo: replyTo)
                Haptics.success()
                DraftStore.clear(replyTo: replyTo, account: account)
                DraftStore.ended(replyTo: replyTo, account: account)
                sendingReply = false
                failedReply = nil
                if sentReplies == 0 { countBeforeReplies = tweet.replyCount }
                sentReplies += 1
                onReplySent?()
                withAnimation(.easeOut(duration: 0.15)) { replyStatus = "Sent" }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if statusToken == token {
                    withAnimation(.easeOut(duration: 0.15)) { replyStatus = nil }
                }
            } catch {
                Haptics.failure()
                let e = XError.from(error)
                // X has it already: sending it again can never work.
                if e.isDuplicatePost {
                    DraftStore.clear(replyTo: replyTo, account: account)
                } else {
                    DraftStore.saveReason(e.sendFailureText, replyTo: replyTo, account: account)
                }
                DraftStore.ended(replyTo: replyTo, account: account)
                sendingReply = false
                withAnimation(.easeOut(duration: 0.15)) {
                    replyStatus = e.isDuplicatePost ? "X already has this reply" : nil
                    failedReason = e.sendFailureText
                    // Another account is active now: not its text, and not its to send.
                    if !e.isDuplicatePost, account == DraftStore.account { failedReply = body }
                }
            }
        }
    }
}

/// 0.5 pt hairline between posts.
struct PostSeparator: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.15))
            .frame(height: 0.5)
    }
}

struct UserRow: View {
    let user: XUser
    @AppStorage(PerchSettings.textScale) private var storedScale = 1.0

    #if os(watchOS)
    private var nameFont: Font { .system(size: 17 * storedScale, weight: .bold) }
    private var metaFont: Font { .system(size: 15 * storedScale) }
    #else
    private var nameFont: Font { Metrics.nameFont }
    private var metaFont: Font { Metrics.metaFont }
    #endif

    var body: some View {
        HStack(spacing: 6) {
            Avatar(user: user, size: Metrics.avatar)
            VStack(alignment: .leading, spacing: 0) {
                Text(user.name).font(nameFont).lineLimit(1)
                Text("@" + user.screenName).font(metaFont).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// Full-screen error with the right recovery action for each failure type.
struct ErrorStateView: View {
    let error: XError
    var retry: (() async -> Void)?
    @EnvironmentObject private var app: AppModel
    @State private var working = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.orange)
            Text(error.localizedDescription)
                .font(.footnote)
                .multilineTextAlignment(.center)
            if let message {
                Text(message).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            switch error.recovery {
            case .relogin:
                #if os(watchOS)
                Text("Open Perch on your iPhone and log in again.")
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                wideButton("Sync from iPhone") {
                    app.sync?.syncNow()
                    // The channel's own status, not "Requested…": it may not have asked.
                    message = app.sync?.statusText
                }
                #else
                Text("Log in again from the Account section.").font(.caption).foregroundStyle(.secondary)
                #endif
            // One remedy per error: XKit decided which one fits (`XError.recovery`).
            case .refreshEndpoints:
                wideButton(working ? "Updating…" : "Update endpoints") {
                    recover { try await app.repairEndpoints() }
                }
                .disabled(working)
            case .refreshMaterial:
                wideButton(working ? "Refreshing…" : "Refresh signing key") {
                    recover { try await app.refreshMaterial() }
                }
                .disabled(working)
            case .wait:
                EmptyView()
            case .retry:
                if let retry {
                    wideButton("Retry") { Task { await retry() } }
                }
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }

    private func wideButton(_ title: String, _ action: @escaping @MainActor () -> Void) -> some View {
        Button { action() } label: { Text(title).glassWideButton() }
            .buttonStyle(.swipeSafe)
    }

    /// Runs a remedy, then retries the failed load.
    private func recover(_ remedy: @escaping @MainActor () async throws -> Void) {
        Task {
            working = true
            defer { working = false }
            do {
                try await remedy()
                message = "Updated."
                await retry?()
            } catch {
                message = XError.from(error).localizedDescription
            }
        }
    }

    private var icon: String {
        switch error.recovery {
        case .relogin: return "person.crop.circle.badge.exclamationmark"
        case .refreshEndpoints: return "arrow.triangle.2.circlepath"
        case .refreshMaterial: return "key"
        case .wait: return "hourglass"
        case .retry: return "wifi.exclamationmark"
        }
    }
}

/// Bottom of an infinitely scrolling list, read from the list's own state: a spinner
/// while the next page loads, the error with Retry after a failed page (paging used to
/// stop silently after one network blip), and a visible end once there is nothing more
/// (X has no older posts, or paging stopped at the memory cap).
struct PagingFooter<Item: Identifiable & Hashable>: View {
    @ObservedObject var list: PagedList<Item>

    var body: some View {
        if list.phase == .paging {
            LoadingArc()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        } else if let error = list.error, !list.isEmpty {
            VStack(spacing: 4) {
                Text(error.localizedDescription)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                Button {
                    list.retryMore()
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise").glassWideButton()
                }
                .buttonStyle(.swipeSafe)
                .padding(.vertical, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        } else if list.showsEnd {
            VStack(spacing: 2) {
                Image(systemName: list.stoppedAtCap ? "arrow.up.circle" : "checkmark.circle")
                    .font(.system(size: 14))
                Text(list.stoppedAtCap ? "That's a lot of posts" : "That's everything")
                    .font(.system(size: 12, weight: .semibold))
                if list.stoppedAtCap {
                    Text("Pull down at the top for newer posts.")
                        .font(.system(size: 11))
                        .multilineTextAlignment(.center)
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .accessibilityElement(children: .combine)
        }
    }
}

/// The one line above a list that shows older content because refreshing it failed.
struct StaleListNote: View {
    let error: XError
    let updated: Date?

    var body: some View {
        Label(text, systemImage: isOffline ? "wifi.slash" : "exclamationmark.triangle")
            .font(.system(size: 11))
            .foregroundStyle(.orange)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private var isOffline: Bool { if case .network = error { return true } else { return false } }

    /// Only a missing connection is "offline": anything else sent the reader to their
    /// Wi-Fi for nothing. Short, and without the "below" of the full-screen errors.
    private var text: String {
        if isOffline { return updated.map { "Offline · updated \(RelativeTime.ago($0))" } ?? "Offline · older posts" }
        switch error.recovery {
        case .relogin: return "X signed you out. Open Perch on your iPhone."
        case .wait: return "X wants a break. Try again in a few minutes."
        case .refreshEndpoints, .refreshMaterial: return "X changed something. Open Perch on your iPhone."
        default: return "Couldn't update. Try again in a moment."
        }
    }
}
