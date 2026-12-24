import SwiftUI
import XKit

@main
struct PerchApp: App {
    @StateObject private var app = AppModel.shared
    @StateObject private var sync = PhoneSync.shared
    @StateObject private var toasts = ToastCenter()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        PerchSettings.registerDefaults()
        #if DEBUG
        PhoneDebug.install()
        #endif
        // Here, not when a view appears: the Watch also wakes the app in the background,
        // where there is none, and what it brings needs somebody to receive it.
        PhoneSync.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(sync)
                .environmentObject(toasts)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                sync.refreshLinkState()
                SavedCopyStore.shared.askForMissing()
                // Likes tapped offline in an older version, which still had feeds, go out.
                await app.posts.flush(client: app.client)
                RetiredFeeds.cleanUp()
                // A login X could not confirm at the time (no connection).
                app.recheckViewer()
                await app.refreshEndpointsIfStale()
            }
        }
        .backgroundTask(.urlSession(SavedDownloads.sessionID)) { await SavedDownloads.shared.wake() }
    }
}

/// Up to 1.0.0 the iPhone app had feeds. What they left in the caches is never shown again.
private enum RetiredFeeds {
    private static let key = "perch.retiredFeedsCleaned"

    static func cleanUp() {
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        TimelineDiskCache.clearAll()
        ImageLoader.shared.purge()
        guard let images = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("perch-img", isDirectory: true) else { return }
        // The folder stays: `ImageLoader` writes into it without creating it again.
        Task.detached(priority: .utility) {
            let files = (try? FileManager.default.contentsOfDirectory(at: images, includingPropertiesForKeys: nil)) ?? []
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
    }
}
