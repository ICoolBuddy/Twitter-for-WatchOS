#if DEBUG
import SwiftUI
import XKit

/// Entry points for the DEBUG-only iPhone fixture harness. Never compiled into Release
/// (project.yml excludes `PhoneDebug.swift`; the other Perch/Debug files are wrapped in
/// `#if DEBUG`).
///
/// Launch arguments (domain arguments, read through `UserDefaults.standard`):
///   -PerchFixtures YES        install the fixture session (required for logged-in screens)
///   -PerchLoggedOut YES       never install fixtures (Welcome flow)
///   -PerchState <state>       normal | empty | offline | rateLimited | slow | expired
///   -PerchOpen <screen>       welcome | login | home | post | profile | bookmarks | likes |
///                             accounts | settings | diagnostics | compose | composeReply |
///                             gallery | notifications | watch | you | search
///   -PerchSearch <query>      with `-PerchOpen search`: run this search on arrival
///   -PerchAppearance light|dark   force `.preferredColorScheme` (xcodebuild ignores
///                                 `XCUIDevice.shared.appearance`; see the report)
///   -PerchWatchLink <state>   unsupported | noWatch | appNotInstalled | waiting | upToDate
///                             (read by PhoneSync's DEBUG override on the hub branch)
enum PhoneDebug {
    static var loggedOut: Bool {
        UserDefaults.standard.bool(forKey: "PerchLoggedOut")
            || startScreen == .welcome || startScreen == .login
    }

    static var fixturesEnabled: Bool {
        !loggedOut && (UserDefaults.standard.bool(forKey: "PerchFixtures") || startScreen != nil)
    }

    static var state: PhoneFixtureState {
        PhoneFixtureState.parse(UserDefaults.standard.string(forKey: "PerchState"))
    }

    /// The expired-session state is applied by the integrator's RootView hook
    /// (`AppModel.debugSetSessionExpired(_:)`); no store data is touched.
    static var wantsExpiredSession: Bool { state == .expired }

    static var colorSchemeOverride: ColorScheme? {
        switch normalized(UserDefaults.standard.string(forKey: "PerchAppearance")) {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    static var startScreen: StartScreen? {
        guard let raw = UserDefaults.standard.string(forKey: "PerchOpen") else { return nil }
        switch normalized(raw) {
        case "welcome": return .welcome
        case "login": return .login
        case "home": return .home
        case "post": return .post
        case "profile", "user": return .profile
        case "bookmarks", "saved": return .bookmarks
        case "likes": return .likes
        case "accounts": return .accounts
        case "settings": return .settings
        case "diagnostics", "debug": return .diagnostics
        case "compose", "newpost": return .compose
        case "composereply", "reply": return .composeReply
        case "gallery", "media": return .gallery
        case "notifications": return .notifications
        case "watch": return .watch
        case "you", "me": return .you
        case "search": return .search
        default: return nil
        }
    }

    static var launchSearchQuery: String? {
        let s = UserDefaults.standard.string(forKey: "PerchSearch")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (s?.isEmpty == false) ? s : nil
    }

    /// `-PerchClearDrafts YES`: only the compose-draft cleanup launch uses it; the
    /// draft persistence test itself must keep drafts across relaunches.
    static var clearDraftsRequested: Bool {
        UserDefaults.standard.bool(forKey: "PerchClearDrafts")
    }

    enum StartScreen: String {
        case welcome, login, home, post, profile, bookmarks, likes, accounts
        case settings, diagnostics, compose, composeReply, gallery
        case notifications, watch, you, search
    }

    private static func normalized(_ raw: String?) -> String {
        (raw ?? "").lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    /// Called from `PerchApp.init()` (already wired).
    @MainActor
    static func install() {
        guard fixturesEnabled else { return }
        // Every fixture launch starts from the same clean slate: no timeline cache or
        // recent searches leaking from an earlier test in the shared simulator container.
        // Drafts are kept unless the cleanup launch asks for them to be removed.
        TimelineDiskCache.clearAll()
        let defaults = UserDefaults.standard
        let keys = Array(defaults.dictionaryRepresentation().keys)
        for key in keys where key.hasPrefix("perch.search.recent.") {
            defaults.removeObject(forKey: key)
        }
        if clearDraftsRequested {
            for key in keys where key.hasPrefix("perch.composeDraft.") {
                defaults.removeObject(forKey: key)
            }
        }
        let library = PhoneFixtureLibrary.standard
        let client = PhoneFixtureClient(library: library, state: state)
        AppModel.shared.installDebugSession(client: client, viewer: library.viewer)
    }

    @MainActor private static var didApplyLaunch = false

    /// Called once from the RootView DEBUG hook (`view.phoneDebugRoot()`).
    @MainActor
    static func applyLaunch(router: AppRouter) {
        guard !didApplyLaunch else { return }
        didApplyLaunch = true
        guard let screen = startScreen else { return }
        let library = PhoneFixtureLibrary.standard
        let query = launchSearchQuery
        Task { @MainActor in
            // One beat for the window and tab bar to exist before presenting anything.
            try? await Task.sleep(nanoseconds: 300_000_000)
            switch screen {
            case .welcome:
                break
            case .login:
                router.sheet = .login
            case .home:
                router.select(.home)
            case .post:
                router.select(.home)
                router.push(.post(id: library.focalTweet.id, preview: library.focalTweet))
            case .profile:
                router.select(.home)
                router.push(.profile(screenName: library.profileUser.screenName,
                                     preview: library.profileUser))
            case .bookmarks:
                router.select(.home)
                router.push(.bookmarks)
            case .likes:
                router.select(.home)
                router.push(.likes)
            case .accounts:
                router.select(.home)
                router.push(.accounts)
            case .settings:
                router.select(.home)
                router.push(.settings)
            case .diagnostics:
                router.select(.home)
                router.push(.diagnostics)
            case .compose:
                router.sheet = .compose(replyTo: nil)
            case .composeReply:
                router.sheet = .compose(replyTo: library.focalTweet)
            case .gallery:
                router.gallery = AppRouter.Gallery(media: library.galleryMedia, index: 0,
                                                   tweet: library.galleryTweet)
            case .notifications:
                router.select(.notifications)
            case .watch:
                router.select(.watch)
            case .you:
                router.select(.you)
            case .search:
                if let query { router.search(query) } else { router.select(.search) }
            }
        }
    }
}

/// Root hook for the fixture harness. RootView applies this inside `#if DEBUG`.
struct PhoneDebugRootModifier: ViewModifier {
    @EnvironmentObject private var router: AppRouter

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(PhoneDebug.colorSchemeOverride)
            .onAppear {
                Task { @MainActor in PhoneDebug.applyLaunch(router: router) }
            }
    }
}

extension View {
    func phoneDebugRoot() -> some View {
        modifier(PhoneDebugRootModifier())
    }
}
#endif
