import SwiftUI
import XKit

/// A pushed screen. Identity is the id only: a like count changing must not change the
/// route while its link is on screen.
enum PhoneRoute: Hashable {
    /// `preview` is shown at once while the full thread loads.
    case post(id: String, preview: XTweet?)
    case profile(screenName: String, preview: XUser?)
    case bookmarks
    case likes
    case accounts
    case settings
    case diagnostics

    private var key: String {
        switch self {
        case .post(let id, _): return "post-" + id
        case .profile(let name, _): return "user-" + name.lowercased()
        case .bookmarks: return "bookmarks"
        case .likes: return "likes"
        case .accounts: return "accounts"
        case .settings: return "settings"
        case .diagnostics: return "diagnostics"
        }
    }

    static func == (l: Self, r: Self) -> Bool { l.key == r.key }
    func hash(into h: inout Hasher) { h.combine(key) }
}

/// Navigation state of the iPhone app: the selected tab, one path per tab, the sheet and
/// the full-screen media. Screens ask the router; they never own navigation state.
@MainActor
final class AppRouter: ObservableObject {
    enum Tab: String, Hashable, CaseIterable { case home, search, notifications, watch, you }

    enum Sheet: Identifiable {
        case login
        /// `replyTo` nil = a new post.
        case compose(replyTo: XTweet?)

        var id: String {
            switch self {
            case .login: return "login"
            case .compose(let t): return "compose-" + (t?.id ?? "new")
            }
        }
    }

    struct Gallery: Identifiable {
        let id = UUID()
        let media: [XMedia]
        let index: Int
        /// The post the media belongs to (for its actions); nil for avatars and banners.
        var tweet: XTweet?
    }

    @Published private(set) var tab: Tab = .home
    @Published private var paths: [Tab: [PhoneRoute]] = [:]
    @Published var sheet: Sheet?
    @Published var gallery: Gallery?
    /// A search asked for from outside the Search tab (a tapped hashtag).
    @Published var pendingSearch: String?
    /// Bumped when the selected tab is tapped again at its root: scroll to the top.
    @Published private(set) var scrollToTop: [Tab: Int] = [:]

    func path(_ tab: Tab) -> Binding<[PhoneRoute]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }

    /// Tapping the selected tab again goes back to its root, then to the top.
    func select(_ new: Tab) {
        guard new == tab else { tab = new; return }
        if !(paths[new] ?? []).isEmpty { paths[new] = [] }
        else { scrollToTop[new, default: 0] += 1 }
    }

    func push(_ route: PhoneRoute) {
        // A double tap must not push the same screen twice.
        guard paths[tab]?.last != route else { return }
        paths[tab, default: []].append(route)
    }

    func open(_ tweet: XTweet) {
        let t = tweet.displayed
        guard !t.isTombstone else { return }
        push(.post(id: t.id, preview: t))
    }

    func open(_ user: XUser) { push(.profile(screenName: user.screenName, preview: user)) }

    func search(_ query: String) {
        pendingSearch = query
        paths[.search] = []
        tab = .search
    }

    func show(_ media: [XMedia], at index: Int, from tweet: XTweet?) {
        guard media.indices.contains(index) else { return }
        gallery = Gallery(media: media, index: index, tweet: tweet)
    }

    /// The account changed: what is pushed belongs to the previous one.
    func resetForAccountChange() {
        paths = [:]
        gallery = nil
    }

    /// Links inside posts. Returns false for anything Perch does not show itself.
    func handle(_ url: URL) -> Bool {
        if url.scheme == "perch" {
            let value = url.pathComponents.dropFirst().joined(separator: "/")
            guard !value.isEmpty else { return false }
            switch url.host {
            case "user": push(.profile(screenName: value, preview: nil)); return true
            case "search": search(value); return true
            default: return false
            }
        }
        guard let host = url.host?.lowercased(),
              ["x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com"].contains(host)
        else { return false }
        let parts = url.pathComponents.filter { $0 != "/" }
        if parts.count >= 3, parts[1] == "status", !parts[2].isEmpty, parts[2].allSatisfy(\.isNumber) {
            push(.post(id: parts[2], preview: nil)); return true
        }
        return false
    }
}
