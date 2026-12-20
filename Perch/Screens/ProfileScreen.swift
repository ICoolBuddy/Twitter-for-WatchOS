import SwiftUI
import XKit

/// One person's profile: banner, avatar, bio with links, counts, joined date, Follow
/// (asking before unfollow) and their Posts or Replies.
struct ProfileScreen: View {
    let screenName: String
    let preview: XUser?

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var toasts: ToastCenter
    @StateObject private var list = PagedList<TimelineItem>(maxItems: 200, fetch: { _ in ([], nil, nil) })

    private enum ProfileTab: String, CaseIterable, Hashable {
        case posts = "Posts"
        case replies = "Replies"
    }

    @State private var user: XUser?
    @State private var profileError: XError?
    @State private var loadingProfile = false
    @State private var fetchedProfile = false
    @State private var loadedKey: String?
    @State private var configuredFor: String?
    @State private var tab: ProfileTab = .posts
    @State private var following = false
    @State private var followers = 0
    @State private var followBusy = false
    /// Bumped by every follow tap: an answer asked for before the tap may land after it.
    @State private var followEpoch = 0
    @State private var confirmUnfollow = false
    @State private var tabTask: Task<Void, Never>?

    private var shownUser: XUser? { user ?? preview }

    private var taskKey: String {
        "\(screenName.lowercased())-\(app.isLoggedIn)-\(app.activeAccountId ?? "none")"
    }

    private var isSelf: Bool {
        guard let u = shownUser else { return false }
        if let id = app.viewer?.id, id == u.id { return true }
        if let id = app.activeAccount?.user?.id, id == u.id { return true }
        return false
    }

    var body: some View {
        Group {
            if let u = shownUser {
                PostFeed(list: list, header: {
                    profileHeader(u)
                    tabPicker
                }, empty: {
                    emptyState
                })
            } else if let error = profileError {
                ScrollView {
                    ErrorState(error: error) { await loadProfile() }
                        .padding(.top, 32)
                }
            } else {
                ScrollView {
                    ProfileHeaderSkeleton()
                }
            }
        }
        .navigationTitle(shownUser.map { "@" + $0.screenName } ?? "@" + screenName)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Unfollow @\(shownUser?.screenName ?? screenName)?", isPresented: $confirmUnfollow, titleVisibility: .visible) {
            Button("Unfollow", role: .destructive) {
                if let u = shownUser { toggleFollow(u) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their posts will stop showing in your Following timeline.")
        }
        .task(id: taskKey) { await start() }
        .onDisappear {
            tabTask?.cancel()
            tabTask = nil
        }
    }

    // MARK: Header

    @ViewBuilder
    private func profileHeader(_ u: XUser) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            banner(u)
            // Room for the lower half of the avatar, which overlaps the banner, with Follow
            // on the other side: posts start a whole button higher than below the bio.
            HStack(spacing: 0) {
                Spacer(minLength: 100)
                if !isSelf { followButton(u) }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, Theme.margin)
            .padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(u.name)
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                    if u.isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.subheadline)
                            .foregroundStyle(Theme.accent)
                            .accessibilityLabel("Verified")
                    }
                }
                Text("@" + u.screenName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !u.bio.isEmpty {
                    LinkedText(u.bio)
                        .font(.subheadline)
                        .padding(.top, 2)
                }
                if !u.location.isEmpty {
                    Label(u.location, systemImage: "mappin.and.ellipse")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let joined = u.createdAt {
                    Label("Joined \(Self.joinedFormatter.string(from: joined))", systemImage: "calendar")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                countsRow(u)
                    .padding(.top, 4)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, 10)
        }
    }

    private func banner(_ u: XUser) -> some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                Color.black
                if let b = u.bannerURL {
                    RemoteImage(url: b, maxPixel: 1200, contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // Rounding left a one-pixel black line down the right edge.
                        .padding(.horizontal, -1)
                }
            }
            .aspectRatio(3, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipped()
            .accessibilityHidden(true)

            Avatar(user: u, size: 76)
                .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 3))
                .offset(x: Theme.margin, y: 38)
                .accessibilityHidden(true)
        }
    }

    private func countsRow(_ u: XUser) -> some View {
        HStack(spacing: 18) {
            countLabel(u.postsCount, u.postsCount == 1 ? "post" : "posts")
            countLabel(u.followingCount, "following")
            countLabel(followers, followers == 1 ? "follower" : "followers")
        }
    }

    private func countLabel(_ n: Int, _ label: String) -> some View {
        HStack(spacing: 3) {
            Text(n.compact)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(n) \(label)")
    }

    @ViewBuilder
    private func followButton(_ u: XUser) -> some View {
        if following {
            Button {
                confirmUnfollow = true
            } label: {
                followLabel("Following")
            }
            .buttonStyle(PillButtonStyle(filled: false))
            .disabled(followBusy)
        } else {
            Button {
                toggleFollow(u)
            } label: {
                followLabel("Follow")
            }
            .buttonStyle(PillButtonStyle())
            .disabled(followBusy)
        }
    }

    private func followLabel(_ title: String) -> some View {
        HStack(spacing: 6) {
            if followBusy { ProgressView() }
            Text(title)
        }
    }

    private var tabPicker: some View {
        Picker("Show", selection: $tab) {
            ForEach(ProfileTab.allCases, id: \.self) { t in
                Text(t.rawValue).tag(t)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 8)
        .onChange(of: tab) { _, _ in
            guard let u = shownUser else { return }
            configurePosts(for: u.id)
            tabTask?.cancel()
            tabTask = Task { await seedAndLoad(userId: u.id) }
        }
    }

    private var emptyState: some View {
        MessageState(mood: .happy,
                     title: tab == .posts ? "No posts yet" : "No replies yet",
                     message: tab == .posts
                        ? "When @\(shownUser?.screenName ?? screenName) posts, it will show up here."
                        : "Replies from @\(shownUser?.screenName ?? screenName) will show up here.")
    }

    private static let joinedFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        return f
    }()

    // MARK: Loading

    private func start() async {
        let key = taskKey
        if loadedKey != key, loadedKey != nil {
            // Another account: everything on screen belongs to the previous one.
            user = nil
            profileError = nil
            configuredFor = nil
            fetchedProfile = false
            followBusy = false
            confirmUnfollow = false
            tabTask?.cancel()
            list.reset()
        }
        loadedKey = key
        if user == nil, let preview { apply(preview, epoch: followEpoch) }
        if let u = shownUser { configurePosts(for: u.id) }
        if fetchedProfile {
            // Back on the screen after a fetch that was cut short (a pushed post).
            if let u = shownUser, !list.hasLoadedFirstPage, !list.isFetching {
                await seedAndLoad(userId: u.id)
            }
            return
        }
        await loadProfile()
    }

    private func loadProfile() async {
        guard !loadingProfile else { return }
        loadingProfile = true
        profileError = nil
        defer { loadingProfile = false }
        let client = app.client
        let name = screenName
        let epoch = followEpoch
        do {
            let fresh = try await client.user(screenName: name)
            guard !Task.isCancelled else { return }
            fetchedProfile = true
            apply(fresh, epoch: epoch)
            configurePosts(for: fresh.id)
            await seedAndLoad(userId: fresh.id)
        } catch {
            guard !Task.isCancelled else { return }
            fetchedProfile = true
            if let u = shownUser {
                // The profile on screen (from the feed or a cache) stays usable; the
                // posts list says why its own request failed.
                configurePosts(for: u.id)
                await seedAndLoad(userId: u.id)
            } else {
                profileError = XError.from(error)
            }
        }
    }

    private func apply(_ u: XUser, epoch: Int) {
        user = u
        profileError = nil
        // A fetch started before the follow tap must not flip the button back.
        guard epoch == followEpoch, !followBusy else { return }
        following = u.following
        followers = u.followersCount
    }

    private func configurePosts(for userId: String) {
        let account = app.activeAccountId ?? "none"
        let key = "\(account)|\(userId)|\(tab.rawValue)"
        guard configuredFor != key else { return }
        configuredFor = key
        list.reset()
        let client = app.client
        let includeReplies = tab == .replies
        let scope = TimelineCacheScope.profile(account: account, userId: userId)
        list.fetch = { cursor in
            let page = try await client.userTweets(userId: userId, includeReplies: includeReplies, cursor: cursor)
            return (page.items, page.bottomCursor, page.topCursor)
        }
        list.onPage = { items in
            ImageLoader.shared.prefetchFeed(Array(items.displayTweets.prefix(LinkBudget.prefetchPostCount)))
        }
        // Only the posts tab is cached: the disk scope has one file per profile, and
        // mixing replies into it would make the next open show the wrong list.
        if includeReplies {
            list.onFirstPage = nil
        } else {
            list.onFirstPage = { items, _ in TimelineDiskCache.save(items, scope: scope) }
        }
        list.skip = { $0.isFiller }
    }

    private func seedAndLoad(userId: String) async {
        if tab == .posts, list.isEmpty {
            let account = app.activeAccountId ?? "none"
            let cached = await TimelineDiskCache.loadAsync(.profile(account: account, userId: userId))
            guard !Task.isCancelled else { return }
            list.seed(cached)
        }
        guard !Task.isCancelled else { return }
        if list.isEmpty {
            await list.loadIfNeeded()
        } else {
            // Cached posts are already on screen: merge so they are not reordered.
            await list.refresh(merge: true)
        }
    }

    private func toggleFollow(_ u: XUser) {
        guard !followBusy, !isSelf else { return }
        followEpoch += 1
        let newValue = !following
        following = newValue
        followers = max(0, followers + (newValue ? 1 : -1))
        followBusy = true
        Task {
            do {
                try await app.client.setFollowing(newValue, userId: u.id)
            } catch {
                following = !newValue
                followers = max(0, followers + (newValue ? -1 : 1))
                toasts.show(FriendlyError(XError.from(error)).title, style: .problem)
            }
            followBusy = false
        }
    }
}

private struct ProfileHeaderSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Skeleton(corner: 0)
                .aspectRatio(3, contentMode: .fit)
                .frame(maxWidth: .infinity)
            HStack {
                Skeleton(corner: 38).frame(width: 76, height: 76)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.margin)
            Skeleton(corner: 4).frame(width: 150, height: 16)
                .padding(.horizontal, Theme.margin)
            Skeleton(corner: 4).frame(height: 14)
                .padding(.horizontal, Theme.margin)
            Skeleton(corner: 4).frame(height: 14)
                .padding(.trailing, 90)
                .padding(.horizontal, Theme.margin)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading profile")
    }
}
