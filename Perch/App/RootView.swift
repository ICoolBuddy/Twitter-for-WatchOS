import SwiftUI
import XKit

/// Decides between the launch moment, the welcome flow and the app itself.
struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var toasts: ToastCenter

    var body: some View {
        #if DEBUG
        content
            .phoneDebugRoot()
            .onAppear {
                if PhoneDebug.wantsExpiredSession { app.debugSetSessionExpired(true) }
            }
        #else
        content
        #endif
    }

    private var content: some View {
        Group {
            if !app.stateLoaded {
                LaunchView()
            } else if app.accounts.isEmpty {
                OnboardingView()
            } else {
                MainTabs()
            }
        }
        .animation(.easeInOut(duration: 0.25), value: app.stateLoaded)
        .animation(.easeInOut(duration: 0.25), value: app.accounts.isEmpty)
        .tint(Theme.accent)
        .environment(\.openURL, OpenURLAction { url in
            router.handle(url) ? .handled : .systemAction
        })
        .sheet(item: $router.sheet) { sheet in
            Group {
                switch sheet {
                case .login:
                    LoginSheet { creds in await app.login(creds).message }
                case .compose(let replyTo):
                    ComposeSheet(replyTo: replyTo)
                }
            }
            .tint(Theme.accent)
        }
        .fullScreenCover(item: $router.gallery) { gallery in
            MediaGallery(gallery: gallery)
        }
        .overlay(alignment: .top) { ToastView(toast: toasts.current) }
        .onChange(of: app.activeAccountId) { old, new in
            if old != nil, old != new { router.resetForAccountChange() }
        }
    }
}

/// Shown for the moment it takes to read the stored session.
struct LaunchView: View {
    var body: some View {
        ZStack {
            Theme.skyGradient.ignoresSafeArea()
            BirdView(mood: .happy).frame(width: 160, height: 160)
        }
        .accessibilityLabel("Perch")
    }
}

struct MainTabs: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        TabView(selection: Binding(get: { router.tab }, set: { router.select($0) })) {
            Tab("Home", systemImage: "house", value: AppRouter.Tab.home) {
                stack(.home) { HomeScreen() }
            }
            Tab("Notifications", systemImage: "bell", value: AppRouter.Tab.notifications) {
                stack(.notifications) { NotificationsScreen() }
            }
            .badge(app.badge.notifications)
            Tab("Watch", systemImage: "applewatch", value: AppRouter.Tab.watch) {
                stack(.watch) { WatchScreen() }
            }
            Tab("You", systemImage: "person.crop.circle", value: AppRouter.Tab.you) {
                stack(.you) { YouScreen() }
            }
            Tab("Search", systemImage: "magnifyingglass", value: AppRouter.Tab.search, role: .search) {
                stack(.search) { SearchScreen() }
            }
        }
        .modifier(MinimizingTabBar())
    }

    private func stack<Root: View>(_ tab: AppRouter.Tab, @ViewBuilder root: () -> Root) -> some View {
        NavigationStack(path: router.path(tab)) {
            root()
                .navigationDestination(for: PhoneRoute.self) { route in
                    switch route {
                    case .post(let id, let preview): PostScreen(id: id, preview: preview)
                    case .profile(let name, let preview): ProfileScreen(screenName: name, preview: preview)
                    case .bookmarks: SavedPostsScreen(kind: .bookmarks)
                    case .likes: SavedPostsScreen(kind: .likes)
                    case .accounts: AccountsScreen()
                    case .settings: SettingsScreen()
                    case .diagnostics: DiagnosticsScreen()
                    }
                }
        }
    }
}

/// iOS 26: the tab bar gets out of the way while reading.
private struct MinimizingTabBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
        }
    }
}
