import Combine
import SwiftUI
import UserNotifications
import WatchKit
import XKit

@main
struct PerchWatchApp: App {
    @WKApplicationDelegateAdaptor(PerchWatchDelegate.self) private var delegate
    @StateObject private var app = AppModel.shared
    @StateObject private var sync = WatchSync.shared
    @State private var showIntro = LaunchIntro.shouldShow
    @Environment(\.scenePhase) private var scenePhase

    init() {
        PerchSettings.registerDefaults()
        OfflineCache.removeLegacyFiles()
        // Cached threads/profiles belong to the session that fetched them.
        // Cached threads/profiles belong to the session that fetched them. (The
        // complication follows the login state by itself: ComplicationPublisher.)
        // Read the saved index now, not on the first feed row that asks for a local photo
        // (a file read + JSON decode in the middle of a frame).
        _ = SavedStore.shared
        // Logout clears the cached threads/profiles (they carry the account's like/follow
        // state). Saved posts and the image cache stay: the user decided (2026-11-18)
        // that downloads they made on purpose survive a logout.
        AppModel.shared.onLogout = {
            OfflineCache.clear()
            VideoStore.shared.clear()
            UnreadAlerts.clear()
            RecentSearches.clear()
        }
        // Cached threads/profiles are per account; a removed account's go with it.
        AppModel.shared.onActiveAccountChange = { OfflineCache.setNamespace($0) }
        AppModel.shared.onAccountRemoved = { OfflineCache.clear(accountId: $0); VideoStore.shared.clear(); RecentSearches.clear($0) }
        // Until X answers, the count the face already shows.
        AppModel.shared.storedUnread = { id in
            guard PerchSettings.isOn(PerchSettings.checkNotifications),
                  let shown = AppGroup.loadSnapshot(), shown.account == id else { return 0 }
            return shown.unread
        }
        ComplicationPublisher.start()
        UNUserNotificationCenter.current().delegate = UnreadAlertsDelegate.shared
        WatchSync.shared.start()
        #if DEBUG
        // Screenshot harness: install the fixture session in the same main-actor turn
        // that created AppModel, so its first reloadState() (a queued Task) sees it.
        PerchDebug.install()
        #endif
    }

    /// The app's root view. The screenshot harness hook lives in
    /// `PerchWatch/Debug`, which Release builds do not compile, so it must stay
    /// behind `#if DEBUG` here.
    @ViewBuilder
    private var root: some View {
        #if DEBUG
        WatchRootView()
            .perchDebugScreens()
            .environmentObject(app)
            .environmentObject(app.posts)
            .environmentObject(sync)
        #else
        WatchRootView()
            .environmentObject(app)
            .environmentObject(app.posts)
            .environmentObject(sync)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                root

                if showIntro {
                    LaunchIntroView(visible: $showIntro)
                        .zIndex(2)
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            SavedBackground.appIsActive(phase == .active)
            if phase != .active { SavedStore.shared.handOver() }
            switch phase {
            case .active:
                BackgroundRefresh.scheduleSoon()
                Task {
                    // Started before the first unlock, the logins could not be read then.
                    if !app.isLoggedIn { await app.reloadState() }
                    if app.viewer == nil { app.recheckViewer() }
                    await app.refreshBadge()
                }
                Task { await app.posts.flush(client: app.client) }
                SavedStore.shared.resumeIncomplete()
                SavedSender.shared.resume()
            // The decoded images stay: clearing them on every wrist-down made the feed
            // blink grey on every wrist-up. The cache is bounded (24 MB) and NSCache
            // empties itself under memory pressure.
            default: break
            }
        }

    }
}

struct WatchRootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var presenter = MediaPresenter.shared
    /// The pager's page lives here so the toolbar item can stay the same view across
    /// push/pop (a per-screen leading item is torn down mid-pop, which is what made the
    /// departing screen flash the system back and the icon jump a few points).
    @StateObject private var pager = PagerControl()
    /// The navigation state, owned by the root: a screen is "on top" (and may
    /// own the crown) exactly while it is the last element of this path.
    @StateObject private var nav = Navigator()
    @ObservedObject private var launchTarget = LaunchTarget.shared
    /// Held, not observed: only `ScreenGlow` redraws when loading starts or stops.
    @State private var glow = LoadingGlow()

    /// Waits for the session: a cold start from the watch face gets here before it is read.
    private func openRequestedScreen() {
        guard app.canBrowse else { return }
        if launchTarget.openNotifications {
            launchTarget.openNotifications = false
            if nav.path.last != .notifications { nav.path = [.notifications] }
            // Left open there, the list was already loaded: it has to be asked again.
            launchTarget.newNotifications.send()
        }
        if let id = launchTarget.openSavedPost {
            launchTarget.openSavedPost = nil
            nav.path = SavedStore.shared.isSaved(id) ? [.saved, .savedPost(id)] : [.saved]
        }
        if let feed = launchTarget.openFeed {
            launchTarget.openFeed = nil
            nav.path = []
            pager.go(feed.kind == .following ? 2 : 1)
            guard let id = feed.post else {
                // The icon stands for the newest posts, not for the old place.
                launchTarget.toTop.send(feed.kind)
                return
            }
            // The post the face showed is in that feed's offline copy; else X has it.
            let scope = app.homeCacheScope(feed.kind)
            Task {
                let tweet = await TimelineDiskCache.loadAsync(scope).displayTweets.first { $0.id == id }
                guard nav.path.isEmpty else { return }
                nav.path = [tweet.map { Route.post(IdentifiedRoute($0)) } ?? Route.postId(id)]
            }
        }
    }

    var body: some View {
        ZStack {
            if app.canBrowse {
                NavigationStack(path: $nav.path) {
                    // The root's leading item lives in a wrapper whose body does NOT
                    // depend on `nav.path`: the item's host view is the same view across
                    // a push and a pop, so watchOS is not asked to tear one item down
                    // and insert another while the stack animates.
                    PagerChrome(control: pager) {
                        RootPager(rootActive: nav.path.isEmpty, mediaOpen: presenter.target != nil, control: pager)
                    }
                    .navigationDestination(for: Route.self) { route in
                        // No custom back item: half of this page's history was spent
                        // replacing watchOS' chevron so it could act on touch-down, and
                        // the replacement is what the pop animates from the wrong slot.
                        // The system chevron stays visible; `BackCornerTap` (below) is
                        // the 56×56 touch-down target on top of it, so the control still
                        // works while the list is decelerating.
                        RouteView(route: route, nav: nav)
                    }
                }
                .holdsStill(under: presenter.target)
            } else {
                NavigationStack { OnboardingView() }
            }
            // The loading rim: one layer on the glass, above every push, pop and page swipe
            // and below the media viewer.
            ScreenGlow(glow: glow)
                .zIndex(1)
            // Between the menu button and the clock, where there is nothing to cover.
            if app.canBrowse {
                FeedNamePill(page: pager.page)
                    .offset(x: -4)
                    .padding(.top, 23)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .zIndex(1)
            }
            // Media is an overlay, not a cover: a watchOS cover is always opaque, so
            // the swipe-down could never reveal the feed. The viewer's own background
            // fades from black to clear while it is dragged (and back on release).
            if app.canBrowse, let target = presenter.target, !target.inSheet, !target.hasVideo {
                MediaViewer(target: target, onClose: { presenter.close() }, inCover: true)
                    .zIndex(2)
                    .transition(.opacity)
            }

        }
        // watchOS swallows the first tap while a list is still decelerating, and the
        // system back chevron sits under the scrolling content: a tap there did nothing
        // until the list stopped. This overlay is above the scroll view, so its tap
        // lands immediately (with a short guard against a double pop).
        .overlay(alignment: .topLeading) {
            if app.canBrowse, !nav.path.isEmpty, presenter.target == nil {
                BackCornerTap { nav.back() }
            }
        }
        // A sheet's own onDisappear can be missed; a stale depth kills the viewer.
        .onChange(of: nav.path) { _, path in
            if path.isEmpty { presenter.resetSheetDepth() }
        }
        // Device diagnostics: what the leading item's frame really is after a pop.
        .onChange(of: nav.path.count) { _, count in
            guard count == 0 else { return }
            Task {
                try? await Task.sleep(nanoseconds: 800_000_000)
                ChromeTrace.settled(pathCount: count)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, nav.path.isEmpty { presenter.resetSheetDepth() }
        }
        // A video needs a real presentation: dismissing it is what hands the Digital
        // Crown back to the feed (S14 measured dead after an overlay close; S12 passes
        // for photos). Photos and GIFs stay an overlay so the swipe-down can reveal the
        // feed through the viewer's fading background.
        .mediaCover(inSheet: false)
        // One app-wide notice for a dead session (X answered 401) instead of an error
        // on every screen; it goes away by itself when the iPhone sends new cookies.
        .overlay(alignment: .bottom) {
            if app.canBrowse, app.sessionExpired, presenter.target == nil {
                SessionExpiredBanner()
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if nav.path.isEmpty, presenter.target == nil, ProvisioningInfo.isUrgent(),
                      let reminder = ProvisioningInfo.reminder() {
                Label(reminder, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .glassPlatter(Capsule(), interactive: false)
                    .allowsHitTesting(false)
            }
        }
        .environment(\.loadingGlow, glow)
        .onReceive(app.posts.notices) { glow.status.say($0) }
        .animation(.easeInOut(duration: 0.2), value: app.sessionExpired)
        .onOpenURL { url in
            launchTarget.handle(url)
        }
        #if DEBUG
        // UI tests cannot tap a watch face: `-PerchLink <url> -PerchLinkAfter <seconds>`.
        .task {
            let defaults = UserDefaults.standard
            guard let link = defaults.string(forKey: "PerchLink").flatMap(URL.init(string:)) else { return }
            try? await Task.sleep(for: .seconds(defaults.double(forKey: "PerchLinkAfter")))
            launchTarget.handle(link)
        }
        #endif
        .onChange(of: launchTarget.openNotifications, initial: true) { _, _ in openRequestedScreen() }
        .onChange(of: launchTarget.openFeed, initial: true) { _, _ in openRequestedScreen() }
        .onChange(of: launchTarget.openSavedPost, initial: true) { _, _ in openRequestedScreen() }
        // Logout: do not restore the old stack when the next session appears.
        .onChange(of: app.canBrowse) { _, canBrowse in
            if !canBrowse {
                nav.path = []
                pager.reset()
            }
            openRequestedScreen()
        }
        // A synced account switch must not leave a pushed post/profile from the
        // previous account (its flags and follow state would be the old account's).
        .onChange(of: app.activeAccountId) { _, _ in
            if app.canBrowse { nav.path = [] }
        }
    }
}

/// Settings > Display > Colour, for switches and sliders. Never around a toolbar or a
/// sheet: a tint fills the round toolbar buttons, symbol and all.
struct AccentTint: ViewModifier {
    @AppStorage(PerchSettings.accent) private var accentRaw = AccentChoice.blue.rawValue

    func body(content: Content) -> some View {
        content.tint((AccentChoice(rawValue: accentRaw) ?? .blue).color)
    }
}

/// The top-left corner where watchOS draws the back chevron, as a tap target that
/// works while the list below is still moving.
struct BackCornerTap: View {
    let action: () -> Void
    @State private var last = Date.distantPast

    var body: some View {
        Color.clear
            // The button is 35 pt at (15, 18); posts start at 68 pt on 46 mm.
            .frame(width: 56, height: 56)
            .contentShape(Rectangle())
            // Touch-DOWN, not a tap: while a list is decelerating watchOS spends the
            // first touch stopping the scroll, so the tap-up never reaches a control.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard abs(value.translation.width) < 10,
                              abs(value.translation.height) < 10 else { return }
                        let now = Date()
                        guard now.timeIntervalSince(last) > 0.6 else { return }
                        last = now
                        action()
                    }
            )
            .accessibilityHidden(true)
            // From the corner of the *display*: inside the safe area it started 80 pt down,
            // under the button, over the author's picture. Tapping that went back
            // (owner, 2026-12-20; S31).
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ignoresSafeArea()
    }
}

/// Where a tap outside the app (the complication, an alert) wants to land.
@MainActor
final class LaunchTarget: ObservableObject {
    static let shared = LaunchTarget()
    @Published var openNotifications = false
    /// A feed's complication was tapped, on this post (nil = just the feed).
    struct Feed: Equatable { var kind: HomeKind; var post: String? }
    @Published var openFeed: Feed?
    /// This feed is asked to show its newest posts (a tap on its icon on the watch face).
    let toTop = PassthroughSubject<HomeKind, Never>()
    /// The notifications list is asked to show what is new.
    let newNotifications = PassthroughSubject<Void, Never>()
    /// Goes up with every request: whatever covers the screen asked for closes itself.
    @Published private(set) var requests = 0

    func showNotifications() {
        requests += 1
        openNotifications = true
    }

    /// The alert about a finished video was tapped.
    @Published var openSavedPost: String?
    func showSaved(_ id: String) {
        requests += 1
        openSavedPost = id
    }

    /// `perch://notifications`, `perch://feed/<forYou|following>[/<post id>]`.
    func handle(_ url: URL) {
        guard url.scheme == "perch" else { return }
        if url.host == "notifications" { showNotifications() }
        if url.host == "feed" {
            let parts = url.pathComponents.filter { $0 != "/" }
            guard let kind = parts.first.flatMap(HomeKind.init(rawValue:)) else { return }
            requests += 1
            openFeed = Feed(kind: kind, post: parts.count > 1 ? parts[1] : nil)
        }
    }
}

/// The pushed-screen stack. `back()` asks watchOS for its own way back (the top page's
/// `dismiss`): the page slides away with the one below behind it. Taking the route out of the
/// path instead makes the page vanish at once and the one below fade in over black (filmed
/// with SHOT12, 2026-12-24).
@MainActor
final class Navigator: ObservableObject {
    @Published var path: [Route] = [] {
        didSet { leaving = nil }
    }
    /// The pushed pages on screen, the top one last (`RouteView`).
    private var pages: [(id: UUID, close: () -> Void)] = []
    /// A way back that has begun: a second one meanwhile would hit the page below.
    private var leaving: UUID?

    func back() {
        guard !path.isEmpty, leaving == nil else { return }
        guard let top = pages.last else { path.removeLast(); return }
        let this = UUID()
        leaving = this
        top.close()
        // Never stuck on a page: if watchOS did not take it away, the path does. Well after
        // the animation, or a slow one would cost two pages.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, self.leaving == this else { return }
            self.leaving = nil
            if !self.path.isEmpty { self.path.removeLast() }
        }
    }

    func appeared(_ id: UUID, close: @escaping () -> Void) {
        pages.removeAll { $0.id == id }
        pages.append((id, close))
    }

    func disappeared(_ id: UUID) { pages.removeAll { $0.id == id } }
}

/// "Your X session expired": asks the iPhone for fresh cookies (it already did once
/// automatically when the 401 arrived). The Watch never deletes the session itself.
struct SessionExpiredBanner: View {
    @EnvironmentObject private var app: AppModel
    @State private var requested = false

    var body: some View {
        Button {
            app.sync?.syncNow()
            requested = true
        } label: {
            VStack(spacing: 1) {
                Label("X signed you out", systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.system(size: 13, weight: .semibold))
                Text(requested ? "Asked your iPhone…" : "Open Perch on your iPhone")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .glassPlatter(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .padding(.bottom, 2)
        .accessibilityHint("Asks your iPhone to send your X session again")
    }
}

/// Three pages: Menu (0) · For You (1) · Following (2), starting on For You.
/// Swiping right on For You reveals the menu, swiping left reveals Following;
/// the hamburger button animates to the menu. Every page shares the root
/// `NavigationStack`, so menu entries push over whichever page is showing.
/// The toolbar lives here so the pages never contribute one themselves.
///
/// The pager is the system's `TabView(.page)` (crown fix, 2026-11-18). The hand-rolled
/// offset pager it replaces kept three live scroll views side by side with the
/// off-screen two `.disabled`; watchOS then routed the Digital Crown nowhere every
/// time a feed became the visible list again (page swipe, toolbar button, pop, sheet
/// dismissal) until a finger touched it. Measured in the simulator by
/// `PerchWatchUITests/CrownRoutingTests.swift`; see `docs/crown/PHASE2-REPORT.md`.
/// The system pager hands the crown to the page on screen by itself, so there is no
/// focus code here (explicit focus on a scroll view suppresses that routing).
/// The root pager's page, shared with the stack-level toolbar item.
@MainActor
final class PagerControl: ObservableObject {
    @Published var page = 1
    var lastFeed = 1
    /// Somebody already chose a page (a complication, before the pager appeared).
    private(set) var wasMoved = false

    func go(_ target: Int) {
        wasMoved = true
        guard target != page else { return }
        withAnimation(.easeInOut(duration: 0.2)) { page = target }
    }

    func toggle() {
        if page == 0 { go(lastFeed) } else { go(0) }
    }

    /// After a logout (done from the menu page) the next login starts on the chosen feed.
    func reset() {
        wasMoved = false
        page = 1
        lastFeed = 1
    }
}

/// Hosts the root's leading toolbar item. Its body depends only on the pager control,
/// never on `nav.path`, so a push or a pop does not rebuild the item's host view. The
/// old placement (inside `RootPager`, which takes `rootActive`) rebuilt it on exactly
/// the two occasions where watchOS is animating the stack.
struct PagerChrome<Content: View>: View {
    @ObservedObject var control: PagerControl
    @ViewBuilder var content: Content

    var body: some View {
        content
            // No title on the feeds or the menu (owner, 2026-12-20: the feed stays clear);
            // `FeedNamePill` says which feed this is on arrival.
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // No button style, font, frame or background: watchOS then draws the
                    // same circle it gives its own back button, on every watchOS version.
                    // A hand-drawn copy went stale on watchOS 27, and `.bordered` came
                    // out as a vertical pill.
                    Button(action: { control.toggle() }) {
                        // Both symbols stay laid out: a ternary swapped their different
                        // widths inside the page animation and the item snapped.
                        ZStack {
                            Image(systemName: "line.3.horizontal").opacity(control.page == 0 ? 0 : 1)
                            Image(systemName: "chevron.left").opacity(control.page == 0 ? 1 : 0)
                        }
                    }
                    .overlay(alignment: .topTrailing) { UnreadDot(show: control.page != 0) }
                    .animation(nil, value: control.page)
                    .accessibilityLabel(control.page == 0 ? "Back to feed" : "Menu")
                    .modifier(UnreadValue(show: control.page != 0))
                    .accessibilityIdentifier("chrome.menuToggle")
                    .onAppear { ChromeTrace.itemAppeared(control.page) }
                    .onDisappear { ChromeTrace.itemDisappeared() }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        ChromeTrace.itemFrame($0)
                    }
                }
            }
    }
}

/// The dot, for VoiceOver.
private struct UnreadValue: ViewModifier {
    let show: Bool
    @EnvironmentObject private var app: AppModel

    func body(content: Content) -> some View {
        content.accessibilityValue(show && app.badge.notifications > 0 ? "\(app.badge.notifications) unread" : "")
    }
}

/// Unread notifications, on the button that leads to them. Its own view: the toolbar
/// item around it must not be rebuilt when the app state changes.
private struct UnreadDot: View {
    let show: Bool
    @EnvironmentObject private var app: AppModel

    var body: some View {
        if show, app.badge.notifications > 0 {
            Circle()
                .fill(Color.red)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
        }
    }
}

/// Device diagnostics for the leading item (the pop jump only happens on watchOS 27;
/// the 26.5 simulator is stable, so the device has to report). Every line lands in the
/// app's Request log (Settings → Request log), where the owner can read it without a
/// Mac. Deliberately tiny: an appear/disappear line, and one line per pop with the
/// final frame.
@MainActor
enum ChromeTrace {
    private static var lastFrame: CGRect = .zero
    private static var appearances = 0

    static func itemAppeared(_ page: Int) {
        appearances += 1
        write("menu item appeared (page \(page), appearance \(appearances))")
    }

    static func itemDisappeared() {
        write("menu item disappeared")
    }

    /// Called on every geometry change: keeps the last frame, logs nothing per frame.
    static func itemFrame(_ frame: CGRect) {
        lastFrame = frame
    }

    static func settled(pathCount: Int) {
        write(String(format: "pop settled: path %d, item x=%.1f y=%.1f w=%.1f h=%.1f, appearances %d",
                     pathCount, lastFrame.minX, lastFrame.minY,
                     lastFrame.width, lastFrame.height, appearances))
    }

    private static func write(_ text: String) {
        Task { await RequestLog.shared.record(method: "ui", url: nil, status: nil,
                                              durationMs: 0, note: text) }
    }
}

/// Says which feed the reader just arrived on (a swipe, the menu), then goes away. Same
/// look as `RefreshStatus`, same names and symbols as the menu rows. Its state is its own:
/// showing or hiding it must not rebuild the pager.
private struct FeedNamePill: View {
    let page: Int
    /// The feed being announced; nil = hidden.
    @State private var shown: Int?
    @State private var hideTask: Task<Void, Never>?
    @ObservedObject private var activity = FeedActivity.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A ZStack (not a bare `if`) so the observer stays alive while the pill is hidden.
        ZStack(alignment: .top) {
            if let shown {
                Text(shown == 2 ? "Following" : "For You")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassPlatter(Capsule(), interactive: false)
                    .id(shown)
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.85, anchor: .top).combined(with: .opacity))
                    // Gone in a second: announced instead (below).
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: page) { _, page in announce(page) }
        // Opening the app is an arrival too, once the intro has made way for the feed.
        .onChange(of: activity.firstContentReady, initial: true) { _, _ in announce(page) }
    }

    private func announce(_ page: Int) {
        guard activity.firstContentReady else { return }
        hideTask?.cancel()
        guard page != 0, PerchSettings.isOn(PerchSettings.feedPopup) else {
            withAnimation(.easeOut(duration: 0.15)) { shown = nil }
            return
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { shown = page }
        AccessibilityNotification.Announcement(page == 2 ? "Following" : "For You").post()
        hideTask = Task {
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { shown = nil }
        }
    }
}

struct RootPager: View {
    /// False while a detail screen is pushed.
    var rootActive = true
    /// A photo or video lies over everything. A value, not a subscription made in `body`: that one was
    /// made anew in the very moment the photo closed, and never heard of it (S39).
    var mediaOpen = false
    @ObservedObject var control: PagerControl
    @EnvironmentObject private var app: AppModel
    @AppStorage(PerchSettings.homeKind) private var kindRaw = HomeKind.forYou.rawValue
    @AppStorage(PerchSettings.autoRefreshOnOpen) private var autoRefreshOnOpen = true

    /// The two feeds' lists live here (not in the pages): one refresh covers both and the
    /// edge glow reports both.
    @StateObject private var forYou = PagedList<TimelineItem>(maxItems: 200, fetch: { _ in ([], nil, nil) })
    @StateObject private var following = PagedList<TimelineItem>(maxItems: 200, fetch: { _ in ([], nil, nil) })
    @State private var didStart = false
    /// Each feed's reading place, kept here so it outlives the pages.
    @State private var forYouPlace = FeedPlace()
    @State private var followingPlace = FeedPlace()
    /// Owned here (not by the pages): both feeds are configured at launch, before the
    /// pager has built a page for the off-screen one.
    @State private var forYouVisibility = PageVisibility()
    @State private var followingVisibility = PageVisibility()
    @Environment(\.scenePhase) private var scenePhase

    /// Coming back to a feed older than this brings the newer posts.
    private static let staleAfter: TimeInterval = {
        #if DEBUG
        let test = UserDefaults.standard.double(forKey: "PerchStaleAfter")
        if test > 0 { return test }
        #endif
        return 120
    }()
    /// The app was left (not just the wrist lowered) since it was last on screen.
    @State private var wasLeft = false

    var body: some View {
        TabView(selection: $control.page) {
            MenuView(onPick: { kind in goFeed(kind) })
                .tag(0)
            HomeView(kind: .forYou, isActive: rootActive && control.page == 1,
                     // Not under a reader who is further down in it (owner, 2026-12-20).
                     refreshOther: { if followingPlace.atTop { await following.refreshNewer() } },
                     list: forYou, place: forYouPlace, visibility: forYouVisibility)
                .tag(1)
            HomeView(kind: .following, isActive: rootActive && control.page == 2,
                     refreshOther: { if forYouPlace.atTop { await forYou.refreshNewer() } },
                     list: following, place: followingPlace, visibility: followingVisibility)
                .tag(2)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(Color.black)
        // Reported for the whole pager (not per page), so a refresh that is still running
        // stays visible after swiping to the other feed or the menu.
        // The other feed's refresh runs quietly.
        .reportsRefresh(forYou, isShown: !showsFollowing)
        .reportsRefresh(following, isShown: showsFollowing)
        .onAppear {
            // Only once: re-assigning the page every time the root comes back
            // from a pushed screen made the pager flash while it settled.
            guard !didStart else { return }
            didStart = true
            // Settings > Feed > "Start on"; For You unless the reader chose otherwise.
            let choice = StartFeed(rawValue: UserDefaults.standard.string(forKey: PerchSettings.startFeed) ?? "") ?? .forYou
            let following = choice == .following || (choice == .last && kindRaw == HomeKind.following.rawValue)
            // Unless a complication already asked for a feed.
            if !control.wasMoved { control.page = following ? 2 : 1 }
            control.lastFeed = control.page == 2 ? 2 : 1
            kindRaw = (control.lastFeed == 2 ? HomeKind.following : .forYou).rawValue
            syncVisibility()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { wasLeft = true }
            if phase == .active { refreshIfStale() }
        }
        // Another account's feeds begin at their newest posts (owner, 2026-12-20).
        .onChange(of: app.activeAccountId) { _, _ in
            forYouPlace.startAtTop()
            followingPlace.startAtTop()
        }
        // The icon of a feed on the watch face stands for its newest posts.
        .onReceive(LaunchTarget.shared.toTop) { kind in
            let (list, place) = feed(kind)
            place.startAtTop()
            guard autoRefreshOnOpen, !app.sessionExpired, canRefresh(list) else { return }
            Task { await list.refreshNewer() }
        }
        .onChange(of: rootActive) { _, active in
            syncVisibility()
            // Entered on an open post or photo: the feeds get their turn on the way back.
            if active, wasLeft { refreshIfStale() }
        }
        // The same for a photo or video, and for a session that was over: the turn stayed
        // open, and a wrist raise much later took the reader's place away.
        .onChange(of: mediaOpen) { _, open in
            if !open, wasLeft { refreshIfStale() }
        }
        .onChange(of: app.sessionExpired) { _, expired in
            if !expired, wasLeft { refreshIfStale() }
        }
        // The pager builds a page only when it is first selected, so without this the
        // off-screen feed had no real fetch and was only refreshed on arrival. Start
        // both, the one on screen first (the system pager is left untouched).
        .task(id: "\(app.isLoggedIn)-\(app.activeAccountId ?? "none")") {
            guard app.canBrowse else { return }
            let first: HomeKind = kindRaw == HomeKind.following.rawValue ? .following : .forYou
            await startFeed(first)
            await startFeed(first == .forYou ? .following : .forYou)
        }
        // The page is the source of truth for the swipe; the stored kind follows
        // it so the menu checkmark, background refresh and account switch agree.
        .onChange(of: control.page) { _, value in
            syncVisibility()
            guard value != 0 else { return }
            control.lastFeed = value
            let kind = value == 2 ? HomeKind.following : HomeKind.forYou
            if kindRaw != kind.rawValue { kindRaw = kind.rawValue }
        }
        // And a kind change from elsewhere (menu row, account switch) moves the pager.
        .onChange(of: kindRaw) { _, value in
            guard control.page != 0 else { return }
            let target = value == HomeKind.following.rawValue ? 2 : 1
            if control.page != target { control.go(target) }
        }
    }

    private var showsFollowing: Bool { control.page == 0 ? control.lastFeed == 2 : control.page == 2 }

    /// Which feed is on screen, decided here: a page that was never built cannot say so.
    private func syncVisibility() {
        forYouVisibility.isActive = rootActive && control.page == 1
        followingVisibility.isActive = rootActive && control.page == 2
    }

    private func feed(_ kind: HomeKind) -> (list: PagedList<TimelineItem>, place: FeedPlace) {
        kind == .following ? (following, followingPlace) : (forYou, forYouPlace)
    }

    private func canRefresh(_ list: PagedList<TimelineItem>) -> Bool {
        guard list.hasLoadedFirstPage, !list.isFetching else { return false }
        // `abs`: after the clock was set back, "in the future" is not "just now".
        return abs(list.lastUpdated?.timeIntervalSinceNow ?? -.infinity) >= Self.staleAfter
    }

    /// Only when "Refresh when opening the app" is on. The app was opened again: both feeds
    /// get their newer posts and begin at the top (owner, 2026-12-20). Only the wrist was
    /// lowered and raised: the feed on screen, and only if its reader is at the top.
    private func refreshIfStale() {
        guard autoRefreshOnOpen, rootActive, app.canBrowse, !app.sessionExpired,
              !mediaOpen, MediaPresenter.shared.target == nil else { return }
        let entered = wasLeft
        wasLeft = false
        let shown = feed(control.lastFeed == 2 ? .following : .forYou)
        guard entered else {
            guard control.page != 0, shown.place.atTop, canRefresh(shown.list) else { return }
            Task { await shown.list.refreshNewer() }
            return
        }
        // The one the reader looks at first.
        let stale = [shown, feed(control.lastFeed == 2 ? .forYou : .following)].filter { canRefresh($0.list) }
        stale.forEach { $0.place.startAtTop() }
        Task {
            for feed in stale where !feed.list.isFetching {
                // The second one waits for the first: its reader may be on their way by then.
                guard feed.place.atTop || feed.place.owesTop || feed.list === shown.list else { continue }
                await feed.list.refreshNewer()
            }
        }
    }

    /// Configure/seed/start one feed from here (the same steps HomeView's task runs).
    private func startFeed(_ kind: HomeKind) async {
        let list = kind == .forYou ? forYou : following
        let place = kind == .forYou ? forYouPlace : followingPlace
        let visibility = kind == .forYou ? forYouVisibility : followingVisibility
        let key = HomeFeedSetup.key(kind, loggedIn: app.isLoggedIn, accountId: app.activeAccountId)
        let setup = HomeFeedSetup(kind: kind, list: list, place: place,
                                  visibility: visibility, key: key)
        let scope = app.homeCacheScope(kind)
        setup.configure(client: app.client, scope: scope)
        await setup.seedFromDisk(scope)
        await setup.start(client: app.client, posts: app.posts,
                          autoRefreshOnOpen: autoRefreshOnOpen)
    }

    private func goFeed(_ kind: HomeKind) {
        kindRaw = kind.rawValue
        control.go(kind == .following ? 2 : 1)
    }
}

/// Resolves `Route` values to screens. Screens for later milestones fall back to
/// a placeholder.
struct RouteView: View {
    let route: Route
    /// The stack it was pushed on.
    var nav: Navigator? = nil
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var id = UUID()

    var body: some View {
        screen
            .environment(\.popScreen, nav.map { nav in { nav.back() } })
            .onAppear { nav?.appeared(id) { dismiss() } }
            .onDisappear { nav?.disappeared(id) }
    }

    @ViewBuilder
    private var screen: some View {
        switch route {
        case .post(let route):
            PostDetailView(tweet: route.value)
        case .postId(let id):
            PostByIDView(id: id)
        case .user(let screenName):
            ProfileScreen(target: ProfileTarget(screenName: screenName))
        case .userId(let id):
            ProfileScreen(target: ProfileTarget(userId: id))
        case .userFeed(let route):
            UserFeedView(user: route.value)
        case .profileMe:
            if let id = app.activeAccount?.user?.id ?? app.viewer?.id {
                ProfileScreen(target: ProfileTarget(userId: id))
            } else {
                ErrorStateView(error: app.viewerError ?? .network("Your profile hasn't loaded yet.")) {
                    await app.reloadState()
                }
                .swipeBack()
            }
        case .notifications:
            NotificationsView()
        case .likes:
            TimelineListView(kind: .likes, title: "Likes")
        case .bookmarks:
            TimelineListView(kind: .bookmarks, title: "Bookmarks")
        case .saved:
            SavedView()
        case .savedPost(let id):
            SavedDetailView(id: id)
        case .playlist:
            PlaylistView()
        case .search:
            SearchView()
        case .settings:
            WatchSettingsView()
        case .settingsPage(let page):
            SettingsPageView(page: page)
        case .debugLog:
            DebugLogView().swipeBack()
        case .playbackLog:
            PlaybackLogView().swipeBack()
        }
    }
}

struct OnboardingView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var sync: WatchSync

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "bird.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.tint)
                Text("Perch").font(.title3.bold())
                Text("Open Perch on your iPhone and log in. Your session is sent to the Watch automatically.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                Button {
                    sync.syncNow()
                } label: {
                    Label("Sync from iPhone", systemImage: "iphone.and.arrow.forward")
                        .glassWideButton(tint: AccentChoice.current.color)
                }
                .buttonStyle(.swipeSafe)
                Text(sync.statusText).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 4)
        }
        .screenTitle("Welcome")
    }
}

/// Background app refresh (~every 30 min, watchOS decides): feed cache, badge and
/// complication. See BackgroundRefresh.swift.
final class PerchWatchDelegate: NSObject, WKApplicationDelegate {
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let refresh = task as? WKApplicationRefreshBackgroundTask {
                Task { @MainActor in
                    // Exactly one completion, whichever comes first: finishing, or the
                    // system calling time (not answering that gets the app killed).
                    let done = Once { refresh.setTaskCompletedWithSnapshot(false) }
                    refresh.expirationHandler = {
                        Task { @MainActor in
                            BackgroundRefresh.expire()
                            await BackgroundRefresh.publishWhatArrived()
                            done.fire()
                        }
                    }
                    await BackgroundRefresh.handle()
                    done.fire()
                }
            } else if let delivery = task as? WKWatchConnectivityRefreshBackgroundTask {
                Task { @MainActor in
                    // The iPhone sent something while the app was not running: completing
                    // at once suspended it again before the payload was applied.
                    let done = Once { delivery.setTaskCompletedWithSnapshot(false) }
                    delivery.expirationHandler = { Task { @MainActor in done.fire() } }
                    await WatchSync.shared.drainPending()
                    done.fire()
                }
            } else if let transfer = task as? WKURLSessionRefreshBackgroundTask {
                Task { @MainActor in
                    let done = Once { transfer.setTaskCompletedWithSnapshot(false) }
                    transfer.expirationHandler = { Task { @MainActor in done.fire() } }
                    await SavedBackground.shared.wake()
                    done.fire()
                }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}
