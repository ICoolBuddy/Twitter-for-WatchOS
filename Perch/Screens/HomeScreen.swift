import SwiftUI
import XKit

struct HomeScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PerchSettings.homeKind) private var kindRaw = HomeKind.forYou.rawValue

    private var kind: HomeKind { HomeKind(rawValue: kindRaw) ?? .forYou }

    private var kindBinding: Binding<HomeKind> {
        Binding(get: { kind }, set: { kindRaw = $0.rawValue })
    }

    var body: some View {
        ZStack {
            feed(.forYou)
            feed(.following)
        }
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { youButton }
            ToolbarItem(placement: .principal) { timelinePicker }
            ToolbarItem(placement: .topBarTrailing) { composeButton }
        }
    }

    /// Both feeds stay in the hierarchy, so switching keeps each list, its loaded
    /// pages and the reader's scroll place.
    private func feed(_ page: HomeKind) -> some View {
        let active = page == kind
        return HomeFeedPage(kind: page, isActive: active, isForeground: scenePhase == .active,
                            topTrigger: router.scrollToTop[.home] ?? 0)
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .zIndex(active ? 1 : 0)
    }

    private var youButton: some View {
        Button { router.select(.you) } label: {
            if let user = app.viewer ?? app.activeAccount?.user {
                Avatar(user: user, size: 30)
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel("You")
    }

    private var timelinePicker: some View {
        Picker("Timeline", selection: kindBinding) {
            Text("For You").tag(HomeKind.forYou)
            Text("Following").tag(HomeKind.following)
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 220)
        .accessibilityLabel("Timeline")
    }

    private var composeButton: some View {
        Button { router.sheet = .compose(replyTo: nil) } label: {
            Image(systemName: "square.and.pencil")
        }
        .accessibilityLabel("Compose")
    }
}

/// One home timeline kept alive by `HomeScreen`: cached posts first, the network
/// on open when the setting asks for it or the cache is empty, and the return
/// after two minutes handled as a refresh at the top or a "New posts" pill.
private struct HomeFeedPage: View {
    let kind: HomeKind
    let isActive: Bool
    let isForeground: Bool
    let topTrigger: Int

    @EnvironmentObject private var app: AppModel
    @AppStorage(PerchSettings.autoRefreshOnOpen) private var autoRefreshOnOpen = true
    @StateObject private var list = PagedList<TimelineItem>(maxItems: 300, fetch: { _ in ([], nil, nil) })
    @State private var place = HomePlace()
    @State private var visibility = HomeVisibility()
    @State private var atTop = true
    @State private var hasNewPosts = false
    @State private var localTop = 0
    @State private var awaySince: Date?

    private static let returnInterval: TimeInterval = 120

    private var taskKey: String {
        "\(kind.rawValue)-\(app.isLoggedIn)-\(app.activeAccountId ?? "none")"
    }

    private var isVisible: Bool { isActive && isForeground }

    var body: some View {
        HomeFeedList(list: list, place: place, visibility: visibility,
                     topTrigger: topTrigger + localTop, atTop: $atTop,
                     onRefresh: { await self.manualRefresh() }, empty: { emptyState })
            .overlay(alignment: .top) { newPostsPill }
            .task(id: taskKey) {
                self.visibility.isActive = self.isActive
                await self.setup()
            }
            .onChange(of: isActive, initial: true) { _, active in
                visibility.isActive = active
                // Configured while off screen (or seeded from its cache): the first
                // visit is when its own on-open refresh may run.
                if active, place.configuredFor == taskKey, !list.hasLoadedFirstPage, !list.isFetching {
                    Task { @MainActor in await self.start(autoRefresh: self.autoRefreshOnOpen) }
                }
            }
            .onChange(of: isVisible, initial: true) { _, visible in
                if visible {
                    let away = awaySince
                    awaySince = nil
                    if let away, Date().timeIntervalSince(away) >= Self.returnInterval {
                        Task { @MainActor in await self.returnRefresh() }
                    }
                } else {
                    awaySince = Date()
                }
            }
            .onChange(of: atTop) { _, top in
                if top { hasNewPosts = false }
            }
    }

    private var emptyState: MessageState<EmptyView> {
        MessageState(mood: .happy, title: "Nothing here yet",
                     message: kind == .forYou
                        ? "Posts picked for you show up here."
                        : "Posts from people you follow show up here.")
    }

    @ViewBuilder private var newPostsPill: some View {
        if hasNewPosts {
            Button { Task { @MainActor in await self.showNewPosts() } } label: {
                Label("New posts", systemImage: "arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.action)
            .padding(.top, 8)
            .accessibilityLabel("New posts")
        }
    }

    @MainActor private func setup() async {
        let key = taskKey
        guard place.configuredFor != key else { return }
        place.accountChanged = place.configuredFor != nil
        if place.accountChanged { place.seen.reset() }
        place.configuredFor = key
        hasNewPosts = false
        atTop = true
        list.reset()

        let client = app.client
        let k = kind
        let seen = place.seen
        let visibility = self.visibility
        let scope = app.homeCacheScope(k)
        list.fetch = { cursor in
            let ids = await MainActor.run { seen.drain() }
            let p = try await client.homeTimeline(k, cursor: cursor, context: .launch, seenTweetIds: ids)
            return (p.items, p.bottomCursor, p.topCursor)
        }
        list.topFetch = { top in
            let ids = await MainActor.run { seen.drain() }
            let p = try await client.homeTimeline(k, cursor: top, context: .refresh, seenTweetIds: ids)
            return (p.items, p.bottomCursor, p.topCursor)
        }
        list.alreadySeen = { seen.wasSeen($0) }
        list.onFirstPage = { items, _ in TimelineDiskCache.save(items, scope: scope) }
        list.onPage = { items in
            guard visibility.isActive else { return }
            let warm = Array(items.prefix(LinkBudget.prefetchPostCount))
            ImageLoader.shared.prefetchFeed(warm.displayTweets)
        }
        list.skip = { $0.isFiller }

        let cached = await TimelineDiskCache.loadAsync(scope)
        list.seed(cached)
        // The feed the reader is not on shows its cache and fetches on its first visit.
        if isActive || visibility.isActive { await start(autoRefresh: autoRefreshOnOpen) }
    }

    @MainActor private func start(autoRefresh: Bool) async {
        guard !list.hasLoadedFirstPage, !list.isFetching else { return }
        if list.isEmpty || autoRefresh || place.accountChanged {
            // Merge into cached posts so nothing on screen is reordered; a new
            // account starts clean.
            await list.refresh(merge: !place.accountChanged)
            await app.posts.flush(client: app.client)
        }
        if !Task.isCancelled, list.hasLoadedFirstPage { place.accountChanged = false }
    }

    @MainActor private func manualRefresh() async {
        hasNewPosts = false
        await list.refreshNewer()
        await app.posts.flush(client: app.client)
    }

    @MainActor private func returnRefresh() async {
        guard place.configuredFor == taskKey, !list.isFetching,
              list.hasLoadedFirstPage || !list.isEmpty else { return }
        if atTop {
            hasNewPosts = false
            await list.refreshNewer()
            await app.posts.flush(client: app.client)
        } else {
            await checkForNewPosts()
        }
    }

    /// The reader is further down: look for newer posts without moving what is
    /// on screen, and offer the pill only when there really is something new.
    @MainActor private func checkForNewPosts() async {
        let client = app.client
        let k = kind
        let seen = place.seen
        let ids = await MainActor.run { seen.drain() }
        let cursor = list.topCursor
        do {
            let p = try await client.homeTimeline(k, cursor: cursor,
                                                 context: cursor == nil ? .launch : .refresh,
                                                 seenTweetIds: ids)
            let existing = Set(list.items.map(\.id))
            let fresh = p.items.filter { !$0.isFiller && !existing.contains($0.id) }
            if !fresh.isEmpty, !Task.isCancelled {
                withAnimation(.snappy) { hasNewPosts = true }
            }
        } catch {
            // An opportunistic check that fails leaves the reader where they are;
            // pulling to refresh is still there.
        }
    }

    @MainActor private func showNewPosts() async {
        hasNewPosts = false
        if list.topCursor != nil { await list.refreshNewer() } else { await list.refresh(merge: true) }
        localTop += 1
    }
}
