import SwiftUI
import XKit

/// Every scrolling list of posts: skeletons, rows, paging, empty and error states, pull to
/// refresh. `header` scrolls with the content.
struct PostFeed<Header: View, Empty: View>: View {
    @ObservedObject var list: PagedList<TimelineItem>
    /// Changes when the list should go back to the top (the tab was tapped again).
    var topTrigger: Int = 0
    var onRefresh: (() async -> Void)?
    @ViewBuilder var header: Header
    @ViewBuilder var empty: Empty

    private static var topID: String { "perch-feed-top" }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id(Self.topID)
                    header
                    rows
                }
            }
            .refreshable {
                if let onRefresh { await onRefresh() } else { await list.refresh() }
            }
            .onChange(of: topTrigger) { _, _ in
                withAnimation { proxy.scrollTo(Self.topID, anchor: .top) }
            }
        }
    }

    @ViewBuilder private var rows: some View {
        switch list.phase {
        case .idle, .loading:
            ForEach(0..<5, id: \.self) { _ in
                PostSkeleton(mediaHeight: 120).padding(.horizontal, Theme.margin)
                Divider()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading posts")
        case .failed(let error):
            ErrorState(error: error) { await list.refresh() }
        case .empty:
            empty
        case .content, .paging:
            // A failed refresh with posts still on screen is said at the top, where it was asked for.
            if let error = list.error { ErrorState(error: error, compact: true) { list.retryMore() }; Divider() }
            ForEach(list.items) { item in
                TimelineRows(item: item)
                    .onAppear { list.loadMoreIfNeeded(current: item) }
                Divider()
            }
            PostFeedFooter(list: list)
        }
    }
}

/// One timeline entry: a post, a conversation drawn as a connected thread, or a person.
struct TimelineRows: View {
    let item: TimelineItem

    var body: some View {
        switch item {
        case .tweet(let t):
            PostCell(tweet: t)
        case .conversation(let tweets):
            VStack(spacing: 0) {
                ForEach(Array(tweets.enumerated()), id: \.element.id) { i, t in
                    PostCell(tweet: t, connectsDown: i < tweets.count - 1)
                }
            }
        case .user(let u):
            PersonRow(user: u)
        }
    }
}

struct PersonRow: View {
    let user: XUser
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        Button { router.open(user) } label: {
            HStack(alignment: .top, spacing: 10) {
                Avatar(user: user, size: Theme.avatar)
                VStack(alignment: .leading, spacing: 2) {
                    AuthorLine(user: user, stacked: true)
                    if !user.bio.isEmpty {
                        Text(user.bio).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PostFeedFooter<Item: Identifiable & Hashable>: View {
    @ObservedObject var list: PagedList<Item>

    var body: some View {
        if list.phase == .paging {
            ProgressView().frame(maxWidth: .infinity).padding(24)
        } else if list.showsEnd {
            Text("You're all caught up")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(28)
        }
    }
}
