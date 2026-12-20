import SwiftUI
import XKit

struct PostScreen: View {
    let id: String
    let preview: XTweet?

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @StateObject private var head = PhoneThreadHead()
    @StateObject private var list = PagedList<TimelineItem>(maxItems: 300, fetch: { _ in ([], nil, nil) })
    @State private var configuredKey: String?

    private var taskKey: String {
        "\(id)-\(app.isLoggedIn)-\(app.activeAccountId ?? "none")"
    }

    private var focal: XTweet? { head.thread?.focal ?? preview?.displayed }
    private var ancestors: [XTweet] { head.thread?.ancestors ?? [] }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let focal {
                    ancestorsSection
                    FocalPostView(tweet: focal)
                    Divider()
                    ReplyFieldButton { router.sheet = .compose(replyTo: focal) }
                    Divider()
                    repliesHeader
                    repliesContent
                } else {
                    fallbackContent
                }
            }
        }
        .navigationTitle("Post")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await list.refresh(merge: true) }
        .task(id: taskKey) {
            self.configure()
            await self.list.loadIfNeeded()
        }
        // A reply posted from this thread belongs in it (X does not send it in the page).
        .onChange(of: router.sheet?.id) { old, new in
            guard new == nil, let old, old.hasPrefix("compose-"), old != "compose-new" else { return }
            Task { @MainActor in await self.list.refresh(merge: true) }
        }
    }

    @ViewBuilder private var ancestorsSection: some View {
        if !ancestors.isEmpty {
            ForEach(ancestors, id: \.id) { ancestor in
                PostCell(tweet: ancestor, connectsDown: true, showsActions: false)
                Divider()
            }
        }
    }

    private var repliesHeader: some View {
        HStack(spacing: 6) {
            Text("Replies")
                .font(.headline)
            if list.isRefreshing { ProgressView() }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    @ViewBuilder private var repliesContent: some View {
        switch list.phase {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        case .failed(let error):
            ErrorState(error: error, compact: !list.isEmpty) { await list.refresh(merge: true) }
        case .empty:
            MessageState(mood: .happy, title: "No replies yet",
                         message: "Replies to this post show up here.")
        case .content, .paging:
            if let error = list.error {
                ErrorState(error: error, compact: true) { list.retryMore() }
                Divider()
            }
            ForEach(list.items) { item in
                TimelineRows(item: item)
                    .onAppear { list.loadMoreIfNeeded(current: item) }
                Divider()
            }
            PostFeedFooter(list: list)
        }
    }

    @ViewBuilder private var fallbackContent: some View {
        switch list.phase {
        case .failed(let error):
            ErrorState(error: error) { await list.refresh() }
        case .empty:
            MessageState(mood: .puzzled, title: "This post isn't available",
                         message: "It may have been deleted or made private.")
        default:
            PostSkeleton(mediaHeight: 180)
                .padding(.horizontal, Theme.margin)
                .padding(.vertical, 12)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading post")
        }
    }

    private func configure() {
        guard configuredKey != taskKey else { return }
        configuredKey = taskKey
        head.thread = nil
        list.reset()

        let client = app.client
        let focalId = id
        let head = self.head
        list.fetch = { cursor in
            var page = try await client.tweetDetail(id: focalId, cursor: cursor)
            if cursor == nil {
                await MainActor.run { head.thread = page }
                // X sometimes answers the first page with no replies but a cursor:
                // follow it once so the replies are never a manual step.
                let expected = page.focal?.replyCount ?? 0
                if page.replies.isEmpty, expected > 0, let next = page.bottomCursor {
                    let more = try await client.tweetDetail(id: focalId, cursor: next)
                    page.replies = more.replies
                    page.bottomCursor = more.bottomCursor == next ? nil : more.bottomCursor
                }
            }
            return (page.replies, page.bottomCursor, nil)
        }
        list.skip = { $0.isFiller }
        list.onPage = { items in
            ImageLoader.shared.prefetchFeed(items.displayTweets)
        }
    }
}
