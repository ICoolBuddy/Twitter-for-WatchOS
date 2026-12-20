import SwiftUI
import XKit

/// No account yet: what this is, in two lines, and the way in.
struct WelcomeScreen: View {
    @EnvironmentObject private var app: AppModel
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case login, paste, privacy
        var id: String { rawValue }
    }

    var body: some View {
        GeometryReader { screen in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 40)
                    PerchedBird(size: 210)
                        .padding(.leading, 4)
                    panel
                }
                .frame(minHeight: screen.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background {
            // The panel's colour goes on below the screen's edge, the sky above it.
            VStack(spacing: 0) {
                Theme.sky
                Color(.systemBackground).frame(height: 120)
            }
            .ignoresSafeArea()
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .login:
                LoginSheet { creds in await app.login(creds).message }
            case .paste:
                NavigationStack { ManualLoginView { creds in await app.login(creds).message } }
            case .privacy:
                NavigationStack { PrivacyPage(isSheet: true) }
            }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("X, on your Apple Watch")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text("Log in here once. After that you only need the Watch.")
                .font(.title3)
                .foregroundStyle(.secondary)

            Button { sheet = .login } label: {
                Text("Log in with X").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
            }
            .mainAction()
            .padding(.top, 20)

            Button("Paste cookies instead") { sheet = .paste }
                .frame(minHeight: 44)
            Button("Where is my login kept?") { sheet = .privacy }
                .frame(minHeight: 44)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Theme.margin)
        .padding(.top, 28)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground))
    }
}

/// The plain answer to "what happens to my login".
struct PrivacyPage: View {
    var isSheet = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("On this iPhone and on your Watch, in Apple's Keychain.")
                    .font(.title2.weight(.bold))
                Text("There is no Perch server. Both apps talk to X directly, the way a browser does, and Apple carries the login from the iPhone to the Watch.")
                Text("When you remove an account here, it is deleted from both. Your account on x.com stays as it is.")
                Text("Perch is not made by X.").foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(Theme.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Your login")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
