import SwiftUI
import XKit

/// The posts a reader has seen in one home feed, kept the way the Watch does:
/// `pending` is sent with the next home request and cleared, `known` keeps a
/// refresh from putting a post the reader already saw back on top as new.
/// Main thread only; the list closures hop to it explicitly.
final class HomeSeen {
    private var pending: [String] = []
    private var pendingSet: Set<String> = []
    private var known: Set<String> = []
    private static let maxPending = 100
    private static let maxKnown = 3000

    func mark(_ item: TimelineItem) {
        guard known.insert(item.id).inserted else { return }
        if known.count > Self.maxKnown { known.removeAll(keepingCapacity: true); known.insert(item.id) }
        for tweet in item.tweets {
            let id = tweet.displayed.id
            guard pending.count < Self.maxPending, pendingSet.insert(id).inserted else { continue }
            pending.append(id)
        }
    }

    func wasSeen(_ item: TimelineItem) -> Bool { known.contains(item.id) }

    func drain() -> [String] {
        defer { pending.removeAll(); pendingSet.removeAll() }
        return pending
    }

    func reset() {
        pending.removeAll()
        pendingSet.removeAll()
        known.removeAll()
    }
}

/// Reading state that belongs to one feed page and survives the view updates:
/// because both feeds stay alive, switching between For You and Following keeps
/// the list, its place and what the reader has already seen.
final class HomePlace {
    let seen = HomeSeen()
    var configuredFor: String?
    var accountChanged = false

    func markSeen(_ item: TimelineItem) { seen.mark(item) }
}

/// A closure stored by `PagedList` cannot read a SwiftUI `isActive` value later.
final class HomeVisibility {
    var isActive = false
}

/// The home timeline list: the shared rows plus the two things the Home screen
/// needs from the scroll view itself (where the reader is, and which rows are
/// on screen for `seenTweetIds`).
struct HomeFeedList<Empty: View>: View {
    @ObservedObject var list: PagedList<TimelineItem>
    let place: HomePlace
    let visibility: HomeVisibility
    var topTrigger: Int
    @Binding var atTop: Bool
    var onRefresh: () async -> Void
    @ViewBuilder var empty: Empty

    private static var topID: String { "perch-home-top" }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id(Self.topID)
                    rows
                }
            }
            .refreshable { await onRefresh() }
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top <= 12
            } action: { _, top in
                if atTop != top { atTop = top }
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
            if let error = list.error {
                ErrorState(error: error, compact: true) { list.retryMore() }
                Divider()
            }
            ForEach(list.items) { item in
                TimelineRows(item: item)
                    .onAppear { list.loadMoreIfNeeded(current: item) }
                    .onScrollVisibilityChange(threshold: 0.5) { visible in
                        guard visible, visibility.isActive else { return }
                        place.markSeen(item)
                    }
                Divider()
            }
            PostFeedFooter(list: list)
        }
    }
}
