import SwiftUI
import XKit

/// Search posts: the query comes from the system text input (dictation,
/// keyboard, scribble) via `TextFieldLink`; results scroll like a feed.
struct SearchView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var list = PagedList<TimelineItem>(maxItems: 150, fetch: { _ in ([], nil, nil) })
    @State private var query = ""
    @State private var product: SearchProduct = .top
    /// The last search survives leaving the screen (it used to be view state only).
    /// Per account: the last search of one account must not run as another one.
    @AppStorage("perch.search.query") private var storedQuery = ""
    @AppStorage("perch.search.account") private var storedAccount = ""
    @AppStorage("perch.search.product") private var storedProduct = SearchProduct.top.rawValue
    @State private var recent: [String] = []
    @AppStorage(PerchSettings.textScale) private var storedScale = 1.0
    private var textScale: CGFloat { CGFloat(storedScale) }
    @State private var profileTarget: ProfileTarget?
    @State private var mediaTarget: MediaTarget?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    searchField
                    if !query.isEmpty { clearButton }
                }
                .padding(.bottom, 6)
                if !query.isEmpty { productPicker }

                if query.isEmpty {
                    Text("Search posts or people on X.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, recent.isEmpty ? 20 : 6)
                    recentRows
                } else {
                    PagedListStatus(list: list, emptyText: "No results")
                }

                ForEach(list.items) { item in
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
        .pagedListChrome(list,
                         onRefresh: query.isEmpty ? nil : { await list.refresh() },
                         profile: $profileTarget, media: $mediaTarget)
        .screenTitle("Search")
        // crown-lab measurement hook (DEBUG only): `probe.search`.
        .crownProbe("search")
        .swipeBack()
        .onAppear {
            recent = RecentSearches.of(app.activeAccountId)
            guard query.isEmpty, !storedQuery.isEmpty, storedAccount == app.activeAccountId else { return }
            query = storedQuery
            product = SearchProduct(rawValue: storedProduct) ?? .top
            run()
        }
    }

    private var searchField: some View {
        TextFieldLink(prompt: Text("Search X")) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                Text(query.isEmpty ? "Search" : query)
                    .lineLimit(1)
                    .foregroundStyle(query.isEmpty ? .secondary : .primary)
                Spacer(minLength: 0)
            }
            .font(.system(size: 15))
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .glassPlatter(Capsule())
            .contentShape(Capsule())
        } onSubmit: { text in
            let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return }
            search(q)
        }
        .buttonStyle(.swipeSafe)
        .accessibilityLabel(query.isEmpty ? "Search" : "Search: \(query)")
    }

    private func search(_ q: String) {
        query = q
        storedQuery = q
        storedAccount = app.activeAccountId ?? ""
        recent = RecentSearches.add(q, for: app.activeAccountId)
        run()
    }

    /// Back to the empty screen with the last searches.
    private var clearButton: some View {
        Button {
            query = ""
            storedQuery = ""
            list.reset()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 40, height: 40)
                .glassPlatter(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.swipeSafe)
        .accessibilityLabel("Clear search")
        .accessibilityIdentifier("search.clear")
    }

    @ViewBuilder
    private var recentRows: some View {
        ForEach(recent, id: \.self) { q in
            Button { search(q) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "clock").foregroundStyle(.secondary)
                    Text(q).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 15 * textScale))
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.swipeSafe)
            .accessibilityHint("Searches again")
            PostSeparator()
        }
        if !recent.isEmpty {
            Button {
                RecentSearches.clear(app.activeAccountId)
                recent = []
            } label: {
                Text("Clear searches").glassChip(selected: false)
            }
            .buttonStyle(.swipeSafe)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .accessibilityIdentifier("search.clearRecent")
        }
    }

    private var productPicker: some View {
        HStack(spacing: 6) {
            chip(.top, "Top")
            chip(.latest, "Latest")
            chip(.people, "People")
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
    }

    private func chip(_ p: SearchProduct, _ label: String) -> some View {
        Button {
            guard product != p else { return }
            product = p
            storedProduct = p.rawValue
            run()
        } label: {
            Text(label).glassChip(selected: product == p)
        }
        .buttonStyle(.swipeSafe)
        .accessibilityAddTraits(product == p ? .isSelected : [])
    }

    private func run() {
        list.reset()
        let client = app.client
        let q = query
        let p = product
        list.fetch = { cursor in
            let page = try await client.search(q, product: p, cursor: cursor)
            return (page.items, page.bottomCursor, page.topCursor)
        }
        list.keepPicturesReady()
        list.skip = { $0.isFiller }
        Task { await list.refresh() }
    }
}

/// The last five searches of each account, on this Watch only.
@MainActor
enum RecentSearches {
    private static let key = "perch.search.recent"

    private static var all: [String: [String]] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static func of(_ account: String?) -> [String] { all[account ?? ""] ?? [] }

    @discardableResult
    static func add(_ query: String, for account: String?) -> [String] {
        let others = of(account).filter { $0.caseInsensitiveCompare(query) != .orderedSame }
        let list = Array(([query] + others).prefix(5))
        all[account ?? ""] = list
        return list
    }

    static func clear(_ account: String?) { all[account ?? ""] = nil }

    /// Logout. The last search goes too.
    static func clear() {
        for name in [key, "perch.search.query", "perch.search.account"] { UserDefaults.standard.removeObject(forKey: name) }
    }
}
