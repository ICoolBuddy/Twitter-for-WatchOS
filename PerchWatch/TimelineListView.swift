import SwiftUI
import XKit

/// Likes / Bookmarks timelines (both live in the Menu). Infinite scroll. The stored list is
/// on screen at once; X's first page then goes over it (owner, 2026-12-24).
struct TimelineListView: View {
    enum Kind: String {
        case likes
        case bookmarks
    }

    let kind: Kind
    let title: String

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var posts: PostStateStore
    @StateObject private var list = PagedList<TimelineItem>(maxItems: 200, fetch: { _ in ([], nil, nil) })
    @State private var configuredKey: String?
    @State private var profileTarget: ProfileTarget?
    @State private var mediaTarget: MediaTarget?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                // Stored posts stay readable with no connection; say how old they are.
                if !list.isEmpty, let error = list.error, !list.isRefreshing {
                    StaleListNote(error: error, updated: list.lastUpdated).padding(.bottom, 4)
                }
                PagedListStatus(list: list, emptyText: emptyText)
                // The last one was un-marked here: a black screen, and no row to ask for more.
                if !list.isEmpty, visibleItems.isEmpty, !list.isFetching {
                    Text(emptyText)
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                        // Not after a failure: this text comes back each time, and asked again each time.
                        .onAppear { if list.error == nil { list.loadMore() } }
                }

                ForEach(visibleItems) { item in
                    TimelineItemRows(item: item,
                                     onOpenProfile: { profileTarget = ProfileTarget(user: $0) },
                                     onMedia: { mediaTarget = $0 })
                        .paginates(list, with: item)
                    PostSeparator()
                }

                PagingFooter(list: list)
            }
            .padding(.horizontal, Metrics.horizontalPadding)
        }
        .appearsSoftly(list)
        .pagedListChrome(list, onRefresh: { await list.refresh(merge: true) },
                         profile: $profileTarget, media: $mediaTarget)
        .screenTitle(title)
        // crown-lab measurement hook (DEBUG only): `probe.likes` / `probe.bookmarks`.
        .crownProbe(kind.rawValue)
        .task(id: taskKey) {
            configure()
            if list.isEmpty, let scope {
                let configuration = list.configuration
                list.seed(await TimelineDiskCache.loadAsync(scope), savedAt: TimelineDiskCache.savedAt(scope),
                          configuration: configuration)
            }
            guard !Task.isCancelled, !list.isFetching else { return }
            if !list.hasLoadedFirstPage || (list.isEmpty && !list.reachedEnd) { await list.refresh(merge: true) }
        }
        .swipeBack()
    }

    /// Likes/Bookmarks are "things I marked": a row the reader just un-marked must
    /// leave the list, even though `list.items` still holds it.
    private var visibleItems: [TimelineItem] {
        Self.marked(list.items, kind, posts)
    }

    private static func marked(_ items: [TimelineItem], _ kind: Kind, _ posts: PostStateStore) -> [TimelineItem] {
        items.filter { item in
            guard let id = item.tweets.first?.displayed.id else { return true }
            return (kind == .likes ? posts.isLiked(id) : posts.isBookmarked(id)) ?? true
        }
    }

    private var emptyText: String {
        kind == .likes ? "No likes yet" : "No bookmarks yet"
    }

    /// Includes the viewer id: Likes needs it, and AppModel loads it on its own, so the
    /// list reconfigures when it arrives instead of every screen fetching it.
    private var taskKey: String {
        "\(kind.rawValue)-\(app.isLoggedIn)-\(app.activeAccountId ?? "none")-\(app.viewer?.id ?? "")"
    }

    private var scope: TimelineCacheScope? {
        app.activeAccountId.map { .list(account: $0, name: kind.rawValue) }
    }

    private func configure() {
        guard configuredKey != taskKey else { return }
        configuredKey = taskKey
        list.reset()
        let client = app.client
        let userId = app.activeAccount?.user?.id ?? app.viewer?.id

        switch kind {
        case .likes:
            list.fetch = { cursor in
                guard let userId, !userId.isEmpty else { throw XError.notLoggedIn }
                let p = try await client.likes(userId: userId, cursor: cursor)
                return (p.items, p.bottomCursor, p.topCursor)
            }
        case .bookmarks:
            list.fetch = { cursor in
                let p = try await client.bookmarks(cursor: cursor)
                return (p.items, p.bottomCursor, p.topCursor)
            }
        }
        list.followsFirstPage = true
        let scope = self.scope
        let kind = self.kind
        let posts = self.posts
        list.onFirstPage = { [weak list = self.list] _, _ in
            guard let list, let scope else { return }
            TimelineDiskCache.save(Self.marked(list.items, kind, posts), scope: scope)
        }
        list.keepPicturesReady()
        list.skip = { $0.isFiller }
    }
}
