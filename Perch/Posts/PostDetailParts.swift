import Foundation
import SwiftUI
import XKit

/// The thread head of a post page, set by the first reply page's fetch so the
/// ancestors and focal post appear before the replies finish.
@MainActor
final class PhoneThreadHead: ObservableObject {
    @Published var thread: ThreadPage?
}

/// The focal post of the post page: larger author line and text, full date and
/// counts, media, quote and the action row. It never links to itself.
struct FocalPostView: View {
    let tweet: XTweet
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var posts: PostStateStore

    var body: some View {
        let post = tweet.displayed
        VStack(alignment: .leading, spacing: 10) {
            if tweet.isRetweet {
                Label("\(tweet.author.name) reposted", systemImage: "arrow.2.squarepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if post.isTombstone {
                TombstoneView(text: post.tombstoneText)
            } else {
                header(post)
                if let to = post.inReplyToScreenName, post.inReplyToStatusId != nil {
                    Text("Replying to @\(to)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !post.text.isEmpty {
                    LinkedText(post.text).font(.title3)
                }
                if !post.media.isEmpty {
                    MediaGrid(media: post.media) { router.show(post.media, at: $0, from: post) }
                }
                if let quoted = post.quotedTweet?.value {
                    QuotedPost(tweet: quoted)
                }
                dateAndViews(post)
                counts(post)
                PostActions(tweet: post)
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func header(_ post: XTweet) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button { router.open(post.author) } label: {
                Avatar(user: post.author, size: 48)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(post.author.name)'s profile")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(post.author.name)
                        .font(.headline)
                        .lineLimit(1)
                    if post.author.isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.subheadline)
                            .foregroundStyle(Theme.accent)
                            .accessibilityLabel("Verified")
                    }
                }
                Text("@" + post.author.screenName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func dateAndViews(_ post: XTweet) -> some View {
        HStack(spacing: 6) {
            if let date = post.createdAt {
                Text(date.formatted(date: .long, time: .shortened))
            }
            if let views = post.viewCount, views > 0 {
                Text("·")
                Text("\(views.formatted()) views")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func counts(_ post: XTweet) -> some View {
        let s = posts.state(for: post)
        let parts = [
            Self.count(post.replyCount, "reply", "replies"),
            Self.count(s.retweetCount, "repost", "reposts"),
            Self.count(s.likeCount, "like", "likes"),
            Self.count(post.bookmarkCount, "bookmark", "bookmarks"),
        ]
        return Text(parts.joined(separator: " · "))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n.formatted()) \(n == 1 ? one : many)"
    }
}

/// The reply field under the focal post: opens the composer for this post.
struct ReplyFieldButton: View {
    let action: () -> Void
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let user = app.viewer ?? app.activeAccount?.user {
                    Avatar(user: user, size: 32)
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                Text("Post your reply")
                    .font(.body)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 8)
        .accessibilityLabel("Post your reply")
    }
}
