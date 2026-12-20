import SwiftUI
import XKit

@main
struct PerchApp: App {
    @StateObject private var app = AppModel.shared
    @StateObject private var sync = PhoneSync.shared
    @StateObject private var router = AppRouter()
    @StateObject private var toasts = ToastCenter()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        PerchSettings.registerDefaults()
        #if DEBUG
        PhoneDebug.install()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(app.posts)
                .environmentObject(sync)
                .environmentObject(router)
                .environmentObject(toasts)
                .onAppear { sync.start() }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await app.refreshBadge()
                // Likes, reposts and bookmarks tapped while offline go out now.
                await app.posts.flush(client: app.client)
                // A login X could not confirm at the time (no connection).
                app.recheckViewer()
                await app.refreshEndpointsIfStale()
            }
        }
    }
}
