import SwiftUI
import XKit

/// The menu page, left of the feeds in the root `TabView`; the hamburger button
/// switches to it and swiping right on a feed reveals it. It uses the root
/// `NavigationStack`, so Settings, Likes, Bookmarks and Notifications push over
/// the menu. The feeds are a swipe away, so they have no rows here (owner, 2026-12-20).
/// Switching account swipes back to For You.
struct MenuView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var posts = AppModel.shared.posts

    /// This page is the one the root pager shows (crown focus follows it).
    /// Switches the root pager to the feed page for that timeline.
    var onPick: (HomeKind) -> Void = { _ in }

    @State private var showAccounts = false
    @State private var posting = false
    @State private var postStatus: String?
    /// A post that failed to send, kept so it can be retried without dictating again.
    @State private var failedPost: String?
    @State private var failedReason: String?
    /// A draft over the limit: retrying cannot succeed, so it is shown as "not sent"
    /// with a Discard action instead of a button that can never work.
    @State private var tooLongMessage: String?

    var body: some View {
        List {
            Section {
                accountRow
            }

            Section {
                NavigationLink(value: Route.notifications) {
                    HStack {
                        Label("Notifications", systemImage: "bell")
                        Spacer(minLength: 2)
                        if app.badge.notifications > 0 {
                            Text(app.badge.notifications > 99 ? "99+" : "\(app.badge.notifications)")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(AccentChoice.current.textColor)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(AccentChoice.current.color, in: Capsule())
                        }
                    }
                }
                .buttonStyle(.swipeSafeRow)
                // crown-lab: a stable handle for the pushed-list tests.
                .accessibilityIdentifier("menu.notifications")
            }

            Section {
                composeRow
                NavigationLink(value: Route.search) {
                    Label("Search", systemImage: "magnifyingglass")
                }
                .buttonStyle(.swipeSafeRow)
            }

            Section {
                NavigationLink(value: Route.likes) {
                    Label("Likes", systemImage: "heart")
                }
                .buttonStyle(.swipeSafeRow)
                .accessibilityIdentifier("menu.likes")

                NavigationLink(value: Route.bookmarks) {
                    Label("Bookmarks", systemImage: "bookmark")
                }
                .buttonStyle(.swipeSafeRow)
                .accessibilityIdentifier("menu.bookmarks")

                NavigationLink(value: Route.saved) {
                    Label("Saved", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.swipeSafeRow)
                .accessibilityIdentifier("menu.saved")

                NavigationLink(value: Route.playlist) {
                    Label("Playlist", systemImage: "play.square.stack")
                }
                .buttonStyle(.swipeSafeRow)
                .accessibilityIdentifier("menu.playlist")
            }

            if posts.pendingCount > 0 {
                Section {
                    Text(posts.pendingCount == 1 ? "1 tap is waiting for a connection" : "\(posts.pendingCount) taps are waiting for a connection")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                NavigationLink(value: Route.settings) {
                    Label("Settings", systemImage: "gearshape")
                }
                .buttonStyle(.swipeSafeRow)
                .accessibilityIdentifier("menu.settings")
            }
        }
        // Account, Notifications and New post fit on the first screen.
        .listSectionSpacing(6)
        // No navigationTitle: the root navigation bar only carries the pager's
        // back/hamburger button, and the menu is recognisable by its content.
        // crown-lab measurement hook (DEBUG only): `probe.menu`.
        .crownProbe("menu")
        .onReceive(LaunchTarget.shared.$requests.dropFirst()) { _ in showAccounts = false }
        .sheet(isPresented: $showAccounts) {
            // Switching opens the new account on For You; leaving the picker without
            // switching (Close, the current account, swipe back) stays on the menu.
            AccountPicker(onSwitched: {
                showAccounts = false
                onPick(.forYou)
            }, onClosed: {
                showAccounts = false
            })
        }
        .task(id: app.activeAccountId) {
            if !posting { loadDraft() }
            await app.refreshBadge()
        }
    }

    /// The active account's own unsent text.
    private func loadDraft() {
        let saved = DraftStore.failed(replyTo: nil)
        failedReason = saved == nil ? nil : DraftStore.reason(replyTo: nil)
        tooLongMessage = saved.flatMap(TweetText.tooLong)
        failedPost = tooLongMessage == nil ? saved : nil
    }

    /// "New post": the system text input opens directly; the post is sent as
    /// soon as it is submitted. A failure keeps the text for a retry.
    @ViewBuilder
    private var composeRow: some View {
        TextFieldLink(prompt: Text("What's happening?")) {
            Label(posting ? "Posting…" : (postStatus ?? "New post"), systemImage: "square.and.pencil")
        } onSubmit: { text in
            publish(text)
        }
        .buttonStyle(.swipeSafeRow)
        .disabled(posting)
        if let failedPost, !posting {
            Text(failedReason ?? "Post not sent.")
                .font(.caption2)
                .foregroundStyle(.orange)
            Button {
                publish(failedPost)
            } label: {
                Label("Send again", systemImage: "arrow.clockwise").font(.caption2)
            }
            .buttonStyle(.swipeSafeRow)
            discardButton
        }
        if let tooLongMessage, !posting {
            // The system text input cannot be pre-filled and nothing on the iPhone reads
            // this draft, so the honest actions are "know it failed" or "throw it away".
            Text(tooLongMessage)
                .font(.caption2)
                .foregroundStyle(.orange)
            discardButton
        }
    }

    private var discardButton: some View {
        Button {
            DraftStore.clear(replyTo: nil)
            tooLongMessage = nil
            failedPost = nil
            failedReason = nil
            postStatus = nil
        } label: {
            Label("Discard draft", systemImage: "trash")
                .font(.caption2)
        }
        .buttonStyle(.swipeSafeRow)
    }

    private func publish(_ text: String) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !posting else { return }
        if let why = TweetText.tooLong(body) {
            postStatus = nil
            failedPost = nil
            tooLongMessage = why
            DraftStore.saveFailed(body, replyTo: nil)
            return
        }
        tooLongMessage = nil
        let account = DraftStore.account
        let client = app.client
        DraftStore.saveFailed(body, replyTo: nil, account: account)   // until it lands
        failedPost = nil        // it is on its way; after a switch it would be another's
        posting = true
        Task {
            do {
                _ = try await client.createTweet(text: body, replyTo: nil)
                Haptics.success()
                DraftStore.clear(replyTo: nil, account: account)
                posting = false
                if account != DraftStore.account { loadDraft() }
                postStatus = "Posted"
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                postStatus = nil
            } catch {
                Haptics.failure()
                posting = false
                let e = XError.from(error)
                if e.isDuplicatePost {
                    DraftStore.clear(replyTo: nil, account: account)
                } else {
                    DraftStore.saveReason(e.sendFailureText, replyTo: nil, account: account)
                }
                loadDraft()
                guard account == DraftStore.account else { return }
                failedReason = e.sendFailureText
                guard e.isDuplicatePost else { return }
                postStatus = "X already has it"
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                postStatus = nil
            }
        }
    }

    @ViewBuilder
    private var accountRow: some View {
        if let account = app.activeAccount {
            Button {
                showAccounts = true
            } label: {
                HStack(spacing: 6) {
                    if let u = account.user {
                        Avatar(user: u, size: 30)
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(account.user?.name ?? "Account")
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                        Text(account.user.map { "@" + $0.screenName } ?? "Profile not loaded yet")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Image(systemName: "person.2.circle")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.swipeSafe)
            .accessibilityIdentifier("menu.account")
            .accessibilityHint("Switches account")
            .frame(maxWidth: .infinity)
        } else if let viewer = app.viewer {
            Button {
                showAccounts = true
            } label: {
                HStack(spacing: 6) {
                    Avatar(user: viewer, size: 30)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(viewer.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text("@" + viewer.screenName)
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Image(systemName: "person.2.circle").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.swipeSafe)
            .accessibilityIdentifier("menu.account")
            .frame(maxWidth: .infinity)
        } else {
            Text("No account").foregroundStyle(.secondary)
        }
    }

}

/// All accounts known on the Watch. Tapping one makes it active on this device,
/// closes the picker and returns to the feed.
struct AccountPicker: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    /// Called after a switch to another account (the menu returns to For You).
    var onSwitched: (() -> Void)? = nil
    /// Called when the picker closes without a switch (stay on the menu).
    var onClosed: (() -> Void)? = nil

    @State private var switching: String?
    /// `finish` already reported how the picker closed (swipe-back reports in onDisappear).
    @State private var didFinish = false
    /// `switchAccount` cannot throw; if the active account did not change, say so.
    @State private var switchError: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(app.accounts) { account in
                    Button {
                        select(account)
                    } label: {
                        HStack(spacing: 6) {
                            if let u = account.user {
                                Avatar(user: u, size: 30)
                            } else {
                                Image(systemName: "person.crop.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                Text(account.user?.name ?? "Account")
                                    .font(.system(size: 15, weight: .semibold))
                                    .lineLimit(1)
                                Text(account.user.map { "@" + $0.screenName } ?? "Profile not loaded yet")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 2)
                            if switching == account.id {
                                LoadingArc(size: 16)
                            } else if account.id == app.activeAccountId {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.swipeSafe)
                    .frame(maxWidth: .infinity)
                    .disabled(switching != nil)
                }

                if app.accounts.isEmpty {
                    Text("No accounts yet")
                        .foregroundStyle(.secondary)
                }

                if let switchError {
                    Text(switchError)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }

                Text("Add or remove accounts on your iPhone.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .screenTitle("Accounts")
            // Swiping right closes the picker, like the other screens (same as Close).
            .swipeBack()
            .onDisappear { if switching == nil, !didFinish { onClosed?() } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Unstyled icon: watchOS draws the same circle as its back button.
                    Button { finish() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("accounts.close")
                }
            }
        }
    }

    private func select(_ account: XAccount) {
        guard switching == nil else { return }
        if account.id == app.activeAccountId {
            finish()
            return
        }
        switching = account.id
        switchError = nil
        Task {
            await app.switchAccount(to: account.id)
            switching = nil
            if app.activeAccountId == account.id {
                finish(switched: true)
            } else {
                switchError = "Couldn't switch account. Try again."
            }
        }
    }

    private func finish(switched: Bool = false) {
        didFinish = true
        dismiss()
        if switched { onSwitched?() } else { onClosed?() }
    }
}
