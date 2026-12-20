import SwiftUI
import XKit

/// Perch for iPhone does one job: it connects X accounts to the Watch. No account: the
/// welcome screen. Otherwise: the accounts.
struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var toasts: ToastCenter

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
                WelcomeScreen()
            } else {
                AccountsScreen()
            }
        }
        .animation(.easeInOut(duration: 0.25), value: app.stateLoaded)
        .animation(.easeInOut(duration: 0.25), value: app.accounts.isEmpty)
        .tint(Theme.accent)
        .overlay(alignment: .top) { ToastView(text: toasts.current) }
    }
}
