import SwiftUI
import XKit

/// Switch, add, remove one, log out everywhere. Every destructive action names what
/// is lost on both devices before it runs.
struct AccountsScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @State private var confirmLogout = false
    @State private var removeCandidate: XAccount?
    @State private var showPaste = false

    private var removeDialogShown: Binding<Bool> {
        Binding(get: { removeCandidate != nil },
                set: { if !$0 { removeCandidate = nil } })
    }

    var body: some View {
        List {
            if app.sessionExpired { expiredSection }
            accountsSection
            addSection
            if let error = app.viewerError, !app.sessionExpired, !app.accounts.isEmpty {
                Section {
                    ErrorState(error: error, compact: true) {
                        await app.reloadState()
                    }
                }
            }
            logoutSection
        }
        .navigationTitle("Accounts")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Remove this account?",
            isPresented: removeDialogShown,
            titleVisibility: .visible,
            presenting: removeCandidate
        ) { account in
            Button("Remove", role: .destructive) {
                Task { await app.removeAccount(account.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { account in
            Text("\(accountLabel(account)) will be removed from this iPhone and your Watch. You'll need to log in again to add it back.")
        }
        .sheet(isPresented: $showPaste) {
            NavigationStack {
                ManualLoginView { creds in await app.login(creds).message }
            }
        }
    }

    private var expiredSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("X ended this session", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text("Log in again to keep reading on this iPhone and your Watch.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Log in again") { router.sheet = .login }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.action)
            }
            .padding(.vertical, 4)
        }
    }

    private var accountsSection: some View {
        Section {
            ForEach(app.accounts) { account in
                accountRow(account)
            }
        } header: {
            Text("Accounts")
        } footer: {
            Text("Tap an account to use it on this iPhone. Swipe left to remove it from this iPhone and your Watch.")
        }
    }

    private func accountRow(_ account: XAccount) -> some View {
        let isActive = account.id == app.activeAccountId
        let user = account.user ?? (isActive ? app.viewer : nil)
        return Button {
            guard !isActive else { return }
            Task { await app.switchAccount(to: account.id) }
        } label: {
            HStack(spacing: 12) {
                avatar(user)
                VStack(alignment: .leading, spacing: 2) {
                    Text(user?.name ?? "X account")
                        .font(.headline)
                        .lineLimit(1)
                    if let user {
                        Text("@" + user.screenName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("Profile not loaded yet")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if isActive && app.sessionExpired {
                        Text("Signed out — log in again")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 8)
                if isActive {
                    Image(systemName: app.sessionExpired
                          ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(app.sessionExpired ? Color.orange : Theme.accent)
                        .accessibilityLabel(app.sessionExpired ? "Session expired" : "Current account")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                removeCandidate = account
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }

    @ViewBuilder private func avatar(_ user: XUser?) -> some View {
        if let user {
            Avatar(user: user, size: Theme.avatar)
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .frame(width: Theme.avatar, height: Theme.avatar)
                .accessibilityHidden(true)
        }
    }

    private var addSection: some View {
        Section {
            Button {
                router.sheet = .login
            } label: {
                Label("Add account", systemImage: "plus.circle.fill")
            }
            Button {
                showPaste = true
            } label: {
                Label("Paste cookies instead", systemImage: "doc.on.clipboard")
            }
        }
    }

    private var logoutSection: some View {
        Section {
            Button("Log out all accounts", role: .destructive) {
                confirmLogout = true
            }
            .confirmationDialog(
                "Log out of Perch on iPhone and Watch?",
                isPresented: $confirmLogout,
                titleVisibility: .visible
            ) {
                Button("Log out everywhere", role: .destructive) {
                    Task { await app.logout() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("All accounts will be removed from this iPhone and your Watch, along with their cached posts. This does not end your sessions on x.com.")
            }
        } footer: {
            Text("Logging out removes every account and its cached posts from this iPhone and your Watch. Your accounts on x.com are not changed.")
        }
    }

    private func accountLabel(_ account: XAccount) -> String {
        if let user = account.user { return "@" + user.screenName }
        return "This account"
    }
}
