import SwiftUI
import XKit

/// A post in any iPhone list. The row opens the post; names, media, the quoted post and the
/// actions have their own targets.
struct PostCell: View {
    let tweet: XTweet
    /// Draws the thread line down to the next post of the same conversation.
    var connectsDown = false
    var showsActions = true

    @EnvironmentObject private var router: AppRouter
    @Environment(\.dynamicTypeSize) private var typeSize

    private var post: XTweet { tweet.displayed }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if tweet.isRetweet { repostedBy }
            if post.isTombstone {
                TombstoneView(text: post.tombstoneText)
            } else if typeSize.isAccessibilitySize {
                // Very large text needs the whole width: no avatar column.
                HStack(spacing: 10) { avatar; AuthorLine(user: post.author, date: post.createdAt, stacked: true) }
                content
            } else {
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 4) {
                        avatar
                        if connectsDown {
                            Capsule().fill(Color.primary.opacity(0.15)).frame(width: 2).frame(maxHeight: .infinity)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        AuthorLine(user: post.author, date: post.createdAt)
                        content
                    }
                }
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 12)
        .padding(.bottom, showsActions ? 2 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { router.open(tweet) }
        .contextMenu { PostMenu(tweet: post) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open post") { router.open(tweet) }
    }

    private var repostedBy: some View {
        Label("\(tweet.author.name) reposted", systemImage: "arrow.2.squarepath")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.leading, typeSize.isAccessibilitySize ? 0 : 34)
    }

    private var avatar: some View {
        Button { router.open(post.author) } label: { Avatar(user: post.author, size: Theme.avatar) }
            .buttonStyle(.plain)
            .accessibilityLabel("\(post.author.name)'s profile")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let to = post.inReplyToScreenName, post.inReplyToStatusId != nil {
                Text("Replying to @\(to)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            if !post.text.isEmpty { LinkedText(post.text).font(.body) }
            if !post.media.isEmpty {
                MediaGrid(media: post.media) { router.show(post.media, at: $0, from: post) }
            }
            if let quoted = post.quotedTweet?.value { QuotedPost(tweet: quoted) }
            if showsActions { PostActions(tweet: post) }
        }
    }
}

/// "Name ✓ @handle · 2h". The handle gives way first; the time is never cut.
struct AuthorLine: View {
    let user: XUser
    var date: Date?
    var stacked = false

    var body: some View {
        if stacked {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) { name; badge }
                HStack(spacing: 4) { handle; time }
            }
        } else {
            HStack(spacing: 4) { name.layoutPriority(1); badge; handle; time }
        }
    }

    private var name: some View { Text(user.name).font(.subheadline.weight(.bold)).lineLimit(1) }

    @ViewBuilder private var badge: some View {
        if user.isVerified {
            Image(systemName: "checkmark.seal.fill")
                .font(.caption)
                .foregroundStyle(Theme.accent)
                .accessibilityLabel("Verified")
        }
    }

    private var handle: some View {
        Text("@" + user.screenName).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
    }

    @ViewBuilder private var time: some View {
        if let date {
            RelativeTimeText(date: date, prefix: "· ")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(2)
        }
    }
}

struct QuotedPost: View {
    let tweet: XTweet
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        Group {
            if tweet.isTombstone {
                TombstoneView(text: tweet.tombstoneText)
            } else {
                Button { router.open(tweet) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Avatar(user: tweet.author, size: 22)
                            AuthorLine(user: tweet.author, date: tweet.createdAt)
                        }
                        if !tweet.text.isEmpty {
                            Text(tweet.text).font(.subheadline).lineLimit(5).multilineTextAlignment(.leading)
                        }
                        if !tweet.media.isEmpty { MediaGrid(media: tweet.media, height: 130).frame(maxHeight: 180) }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.mediaCorner, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .accessibilityHint("Opens the quoted post")
            }
        }
    }
}

struct TombstoneView: View {
    let text: String?

    var body: some View {
        Text(text ?? "This post isn't available.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Reply, repost, like, bookmark, share: five equal 44 pt targets.
struct PostActions: View {
    let tweet: XTweet
    @EnvironmentObject private var posts: PostStateStore
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        let s = posts.state(for: tweet)
        HStack(spacing: 0) {
            button("bubble", count: tweet.replyCount, label: "Reply") { router.sheet = .compose(replyTo: tweet) }
            button("arrow.2.squarepath", count: s.retweetCount, on: s.retweeted, color: Theme.repost,
                   label: s.retweeted ? "Undo repost" : "Repost") { posts.toggleRetweet(tweet) }
                .sensoryFeedback(.impact(weight: .light), trigger: s.retweeted)
            button(s.liked ? "heart.fill" : "heart", count: s.likeCount, on: s.liked, color: Theme.like,
                   label: s.liked ? "Unlike" : "Like") { posts.toggleLike(tweet) }
                .sensoryFeedback(.impact(weight: .light), trigger: s.liked)
            button(s.bookmarked ? "bookmark.fill" : "bookmark", count: 0, on: s.bookmarked, color: Theme.accent,
                   label: s.bookmarked ? "Remove bookmark" : "Bookmark") { posts.toggleBookmark(tweet) }
                .sensoryFeedback(.impact(weight: .light), trigger: s.bookmarked)
            if let url = tweet.webURL {
                ShareLink(item: url) { glyph("square.and.arrow.up", count: 0, on: false, color: .secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Share")
            }
        }
        .padding(.leading, -8)
    }

    private func button(_ icon: String, count: Int, on: Bool = false, color: Color = .secondary, label: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(icon, count: count, on: on, color: color) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(count > 0 ? "\(count)" : "")
    }

    private func glyph(_ icon: String, count: Int, on: Bool, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).contentTransition(.symbolEffect(.replace))
            if count > 0 { Text(count.compact).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7) }
        }
        .font(.subheadline)
        .foregroundStyle(on ? color : Color.secondary)
        .padding(.leading, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Long-press menu of a post.
struct PostMenu: View {
    let tweet: XTweet
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var toasts: ToastCenter

    var body: some View {
        Button { router.sheet = .compose(replyTo: tweet) } label: { Label("Reply", systemImage: "bubble") }
        Button {
            UIPasteboard.general.string = tweet.text
            toasts.show("Text copied")
        } label: { Label("Copy text", systemImage: "doc.on.doc") }
        if let url = tweet.webURL {
            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
            Link(destination: url) { Label("Open in X", systemImage: "arrow.up.right.square") }
                // Straight to X: the app's own link handler would open it in Perch again.
                .environment(\.openURL, OpenURLAction { _ in .systemAction })
        }
    }
}

extension XTweet {
    var webURL: URL? { URL(string: "https://x.com/\(author.screenName)/status/\(id)") }
}
