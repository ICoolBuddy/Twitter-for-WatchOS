import Combine
import Foundation
import SwiftUI
import WatchKit
import XKit

/// One home timeline, Parrot style: pure black, no platters, big 19 pt text,
/// full-width media. Infinite scroll, pull- or crown-to-refresh, opens instantly
/// from the on-disk cache. `RootPager` shows one of these per timeline (For You,
/// Following) so swiping between them never reloads anything.
struct HomeView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let kind: HomeKind
    /// This page is the one the root pager shows (crown focus follows it).
    var isActive: Bool = true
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
                    offlineNote
                    content
                }
                .padding(.horizontal, Metrics.horizontalPadding)
            }
            .appearsSoftly(list)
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
                if atTop { list.showWaiting() }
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
            .pullToRefresh(isRefreshing: list.isRefreshing, isPushedList: false) {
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
                // animated, and a no-op when the pull already left the list at the top. Not
                // under a reader who went on reading: the posts wait above (`holdsNewer`).
                guard place.atTop else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                    proxy.scrollTo(Self.topAnchor, anchor: .top)
                }
            }
            // crown-lab measurement hook (DEBUG only, a no-op in Release): publishes
            // this list's offset as `probe.feed.forYou` / `probe.feed.following`.
            .crownProbe(kind == .forYou ? "feed.forYou" : "feed.following")
            .task(id: taskKey) {
                let setup = HomeFeedSetup(kind: kind, list: list, place: place,
                                          visibility: visibility, key: taskKey)
                let scope = app.homeCacheScope(kind)
                setup.configure(client: app.client, scope: scope)
                await setup.seedFromDisk(scope)
                await setup.start(client: app.client, posts: app.posts,
                                  autoRefreshOnOpen: autoRefreshOnOpen)
            }
            .postPresentation(profile: $profileTarget, media: $mediaTarget)
            .onReceive(place.goToTop) { if isActive { settleAtTop(proxy) } }
            .onChange(of: isActive, initial: true) { _, active in
                visibility.isActive = active
                if active, place.owesTop { settleAtTop(proxy) }
                // Arriving on this feed: warm what it is about to show.
                if active { list.announcePosition() }
            }
        }
    }

    /// Pays what `FeedPlace.startAtTop` asked for. Again a moment later: on arrival the page
    /// may not be laid out yet, and after an account switch its posts are being replaced.
    private func settleAtTop(_ proxy: ScrollViewProxy) {
        place.owesTop = false
        proxy.scrollTo(Self.topAnchor, anchor: .top)
        Task { proxy.scrollTo(Self.topAnchor, anchor: .top) }
    }

    /// Cached posts on screen but the last refresh failed: say so, instead of an error
    /// line at the very bottom of the feed nobody sees. (The feed's name is
    /// only in `FeedNamePill`: the list starts with the first post.)
    @ViewBuilder
    private var offlineNote: some View {
        if !list.isEmpty, let error = list.error, !list.isRefreshing {
            StaleListNote(error: error, updated: list.lastUpdated)
                .padding(.top, 2)
                .padding(.bottom, 6)
        }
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
    /// The feed has to begin at its newest post the next time it is on screen. Kept, not
    /// only sent: the pager drops the page that is off screen, which would miss it.
    var owesTop = false
    let goToTop = PassthroughSubject<Void, Never>()

    func startAtTop() {
        owesTop = true
        goToTop.send()
    }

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
    /// The pull that comes before a refresh, on the same rim.
    let pull = RimPull()
    /// The pill at the bottom edge.
    let status = StatusLine()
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

/// A list's loads on the rim, and what a refresh brought on the pill.
private struct ReportsRefresh<Item: Identifiable & Hashable>: ViewModifier {
    @ObservedObject var list: PagedList<Item>
    /// False for the feed that is off screen: its refresh runs quietly.
    let isShown: Bool
    @Environment(\.loadingGlow) private var glow
    @State private var source = UUID()
    @State private var visible = false
    /// This load is on the rim; it stays there when the reader swipes to the other feed.
    @State private var lit = false

    private var busy: Bool { list.isRefreshing || list.phase == .loading }

    func body(content: Content) -> some View {
        content
            .onAppear { visible = true; update() }
            .onDisappear {
                visible = false
                lit = false
                glow.set(source, loading: false)
                glow.status.end(nil, by: source)
            }
            .onChange(of: busy) { _, _ in update() }
            .onChange(of: isShown) { _, _ in update() }
    }

    private func update() {
        if busy {
            guard visible, isShown, !lit else { return }
            lit = true
            glow.set(source, loading: true)
            // A first load has its skeletons.
            if !list.isEmpty { glow.status.begin(by: source) }
        } else if lit {
            lit = false
            glow.set(source, loading: false)
            glow.status.end(result, by: source)
        }
    }

    private var result: StatusLine.Message? {
        if let error = list.error {
            if case .network = error { return .offline }
            return .failed
        }
        return list.lastAdded.map { $0 > 0 ? .news($0) : .nothingNew }
    }
}

extension View {
    func reportsRefresh<Item: Identifiable & Hashable>(_ list: PagedList<Item>, isShown: Bool = true) -> some View {
        modifier(ReportsRefresh(list: list, isShown: isShown))
    }
}

/// The one place the rim is drawn: above the navigation stack, fixed to the display. Drawn
/// inside each screen it slid in and out with that screen (owner, 2026-12-20).
struct ScreenGlow: View {
    @ObservedObject var glow: LoadingGlow

    var body: some View {
        ZStack {
            // Under the light: the closed rim fades for a moment after the light has set off
            // and dimmed its white head (measured: a quarter darker) when drawn over it.
            PullRim(pull: glow.pull)
            EdgeGlow(loading: glow.isOn)
            RefreshStatus(status: glow.status)
        }
    }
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

/// Loading look: a light in the chosen colour runs around the edge of the screen, over a
/// faint rim, while something is fetched; invisible otherwise. No progress text.
///
/// The rim is drawn once and used as a stencil; only the gradient behind it turns (no
/// full-screen blur, which is costly on the Watch GPU).
struct EdgeGlow: View {
    var loading: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Wrist down: an even, faint line instead of a light frozen half-way.
    @Environment(\.isLuminanceReduced) private var wristDown

    @AppStorage(PerchSettings.accent) private var accentRaw = AccentChoice.blue.rawValue

    /// When this load began: the light sets off from the middle of the bottom, where the two
    /// ends of a pull (`PullRim`) have just met.
    @State private var started = Date()

    /// Once around, seconds.
    private static let period: Double = 1.5
    /// It gathers speed for this long, so it grows out of the closed rim.
    private static let runUp: Double = 0.4
    /// Turns the bright head (351 degrees into the gradient, which begins at the right and
    /// goes clockwise) to the middle of the bottom (90 degrees).
    private static let bottom: Double = 99
    /// Covers the display at every angle.
    private static let diameter: CGFloat = {
        let size = WKInterfaceDevice.current().screenBounds.size
        return (size.width * size.width + size.height * size.height).squareRoot() + 8
    }()

    // The angle is computed from the clock (TimelineView), not animated:
    // a repeat-forever implicit animation also animated every layout change
    // made while it ran, which made the ring shrink and grow on a cold start.
    // Paused (no redraws at all) whenever nothing is loading.
    var body: some View {
        let color = (AccentChoice(rawValue: accentRaw) ?? .blue).color
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !loading || reduceMotion || wristDown)) { context in
            Color.clear
                .overlay {
                    if reduceMotion || wristDown {
                        color.opacity(wristDown ? 0.3 : 0.7)
                    } else {
                        color.opacity(0.22)
                        AngularGradient(stops: Self.light(color), center: .center)
                            .frame(width: Self.diameter, height: Self.diameter)
                            .rotationEffect(.degrees(angle(at: context.date)))
                    }
                }
                .mask { GlowShape() }
        }
        // Fades in and out where it is. Scoped to the opacity: an unscoped animation also
        // animated layout, which made the ring shrink and grow on a cold start.
        // In quickly: the head has to be seen at the bottom before it leaves.
        .animation(.easeOut(duration: loading ? 0.12 : 0.25)) { $0.opacity(loading ? 1 : 0) }
        .onChange(of: loading) { _, now in if now { started = Date() } }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A long tail that ends in a bright head; it turns clockwise, head first.
    private static func light(_ color: Color) -> [Gradient.Stop] {
        [.init(color: color.opacity(0), location: 0),
         .init(color: color.opacity(0), location: 0.40),
         .init(color: color.opacity(0.55), location: 0.74),
         .init(color: color, location: 0.92),
         .init(color: .white, location: 0.975),
         .init(color: color.opacity(0), location: 1)]
    }

    private func angle(at date: Date) -> Double {
        let t = max(0, date.timeIntervalSince(started))
        let travelled = t < Self.runUp ? t * t / (2 * Self.runUp) : t - Self.runUp / 2
        return Self.bottom + (travelled / Self.period).truncatingRemainder(dividingBy: 1) * 360
    }
}

/// Pigeon-style edge glow: a bright rim on the display edge that fades softly
/// inwards over ~14 pt.
///
/// Built from concentric bands (each inset by one band width, with the corner
/// radius shrunk by the same amount so they stay parallel) whose opacity falls
/// off quadratically, instead of blurring a full-screen layer, which is costly
/// on the Watch GPU. `drawingGroup()` flattens the bands into one layer once,
/// so the light behind it can turn without redrawing them.
struct GlowShape: View {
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
