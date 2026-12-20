import SwiftUI
import XKit

/// The active account and the way into everything saved or set up on this iPhone.
struct YouScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @State private var showAbout = false

    private var user: XUser? { app.viewer ?? app.activeAccount?.user }

    var body: some View {
        List {
            profileSection
            if app.sessionExpired {
                sessionSection
            } else if app.viewer == nil, let error = app.viewerError {
                problemSection(error)
            }
            savedSection
            appSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("You")
        .sheet(isPresented: $showAbout) { AboutPerchSheet() }
    }

    @ViewBuilder private var profileSection: some View {
        if let user {
            Section {
                NavigationLink(value: PhoneRoute.profile(screenName: user.screenName, preview: user)) {
                    ProfileHeader(user: user)
                }
            }
        } else if app.canBrowse {
            Section {
                HStack(spacing: 12) {
                    Skeleton(corner: 30).frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 6) {
                        Skeleton(corner: 4).frame(width: 140, height: 16)
                        Skeleton(corner: 4).frame(width: 90, height: 12)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading your profile")
            }
        }
    }

    /// A dead session is said where the repair lives: a 401 must never look healthy.
    private var sessionSection: some View {
        Section {
            VStack(spacing: 10) {
                BirdBadge(mood: .puzzled, size: 72)
                Text("X ended this session").font(.headline)
                Text("Log in again to keep reading and to send your account to the Watch.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Log in again") { router.sheet = .login }
                    .buttonStyle(.perchPrimary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }

    /// Saved but not confirmed (offline, rate limit, X changed something): the same
    /// remedy the rest of the app offers, right on the account.
    private func problemSection(_ error: XError) -> some View {
        Section {
            ErrorState(error: error, compact: true) { await app.reloadState() }
        } header: {
            Text("Account")
        }
    }

    private var savedSection: some View {
        Section {
            NavigationLink(value: PhoneRoute.bookmarks) {
                Label("Bookmarks", systemImage: "bookmark")
            }
            NavigationLink(value: PhoneRoute.likes) {
                Label("Likes", systemImage: "heart")
            }
        } header: {
            Text("Saved")
        }
    }

    private var appSection: some View {
        Section {
            NavigationLink(value: PhoneRoute.accounts) {
                Label("Accounts", systemImage: "person.2.circle")
            }
            NavigationLink(value: PhoneRoute.settings) {
                Label("Settings", systemImage: "gearshape")
            }
            Button {
                showAbout = true
            } label: {
                Label("About Perch", systemImage: "bird")
            }
            .foregroundStyle(.primary)
        } header: {
            Text("Perch")
        }
    }
}

/// Name, handle and bio of the active account; the row opens its profile.
private struct ProfileHeader: View {
    let user: XUser

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Avatar(user: user, size: 60)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(user.name).font(.title3.weight(.bold)).lineLimit(2)
                    if user.isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.subheadline)
                            .foregroundStyle(Theme.accent)
                            .accessibilityLabel("Verified")
                    }
                }
                Text("@" + user.screenName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !user.bio.isEmpty {
                    Text(user.bio)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

/// What Perch is, what it keeps private, and its version.
private struct AboutPerchSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    BirdBadge(mood: .happy, size: 132)
                    Text("Perch").font(.title2.weight(.bold))
                    Text("X on your wrist.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Card {
                        LabeledContent("Version", value: InstallInfo.version)
                        Divider()
                        Text("Perch keeps your X login in the Keychain on this iPhone and on your Watch. There is no Perch server.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Divider()
                        Text("Perch is an independent app, not made by X.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(Theme.margin)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
