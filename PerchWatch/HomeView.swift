import Foundation
import SwiftUI
import WatchKit
import XKit

/// One home timeline, Parrot style: pure black, no platters, big 19 pt text,
/// full-width media. Infinite scroll, pull- or crown-to-refresh, opens instantly
/// from the on-disk cache. `RootPager` shows one of these per timeline (For You,
/// Following) so swiping between them never reloads anything.
struct HomeView: View {
    let kind: HomeKind
    /// This page is the one the root pager shows (crown focus follows it).
    var isActive: Bool = true
    /// Tapping the other tab at the top switches feeds (the pager owns the page).
    var onSelect: ((HomeKind) -> Void)? = nil
    /// Refresh the other timeline too: the owner asked for one refresh to cover both.
    var refreshOther: (() async -> Void)? = nil

    @EnvironmentObject private var app: AppModel
    @AppStorage(PerchSettings.autoRefreshOnOpen) private var autoRefreshOnOpen = true

    /// Owned by `RootPager`, which also reports its refreshes to the edge glow.
    @ObservedObject var list: PagedList<TimelineItem>
    /// Where the reader was (impressions + debug evidence), owned by `RootPager`.
    let place: FeedPlace
    /// `PagedList` keeps the closures it was configured with, so they cannot read the
    /// `isActive` struct property later: this box carries the live value. Owned by
    /// `RootPager`, so both feeds can be configured before either page is built.
    let visibility: PageVisibility
    @State private var profileTarget: ProfileTarget?
    @State private var mediaTarget: MediaTarget?


    /// The top of the list: a zero-height anchor laid out before any row, so a refresh
    /// can scroll up without waiting for the new first post to exist.
    private static let topAnchor = "perch-feed-top"

    private var taskKey: String {
        HomeFeedSetup.key(kind, loggedIn: app.isLoggedIn, accountId: app.activeAccountId)
    }

    var body: some View {
        // A `ScrollViewReader` for the refresh's scroll-to-top, and the offset-based
        // `scrollPosition` binding for putting a rebuilt scroll view back exactly.
        // (The id-based `.scrollPosition(id:)` was tried before: it is rewritten by
        // the system on every scroll and re-applied on every list update, so the feed
        // jumped back to a stale post. Offsets do not go stale.)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id(Self.topAnchor)
                    timelineLabel
                    content
                }
                .padding(.horizontal, Metrics.horizontalPadding)
            }
            .background(Color.black)
            // Only the inset and viewport are needed; including the offset made this
            // run on every scrolled pixel for no reason.
            .onScrollGeometryChange(for: CGSize.self) { geo in
                CGSize(width: geo.contentInsets.top, height: geo.containerSize.height)
            } action: { _, g in
                place.topInset = g.width
                place.viewportHeight = g.height
            }
            // A Bool, so it fires twice per trip and not on every scrolled pixel.
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top < 60
            } action: { _, atTop in
                place.atTop = atTop
            }
            #if DEBUG
            .overlay(alignment: .topTrailing) {
                Text(verbatim: "place")
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("place." + (kind == .forYou ? "forYou" : "following"))
                    .accessibilityValue(placeDebug)
            }
            #endif
            // The edge glow is drawn by `ScreenGlow`, above the navigation; pulling or
            // turning the crown only triggers the refresh.
            // The status pill lives on the pager (RootPager), so it stays on screen
            // while the reader swipes between feeds; this screen only owns the
            // pull/crown gesture and the top arrow.
            .pullToRefresh(isRefreshing: list.isRefreshing, failed: list.error != nil,
                           showsIndicator: false) {
                // Like X: newer posts above the ones already loaded, never a reload.
                await list.refreshNewer()
                // One refresh refreshes both timelines (the other is off screen most
                // of the time, so this is the only refresh it would get), but this feed
                // does not wait for it: the new posts are already here.
                let other = refreshOther
                Task {
                    await app.posts.flush(client: app.client)
                    await other?()
                }
                // A refresh the reader asked for brings the new posts into view;
                // animated, and a no-op when the pull already left the list at the top.
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo(Self.topAnchor, anchor: .top)
                }
            }
            // crown-lab measurement hook (DEBUG only, a no-op in Release): publishes
            // this list's offset as `probe.feed.forYou` / `probe.feed.following`.
            .crownProbe(kind == .forYou ? "feed.forYou" : "feed.following")
            .task(id: taskKey) {
                let setup = HomeFeedSetup(kind: kind, list: list, place: place,
                                          visibility: visibility, key: taskKey)
                setup.configure(client: app.client, scope: app.homeCacheScope(kind))
                // The disk cache is read off the main thread, before the first fetch.
                setup.seed(await TimelineDiskCache.loadAsync(app.homeCacheScope(kind)),
                   savedAt: TimelineDiskCache.savedAt(app.homeCacheScope(kind)))
                await setup.start(client: app.client, posts: app.posts,
                                  autoRefreshOnOpen: autoRefreshOnOpen)
            }
            .postPresentation(profile: $profileTarget, media: $mediaTarget)
            .onChange(of: isActive, initial: true) { _, active in
                visibility.isActive = active
                // Arriving on this feed: warm what it is about to show.
                if active, !list.isEmpty {
                    // Only the posts the prefetcher will actually warm: building
                    // displayTweets over 400 items was a visible pop-time hitch.
                    let warm = Array(list.items.prefix(LinkBudget.prefetchPostCount))
                    ImageLoader.shared.prefetchFeed(warm.displayTweets)
                }
            }
        }
    }

    /// X-style tabs: both feeds named, the current one bold white with a blue bar.
    /// The first row of the list, so it scrolls away with the posts (owner,
    /// 2026-11-18: not pinned). Tapping the other name switches feeds.
    private var timelineLabel: some View {
        VStack(spacing: 2) {
            HStack(spacing: 16) {
                feedTab(.forYou, "For You")
                feedTab(.following, "Following")
            }
            // Cached posts on screen but the last refresh failed: say so, instead
            // of an error line at the very bottom of the feed nobody sees.
            if !list.isEmpty, list.error != nil, !list.isRefreshing {
                Label(offlineText, systemImage: offlineSymbol)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    private func feedTab(_ tab: HomeKind, _ title: String) -> some View {
        let current = tab == kind
        return Button {
            if !current { onSelect?(tab) }
        } label: {
            VStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: current ? .bold : .medium))
                    .foregroundStyle(current ? Color.white : Color.white.opacity(0.45))
                Capsule()
                    .fill(current ? Self.tabBlue : Color.clear)
                    .frame(width: 26, height: 3)
            }
            // Bigger tap area without moving the tabs: the visual stays 14 pt text.
            .contentShape(Rectangle().inset(by: -9))
        }
        .buttonStyle(.swipeSafe)
        .accessibilityLabel(title + " timeline")
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    /// X's own blue.
    private static let tabBlue = Color(red: 0.114, green: 0.608, blue: 0.941)

    private var offlineText: String {
        guard let e = list.error else { return "Offline · cached posts" }
        // Only a real network failure is "offline". A rate limit, an expired session or
        // a schema change used to be shown with a wifi-slash icon and the word
        // "Offline", which sent the reader looking at their connection for nothing.
        if case .network = e {
            guard let d = list.lastUpdated else { return "Offline · cached posts" }
            return "Offline · updated \(RelativeTime.ago(d))"
        }
        return e.localizedDescription
    }

    private var offlineSymbol: String {
        guard let e = list.error else { return "wifi.slash" }
        if case .network = e { return "wifi.slash" }
        return "exclamationmark.triangle"
    }

    @ViewBuilder
    private var content: some View {
        // Skeletons until the first page for this account/timeline has loaded; a seeded
        // cache (the new account's own after a switch, too) shows immediately instead.
        PagedListStatus(list: list, emptyText: "No posts yet",
                        emptyHint: "Pull down or turn the crown to refresh.",
                        loading: .postSkeletons)
            .padding(.vertical, list.phase == .empty ? 10 : 0)
        if !list.isEmpty {
            ForEach(list.items) { item in
                VStack(alignment: .leading, spacing: 0) {
                    TimelineItemRows(item: item,
                                     onOpenProfile: { profileTarget = ProfileTarget(user: $0) },
                                     onMedia: { mediaTarget = $0 })
                        .paginates(list, with: item)
                    if item.id != list.items.last?.id { PostSeparator() }
                }
                .id(item.id)
                // Impressions while scrolling (cheap): half of the row on screen counts.
                .onScrollVisibilityChange(threshold: 0.5) { visible in
                    guard visible, visibility.isActive else { return }
                    place.markSeen(item)
                }
                #if DEBUG
                // The reading place (liveTopID/depth) only feeds the DEBUG place marker
                // and the UI tests now: per-row frame callbacks were the most expensive
                // thing in the feed during a scroll.
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { frame in
                    place.rowMoved(item, frame: frame, isFirst: item.id == list.items.first?.id,
                                   active: visibility.isActive)
                }
                #endif
            }
            PagingFooter(list: list)
        }
    }

    #if DEBUG
    /// Place evidence for the place tests (refreshed on each body pass).
    private var placeDebug: String {
        "live=\(place.liveTopID ?? "-") d=\(Int(place.liveDepth)) inset=\(Int(place.topInset)) vh=\(Int(place.viewportHeight))"
    }
    #endif

}

/// One home feed's reading place and impressions, shared with `RootPager`. The
/// scroll view is never recreated: watchOS keeps each page's offset, so there is
/// nothing to restore (and rebuilding it for the crown left a black box on screen).
final class FeedPlace {
    /// The first post on screen right now (only tracked while the feed is active).
    var liveTopID: String?
    /// How far (points) the viewport top is inside the top row.
    var liveDepth: CGFloat = 0
    /// The scroll view's visible height (what "on screen" means for a row frame).
    var viewportHeight: CGFloat = 0
    /// The reader is at the top of the feed: only then may an automatic refresh put new
    /// posts above what is on screen.
    var atTop = true
    /// The scroll view's top inset (under the toolbar): where reading starts.
    var topInset: CGFloat = 0
    /// Posts the reader has had on screen in this feed (see `FeedSeen`).
    let seen = FeedSeen()

    /// Half of this row is on screen: an impression for the next home request.
    func markSeen(_ item: TimelineItem) { seen.mark(item) }

    /// One row's frame in the scroll view's visible coordinates changed.
    func rowMoved(_ item: TimelineItem, frame: CGRect, isFirst: Bool, active: Bool) {
        guard active else { return }
        let top = topInset
        let height = viewportHeight > 0 ? viewportHeight : 150
        // On screen at all: an impression (sent with the next home request).
        if frame.maxY > top + 8, frame.minY < height - 8 { seen.mark(item) }
        if frame.minY <= top + 0.5, frame.maxY > top + 0.5 {
            // This row covers the top edge of the viewport: it is the reading place.
            liveTopID = item.id
            liveDepth = top - frame.minY
        } else if isFirst, frame.minY > top + 0.5 {
            liveTopID = nil          // the top of the feed (label/anchor) is showing
            liveDepth = 0
        }
    }
    /// The account/login the shared list was configured for (`HomeView.taskKey`).
    var configuredFor: String?
    /// The account changed since the feed was first configured: the next refresh
    /// replaces the list instead of merging into it.
    var accountChanged = false
}

/// The posts a reader has seen in one home feed, kept the way x.com's web client
/// keeps them: `pending` = seen since the last home request (sent as `seenTweetIds`,
/// then cleared), `known` = every row seen this session, so a refresh never puts one
/// back on top as new. Main thread only (visibility callbacks and `MainActor.run`).
final class FeedSeen {
    private var pending: [String] = []
    private var pendingSet: Set<String> = []
    private var known: Set<String> = []
    /// Bounds: X's own tracker sends what was seen since the last request (a few
    /// dozen); `known` only has to cover a session of reading.
    private static let maxPending = 100
    private static let maxKnown = 3000

    func mark(_ item: TimelineItem) {
        // Only the first time a row is seen: it was already reported after that.
        guard known.insert(item.id).inserted else { return }
        if known.count > Self.maxKnown { known.removeAll(keepingCapacity: true); known.insert(item.id) }
        for tweet in item.tweets {
            let id = tweet.displayed.id
            guard pending.count < Self.maxPending, pendingSet.insert(id).inserted else { continue }
            pending.append(id)
        }
    }

    func wasSeen(_ item: TimelineItem) -> Bool { known.contains(item.id) }

    /// The ids for the next request; cleared, as the web client does after sending.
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

/// Whether a feed page is the one on screen, readable from closures stored earlier.
/// Off until a page is really shown: it used to start "visible", so every cold launch
/// also downloaded the images of the feed nobody had opened.
final class PageVisibility {
    var isActive = false
}

/// Launch gate for the intro animation.
@MainActor
final class FeedActivity: ObservableObject {
    static let shared = FeedActivity()

    /// The first feed has something to show (cached or fresh posts, or a
    /// finished load): the launch intro ends then, never later.
    @Published private(set) var firstContentReady = false

    func markContentReady() {
        if !firstContentReady { firstContentReady = true }
    }
}

/// Who is loading right now, for one layer of the screen (the app, or a sheet over it).
/// Screens only report; `ScreenGlow` draws. Nothing but that layer observes this, so a
/// report never re-renders a list.
final class LoadingGlow: ObservableObject {
    @Published private(set) var isOn = false
    private var sources: Set<UUID> = []

    func set(_ source: UUID, loading: Bool) {
        if loading { sources.insert(source) } else { sources.remove(source) }
        if isOn != !sources.isEmpty { isOn = !sources.isEmpty }
    }
}

private struct LoadingGlowKey: EnvironmentKey {
    static let defaultValue = LoadingGlow()
}

extension EnvironmentValues {
    /// A plain value on purpose (not an `EnvironmentObject`): reporters do not observe it.
    var loadingGlow: LoadingGlow {
        get { self[LoadingGlowKey.self] }
        set { self[LoadingGlowKey.self] = newValue }
    }
}

private struct ReportsLoading: ViewModifier {
    let loading: Bool
    @Environment(\.loadingGlow) private var glow
    @State private var source = UUID()
    /// A covered screen (something was pushed over it) does not light the rim of the
    /// screen on top, also when its own load starts or ends while it is covered.
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .onAppear { visible = true; glow.set(source, loading: loading) }
            .onDisappear { visible = false; glow.set(source, loading: false) }
            .onChange(of: loading) { _, now in if visible { glow.set(source, loading: now) } }
    }
}

extension View {
    /// This screen is fetching its first page or refreshing: light the display's rim.
    /// Loading older posts at the bottom has its own spinner.
    func reportsLoading(_ loading: Bool) -> some View { modifier(ReportsLoading(loading: loading)) }
}

/// The one place the rim is drawn: above the navigation stack, fixed to the display. Drawn
/// inside each screen it slid in and out with that screen (owner, 2026-12-20).
struct ScreenGlow: View {
    @ObservedObject var glow: LoadingGlow

    var body: some View { EdgeGlow(loading: glow.isOn) }
}

/// Corner radius of the watch display, so the glow follows the screen edge
/// instead of being clipped by the rounded corners. watchOS has no public API
/// for it and Apple publishes no figure, so this is an estimate from the screen
/// width (22%), tuned by eye on a Series 10. If the ring still touches a
/// corner on some model, raise the factor.
enum DisplayShape {
    static var cornerRadius: CGFloat {
        let w = WKInterfaceDevice.current().screenBounds.width
        return (w * 0.235).rounded()
    }
}

/// Loading look: a thin ring around the screen edge (Pigeon-style) that pulses
/// softly while a feed fetches, and is invisible otherwise. No progress text.
///
/// Drawn as one plain stroke (no full-screen blur, which is costly on the
/// Watch GPU). The loading animation lives in its own subview that is removed
/// when loading ends, so it stops for good instead of leaking a repeat-forever
/// animation into the feed's layout.
struct EdgeGlow: View {
    var loading: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One pulse (dim → bright → dim), seconds.
    private static let period: Double = 1.8

    // The pulse is computed from the clock (TimelineView), not animated:
    // a repeat-forever implicit animation also animated every layout change
    // made while it ran, which made the ring shrink and grow on a cold start.
    // Paused (no redraws at all) whenever nothing is loading.
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !loading || reduceMotion)) { context in
            GlowShape()
                .opacity(opacity(at: context.date))
        }
        // Fades in and out where it is. Scoped to the opacity: an unscoped animation also
        // animated layout, which made the ring shrink and grow on a cold start.
        .animation(.easeOut(duration: 0.25)) { $0.opacity(loading ? 1 : 0) }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func opacity(at date: Date) -> Double {
        if reduceMotion { return 0.6 }
        let phase = date.timeIntervalSinceReferenceDate
            .truncatingRemainder(dividingBy: Self.period) / Self.period
        return 0.25 + 0.55 * (0.5 - 0.5 * cos(phase * 2 * .pi))
    }
}

/// Pigeon-style edge glow: a bright rim on the display edge that fades softly
/// inwards over ~14 pt.
///
/// Built from concentric bands (each inset by one band width, with the corner
/// radius shrunk by the same amount so they stay parallel) whose opacity falls
/// off quadratically, instead of blurring a full-screen layer, which is costly
/// on the Watch GPU. `drawingGroup()` flattens the bands into one layer once,
/// so the pulse only changes that layer's opacity.
private struct GlowShape: View {
    /// Number of bands and the width of each, in points.
    private static let bands = 10
    private static let band: CGFloat = 1.4
    /// Opacity of the band next to the rim (the rim itself is fully opaque).
    private static let innerStart = 0.55

    var body: some View {
        let radius = DisplayShape.cornerRadius
        ZStack {
            ForEach(0..<Self.bands, id: \.self) { i in
                let inset = CGFloat(i) * Self.band
                RoundedRectangle(cornerRadius: max(0, radius - inset), style: .continuous)
                    .strokeBorder(Color.white.opacity(Self.opacity(band: i)),
                                  lineWidth: i == 0 ? 2 : Self.band)
                    .padding(inset)
            }
        }
        .drawingGroup()
    }

    private static func opacity(band i: Int) -> Double {
        guard i > 0 else { return 1 }
        let t = Double(i) / Double(bands)      // 0 at the rim … 1 at the inner edge
        return innerStart * (1 - t) * (1 - t)
    }
}
