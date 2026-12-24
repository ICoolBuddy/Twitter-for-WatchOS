import QuickLook
import SwiftUI
import XKit

/// The posts saved on the Watch, to read on a bigger screen. Everything is a file on this
/// iPhone; nothing is loaded from X.
struct SavedPage: View {
    @ObservedObject private var store = SavedCopyStore.shared
    @Environment(\.openURL) private var openURL
    /// The picture or video open in the system's viewer, and the others of its post.
    @State private var opened: URL?
    @State private var beside: [URL] = []
    @State private var removing: SavedPost?
    /// DIAGNOSTIC: parts of the page to leave out.
    private static let off = Set((UserDefaults.standard.string(forKey: "PerchSavedOff") ?? "").split(separator: ",").map(String.init))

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
                Text("Save a post on your Watch and a copy appears here, with its pictures and video.")
                Text("They come over by themselves while the two are near each other.").foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(Theme.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var shown: [SavedPost] {
        let only = (1...9).filter { Self.off.contains("only\($0)") }
        return only.isEmpty ? store.posts : only.compactMap { $0 <= store.posts.count ? store.posts[$0 - 1] : nil }
    }

    private var list: some View {
        List {
            if store.arriving > 0, !Self.off.contains("arriving") {
                Text(store.arriving == 1 ? "1 file is still coming from your Watch."
                     : "\(store.arriving) files are still coming from your Watch.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(shown) { post in row(post) }
        }
        .listStyle(.plain)
    }

    private func row(_ post: SavedPost) -> some View {
        let tweet = post.tweet.displayed
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                if Self.off.contains("combine") {
                    TweetHeader(tweet: tweet, localAvatar: store.url(post.avatarFile))
                        .frame(minHeight: 44)
                        .accessibilityElement(children: .combine)
                } else if !Self.off.contains("header") {
                    TweetHeader(tweet: tweet, localAvatar: store.url(post.avatarFile))
                }
                if !Self.off.contains("menu") { Menu {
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
            }
            if !tweet.text.isEmpty, !Self.off.contains("text") {
                if Self.off.contains("nofix") {
                    Text(tweet.text)
                } else {
                    let words = Self.off.contains("noemoji") ? String(tweet.text.unicodeScalars.filter(\.isASCII).map(Character.init)) : tweet.text
                    if Self.off.contains("textcombine") {
                        Text(words).fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
                    } else {
                        Text(words).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !Self.off.contains("media") { media(post) }
            if let quote = tweet.quotedTweet?.value, !Self.off.contains("quote") {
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
        let file = post.file(at: index)
        let here = store.url(file)
        let picture = media.type == .photo ? here : store.url(post.poster(at: index))
        return Button {
            guard let here else { return }
            beside = post.tweet.displayed.media.indices.compactMap { store.url(post.file(at: $0)) }
            opened = here
        } label: {
            Color(.secondarySystemFill)
                .aspectRatio(ratio, contentMode: .fit)
                .overlay { if let picture { RemoteImage(url: picture, maxPixel: 1200) } }
                .overlay {
                    if here == nil, Self.off.contains("nolabel") {
                        EmptyView()
                    } else if here == nil {
                        Text(file == nil ? "Not saved" : "Coming from your Watch")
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
        .accessibilityValue(here != nil ? "" : (file == nil ? "Not saved" : "Coming from your Watch"))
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
