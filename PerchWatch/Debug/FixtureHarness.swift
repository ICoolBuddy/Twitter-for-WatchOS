#if DEBUG
import SwiftUI
import XKit

/// Installs the fixture session (`-PerchFixtures YES`) and keeps the parsed
/// fixture library around so the requested screen can read media/users from it.
@MainActor
enum FixtureHarness {
    private(set) static var library: FixtureLibrary?

    /// Loads the fixtures once and installs them into `AppModel`. Safe to call
    /// repeatedly: the parsed library is reused.
    @discardableResult
    static func install(screen: PerchDebugScreen?) -> FixtureLibrary? {
        guard let library = self.library ?? FixtureLibrary.load() else {
            print("[perch-debug] fixture JSON not found in the app bundle")
            return nil
        }
        self.library = library
        apply(library, screen: screen)
        if let screen {
            print("[perch-debug] fixtures installed, opening screen: \(screen.rawValue)")
        } else {
            print("[perch-debug] fixtures installed")
        }
        return library
    }

    private static func apply(_ library: FixtureLibrary, screen: PerchDebugScreen?) {
        if ImageBench.enabled { TimelineDiskCache.clearAll() }
        // Every launch has all the fixture posts again.
        UserDefaults.standard.removeObject(forKey: "perch.deletedPosts")
        let client = FixtureXClient(library: library, longPostFirst: screen == .longpost)
        AppModel.shared.installDebugSession(client: client, viewer: library.viewer)
        if UserDefaults.standard.bool(forKey: "PerchFixtureClips") { saveClips() }
        if UserDefaults.standard.bool(forKey: "PerchFixtureSearches") {
            RecentSearches.clear()
            for q in ["apple watch", "from:ada_example", "swiftui"] { RecentSearches.add(q, for: AppModel.shared.activeAccountId) }
        }
    }

    /// `-PerchFixtureClips YES`: three saved videos, wide, tall (silent) and square, 4 s each,
    /// with a circle in them: an oval means the player stretched the picture.
    /// `-PerchFixtureProgress YES`: the first is loading, the second waits, the third is paused.
    private static func saveClips() {
        let store = SavedStore.shared
        let sizes = [(640, 360), (360, 640), (480, 480)]
        let posts = sizes.enumerated().compactMap { i, size -> SavedPost? in
            let id = "990000000000000000\(i + 1)"
            for (kind, type) in [("video", "mp4"), ("poster", "jpg")] {
                guard let file = Bundle.main.url(forResource: "clip-\(i + 1)", withExtension: type) else { return nil }
                let target = store.directory.appendingPathComponent("\(kind)-\(id).\(type)")
                try? FileManager.default.removeItem(at: target)
                // `-PerchFixtureBroken YES`: the tall one is not a video at all.
                if i == 1, type == "mp4", UserDefaults.standard.bool(forKey: "PerchFixtureBroken") {
                    try? Data(repeating: 65, count: 20_000).write(to: target)
                } else {
                    try? FileManager.default.copyItem(at: file, to: target)
                }
            }
            let media = XMedia(id: "clip-\(i + 1)", type: .video,
                               url: URL(string: "https://pbs.twimg.com/media/clip-\(i + 1).jpg")!,
                               width: size.0, height: size.1, duration: 4)
            let author = XUser(id: "clip-author-\(i + 1)", name: ["Wide", "Tall", "Square"][i], screenName: "clip\(i + 1)")
            let tweet = XTweet(id: id, text: "Test video number \(i + 1)", author: author, createdAt: Date(), media: [media])
            return SavedPost(tweet: tweet, savedAt: Date(), mediaFiles: [""], videoFile: "video-\(id).mp4",
                             posterFile: "poster-\(id).jpg")
        }
        if posts.count < sizes.count { print("[perch-debug] test clips not found in the app bundle") }
        store.debugSave(posts)
    }
}

/// Renders the screen named by `-PerchScreen` over the normal app. Nothing is
/// shown when the launch argument is absent.
struct PerchDebugOverlay: View {
    @State private var library: FixtureLibrary?

    var body: some View {
        Group {
            // feed/longpost use the real root, which is already on screen: no second
            // app instance on top of it.
            if let screen = PerchDebug.screen, screen != .feed, screen != .longpost {
                ZStack {
                    Color.black.ignoresSafeArea()
                    if let library {
                        screenView(screen, library: library)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
            }
        }
        .task {
            guard PerchDebug.fixturesEnabled else { return }
            // Already installed synchronously in PerchWatchApp.init, before AppModel's
            // first reloadState() could run (which then returns early): no re-assert.
            library = FixtureHarness.install(screen: PerchDebug.screen)
        }
    }

    @ViewBuilder
    private func screenView(_ screen: PerchDebugScreen, library: FixtureLibrary) -> some View {
        switch screen {
        case .feed, .longpost:
            // Not drawn here: the real root underneath is the screen.
            EmptyView()
        case .menu:
            MenuView()
        case .post:
            if let tweet = library.postTweet {
                NavigationStack {
                    PostDetailView(tweet: tweet)
                        .navigationDestination(for: Route.self) { RouteView(route: $0) }
                }
            } else {
                missing("post")
            }
        case .profile:
            ProfileSheet(target: ProfileTarget(user: library.profileUser))
        case .media:
            if library.mediaItems.isEmpty {
                missing("media")
            } else {
                MediaDebugScreen(media: library.mediaItems)
            }
        case .notifications:
            NavigationStack {
                NotificationsView()
            }
        case .faces:
            FacesDebugScreen()
        }
    }

    private func missing(_ screen: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
            Text("No fixture for \(screen)").font(.caption2)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Presents the media viewer the way the app does (`fullScreenCover`), so the
/// screenshot includes the system close button instead of the one R6 removed.
private struct MediaDebugScreen: View {
    let media: [XMedia]
    @State private var show = false

    var body: some View {
        Color.black
            .ignoresSafeArea()
            .onAppear { show = true }
            .fullScreenCover(isPresented: $show) {
                // Same as the root presentation in WatchRootView.
                MediaViewer(media: media, startIndex: 0, inCover: true)
            }
    }
}

/// The complications at about their real sizes, for a screenshot of their looks.
private struct FacesDebugScreen: View {
    private let post = ComplicationItem(id: "1", title: "Ada Example",
                                        text: "The engine weaves algebraic patterns just as the loom weaves flowers and leaves.",
                                        date: Date())
    private var notes: ComplicationSnapshot {
        var s = ComplicationSnapshot(unread: 4)
        s.notes = [ComplicationItem(id: "1", title: "", text: "Grace liked your post", date: nil),
                   ComplicationItem(id: "2", title: "", text: "Alan followed you", date: nil)]
        return s
    }
    private var off: ComplicationSnapshot { var s = ComplicationSnapshot(); s.checksOff = true; return s }

    var body: some View {
        VStack(spacing: 8) {
            FeedComplicationView(title: "For You", symbol: "sparkles", item: post, signedOut: false,
                                 family: .accessoryRectangular).frame(height: 56)
            FeedComplicationView(title: "Following", symbol: "person.2.fill", item: post, signedOut: false,
                                 family: .accessoryRectangular).frame(height: 56)
            NotificationsComplicationView(snapshot: notes, family: .accessoryRectangular).frame(height: 56)
            HStack(spacing: 10) {
                FeedComplicationView(title: "", symbol: "sparkles", item: post, signedOut: false, family: .accessoryCircular)
                NotificationsComplicationView(snapshot: notes, family: .accessoryCircular)
                NotificationsComplicationView(snapshot: off, family: .accessoryCircular)
            }
            .frame(height: 44)
        }
        .padding(.horizontal, 8)
    }
}
#endif
