import Foundation
import SwiftUI
import XKit

/// Offline posts, saved from the post page. Everything here renders from local
/// files, so it works with no connection at all.
struct SavedView: View {
    @ObservedObject private var store = SavedStore.shared
    @State private var used: Int64 = 0
    /// Bytes per post, filled only while the list is sorted by size.
    @State private var sizes: [String: Int64] = [:]
    @State private var largestFirst = false
    /// A saved video opened from its tile, in the viewer the timeline uses.
    @State private var viewer: MediaTarget?

    private var shown: [SavedStore.SavedPost] {
        guard largestFirst else { return store.items }
        return store.items.sorted { (sizes[$0.id] ?? 0) > (sizes[$1.id] ?? 0) }
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary)      // the limit is 1024 of its MB
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if store.items.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("No saved posts")
                            .font(.system(size: 15, weight: .semibold))
                        Text("Open a post and tap the download button to keep it offline.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
                }

                if !store.items.isEmpty {
                    // Tapping it sorts by size: the way to make room without opening
                    // every post to find the one 20 MB video.
                    Button {
                        largestFirst.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(size(used)) of \(size(store.budgetBytes))")
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.arrow.down")
                            Text(largestFirst ? "Largest" : "Newest")
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(store.isNearlyFull(used) ? Color.orange : Color.secondary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .glassPlatter(Capsule())
                        .tallTarget(6)
                    }
                    .buttonStyle(.swipeSafe)
                    .padding(.bottom, 4)
                    .accessibilityLabel(largestFirst ? "Sorted by largest" : "Sorted by newest")
                    .accessibilityValue("\(size(used)) of \(size(store.budgetBytes)) used")
                    .accessibilityHint(largestFirst ? "Sorts by newest" : "Sorts by largest")
                }

                ForEach(shown) { post in
                    SavedRow(post: post, downloading: store.saving.contains(post.id),
                             onOpenMedia: { openMedia(post) },
                             size: largestFirst ? sizes[post.id].map(size) : nil)
                    PostSeparator()
                }
            }
            .padding(.horizontal, Metrics.horizontalPadding)
        }
        .background(Color.black)
        .screenTitle("Saved")
        // Also when a download lands: the count does not change then, and the line said
        // "0 KB" for a video that had just been saved.
        .task(id: "\(store.items.count)-\(store.saving.count)-\(largestFirst)") {
            let usage = await store.usage()
            used = usage.total
            sizes = usage.perPost
        }
        // crown-lab measurement hook (DEBUG only): `probe.saved`.
        .crownProbe("saved")
        .swipeBack()
        .fullScreenCover(item: $viewer) { target in
            MediaViewer(target: target, inCover: true)
        }
        // A tap on the watch face: what covers the screen it asked for closes.
        .onReceive(LaunchTarget.shared.$requests.dropFirst()) { _ in viewer = nil }
    }

    /// The saved copy of a post's video or GIF, opened on its tile as in the feed (not the
    /// post page). Photos keep the post link in the row; the post is still under the header,
    /// text and quote.
    private func openMedia(_ post: SavedStore.SavedPost) {
        // The end of a swipe back that began on the tile is not a tap.
        guard !SwipeGuard.isActive else { return }
        let tweet = post.tweet.displayed
        let target = MediaTarget(media: tweet.media, startIndex: 0, title: tweet.author.name,
                                 caption: tweet.text, saved: store.savedCopies(tweetID: post.id))
        if target.hasVideo { viewer = target } else { MediaPresenter.shared.show(target) }
    }
}

private struct SavedRow: View {
    let post: SavedStore.SavedPost
    let downloading: Bool
    let onOpenMedia: () -> Void
    private var store: SavedStore { .shared }
    var size: String? = nil

    @AppStorage(PerchSettings.textScale) private var storedScale = 1.0
    @AppStorage(PerchSettings.boldText) private var boldText = false
    @AppStorage(PerchSettings.photos) private var photosRaw = PhotoStyle.large.rawValue

    private var tweet: XTweet { post.tweet.displayed }

    /// Same scale as the feed, so a saved post reads like the post it was saved from.
    private var textScale: CGFloat {
        CGFloat(storedScale)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The feed's header (avatar, name, handle, time), not a compact variant:
            // the Saved list is a reading list and should look like the feed.
            NavigationLink(value: Route.savedPost(post.id)) {
                TweetHeader(tweet: tweet, localAvatar: SavedStore.shared.localAvatar(tweetID: tweet.id))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.swipeSafe)

            if !tweet.text.isEmpty {
                NavigationLink(value: Route.savedPost(post.id)) {
                    Text(tweet.text)
                        .font(.system(size: 19 * textScale, weight: boldText ? .semibold : .regular))
                        .lineLimit(8)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.swipeSafe)
            }

            // The saved copy of the media: a photo's file, or the video's poster frame
            // (saved with it), so the tile is there offline too. A video keeps the
            // feed's play glyph and opens in the viewer, as a feed video does; only
            // the header, text and quote go to the saved post page.
            if let media = tweet.media.first {
                if photosRaw == PhotoStyle.hidden.rawValue {
                    NavigationLink(value: Route.savedPost(post.id)) {
                        HiddenMediaLabel(media: media).font(.system(size: 13 * textScale))
                    }
                    .buttonStyle(.swipeSafe)
                } else {
                    let thumb = MediaThumb(media: media,
                                           extraCount: tweet.media.count - 1,
                                           maxHeight: photosRaw == PhotoStyle.small.rawValue ? PhotoStyle.smallHeight : nil,
                                           localURL: SavedStore.shared.localPhoto(tweetID: tweet.id, index: 0))
                    if media.type == .photo {
                        NavigationLink(value: Route.savedPost(post.id)) { thumb }
                            .buttonStyle(.swipeSafe)
                    } else {
                        thumb
                            .contentShape(Rectangle())
                            .simultaneousGesture(TapGesture().onEnded { onOpenMedia() })
                            .accessibilityElement()
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel(media.type == .gif ? "Play saved GIF" : "Play saved video")
                            .accessibilityAction { onOpenMedia() }
                    }
                }
            }

            if let quote = tweet.quotedTweet?.value {
                NavigationLink(value: Route.savedPost(post.id)) {
                    QuotedTweetView(tweet: quote, hidesMedia: true)      // its picture is not saved
                }
                .buttonStyle(.swipeSafe)
            }

            if let size {
                Text(size)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if downloading {
                LoadingArc(size: 14)
            } else if store.waiting.contains(post.id) {
                Text(SavedStore.waitingText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if let problem = store.problemText(post) {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Download status for an opened saved post: a bar, what it is doing and how much is left.
struct SavedDownloadProgress: View {
    let id: String
    @ObservedObject private var progress = SavedProgress.shared
    @AppStorage(PerchSettings.accent) private var accentRaw = AccentChoice.blue.rawValue

    private static func spoken(_ p: DownloadProgress) -> String {
        guard let fraction = p.fraction, let left = p.left else { return p.done > 0 ? bytes(p.done) : "" }
        return "\(Int(fraction * 100)) percent, \(bytes(left)) left"
    }

    private static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .binary)
    }

    var body: some View {
        if let p = progress.posts[id] {
            let color = p.stage == .paused ? Color.orange
                : (AccentChoice(rawValue: accentRaw) ?? .blue).color
            VStack(alignment: .leading, spacing: 4) {
                // Without a known size the bar runs, but not while nothing is loading.
                DownloadBar(fraction: p.stage == .paused ? (p.fraction ?? 0) : p.fraction, color: color)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(p.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.stage == .paused ? .orange : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if let left = p.left {
                        Text("\(Self.bytes(left)) left")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if p.done > 0 {
                        Text("\(Self.bytes(p.done))")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                if let total = p.total, total > 0 {
                    Text("\(Self.bytes(p.done)) of \(Self.bytes(total))")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(p.title)
            .accessibilityValue(Self.spoken(p))
        }
    }
}

private struct DownloadBar: View {
    let fraction: Double?
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var wristDown

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                if let fraction {
                    Capsule()
                        .fill(color)
                        .frame(width: max(3, geo.size.width * CGFloat(min(1, max(0, fraction)))))
                        .animation(.linear(duration: 0.25), value: fraction)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || wristDown)) { context in
                        let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
                        let width = geo.size.width * 0.3
                        let travel = geo.size.width - width
                        Capsule()
                            .fill(color)
                            .frame(width: width)
                            .offset(x: travel * CGFloat((1 - cos(phase * 2 * Double.pi)) / 2))
                    }
                }
            }
        }
        .frame(height: 5)
    }
}

/// How the download of an opened saved post goes. On its own, so that only these lines are drawn
/// again with every megabyte.
private struct SavedDetailStatus: View {
    let id: String
    let saving: Bool
    let waiting: Bool
    let problem: String?
    @ObservedObject private var progress = SavedProgress.shared

    var body: some View {
        if waiting {
            Label(SavedStore.waitingText, systemImage: "clock")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        } else if progress.posts[id] != nil {
            SavedDownloadProgress(id: id)
        } else if saving {
            Label("Downloading", systemImage: "arrow.down.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        } else if let problem {
            Label(problem, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
        }
    }
}

struct SavedDetailView: View {
    let id: String

    @ObservedObject private var store = SavedStore.shared
    @Environment(\.popScreen) private var popScreen
    @AppStorage(PerchSettings.textScale) private var storedScale = 1.0
    @AppStorage(PerchSettings.boldText) private var boldText = false
    /// Opened on the saved files, in the viewer the timeline uses.
    @State private var viewer: MediaTarget?
    @State private var asksToRemove = false

    private var textScale: CGFloat { CGFloat(storedScale) }

    var body: some View {
        ScrollView {
            // Read live, not a snapshot: a retry that finishes while this is open shows
            // its photo or video right away.
            if let post = store.post(id) {
                content(post)
            } else {
                Text("Removed from saved")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
            }
        }
        .background(Color.black)
        .screenTitle("Saved post")
        .crownProbe("savedpost")
        .swipeBack()
        .fullScreenCover(item: $viewer) { target in
            MediaViewer(target: target, inCover: true)
        }
        // A tap on the watch face: what covers the screen it asked for closes.
        .onReceive(LaunchTarget.shared.$requests.dropFirst()) { _ in viewer = nil }
    }

    private func content(_ post: SavedStore.SavedPost) -> some View {
        let tweet = post.tweet.displayed
        return VStack(alignment: .leading, spacing: 8) {
            TweetHeader(tweet: tweet, localAvatar: store.localAvatar(tweetID: id))

            if !tweet.text.isEmpty {
                Text(tweet.text)
                    .font(.system(size: 19 * textScale, weight: boldText ? .semibold : .regular))
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(Array(tweet.media.enumerated()), id: \.offset) { index, media in
                if store.savedCopy(tweetID: id, index: index) != nil {
                    Button { open(tweet, at: index) } label: {
                        MediaThumb(media: media, localURL: store.localPhoto(tweetID: id, index: index))
                    }
                    .buttonStyle(.swipeSafe)
                    .accessibilityLabel(media.type == .photo ? (media.altText ?? "Open photo")
                        : (media.type == .gif ? "Play saved GIF" : "Play saved video"))
                }
            }

            if let quote = tweet.quotedTweet?.value {
                QuotedTweetView(tweet: quote, hidesMedia: true)
            }

            let saving = store.saving.contains(id)
            let waiting = store.waiting.contains(id)
            SavedDetailStatus(id: id, saving: saving, waiting: waiting, problem: saving ? nil : store.problemText(post))
            if !saving, !waiting, store.problemText(post) != nil {
                Button { store.retry(id) } label: {
                    Label("Retry download", systemImage: "arrow.clockwise").glassWideButton()
                }
                .buttonStyle(.swipeSafe)
            }

            Button(role: .destructive) {
                asksToRemove = true
            } label: {
                Text("Remove from saved").glassWideButton(tint: .red)
            }
            .buttonStyle(.swipeSafe)
            .padding(.top, 4)
            .confirmationDialog("Remove the offline copy?", isPresented: $asksToRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    store.remove(id)
                    popScreen?()
                }
            }
        }
        .padding(.horizontal, Metrics.horizontalPadding)
        .padding(.vertical, 6)
    }

    private func open(_ tweet: XTweet, at index: Int) {
        guard !SwipeGuard.isActive else { return }
        let target = MediaTarget(media: tweet.media, startIndex: index, title: tweet.author.name,
                                 caption: tweet.text, saved: store.savedCopies(tweetID: id))
        // As everywhere else: photos over the page, so swiping down shows it again.
        if target.hasVideo { viewer = target } else { MediaPresenter.shared.show(target) }
    }
}
