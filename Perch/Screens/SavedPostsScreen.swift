import SwiftUI
import XKit

struct SavedPostsScreen: View {
    enum Kind { case bookmarks, likes }
    let kind: Kind

    @EnvironmentObject private var app: AppModel
    @StateObject private var list = PagedList<TimelineItem>(maxItems: 200, fetch: { _ in ([], nil, nil) })
    @State private var configuredKey: String?

    private var title: String { kind == .likes ? "Likes" : "Bookmarks" }

    /// The viewer id is part of the key because Likes needs it and `AppModel`
    /// loads it after the screen may already be open.
    private var taskKey: String {
        let k = kind == .likes ? "likes" : "bookmarks"
        return "\(k)-\(app.isLoggedIn)-\(app.activeAccountId ?? "none")-\(app.viewer?.id ?? "")"
    }

    var body: some View {
        PostFeed(list: list, header: { EmptyView() }, empty: {
            MessageState(mood: .happy, title: emptyTitle, message: emptyMessage)
        })
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: taskKey) {
            self.configure()
            await self.list.loadIfNeeded()
        }
    }

    private var emptyTitle: String {
        kind == .likes ? "No likes yet" : "No bookmarks yet"
    }

    private var emptyMessage: String {
        kind == .likes ? "Posts you like show up here." : "Posts you bookmark show up here."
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
        list.skip = { $0.isFiller }
        list.onPage = { items in
            ImageLoader.shared.prefetchFeed(items.displayTweets)
        }
    }
}
