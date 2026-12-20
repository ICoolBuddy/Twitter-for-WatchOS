import Combine
import Foundation
import WatchKit
import WidgetKit
import XKit

/// Periodic background refresh + watch-face complication updates.
///
/// `PerchWatchApp` asks watchOS for a wake-up roughly every 30 minutes and
/// calls `handle()` from the app delegate. The handler asks for the next wake-up before it
/// does anything else.
enum BackgroundRefresh {
    /// Preferred interval between background runs (watchOS decides the exact time).
    static let interval: TimeInterval = 30 * 60
    /// Hard budget for the network work in one run; the system reclaims us after that.
    static let timeBudget: TimeInterval = 15

    /// Ask watchOS to wake us again in ~30 minutes.
    @MainActor
    static func schedule() {
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: Date().addingTimeInterval(interval),
            userInfo: nil
        ) { _ in }
    }

    /// Same as `schedule()`, for call sites that are not on the main actor.
    static func scheduleSoon() {
        Task { @MainActor in schedule() }
    }

    /// One background app refresh: freshen the cached timeline, the badge and
    /// the complication. Doing nothing (logged out / low power) is fine; we
    /// still reschedule.
    @MainActor
    static func handle() async {
        // First, not last: a run that is cut short (or killed) must not be the last one.
        schedule()
        let app = AppModel.shared
        // A background launch may run before AppModel's first `reloadState()`
        // Task has finished, so make sure the session/account state is loaded.
        await app.reloadState()
        guard app.canBrowse, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        await withTimeBudget { await refresh() }
    }

    @MainActor
    private static func refresh() async {
        let app = AppModel.shared
        let kind = HomeKind(rawValue: UserDefaults.standard.string(forKey: PerchSettings.homeKind) ?? "")
            ?? .following
        let scope = TimelineCacheScope.home(account: app.activeAccountId ?? "none", kind: kind)

        var newest: XTweet?
        var warm: [XTweet] = []
        if let page = try? await app.client.homeTimeline(kind, cursor: nil) {
            guard !Task.isCancelled else { return }
            // Merge above the cache: replacing it with one page used to drop every
            // page the reader had below.
            let cached = await TimelineDiskCache.loadAsync(scope)
            guard !Task.isCancelled else { return }
            var seen = Set<String>()
            let merged = (page.items.filter { !$0.isFiller } + cached)
                .filter { seen.insert($0.id).inserted }
            TimelineDiskCache.save(Array(merged.prefix(80)), scope: scope)
            let tweets = page.items.flatMap(\.tweets)
            newest = tweets.first { !$0.isTombstone }
            warm = Array(page.items.displayTweets.prefix(8))
        }
        // Offline, `newest` stays nil and the publisher uses the last cached post.
        guard !Task.isCancelled else { return }

        await app.refreshBadge(force: true)
        guard !Task.isCancelled else { return }
        await UnreadAlerts.update(unread: app.badge.notifications)
        await ComplicationPublisher.publish(newest: newest)
        guard !Task.isCancelled, !warm.isEmpty else { return }
        // Last, with whatever is left of the budget: the images the feed opens on.
        let images = ImageLoader.shared.prefetchFeed(warm)
        await withTaskCancellationHandler { await images.value } onCancel: { images.cancel() }
    }

    /// Runs `operation`, but returns after `timeBudget` seconds even when it ignores its
    /// cancellation. A task group cannot do that (it waits for every child when it ends),
    /// so whichever side finishes first resumes the caller, once.
    @MainActor
    private static func withTimeBudget(_ operation: @escaping @MainActor () async -> Void) async {
        let work = Task { await operation() }
        running = work
        defer { running = nil }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let once = Once { continuation.resume() }
            let timer = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeBudget * 1_000_000_000))
                work.cancel()
                once.fire()
            }
            Task { @MainActor in
                await work.value
                timer.cancel()
                once.fire()
            }
        }
    }

    /// The run in progress, so the system's expiration can stop it early.
    @MainActor private static var running: Task<Void, Never>?
    @MainActor static func expire() { running?.cancel() }
}

/// Runs its action on the first `fire()` only.
@MainActor
final class Once {
    private var action: (() -> Void)?
    init(_ action: @escaping () -> Void) { self.action = action }
    func fire() {
        let run = action
        action = nil
        run?()
    }
}

/// The single writer of the watch-face complication. The snapshot is derived from the
/// app state (logged in, unread count, newest cached post), and republished whenever
/// those change — so reading notifications or logging out updates the face right away
/// instead of waiting for the next background refresh.
@MainActor
enum ComplicationPublisher {
    private static var subscription: AnyCancellable?
    private static var lastPublished: ComplicationSnapshot?

    static func start() {
        let app = AppModel.shared
        subscription = app.$badge.map(\.notifications).removeDuplicates()
            .combineLatest(app.$isLoggedIn.removeDuplicates(), app.$stateLoaded.removeDuplicates(),
                           app.$activeAccountId.removeDuplicates())
            .filter { $0.2 }                       // not before the stored session is read
            .sink { _ in Task { await publish() } }
    }

    /// The feed on screen got newer posts: the face follows (reloads asked for by an app in
    /// the foreground do not count against the widget's budget).
    static func feedRefreshed(_ kind: HomeKind, items: [TimelineItem]) {
        guard kind == storedKind, let newest = items.flatMap(\.tweets).first(where: { !$0.isTombstone })
        else { return }
        Task { await publish(newest: newest) }
    }

    private static var storedKind: HomeKind {
        HomeKind(rawValue: UserDefaults.standard.string(forKey: PerchSettings.homeKind) ?? "") ?? .following
    }

    /// Only the newest request may write: reading the cache is asynchronous.
    private static var token = 0

    /// `newest`: the post a background refresh just fetched (else the newest cached one).
    static func publish(newest: XTweet? = nil) async {
        token += 1
        let mine = token
        let app = AppModel.shared
        var candidate = newest
        if candidate == nil, app.isLoggedIn {
            // Off the main thread: this ran a file read and a JSON decode of the whole
            // cached feed on every badge change.
            candidate = await TimelineDiskCache.loadAsync(app.homeCacheScope(storedKind))
                .flatMap(\.tweets).first { !$0.isTombstone }
        }
        guard mine == token else { return }
        var snapshot = ComplicationSnapshot.signedOut
        if app.isLoggedIn {
            let post = candidate?.displayed
            snapshot = ComplicationSnapshot(unread: app.badge.notifications, author: post?.author.name,
                                            text: post.map { snippet($0.text) }, updated: Date())
        }
        // Each reload spends the widget's budget: only when the content changed.
        if let last = lastPublished, last.unread == snapshot.unread, last.author == snapshot.author,
           last.text == snapshot.text, last.isSignedOut == snapshot.isSignedOut { return }
        lastPublished = snapshot
        AppGroup.saveSnapshot(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// One-line version of a post that fits the rectangular complication.
    private static func snippet(_ text: String) -> String {
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if collapsed.count <= 140 { return collapsed }
        return String(collapsed.prefix(139)) + "…"
    }
}
