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
    static var interval: TimeInterval {
        TimeInterval(max(15, UserDefaults.standard.integer(forKey: PerchSettings.backgroundMinutes)) * 60)
    }
    /// Nothing to do in the background: then Perch does not ask to be woken at all.
    static var isNeeded: Bool {
        PerchSettings.isOn(PerchSettings.backgroundFeed) || PerchSettings.isOn(PerchSettings.checkNotifications)
    }
    /// Hard budget for the network work in one run; the system reclaims us after that.
    static let timeBudget: TimeInterval = 15

    /// Ask watchOS to wake us again after `interval`.
    @MainActor
    static func schedule() {
        // Logged out (the face says so): nothing to fetch. Logging in asks again.
        guard isNeeded, AppGroup.loadSnapshot()?.isSignedOut != true else { return }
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
        expired = false
        // First, not last: a run that is cut short (or killed) must not be the last one.
        schedule()
        // A wake-up asked for before the settings were switched off: not even a log in.
        guard isNeeded, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let app = AppModel.shared
        // A background launch may run before AppModel's first `reloadState()`
        // Task has finished, so make sure the session/account state is loaded.
        await app.reloadState(loadsViewer: false)
        // Time can be called while the session is still being read.
        guard app.canBrowse, !expired else { return }
        await withTimeBudget { await refresh() }
        await publishWhatArrived()
    }

    /// Cut short: what was fetched before still goes on the face (local files only). The
    /// app may be suspended as soon as the task is reported as done.
    @MainActor
    static func publishWhatArrived() async {
        guard ComplicationPublisher.isPaused else { return }
        ComplicationPublisher.isPaused = false
        await ComplicationPublisher.publish()
    }

    @MainActor
    private static func refresh() async {
        // One update of the face for everything this run finds, not one per answer.
        ComplicationPublisher.isPaused = true
        let warm = await fetch()
        ComplicationPublisher.isPaused = false
        // Offline, this still follows the last cached posts.
        await ComplicationPublisher.publish()
        guard !Task.isCancelled, !warm.isEmpty, PerchSettings.isOn(PerchSettings.preload) else { return }
        // Last, with whatever is left of the budget: the images the feed opens on.
        let first = Array(warm.prefix(8))
        let images = ImageLoader.shared.prefetchFeed(first, saved: Set(first.map(\.displayed.id).filter {
            SavedStore.shared.localPhoto(tweetID: $0, index: 0) != nil
        }))
        await withTaskCancellationHandler { await images.value } onCancel: { images.cancel() }
    }

    /// The feeds and the notifications; returns the posts of the feed the app opens on.
    @MainActor
    private static func fetch() async -> [XTweet] {
        let app = AppModel.shared
        let faces = await ComplicationPublisher.installedKinds()
        var warm: [XTweet] = []

        // First: it is one small request, and after two feeds on a slow link the time was up.
        await checkNotifications(faces)
        guard !Task.isCancelled else { return warm }

        if PerchSettings.isOn(PerchSettings.backgroundFeed) {
            let open = HomeKind(rawValue: UserDefaults.standard.string(forKey: PerchSettings.homeKind) ?? "")
                ?? .forYou
            // The feed the app was left on, plus the other one only when it is on a face.
            var kinds = [open]
            let other: HomeKind = open == .forYou ? .following : .forYou
            if faces.contains(other == .forYou ? ComplicationKind.forYou : ComplicationKind.following) { kinds.append(other) }
            for kind in kinds {
                guard !app.sessionExpired else { break }
                guard let tweets = await fetchFeed(kind), !Task.isCancelled else { continue }
                if kind == open { warm = tweets }
            }
            guard !Task.isCancelled else { return warm }
        }

        return warm
    }

    @MainActor
    private static func checkNotifications(_ faces: Set<String>) async {
        let app = AppModel.shared
        guard PerchSettings.isOn(PerchSettings.checkNotifications), !app.sessionExpired else { return }
        let before = app.badge.notifications
        let answered = await app.refreshBadge(force: true)
        guard answered, !Task.isCancelled else { return }
        await UnreadAlerts.update(unread: app.badge.notifications, account: app.activeAccountId)
        // The list itself only when a face shows it and the count says it changed. This
        // marks nothing as seen on X.
        let account = app.activeAccountId
        if faces.contains(ComplicationKind.notifications),
           app.badge.notifications != before || !ComplicationPublisher.hasNotes,
           let page = try? await app.client.notifications(.all, cursor: nil),
           app.activeAccountId == account {     // the iPhone can switch it meanwhile
            ComplicationPublisher.notificationsLoaded(page.notifications, publish: false)
        }
    }

    /// One feed's first page into its offline cache; its posts, or nil when that failed.
    @MainActor
    private static func fetchFeed(_ kind: HomeKind) async -> [XTweet]? {
        let app = AppModel.shared
        let scope = app.homeCacheScope(kind)
        guard let page = try? await app.client.homeTimeline(kind, cursor: nil), !Task.isCancelled else { return nil }
        // Merge above the cache: replacing it with one page used to drop every
        // page the reader had below.
        let cached = await TimelineDiskCache.loadAsync(scope)
        guard !Task.isCancelled else { return nil }
        let fresh = page.items.filter { !$0.isFiller }
        let old = Set(cached.map(\.id))
        // Following is in order of time: with nothing in common there are posts in between,
        // which would later turn up below the old ones.
        let hasGap = kind == .following && !fresh.isEmpty && !fresh.contains { old.contains($0.id) }
        var seen = Set<String>()
        let merged = (fresh + (hasGap ? [] : cached)).filter { seen.insert($0.id).inserted }
        TimelineDiskCache.save(Array(merged.prefix(80)), scope: scope)
        return page.items.displayTweets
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
    /// Time was called for this wake-up: nothing new may start.
    @MainActor private static var expired = false
    @MainActor static func expire() {
        expired = true
        running?.cancel()
    }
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
    /// Set while a background run collects its answers; it publishes once at the end.
    static var isPaused = false

    static func start() {
        let app = AppModel.shared
        // What the face shows now. Without it every background launch reloaded all four.
        lastPublished = AppGroup.loadSnapshot()
        subscription = app.$badge.map(\.notifications).removeDuplicates()
            .combineLatest(app.$isLoggedIn.removeDuplicates(), app.$stateLoaded.removeDuplicates(),
                           app.$activeAccountId.removeDuplicates())
            .filter { $0.2 }                       // not before the stored session is read
            .sink { _ in Task { if !isPaused { await publish() } } }
    }

    /// A feed on screen got newer posts: the face follows (reloads asked for by an app in
    /// the foreground do not count against the widget's budget).
    static func feedRefreshed() { Task { await publish() } }

    /// The notifications list was fetched: its newest rows go on the face.
    static func notificationsLoaded(_ items: [XNotification], publish now: Bool = true) {
        notes = items.prefix(3).map {
            ComplicationItem(id: $0.id, title: $0.users.first?.name ?? "Perch",
                             text: snippet($0.text), date: $0.date)
        }
        notesAccount = AppModel.shared.activeAccountId
        if now { Task { await publish() } }
    }

    private static var notes: [ComplicationItem]?
    private static var notesAccount: String?
    static var hasNotes: Bool { currentNotes() != nil }

    /// In memory, or (after a relaunch) the ones the face already shows; never another
    /// account's.
    private static func currentNotes() -> [ComplicationItem]? {
        let account = AppModel.shared.activeAccountId
        if let notes, notesAccount == account { return notes }
        let old = AppGroup.loadSnapshot()
        return old?.account == account ? old?.notes : nil
    }

    /// Which Perch complications are on a watch face (or in the Smart Stack) right now.
    static func installedKinds() async -> Set<String> {
        await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                continuation.resume(returning: Set(((try? result.get()) ?? []).map(\.kind)))
            }
        }
    }

    private static var storedKind: HomeKind {
        HomeKind(rawValue: UserDefaults.standard.string(forKey: PerchSettings.homeKind) ?? "") ?? .forYou
    }

    /// Only the newest request may write: reading the cache is asynchronous.
    private static var token = 0

    /// Builds the face's content from what is cached. No network here.
    static func publish() async {
        token += 1
        let mine = token
        let app = AppModel.shared
        var snapshot = ComplicationSnapshot.signedOut
        if app.isLoggedIn {
            // Off the main thread: a file read and a JSON decode per feed.
            let forYou = await posts(app.homeCacheScope(.forYou))
            let following = await posts(app.homeCacheScope(.following))
            guard mine == token else { return }
            let newest = (storedKind == .forYou ? forYou : following).first
            snapshot = ComplicationSnapshot(unread: app.badge.notifications, author: newest?.title,
                                            text: newest?.text, updated: newest?.date ?? .distantPast)
            snapshot.forYou = forYou
            snapshot.following = following
            snapshot.notes = currentNotes()
            snapshot.checksOff = !PerchSettings.isOn(PerchSettings.checkNotifications)
            snapshot.account = app.activeAccountId
        }
        // Each reload spends the widgets' budget: only the ones whose content changed.
        let old = lastPublished
        lastPublished = snapshot
        AppGroup.saveSnapshot(snapshot)
        let everything = old == nil || old?.isSignedOut != snapshot.isSignedOut
        func reload(_ kind: String, _ changed: Bool) {
            if everything || changed { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
        }
        reload(ComplicationKind.overview, old?.unread != snapshot.unread || old?.author != snapshot.author || old?.text != snapshot.text
               || old?.updated != snapshot.updated || old?.checksOff != snapshot.checksOff)
        reload(ComplicationKind.forYou, old?.forYou != snapshot.forYou)
        reload(ComplicationKind.following, old?.following != snapshot.following)
        reload(ComplicationKind.notifications, old?.unread != snapshot.unread || old?.notes != snapshot.notes
               || old?.checksOff != snapshot.checksOff)
        // Logged in again, perhaps by the iPhone with this app closed: the checks resume.
        if old?.isSignedOut == true, !snapshot.isSignedOut { BackgroundRefresh.schedule() }
    }

    private static func posts(_ scope: TimelineCacheScope) async -> [ComplicationItem] {
        let tweets = await TimelineDiskCache.loadAsync(scope).flatMap(\.tweets).map(\.displayed)
        return tweets.filter { !$0.isTombstone }.prefix(3).map { t in
            let words = snippet(t.text)
            return ComplicationItem(id: t.id, title: t.author.name,
                                    text: words.isEmpty ? (t.media.isEmpty ? "" : "Photo or video") : words,
                                    date: t.createdAt)
        }
    }

    /// One-line version of a post that fits the rectangular complication.
    private static func snippet(_ text: String) -> String {
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if collapsed.count <= 140 { return collapsed }
        return String(collapsed.prefix(139)) + "…"
    }
}
