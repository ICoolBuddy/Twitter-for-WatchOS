import QuickLook
import SwiftUI
import XKit

/// The posts saved on the Watch, to read on a bigger screen. Everything is a file on this
/// iPhone; `SavedDownloads` got it from X, or the Watch sent what X no longer has.
struct SavedPage: View {
    @ObservedObject private var store = SavedCopyStore.shared
    @ObservedObject private var downloads = SavedDownloads.shared
    @Environment(\.openURL) private var openURL
    /// The picture or video open in the system's viewer, and the others of its post.
    @State private var opened: URL?
    @State private var beside: [URL] = []
    @State private var removing: SavedPost?

    var body: some View {
        Group {
            if store.posts.isEmpty { empty } else { list }
        }
        .navigationTitle("Saved posts")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.askForMissing() }
        .quickLookPreview($opened, in: beside)
        .confirmationDialog("Remove this post from your iPhone?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { post in
            Button("Remove", role: .destructive) { withAnimation { store.remove(post.id) } }
        } message: { _ in
            Text("If it is still saved on your Watch, it stays there.")
        }
    }

    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Nothing here yet").font(.title2.weight(.bold))
                Text("Save a post on your Watch and it appears here, with its pictures and video.")
                Text("It comes over by itself while the two are near each other.").foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(Theme.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Under the title while something is on its way.
    private var progress: String? {
        let missing = store.arriving
        if missing.isEmpty {
            let sharper = downloads.loading.filter { $0.hasSuffix(".mp4") }.count
            guard sharper > 0 else { return nil }
            return (sharper == 1 ? "1 video is" : "\(sharper) videos are") + " loading in full quality over Wi-Fi."
        }
        return (missing.count == 1 ? "1 file is" : "\(missing.count) files are") + " still loading."
            + (missing.contains { $0.kind == .video } ? " Videos need Wi-Fi." : "")
    }

    private var list: some View {
        List {
            if let progress { Text(progress).font(.subheadline).foregroundStyle(.secondary) }
            ForEach(store.posts) { post in row(post) }
        }
        .listStyle(.plain)
    }

    private func row(_ post: SavedPost) -> some View {
        let tweet = post.tweet.displayed
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                // One item for VoiceOver: name, badge, handle and time are too small one by one.
                TweetHeader(tweet: tweet, localAvatar: store.url(post.avatarAttachment))
                    .frame(minHeight: 44)
                    .accessibilityElement(children: .combine)
                Menu {
                    if let link = Self.link(tweet) {
                        Button("Open on X", systemImage: "safari") { openURL(link) }
                        ShareLink("Share", item: link)
                    }
                    Button("Remove", systemImage: "trash", role: .destructive) { removing = post }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("saved-more-\(post.id)")
            }
            if !tweet.text.isEmpty {
                Text(tweet.text).fixedSize(horizontal: false, vertical: true)
            }
            media(post)
            if let quote = tweet.quotedTweet?.value {
                QuotedTweetView(tweet: quote, hidesMedia: true)      // its picture is not saved
            }
        }
        .padding(.vertical, 6)
        // The buttons in the row act by themselves, not the row as a whole.
        .buttonStyle(.borderless)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Remove", role: .destructive) { removing = post }
        }
    }

    private static func link(_ tweet: XTweet) -> URL? { URL(string: "https://x.com/i/status/\(tweet.id)") }

    // MARK: Pictures and videos

    @ViewBuilder
    private func media(_ post: SavedPost) -> some View {
        let all = Array(post.tweet.displayed.media.enumerated())
        if all.count == 1, let only = all.first {
            tile(post, only.element, 0, ratio: max(0.7, min(CGFloat(only.element.aspectRatio), 2.2)))
        } else if !all.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                ForEach(all, id: \.offset) { index, item in tile(post, item, index, ratio: 1) }
            }
        }
    }

    private func tile(_ post: SavedPost, _ media: XMedia, _ index: Int, ratio: CGFloat) -> some View {
        let attachment = post.attachment(at: index)
        let here = store.url(attachment)
        let picture = media.type == .photo ? here : store.url(post.posterAttachment(at: index))
        let waiting = attachment.map(store.canArrive) == true ? "Still loading" : "Not saved"
        return Button {
            guard let here else { return }
            beside = post.tweet.displayed.media.indices.compactMap { store.url(post.attachment(at: $0)) }
            opened = here
        } label: {
            Color(.secondarySystemFill)
                .aspectRatio(ratio, contentMode: .fit)
                .overlay { if let picture { RemoteImage(url: picture, maxPixel: 1200) } }
                .overlay {
                    if here == nil {
                        Text(waiting)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 10))
                            .padding(8)
                    } else if media.type != .photo {
                        Image(systemName: "play.circle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.white, .black.opacity(0.55))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .disabled(here == nil)
        .accessibilityLabel(Self.name(media))
        .accessibilityValue(here != nil ? "" : waiting)
        .accessibilityIdentifier("saved-tile-\(post.id)-\(index)")
    }

    private static func name(_ media: XMedia) -> String {
        switch media.type {
        case .photo: return media.altText ?? "Photo"
        case .gif: return "GIF"
        default: return "Video"
        }
    }
}
