import SwiftUI
import XKit

struct HomeScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @StateObject private var list = PagedList<TimelineItem>(fetch: { _ in ([], nil, nil) })

    var body: some View {
        PostFeed(list: list, topTrigger: router.scrollToTop[.home] ?? 0, header: { EmptyView() }, empty: {
            MessageState(title: "Nothing here yet", message: "Posts from people you follow show up here.")
        })
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.activeAccountId) {
            let client = app.client
            list.reset()
            list.fetch = { cursor in
                let p = try await client.homeTimeline(.forYou, cursor: cursor)
                return (p.items, p.bottomCursor, p.topCursor)
            }
            list.skip = { $0.isFiller }
            await list.refresh()
        }
    }
}
