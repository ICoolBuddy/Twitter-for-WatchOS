import SwiftUI
import XKit

/// Loading / failed / empty for a paged list, written once from `PagedList.phase`
/// (five screens used to recombine the list's flags each in their own way, and had
/// drifted). It renders nothing in the content states on purpose: the rows stay a
/// direct child of the screen's `LazyVStack`, so they are still built lazily.
struct PagedListStatus<Item: Identifiable & Hashable>: View {
    @ObservedObject var list: PagedList<Item>
    var emptyText: String
    /// Extra line under the title (the feeds' "pull to refresh" hint).
    var emptyHint: String? = nil
    var loading: Loading = .postSkeletons

    enum Loading { case spinner, postSkeletons, notificationSkeletons }

    /// The placeholder over the rows that just took its place, on its way out.
    @State private var fading = false

    private var isWaiting: Bool {
        switch list.phase {
        case .idle, .loading: return true
        default: return false
        }
    }

    var body: some View {
        // Always there (empty over the content), or it could not see the loading end.
        VStack(spacing: 0) {
            if fading {
                // No height: the rows are already where they belong, under it.
                Color.clear.frame(height: 0)
                    .overlay(alignment: .top) {
                        placeholder
                            .fixedSize(horizontal: false, vertical: true)
                            .background(Color.black)
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
            status
        }
        .zIndex(1)
        .onChange(of: isWaiting) { was, now in
            guard was, !now, !list.isEmpty, loading != .spinner else { fading = false; return }
            fading = true
            Task { withAnimation(.easeOut(duration: 0.22)) { fading = false } }
        }
    }

    @ViewBuilder private var status: some View {
        switch list.phase {
        case .idle, .loading:
            placeholder
        case .failed(let error):
            ErrorStateView(error: error) { await list.refresh() }
                .padding(.vertical, 8)
        case .empty:
            emptyState
        case .content, .paging:
            // Nothing on purpose: a refresh over posts already on screen shows the
            // status pill (`PullToRefresh`), never a placeholder row — a skeleton
            // there read as a blank gap, and reserved layout it could not fill.
            EmptyView()
        }
    }

    @ViewBuilder private var placeholder: some View {
        switch loading {
        case .spinner:
            LoadingArc().frame(maxWidth: .infinity).padding(.vertical, 30)
        case .postSkeletons:
            Shimmer {
                VStack(spacing: 12) {
                    PostBars(mediaHeight: 130)
                    PostBars(mediaHeight: 110)
                    PostBars(mediaHeight: 150)
                }
            }
            .padding(.vertical, 4)
        case .notificationSkeletons:
            Shimmer {
                VStack(spacing: 0) { ForEach(0..<4, id: \.self) { _ in NotificationBars() } }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "bird").font(.title2).foregroundStyle(.secondary)
            Text(emptyText).font(.system(size: 15, weight: .semibold))
            if let emptyHint {
                Text(emptyHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }
}

extension View {
    /// Infinite scroll: tell the list this row is on screen.
    func paginates<Item: Identifiable & Hashable>(_ list: PagedList<Item>, with item: Item) -> some View {
        onAppear { list.loadMoreIfNeeded(current: item) }
    }

    /// The chrome every list screen shares. `onRefresh == nil` for screens without
    /// pull-to-refresh (search results).
    func pagedListChrome<Item: Identifiable & Hashable>(
        _ list: PagedList<Item>,
        onRefresh: (() async -> Void)? = nil,
        profile: Binding<ProfileTarget?>,
        media: Binding<MediaTarget?>
    ) -> some View {
        self
            .background(Color.black)
            .reportsRefresh(list)
            .modifier(OptionalPullToRefresh(isRefreshing: list.isRefreshing, action: onRefresh))
            .postPresentation(profile: profile, media: media)
    }
}

private struct OptionalPullToRefresh: ViewModifier {
    var isRefreshing: Bool
    var action: (() async -> Void)?

    @ViewBuilder func body(content: Content) -> some View {
        if let action {
            content.pullToRefresh(isRefreshing: isRefreshing, action: action)
        } else {
            content
        }
    }
}
