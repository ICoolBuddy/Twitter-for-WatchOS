import SwiftUI
import XKit

/// Full post: ancestors, focal post (full text, all media, quote), then replies that
/// auto-load when scrolling near the bottom. The focal post is not a link to itself.
///
/// Replies page through the same `PagedList` as every other list (retry, end of list,
/// generation guard), instead of a hand-written copy of it that had drifted (a failed
/// reply page had no Retry, and a cached thread got the full error wall).
struct PostDetailView: View {
    let tweet: XTweet
    @EnvironmentObject private var app: AppModel

    /// The thread head (focal + ancestors) of the first page; replies live in `list`.
    @StateObject private var head = ThreadHead()
    @StateObject private var list = PagedList<TimelineItem>(maxItems: 300, fetch: { _ in ([], nil, nil) })
    @State private var configured = false

    @State private var profileTarget: ProfileTarget?
    @State private var mediaTarget: MediaTarget?

    private var focal: XTweet { head.thread?.focal ?? tweet.displayed }
    private var ancestors: [XTweet] {
        (head.thread?.ancestors ?? []).filter { !DeletedPosts.contains($0.id) }
    }
    @Environment(\.dismiss) private var dismiss
    @State private var atTop = true
    private var isOwn: Bool {
        let author = focal.author.id
        return !author.isEmpty && (author == app.viewer?.id || author == app.activeAccount?.user?.id)
    }

    var body: some View {
        ScrollViewReader { proxy in
            page
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 30 }
                    action: { _, top in atTop = top }
                // The posts it answers arrive later and go in above: the tapped post was
                // pushed off the screen. They are one turn of the crown up, as on X.
                .onChange(of: ancestors.isEmpty) { _, none in
                    guard !none, atTop else { return }
                    Task { @MainActor in proxy.scrollTo("focal", anchor: .top) }
                }
        }
    }

    private var page: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(ancestors) { a in
                    FeedPostView(tweet: a, compact: true, showActions: false,
                                 onOpenProfile: { profileTarget = ProfileTarget(user: $0) })
                    PostSeparator()
                }

                FeedPostView(tweet: focal,
                             showDate: true,
                             linkToPost: false,
                             clampLongText: false,
                             onOpenProfile: { profileTarget = ProfileTarget(user: $0) },
                             onMedia: { mediaTarget = $0 },
                             onReplySent: {
                                 Task { await list.refresh(merge: true) }
                             })
                    .id("focal")
                SaveStatus(id: focal.id)
                if isOwn, !focal.isTombstone {
                    DeletePost(tweet: focal) { dismiss() }
                }

                // With cached replies a failure is the footer's "message + Retry"; with
                // none (`.failed` = the list is empty) there is no footer to say it.
                if case .failed(let e) = list.phase {
                    ErrorStateView(error: e) { await list.refresh() }
                        .padding(.vertical, 8)
                }

                if !list.isEmpty {
                    HStack(spacing: 6) {
                        Text("Replies")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                }

                PostSeparator()

                if list.isEmpty, list.isFetching {
                    Shimmer {
                        VStack(spacing: 4) { PostBars(); PostBars() }
                    }
                }

                ForEach(list.items) { item in
                    TimelineItemRows(item: item,
                                     onOpenProfile: { profileTarget = ProfileTarget(user: $0) },
                                     onMedia: { mediaTarget = $0 },
                                     onReplySent: {
                                         Task { await list.refresh(merge: true) }
                                     })
                        .paginates(list, with: item)
                    PostSeparator()
                }

                PagingFooter(list: list)
            }
            .padding(.horizontal, Metrics.horizontalPadding)
        }
        .background(Color.black)
        .reportsRefresh(list)
        .pullToRefresh(isRefreshing: list.isRefreshing) { await list.refresh(merge: true) }
        .screenTitle("Post")
        // crown-lab measurement hook (DEBUG only): `probe.post`.
        .crownProbe("post")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { SaveButton(tweet: focal) }
        }
        .task {
            guard !configured else {
                // Covered by another screen while the first load ran: SwiftUI cancelled it.
                if !list.hasLoadedFirstPage, !list.isFetching { await list.refresh(merge: !list.isEmpty) }
                return
            }
            configured = true
            configure()
            // What was on screen last time this post was opened (offline support).
            if let cached = await OfflineCache.thread(id: tweet.displayed.id) {
                if head.thread == nil { head.thread = cached }
                list.seed(cached.replies)
            }
            await list.refresh(merge: !list.isEmpty)
        }
        .postPresentation(profile: $profileTarget, media: $mediaTarget)
        .swipeBack()
    }

    private func configure() {
        let client = app.client
        let id = tweet.displayed.id
        let replyCount = tweet.displayed.replyCount
        let head = self.head
        list.fetch = { cursor in
            var page = try await client.tweetDetail(id: id, cursor: cursor)
            if cursor == nil {
                await MainActor.run { head.thread = page }
                // X sometimes answers the first page with no replies but a cursor:
                // follow it once, so "Load replies" is never a manual step.
                if page.replies.isEmpty, replyCount > 0, let next = page.bottomCursor {
                    let more = try await client.tweetDetail(id: id, cursor: next)
                    page.replies = more.replies
                    page.bottomCursor = more.bottomCursor == next ? nil : more.bottomCursor
                }
            }
            return (page.replies, page.bottomCursor, nil)
        }
        let fallbackFocal = tweet.displayed
        // `weak`: the list keeps these closures, so a strong capture would leak it.
        list.keepPicturesReady()
        list.skip = { $0.withoutDeleted == nil }
        list.onPage = { [weak list = self.list] _ in
            // Keep the offline copy current with every page (encoded off the main thread).
            guard let list, head.thread != nil else { return }
            OfflineCache.save(ThreadPage(focal: head.thread?.focal ?? fallbackFocal,
                                         ancestors: head.thread?.ancestors ?? [],
                                         replies: list.items, bottomCursor: nil), id: id)
        }
    }
}

/// A post tapped on the watch face that is not stored any more: fetched, then shown.
struct PostByIDView: View {
    let id: String
    @EnvironmentObject private var app: AppModel
    @State private var tweet: XTweet?
    @State private var error: XError?
    @State private var isGone = false

    var body: some View {
        if let tweet {
            PostDetailView(tweet: tweet)
        } else {
            ScrollView {
                Group {
                    if isGone {
                        Text("This post is unavailable.")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                    } else if let error {
                        ErrorStateView(error: error) { await load() }
                    } else {
                        LoadingArc()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
            }
            .background(Color.black)
            .reportsLoading(error == nil && !isGone)
            .screenTitle("Post")
            .swipeBack()
            .task { await load() }
        }
    }

    private func load() async {
        error = nil
        if DeletedPosts.contains(id) { isGone = true; return }
        if let stored = await OfflineCache.thread(id: id)?.focal { tweet = stored; return }
        do {
            let found = try await app.client.tweetDetail(id: id, cursor: nil).focal
            if let found, !found.isTombstone { tweet = found } else { isGone = true }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            let e = XError.from(error)
            // X's answer for a deleted post: "_Missing: No status found with that ID."
            if case .graphQL(let m) = e, m.contains(where: { $0.contains("No status found") }) {
                isGone = true
            } else {
                self.error = e
            }
        }
    }
}

/// The thread head of a post page, set from the first reply page's fetch.
@MainActor
final class ThreadHead: ObservableObject {
    @Published var thread: ThreadPage?
}

/// Only this button observes the saved store: as an `@ObservedObject` of the whole post
/// screen, every attachment write re-rendered the thread and all its replies.
private struct SaveButton: View {
    let tweet: XTweet
    @ObservedObject private var saved = SavedStore.shared
    @State private var asksToRemove = false

    var body: some View {
        Button(action: SwipeGuard.run {
            // X may not have the post any more: its only copy is not one tap from gone.
            if saved.isSaved(tweet.id) {
                asksToRemove = true
            } else {
                Haptics.click()
                saved.toggle(tweet)
            }
        }) {
            Image(systemName: saved.isSaved(tweet.id) ? "arrow.down.circle.fill" : "arrow.down.circle")
        }
        .accessibilityLabel(saved.isSaved(tweet.id) ? "Remove from saved" : "Save for offline")
        .confirmationDialog("Remove the offline copy?", isPresented: $asksToRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { saved.remove(tweet.id) }
        }
    }
}

/// How the download goes, or why it failed: that was only told in the Saved list, and the
/// button looked as if all was well.
private struct SaveStatus: View {
    let id: String
    @ObservedObject private var saved = SavedStore.shared
    @ObservedObject private var progress = SavedProgress.shared

    var body: some View {
        let paused = progress.posts[id]?.stage == .paused
        Group {
            if saved.saving.contains(id), progress.posts[id] != nil {
                SavedDownloadProgress(id: id)
            } else if saved.saving.contains(id) {
                Text("Downloading…").foregroundStyle(.secondary)
            } else if saved.waiting.contains(id) {
                Text(SavedStore.waitingText).foregroundStyle(.secondary)
            } else if let post = saved.post(id), let why = saved.problemText(post) {
                VStack(spacing: 4) {
                    if paused { SavedDownloadProgress(id: id) } else { Text(why).foregroundStyle(.orange) }
                    Button { saved.retry(id) } label: {
                        Text("Retry download").glassChip(selected: false)
                    }
                    .buttonStyle(.swipeSafe)
                }
            }
        }
        .font(.caption2)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

/// Under one's own opened post: take it down.
private struct DeletePost: View {
    let tweet: XTweet
    let onDeleted: () -> Void
    @EnvironmentObject private var app: AppModel
    @State private var asks = false
    @State private var deleting = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 2) {
            Button { asks = true } label: {
                Label(deleting ? "Deleting…" : "Delete", systemImage: "trash").glassChip(selected: false)
            }
            .accessibilityLabel(deleting ? "Deleting" : "Delete post")
            .buttonStyle(.swipeSafe)
            .disabled(deleting)
            .accessibilityIdentifier("post.delete")
            if let problem {
                Text(problem)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
        .confirmationDialog("Delete this post from X?", isPresented: $asks, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete() }
        } message: {
            Text("This can't be undone.")
        }
    }

    private func delete() {
        guard !deleting else { return }
        deleting = true
        problem = nil
        let client = app.client
        let id = tweet.id
        Task {
            defer { deleting = false }
            do {
                try await client.deleteTweet(id: id)
            } catch {
                let e = XError.from(error)
                // Gone already, for example deleted on the iPhone.
                var isGone = false
                if case .graphQL(let m) = e { isGone = m.contains { $0.contains("No status found") } }
                guard isGone else {
                    Haptics.failure()
                    switch e {
                    // As with a new post: X may have done it and only the answer is missing.
                    case .network, .server, .decoding: problem = "Not sure it was deleted. Try again."
                    default: problem = "Not deleted. " + e.localizedDescription
                    }
                    return
                }
            }
            Haptics.success()
            DeletedPosts.add(id)
            onDeleted()
        }
    }
}
