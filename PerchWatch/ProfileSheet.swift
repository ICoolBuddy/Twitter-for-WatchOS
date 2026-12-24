import SwiftUI
import WatchKit
import XKit

/// Identifies a profile to show, either from a cached `XUser` or by id/handle.
struct ProfileTarget: Identifiable, Hashable {
    var userId: String? = nil
    var screenName: String? = nil
    var user: XUser? = nil

    var id: String {
        if let userId { return "id:" + userId }
        if let screenName { return "sn:" + screenName }
        if let user { return "u:" + user.id }
        return "unknown"
    }
}

/// The profile popup: banner, avatar, bio, counts, Follow button and recent
/// posts with infinite scroll. It owns a navigation stack so posts open inside it,
/// and its own media host so a picture opens inside the sheet instead of after
/// the sheet closes.
struct ProfileSheet: View {
    let target: ProfileTarget
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var presenter = MediaPresenter.shared
    @StateObject private var nav = Navigator()
    /// The sheet covers the app's own rim, so it has one of its own, above its stack.
    @StateObject private var glow = LoadingGlow()
    /// Nothing can be drawn above a system sheet while it slides up, so the rim waits for
    /// the sheet to stand still instead of riding in with it.
    @State private var settled = false

    var body: some View {
        ZStack {
            NavigationStack(path: $nav.path) {
                ProfileContent(target: target)
                    .screenTitle("Profile")
                    // Swiping right on the profile itself closes the sheet. This sits
                    // on the stack's root view, not on the whole stack: there it also
                    // fired on a post pushed inside the sheet, so one swipe popped the
                    // post *and* dismissed the sheet.
                    .swipeBack()
                    // Opened from a pushed page, the sheet inherits that page's way back: the
                    // swipe then removed the page underneath instead of closing the sheet.
                    .environment(\.popScreen, nil)
                    .navigationDestination(for: Route.self) { route in
                        // Same rule as the root stack: the system chevron is visible and
                        // the pop therefore uses watchOS' own transition instead of
                        // replacing the leading item mid-animation.
                        RouteView(route: route, nav: nav)
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            // An unstyled icon button: watchOS draws its own circle, the
                            // same as the back button of a post pushed here.
                            Button { dismiss() } label: {
                                Image(systemName: "xmark")
                            }
                            .accessibilityLabel("Close")
                            // crown-lab: the routing tests close the sheet with this.
                            .accessibilityIdentifier("sheet.close")
                        }
                    }
            }
            .holdsStill(under: presenter.target)
            // A profile opened inside this sheet is pushed in its stack, never a
            // second sheet, so exactly one media host exists at a time.
            .environment(\.pushProfile, pushProfile)
            // Same touch-down back as the root's: a toolbar button ignores a tap while the
            // list under it is still scrolling. Closes the sheet on the profile itself.
            .overlay(alignment: .topLeading) {
                if presenter.target == nil {
                    BackCornerTap {
                        if nav.path.isEmpty { dismiss() } else { nav.back() }
                    }
                }
            }

            if settled { ScreenGlow(glow: glow).transition(.opacity) }

            MediaHost()
        }
        .environment(\.loadingGlow, glow)
        .onReceive(app.posts.notices) { glow.status.say($0) }
        // Like the root's stack: a post opened as one account is not left open as another.
        .onChange(of: app.activeAccountId) { _, _ in nav.path = [] }
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.easeOut(duration: 0.25)) { settled = true }
        }
        .mediaCover(inSheet: true)
        ._statusBarHidden(presenter.target != nil)
    }

    private func pushProfile(_ profile: ProfileTarget) {
        if let route = profile.route { nav.path.append(route) }
    }
}

extension ProfileTarget {
    /// What to ask X for. A sheet opened from a row carries only the row's `user` (a
    /// snapshot of when that post was fetched), so it never asked: an account followed a
    /// minute ago said "Follow" again, and a second tap would have unfollowed it.
    var lookupId: String? { userId ?? user?.id }
    var lookupScreenName: String? { screenName ?? user?.screenName }

    /// The route that shows this profile inside a sheet's own stack.
    var route: Route? {
        if let userId { return .userId(userId) }
        if let screenName { return .user(screenName) }
        if let user { return .user(user.screenName) }
        return nil
    }
}

/// Same profile, pushed as a route (`.user`, `.userId`, `.profileMe`).
struct ProfileScreen: View {
    let target: ProfileTarget

    var body: some View {
        ProfileContent(target: target)
            .screenTitle("Profile")
            .swipeBack()
    }
}

struct ProfileContent: View {
    let target: ProfileTarget

    @EnvironmentObject private var app: AppModel
    @StateObject private var list = PagedList<TimelineItem>(maxItems: 100, fetch: { _ in ([], nil, nil) })

    @State private var user: XUser?
    @State private var error: XError?
    @State private var loadingProfile = false
    @State private var loadNumber = 0
    /// The account whose answers are on screen: coming back from a post asks nothing again.
    @State private var loadedFor: String?
    @State private var wholeBio = false
    /// Height of the bar with the clock, which the banner lies behind.
    @State private var topInset: CGFloat = 56
    /// Then there is no banner, rather than a sign for a missing picture behind the clock.
    @State private var bannerFailed = false
    @AppStorage(PerchSettings.textScale) private var storedScale = 1.0
    @AppStorage(PerchSettings.boldText) private var boldText = false
    @State private var configuredFor: String?
    @State private var following = false
    @State private var followers = 0
    @State private var followBusy = false
    /// Bumped by every follow tap.
    @State private var followEpoch = 0
    @State private var otherProfile: ProfileTarget?
    @State private var mediaTarget: MediaTarget?

    private var textScale: CGFloat { CGFloat(storedScale) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let u = user {
                    header(u)
                    followButton
                    // Next to the button it is about, not under the bio.
                    if let error {
                        Text(error.localizedDescription)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .padding(.vertical, 4)
                    }
                    if !u.bio.isEmpty { bio(u.bio) }
                    countsRow(u)
                    PostSeparator().padding(.vertical, 6)
                } else if loadingProfile {
                    Shimmer {
                        VStack(alignment: .leading, spacing: 10) { ProfileBars(); PostBars() }
                    }
                    .padding(.top, 4)
                }

                if let error, user == nil {
                    ErrorStateView(error: error) { await loadProfile() }
                        .padding(.vertical, 8)
                }

                if user != nil { postsSection }
            }
            .padding(.horizontal, Metrics.horizontalPadding)
        }
        .background(Color.black)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
        .task(id: app.activeAccountId) { await start() }
        .postPresentation(profile: $otherProfile, media: $mediaTarget)
        .reportsLoading(loadingProfile)
        .reportsRefresh(list)
        .pullToRefresh(isRefreshing: list.isRefreshing) { await refresh() }
        // crown-lab measurement hook (DEBUG only): `probe.profile`.
        .crownProbe("profile")
    }

    // MARK: Header

    /// Who it is, in the shape of a post's first line. The banner lies behind the clock and the
    /// title, faded out below them, so no text ever stands on it and none is missed without it.
    private func header(_ u: XUser) -> some View {
        HStack(spacing: 8) {
            Avatar(user: u, size: 44)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Text(u.name)
                        .font(.system(size: 17 * textScale, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if u.isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 12 * textScale))
                            .foregroundStyle(.blue)
                            .accessibilityLabel("Verified")
                    }
                }
                Text("@" + u.screenName)
                    .font(.system(size: 14 * textScale, weight: boldText ? .semibold : .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
        .background(alignment: .top) {
            if let b = u.bannerURL {
                RemoteImage(url: b, maxPixel: 450, contentMode: .fill, onFailure: { bannerFailed = $0 })
                    .frame(width: WKInterfaceDevice.current().screenBounds.width, height: topInset + 4)
                    .clipped()
                    .opacity(bannerFailed ? 0 : 0.45)
                    .mask(LinearGradient(stops: [.init(color: .white, location: 0.6), .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .offset(y: -topInset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Three lines; a tap shows the rest.
    private func bio(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15 * textScale, weight: boldText ? .semibold : .regular))
            .lineLimit(wholeBio ? nil : 3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !SwipeGuard.isActive else { return }
                withAnimation(.easeOut(duration: 0.2)) { wholeBio.toggle() }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(wholeBio ? "Shows less" : "Shows all of it")
    }

    private func countsRow(_ u: XUser) -> some View {
        HStack(alignment: .top, spacing: 4) {
            metric(u.postsCount, "Posts")
            metric(u.followingCount, "Following")
            metric(followers, "Followers")
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    private func metric(_ n: Int, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(n.compact)
                .font(.system(size: 14 * textScale, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 11 * textScale, weight: boldText ? .semibold : .regular))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var followButton: some View {
        if let u = user, !isSelf {
            Button { toggleFollow(u) } label: {
                HStack(spacing: 4) {
                    if followBusy { LoadingArc(size: 14) }
                    Text(following ? "Following" : "Follow")
                        .font(.system(size: 15 * textScale, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .glassWideButton(tint: following ? nil : AccentChoice.current.color)
            }
            .buttonStyle(.swipeSafe)
            .disabled(followBusy)
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
        }
    }

    private var isSelf: Bool {
        guard let u = user else { return false }
        return u.id == app.viewer?.id || u.id == app.activeAccount?.user?.id
    }

    // MARK: Posts

    @ViewBuilder
    private var postsSection: some View {
        PagedListStatus(list: list, emptyText: "No posts yet")
        ForEach(list.items) { item in
            TimelineItemRows(item: item,
                             onOpenProfile: { otherProfile = ProfileTarget(user: $0) },
                             onMedia: { mediaTarget = $0 })
                .paginates(list, with: item)
            PostSeparator()
        }
        PagingFooter(list: list)
    }

    // MARK: Loading

    private func start() async {
        if loadedFor == account {
            // Covered by another screen while the posts were loading, which cancelled them.
            if !list.hasLoadedFirstPage, !list.isFetching { await list.refresh(merge: !list.isEmpty) }
            return
        }
        if user == nil, let cached = target.user { apply(cached, epoch: followEpoch) }
        await loadProfile()
    }

    private var account: String { app.activeAccountId ?? "none" }

    private func refresh() async {
        async let profile: Void = loadProfile()
        await list.refresh(merge: true)
        await profile
    }

    /// Nothing to do when the posts are there already.
    private func loadPosts(of userId: String?) async {
        guard let userId else { return }
        configurePosts(userId)
        await list.loadIfNeeded()
    }

    private func loadProfile() async {
        // The newest load wins: after an account switch the old one may still be waiting
        // for an answer, and must neither block the new one nor write over it.
        loadNumber += 1
        let mine = loadNumber
        let account = self.account
        func isStale() -> Bool { mine != loadNumber || Task.isCancelled }
        loadingProfile = true
        error = nil
        defer { if mine == loadNumber { loadingProfile = false } }
        let epoch = followEpoch
        var cachedUser = await OfflineCache.user(id: target.lookupId)
        if cachedUser == nil { cachedUser = await OfflineCache.user(screenName: target.lookupScreenName) }
        guard !isStale() else { return }
        if let cached = cachedUser, user == nil || user == target.user { apply(cached, epoch: epoch) }
        // Beside the profile, not after it: over Bluetooth that was two round trips.
        let knownId = target.lookupId ?? user?.id
        async let posts: Void = loadPosts(of: knownId)
        do {
            let client = app.client
            let fresh: XUser?
            if let id = target.lookupId {
                fresh = try await client.user(id: id)
            } else if let sn = target.lookupScreenName {
                fresh = try await client.user(screenName: sn)
            } else {
                fresh = nil
            }
            guard !isStale() else { return }
            if let fresh {
                apply(fresh, epoch: epoch)
                OfflineCache.save(fresh)
                loadedFor = account
            } else if user == nil {
                self.error = .network("No profile to load")
            }
        } catch {
            guard !isStale() else { return }
            // A cached profile + cached posts still make the page usable.
            if user == nil { self.error = XError.from(error) }
        }
        await posts
        guard !isStale(), knownId == nil else { return }
        await loadPosts(of: user?.id)
    }

    private func apply(_ u: XUser, epoch: Int) {
        user = u
        // A response asked for before the last follow tap must not flip the button back,
        // even when it lands after the tap was sent.
        guard epoch == followEpoch, !followBusy else { return }
        following = u.following
        followers = u.followersCount
    }

    private func configurePosts(_ userId: String) {
        let account = app.activeAccountId ?? "none"
        let key = "\(account)|\(userId)"
        guard configuredFor != key else { return }
        configuredFor = key
        list.reset()
        let client = app.client
        list.fetch = { cursor in
            let p = try await client.userTweets(userId: userId, includeReplies: false, cursor: cursor)
            return (p.items, p.bottomCursor, p.topCursor)
        }
        list.keepPicturesReady()
        list.onFirstPage = { items, _ in
            // Per account: a cached profile carries that account's like/bookmark flags.
            TimelineDiskCache.save(items, scope: .profile(account: account, userId: userId))
        }
        list.skip = { $0.isFiller }
        // Off the main thread; a seed that lands after the first network page is a no-op.
        let configuration = list.configuration
        Task { [list] in
            list.seed(await TimelineDiskCache.loadAsync(.profile(account: account, userId: userId)),
                      configuration: configuration)
        }
    }

    private func toggleFollow(_ u: XUser) {
        guard !followBusy else { return }
        followEpoch += 1
        let newValue = !following
        following = newValue
        followers = max(0, followers + (newValue ? 1 : -1))
        followBusy = true
        let account = app.activeAccountId
        Task {
            defer { followBusy = false }
            do {
                try await app.client.setFollowing(newValue, userId: u.id)
                guard account == app.activeAccountId else { return }
                self.error = nil        // an earlier failure is no longer true
                var saved = user ?? u   // reopening shows the new state, also offline
                saved.following = newValue
                saved.followersCount = followers
                user = saved
                OfflineCache.save(saved)
                Haptics.click()
            } catch {
                guard account == app.activeAccountId else { return }
                following = !newValue
                followers = max(0, followers + (newValue ? -1 : 1))
                self.error = XError.from(error)
                Haptics.failure()
            }
        }
    }
}
