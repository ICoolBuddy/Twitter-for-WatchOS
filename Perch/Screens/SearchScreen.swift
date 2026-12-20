import SwiftUI
import XKit

/// Search posts and people on X: Top / Latest / People, removable recent searches,
/// and results that page like a feed.
struct SearchScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @StateObject private var list = PagedList<TimelineItem>(maxItems: 150, fetch: { _ in ([], nil, nil) })

    @State private var query = ""
    /// The query whose results are on screen (empty = show recent searches).
    @State private var submitted = ""
    @State private var product: SearchProduct = .top
    @State private var recent: [String] = []
    @State private var searchTask: Task<Void, Never>?

    private static var topID: String { "perch-search-top" }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id(Self.topID)
                    if submitted.isEmpty { recentSection } else { resultsSection }
                }
            }
            .refreshable {
                guard !submitted.isEmpty else { return }
                await list.refresh()
            }
            .onChange(of: router.scrollToTop[.search] ?? 0) { _, _ in
                withAnimation { proxy.scrollTo(Self.topID, anchor: .top) }
            }
        }
        .searchable(text: $query, prompt: Text("Search X"))
        .onSubmit(of: .search) { submitFromField() }
        .onChange(of: query) { _, new in
            if new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !submitted.isEmpty {
                clearResults()
            }
        }
        .onChange(of: router.pendingSearch) { _, pending in consumePending(pending) }
        .onAppear {
            if let pending = router.pendingSearch {
                consumePending(pending)
            } else if !submitted.isEmpty, list.phase == .idle, !list.isFetching {
                runSearch(submitted, record: false)
            }
        }
        .task(id: app.activeAccountId ?? "none") { loadRecent() }
        .onChange(of: app.activeAccountId) { _, _ in clearResults() }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Recent searches

    @ViewBuilder private var recentSection: some View {
        if recent.isEmpty {
            MessageState(mood: .happy, title: "Search X",
                         message: "Try a name, a #hashtag, or a word from a post. Top, Latest and People appear after you search.")
                .padding(.top, 12)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Recent searches").font(.headline)
                    Spacer(minLength: 0)
                    Button("Clear") { clearRecent() }
                        .font(.subheadline)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("Clear recent searches")
                }
                .padding(.horizontal, Theme.margin)
                .padding(.top, 8)
                ForEach(recent, id: \.self) { q in
                    recentRow(q)
                    Divider().padding(.leading, Theme.margin)
                }
            }
        }
    }

    private func recentRow(_ q: String) -> some View {
        HStack(spacing: 0) {
            Button {
                query = q
                runSearch(q, record: true)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(.secondary)
                    Text(q)
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search \(q)")
            Button {
                removeRecent(q)
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(q)")
        }
        .padding(.leading, Theme.margin)
        .padding(.trailing, 4)
    }

    // MARK: Results

    @ViewBuilder private var resultsSection: some View {
        Picker("Results", selection: $product) {
            Text("Top").tag(SearchProduct.top)
            Text("Latest").tag(SearchProduct.latest)
            Text("People").tag(SearchProduct.people)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 8)
        .onChange(of: product) { _, _ in
            guard !submitted.isEmpty else { return }
            runSearch(submitted, record: false)
        }

        switch list.phase {
        case .idle, .loading:
            ForEach(0..<4, id: \.self) { _ in
                PostSkeleton(mediaHeight: 110).padding(.horizontal, Theme.margin)
                Divider()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading results")
        case .failed(let error):
            ErrorState(error: error) { await list.refresh() }
        case .empty:
            MessageState(mood: .puzzled, title: "No results",
                         message: "Try different words, a name without the @, or a hashtag without the #.")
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

    // MARK: Actions

    private func submitFromField() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            clearResults()
            return
        }
        query = q
        runSearch(q, record: true)
    }

    /// A hashtag or a profile link elsewhere in the app asked for this search.
    private func consumePending(_ pending: String?) {
        guard let q = pending?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty else { return }
        router.pendingSearch = nil
        query = q
        runSearch(q, record: true)
    }

    private func runSearch(_ raw: String, record: Bool) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        submitted = text
        if record { remember(text) }
        let client = app.client
        let product = self.product
        searchTask?.cancel()
        list.reset()
        list.fetch = { cursor in
            let page = try await client.search(text, product: product, cursor: cursor)
            return (page.items, page.bottomCursor, page.topCursor)
        }
        list.onPage = { items in
            ImageLoader.shared.prefetchFeed(Array(items.displayTweets.prefix(LinkBudget.prefetchPostCount)))
        }
        list.skip = { $0.isFiller }
        searchTask = Task { await list.refresh() }
    }

    private func clearResults() {
        searchTask?.cancel()
        searchTask = nil
        list.reset()
        submitted = ""
        if !query.isEmpty { query = "" }
    }

    // MARK: Recent search storage (per account: one account's searches are not another's)

    private func recentKey() -> String {
        "perch.search.recent." + (app.activeAccountId ?? "none")
    }

    private func loadRecent() {
        recent = UserDefaults.standard.stringArray(forKey: recentKey()) ?? []
    }

    private func remember(_ text: String) {
        let key = recentKey()
        var items = UserDefaults.standard.stringArray(forKey: key) ?? []
        items.removeAll { $0.caseInsensitiveCompare(text) == .orderedSame }
        items.insert(text, at: 0)
        if items.count > 10 { items = Array(items.prefix(10)) }
        UserDefaults.standard.set(items, forKey: key)
        recent = items
    }

    private func removeRecent(_ text: String) {
        let key = recentKey()
        var items = UserDefaults.standard.stringArray(forKey: key) ?? []
        items.removeAll { $0 == text }
        UserDefaults.standard.set(items, forKey: key)
        recent = items
    }

    private func clearRecent() {
        UserDefaults.standard.removeObject(forKey: recentKey())
        recent = []
    }
}
