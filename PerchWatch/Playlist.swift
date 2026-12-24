import SwiftUI
import XKit

/// One saved video that can be in the playlist: always its file on the Watch.
struct PlaylistClip: Identifiable, Hashable, Sendable {
    /// The post's id and the attachment's place in it.
    let id: String
    let file: URL
    let poster: URL?
    let author: String
    let text: String
    let media: XMedia
}

/// The three playlists: which saved videos each has, in the order they were tapped.
@MainActor
final class PlaylistStore: ObservableObject {
    static let shared = PlaylistStore()
    /// Three at most (owner, 2026-12-24). Letters: the numbers in the list are the order.
    static let names = ["A", "B", "C"]
    private static let listsKey = "perch.playlists"
    private static let currentKey = "perch.playlists.current"

    /// Ids of `PlaylistClip`, one array per name. A post that was removed from Saved stays in
    /// here and is passed over: a Saved list that could not be read yet must not empty them.
    @Published private(set) var lists: [[String]] {
        didSet { UserDefaults.standard.set(lists, forKey: Self.listsKey) }
    }
    /// The one on screen, also the next time.
    @Published var current: Int {
        didSet { UserDefaults.standard.set(current, forKey: Self.currentKey) }
    }
    var chosen: [String] { lists[current] }

    private init() {
        let stored = UserDefaults.standard.array(forKey: Self.listsKey) as? [[String]] ?? []
        lists = Self.names.indices.map { stored.indices.contains($0) ? stored[$0] : [] }
        let last = UserDefaults.standard.integer(forKey: Self.currentKey)
        current = Self.names.indices.contains(last) ? last : 0
    }

    func toggle(_ id: String) {
        if let place = lists[current].firstIndex(of: id) { lists[current].remove(at: place) } else { lists[current].append(id) }
    }

    /// Every saved video whose file is here. GIFs are silent and stay out.
    static func available() -> [PlaylistClip] {
        SavedStore.shared.items.flatMap { post -> [PlaylistClip] in
            let tweet = post.tweet.displayed
            return tweet.media.enumerated().compactMap { index, media in
                guard media.type == .video,
                      let copy = SavedStore.shared.savedCopy(tweetID: post.id, index: index) else { return nil }
                return PlaylistClip(id: "\(post.id)/\(index)", file: copy.file, poster: copy.poster,
                                    author: tweet.author.name, text: tweet.text, media: media)
            }
        }
    }
}

/// Menu → Playlist: tap saved videos to pick them, then play them as one that starts over.
struct PlaylistView: View {
    @ObservedObject private var saved = SavedStore.shared
    @ObservedObject private var playlist = PlaylistStore.shared
    /// nil until the files have been looked for.
    @State private var clips: [PlaylistClip]?
    @State private var viewer: MediaTarget?

    @AppStorage(PerchSettings.textScale) private var storedScale = 1.0
    private var textScale: CGFloat { CGFloat(storedScale) }

    private var picked: [PlaylistClip] {
        let byID = Dictionary((clips ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return playlist.chosen.compactMap { byID[$0] }
    }

    var body: some View {
        let picked = picked
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let clips {
                    if clips.isEmpty {
                        empty
                    } else {
                        chooser
                        playButton(picked)
                        ForEach(clips) { clip in
                            row(clip, place: picked.firstIndex(of: clip))
                            PostSeparator()
                        }
                    }
                }
            }
            .padding(.horizontal, Metrics.horizontalPadding)
        }
        .background(Color.black)
        .screenTitle("Playlist")
        // Also when a download lands: its video can be picked from then on.
        .task(id: "\(saved.items.count)-\(saved.saving.count)") { clips = PlaylistStore.available() }
        .crownProbe("playlist")
        .swipeBack()
        .fullScreenCover(item: $viewer) { target in
            MediaViewer(target: target, inCover: true)
        }
        // A tap on the watch face: what covers the screen it asked for closes.
        .onReceive(LaunchTarget.shared.$requests.dropFirst()) { _ in viewer = nil }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "play.square.stack")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("No saved videos")
                .font(.system(size: 15, weight: .semibold))
            Text("Open a post with a video and tap the download button. It can be picked here then.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    private var chooser: some View {
        HStack(spacing: 6) {
            ForEach(PlaylistStore.names.indices, id: \.self) { index in
                Button { playlist.current = index } label: {
                    Text(PlaylistStore.names[index])
                        .frame(maxWidth: .infinity)
                        .glassChip(selected: playlist.current == index)
                }
                .buttonStyle(.swipeSafe)
                .accessibilityIdentifier("playlist.list.\(PlaylistStore.names[index])")
                .accessibilityLabel("Playlist \(PlaylistStore.names[index])")
                .accessibilityAddTraits(playlist.current == index ? .isSelected : [])
            }
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func playButton(_ picked: [PlaylistClip]) -> some View {
        if picked.isEmpty {
            Text("Playlist \(PlaylistStore.names[playlist.current]) is empty. Tap videos in the order they should play.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .padding(.bottom, 4)
        } else {
            Button { play(picked) } label: {
                Label(summary(picked), systemImage: "play.fill")
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .glassWideButton(tint: AccentChoice.current.color)
            }
            .buttonStyle(.swipeSafe)
            .padding(.bottom, 4)
            .accessibilityIdentifier("playlist.play")
            .accessibilityLabel("Play \(summary(picked)), repeating")
        }
    }

    /// "3 videos · 4:10"; without the length when a post was saved before it was kept.
    private func summary(_ picked: [PlaylistClip]) -> String {
        let count = picked.count == 1 ? "1 video" : "\(picked.count) videos"
        let lengths = picked.compactMap(\.media.duration)
        guard lengths.count == picked.count else { return count }
        return "\(count) · \(Self.length(lengths.reduce(0, +)))"
    }

    private static func length(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func row(_ clip: PlaylistClip, place: Int?) -> some View {
        Button { playlist.toggle(clip.id) } label: {
            HStack(spacing: 8) {
                RemoteImage(url: clip.poster ?? clip.media.url, maxPixel: 200)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(clip.author)
                        .font(.system(size: 15 * textScale, weight: .semibold))
                        .lineLimit(1)
                    if !clip.text.isEmpty {
                        Text(clip.text)
                            .font(.system(size: 13 * textScale))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let seconds = clip.media.duration, seconds > 0 {
                        Text(Self.length(seconds))
                            .font(.system(size: 12 * textScale).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 2)
                mark(place)
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.swipeSafe)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("playlist.clip.\(clip.id)")
        .accessibilityLabel("\(clip.author). \(clip.text)")
        .accessibilityValue(place.map { "Number \($0 + 1) in playlist \(PlaylistStore.names[playlist.current])" } ?? "Not in playlist \(PlaylistStore.names[playlist.current])")
        .accessibilityAddTraits(place == nil ? .isButton : [.isButton, .isSelected])
    }

    /// Its number in the playlist, or an empty ring.
    @ViewBuilder
    private func mark(_ place: Int?) -> some View {
        if let place {
            Text("\(place + 1)")
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(AccentChoice.current.textColor)
                .minimumScaleFactor(0.7)
                .frame(width: 24, height: 24)
                .background(AccentChoice.current.color, in: Circle())
        } else {
            Circle()
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 1.5)
                .frame(width: 24, height: 24)
        }
    }

    private func play(_ picked: [PlaylistClip]) {
        guard let first = picked.first else { return }
        // To the viewer it is one saved video; the player joins the clips.
        let whole = XMedia(id: "playlist", type: .video, url: first.media.url,
                           width: first.media.width, height: first.media.height, altText: "Playlist")
        viewer = MediaTarget(media: [whole], startIndex: 0, title: first.author, caption: first.text,
                             saved: [SavedCopy(file: first.file, poster: first.poster)], clips: picked)
    }
}
