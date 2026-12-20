import SwiftUI
import XKit

/// Perch for iPhone does one job: it connects X accounts to the Watch. No account: the
/// welcome screen. Otherwise: the accounts.
struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var toasts: ToastCenter
    /// Held here, above both screens: the first login stores the account before X has
    /// checked it, which swaps the welcome screen for the accounts. A sheet owned by the
    /// welcome screen closed at that moment, and "X didn't accept that login" with it.
    @State private var sheet: PhoneSheet?

    var body: some View {
        #if DEBUG
        content
            .preferredColorScheme(PhoneDebug.colorSchemeOverride)
            .onAppear { if PhoneDebug.wantsExpiredSession { app.debugSetSessionExpired(true) } }
        #else
        content
        #endif
    }

    private var content: some View {
        Group {
            if !app.stateLoaded {
                Theme.sky.ignoresSafeArea()
            } else if app.accounts.isEmpty {
                WelcomeScreen(sheet: $sheet)
            } else {
                AccountsScreen(sheet: $sheet)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: app.stateLoaded)
        .animation(.easeInOut(duration: 0.25), value: app.accounts.isEmpty)
        .tint(Theme.accent)
        .overlay(alignment: .top) { ToastView(text: toasts.current) }
        // A cold start gets to "active" before the accounts are read.
        .task(id: app.stateLoaded) { if app.stateLoaded { app.recheckViewer() } }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .login: LoginSheet { creds in await app.login(creds).message }
            case .paste: NavigationStack { ManualLoginView { creds in await app.login(creds).message } }
            case .privacy: NavigationStack { PrivacyPage(isSheet: true) }
            }
        }
    }
}

enum PhoneSheet: String, Identifiable {
    case login, paste, privacy
    var id: String { rawValue }
}
