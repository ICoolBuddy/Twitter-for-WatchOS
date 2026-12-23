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
///   -PerchOpen <page>         saved | face | privacy | help | debug
///   -PerchSavedEmpty YES      no saved posts
///   -PerchAppearance light|dark   force `.preferredColorScheme` (xcodebuild ignores
///                                 `XCUIDevice.shared.appearance`; see the report)
///   -PerchWatchLink <state>   unsupported | noWatch | appNotInstalled | waiting | upToDate
///                             (read by PhoneSync's DEBUG override on the hub branch)
enum PhoneDebug {
    static var loggedOut: Bool { UserDefaults.standard.bool(forKey: "PerchLoggedOut") }

    static var fixturesEnabled: Bool {
        !loggedOut && UserDefaults.standard.bool(forKey: "PerchFixtures")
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

    /// The pages to open on, for a screenshot of each.
    static var startPage: [AccountsScreen.Page]? {
        guard let raw = UserDefaults.standard.string(forKey: "PerchOpen"),
              let page = AccountsScreen.Page(rawValue: raw) else { return nil }
        return page == .debug ? [.help, .debug] : [page]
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
        let library = PhoneFixtureLibrary.standard
        let client = PhoneFixtureClient(library: library, state: state)
        AppModel.shared.installDebugSession(client: client, viewer: library.viewer)
        SavedFixtures.install(library)
    }
}
#endif
