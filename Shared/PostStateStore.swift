import Combine
import Foundation
import SwiftUI
import XKit
#if os(watchOS)
import WatchKit
#endif

/// Optimistic overlay for like / repost / bookmark state, shared by every view
/// that shows a post, so toggling in the detail view updates the timeline too.
///
/// Every (action, post) pair is driven by one worker at a time that sends the
/// *latest* wanted state, so fast double taps can neither race nor reach X in
/// the wrong order. Offline taps are queued per account and replayed later; an
/// online success for the same post removes its queued entry, so a stale queued
/// tap can never undo a newer one.
@MainActor
final class PostStateStore: ObservableObject {
    struct State: Equatable {
        var liked: Bool
        var likeCount: Int
        var retweeted: Bool
        var retweetCount: Int
        var bookmarked: Bool
    }

    @Published private var overrides: [String: State] = [:]
    /// Actions of the active account performed while offline, replayed when the
    /// connection is back.
    @Published private(set) var pendingCount = 0

    /// Word about a tap for the pill at the bottom: refused by X, or waiting for a connection.
    enum Notice { case refused(String), willSend }
    let notices = PassthroughSubject<Notice, Never>()

    private var queue: [PendingAction] = []
    private var flushing = false
    /// The account taps are made as (set by `AppModel`).
    private(set) var accountId: String?
    /// The client actions are sent through (set by `AppModel` on every rebuild), so
    /// post rows don't have to observe `AppModel` just to reach it.
    private(set) var client: XClient?

    func attach(_ client: XClient) { self.client = client }

    private static let queueKey = "perchPendingActions"

    /// One like/repost/bookmark tap that still has to reach X.
    struct PendingAction: Codable, Equatable {
        enum Kind: String, Codable {
            case like, retweet, bookmark
            var name: String { self == .like ? "Like" : self == .retweet ? "Repost" : "Bookmark" }
        }
        var kind: Kind
        var tweetId: String
        var on: Bool
        /// Optional only so older queues still decode; entries without it are dropped
        /// at load (see `loadQueue`).
        var accountId: String?
    }

    private struct Key: Hashable {
        let kind: PendingAction.Kind
        let tweetId: String
    }

    /// What the reader wants for a post, while a worker is sending it.
    private var desired: [Key: Bool] = [:]
    /// What X is known to have (from the post when first tapped, then from
    /// successful requests). Used to revert after a permanent failure.
    private var confirmed: [Key: Bool] = [:]
    private var running: Set<Key> = []

    init() { loadQueue() }

    /// The explicit optimistic value for a post, when the reader changed it in this
    /// session (nil = the tweet's own flags).
    func override(for id: String) -> State? { overrides[id] }

    /// Whether the reader wants this post liked / bookmarked, also when that tap is from before
    /// the app was closed and still waits for a connection. nil = no tap here.
    func isLiked(_ id: String) -> Bool? { overrides[id]?.liked ?? known(.like, id) }
    func isBookmarked(_ id: String) -> Bool? { overrides[id]?.bookmarked ?? known(.bookmark, id) }

    /// The optimistic state, unless the post object already carries the same
    /// flags (fresh data from X): then its newer counts are shown.
    func state(for t: XTweet) -> State {
        let server = State(liked: t.liked, likeCount: t.likeCount, retweeted: t.retweeted,
                           retweetCount: t.retweetCount, bookmarked: t.bookmarked)
        guard let o = overrides[t.id] else {
            // No optimistic state on this device any more (e.g. the app was killed), but
            // a replayed offline tap reached X (the post data predates it) or is still
            // waiting in the queue: either way the reader already tapped it.
            var s = server
            if let liked = known(.like, t.id), liked != server.liked {
                s.liked = liked
                s.likeCount = max(0, s.likeCount + (liked ? 1 : -1))
            }
            if let rt = known(.retweet, t.id), rt != server.retweeted {
                s.retweeted = rt
                s.retweetCount = max(0, s.retweetCount + (rt ? 1 : -1))
            }
            if let bm = known(.bookmark, t.id), bm != server.bookmarked {
                s.bookmarked = bm
            }
            return s
        }
        if o.liked == server.liked, o.retweeted == server.retweeted, o.bookmarked == server.bookmarked {
            return server
        }
        return o
    }

    /// What the reader wants for a post beyond its own data: a tap still queued, else
    /// what a sent tap established.
    private func known(_ kind: PendingAction.Kind, _ tweetId: String) -> Bool? {
        if pendingCount > 0,
           let waiting = queue.last(where: { $0.kind == kind && $0.tweetId == tweetId && belongsToActive($0) }) {
            return waiting.on
        }
        return confirmed[Key(kind: kind, tweetId: tweetId)]
    }

    /// Clears the optimistic state (account switch / logout). The queue is kept
    /// per account; see `setAccount` and `clearQueue`.
    func reset() {
        overrides.removeAll()
        desired.removeAll()
        confirmed.removeAll()
    }

    func setAccount(_ id: String?) {
        guard id != accountId else { return }
        // Taps still on their way: kept for their own account in case the send fails.
        if accountId != nil {
            for (key, on) in desired {
                enqueue(PendingAction(kind: key.kind, tweetId: key.tweetId, on: on, accountId: accountId))
            }
        }
        accountId = id
        reset()
        updatePendingCount()
    }

    /// Logout: nothing queued may be sent later as anyone.
    func clearQueue() {
        queue.removeAll()
        saveQueue()
    }

    /// A removed account's queued taps are dropped.
    func dropQueue(accountId id: String) {
        queue.removeAll { $0.accountId == id }
        saveQueue()
    }

    /// Accounts that disappeared (e.g. removed on the iPhone and synced) leave nothing behind.
    func dropQueues(notIn ids: Set<String>) {
        let before = queue.count
        queue.removeAll { a in a.accountId.map { !ids.contains($0) } ?? true }
        if queue.count != before { saveQueue() }
    }

    /// `confirmed` starts as what the button showed, not as what this copy of the post says: two
    /// copies can disagree, and then a tap "agreed" with X already and was never sent. A tap that
    /// still waits is shown too, but X does not have it.
    func toggleLike(_ t: XTweet) {
        guard let client else { return }
        var s = state(for: t)
        let key = Key(kind: .like, tweetId: t.id)
        if confirmed[key] == nil { confirmed[key] = isQueued(key, account: accountId) ? t.liked : s.liked }
        s.liked.toggle()
        s.likeCount = max(0, s.likeCount + (s.liked ? 1 : -1))
        apply(s, to: t.id)
        if !s.liked { dropStored(t.id, "likes") }
        request(key, on: s.liked, client: client)
    }

    func toggleRetweet(_ t: XTweet) {
        guard let client else { return }
        var s = state(for: t)
        let key = Key(kind: .retweet, tweetId: t.id)
        if confirmed[key] == nil { confirmed[key] = isQueued(key, account: accountId) ? t.retweeted : s.retweeted }
        s.retweeted.toggle()
        s.retweetCount = max(0, s.retweetCount + (s.retweeted ? 1 : -1))
        apply(s, to: t.id)
        request(key, on: s.retweeted, client: client)
    }

    func toggleBookmark(_ t: XTweet) {
        guard let client else { return }
        var s = state(for: t)
        let key = Key(kind: .bookmark, tweetId: t.id)
        if confirmed[key] == nil { confirmed[key] = isQueued(key, account: accountId) ? t.bookmarked : s.bookmarked }
        s.bookmarked.toggle()
        apply(s, to: t.id)
        if !s.bookmarked { dropStored(t.id, "bookmarks") }
        request(key, on: s.bookmarked, client: client)
    }

    private func dropStored(_ id: String, _ list: String) {
        guard let accountId else { return }
        TimelineDiskCache.drop(tweet: id, from: .list(account: accountId, name: list))
    }

    private func apply(_ s: State, to id: String) {
        overrides[id] = s
        Haptics.click()
    }

    private func request(_ key: Key, on: Bool, client: XClient) {
        desired[key] = on
        guard !running.contains(key) else { return }   // the running worker picks it up
        running.insert(key)
        let account = accountId
        Task { await drive(key, client: client, account: account) }
    }

    /// Sends the latest wanted state until X agrees with it.
    private func drive(_ key: Key, client: XClient, account: String?) async {
        defer {
            running.remove(key)
            // The account changed while this worker was sending: a tap made since then
            // (by the new account) found it "running" and nobody would ever send it.
            if account != accountId, let want = desired[key], let client = self.client {
                request(key, on: want, client: client)
            }
        }
        while let want = desired[key] {
            guard account == accountId else { return }
            // Something queued means a send without an answer: X may have it after all.
            if want == confirmed[key], !isQueued(key, account: account) {
                desired[key] = nil
                // Toggled back before anything was sent: nothing queued may linger.
                removeQueued(key, account: account)
                return
            }
            let waited = isQueued(key, account: account)
            do {
                try await send(key.kind, on: want, tweetId: key.tweetId, client: client)
                guard account == accountId else {       // account switched meanwhile
                    removeQueued(key, account: account, on: want)
                    return
                }
                confirmed[key] = want
                // Public, and out now. Not for one sent later by itself.
                if key.kind == .retweet, want, !waited { Haptics.success() }
                removeQueued(key, account: account)
                if desired[key] == want { desired[key] = nil }
            } catch {
                guard account == accountId else { return }
                let e = XError.from(error)
                // The newest wish, not the one that was being sent: a like taken back
                // meanwhile was queued as a like, and went out later.
                let latest = desired[key] ?? want
                desired[key] = nil
                if e.isTransientWhileOffline || e == .accountChanged
                    || (isQueued(key, account: account) && !e.isAboutThePost) {
                    // Offline or X is having a moment: keep the optimistic state and
                    // send it again as soon as the connection is back. A tap that already
                    // waited is only given up when X refuses this very post, not for an
                    // expired session or a hotel's login page.
                    enqueue(PendingAction(kind: key.kind, tweetId: key.tweetId, on: latest, accountId: account))
                    if !waited {
                        Haptics.retry()
                        notices.send(.willSend)
                    }
                } else {
                    // Refused for good: the post shows what X has, and nothing stays queued.
                    if let c = confirmed[key] { revert(key, to: c) }
                    if confirmed[key] != latest {
                        Haptics.failure()
                        notices.send(.refused(key.kind.name))
                    }
                    removeQueued(key, account: account)
                }
                return
            }
        }
    }

    private func send(_ kind: PendingAction.Kind, on: Bool, tweetId: String, client: XClient) async throws {
        switch kind {
        case .like: try await client.setLiked(on, tweetId: tweetId)
        case .retweet: try await client.setRetweeted(on, tweetId: tweetId)
        case .bookmark: try await client.setBookmarked(on, tweetId: tweetId)
        }
    }

    private func revert(_ key: Key, to value: Bool) {
        guard var s = overrides[key.tweetId] else { return }
        switch key.kind {
        case .like:
            if s.liked != value { s.liked = value; s.likeCount = max(0, s.likeCount + (value ? 1 : -1)) }
        case .retweet:
            if s.retweeted != value { s.retweeted = value; s.retweetCount = max(0, s.retweetCount + (value ? 1 : -1)) }
        case .bookmark:
            s.bookmarked = value
        }
        overrides[key.tweetId] = s
    }

    // MARK: Offline queue

    private func belongsToActive(_ a: PendingAction) -> Bool {
        a.accountId != nil && a.accountId == accountId
    }

    /// Replays the active account's queued actions in order. Safe to call often
    /// (every refresh, app foreground). A transient failure stops the run (still
    /// offline); a permanent one (deleted post, "already liked") drops that entry
    /// so it can never block the rest of the queue.
    func flush(client: XClient) async {
        guard !flushing, queue.contains(where: belongsToActive) else { return }
        flushing = true
        defer { flushing = false }
        let account = accountId
        while let action = queue.first(where: belongsToActive) {
            let key = Key(kind: action.kind, tweetId: action.tweetId)
            // A worker is already sending a newer state for this post.
            if running.contains(key) {
                // No wish of this account: the worker is the one of the account before. Later, then.
                guard desired[key] != nil else { return }
                removeQueued(key, account: account)
                continue
            }
            // The same worker a tap uses: taken back while it is being sent, the new wish
            // is sent after it. Sent from here, that second tap was lost and X kept the first.
            desired[key] = action.on
            running.insert(key)
            await drive(key, client: client, account: account)
            guard account == accountId else { return }
            // Still queued: the connection is not back.
            if queue.contains(where: { $0.kind == key.kind && $0.tweetId == key.tweetId && belongsToActive($0) }) { return }
        }
    }

    private func enqueue(_ action: PendingAction) {
        queue.removeAll { $0.kind == action.kind && $0.tweetId == action.tweetId && $0.accountId == action.accountId }
        queue.append(action)
        saveQueue()
    }

    private func isQueued(_ key: Key, account: String?) -> Bool {
        queue.contains { $0.kind == key.kind && $0.tweetId == key.tweetId && $0.accountId == account }
    }

    /// `on`: only an entry that wants this state.
    private func removeQueued(_ key: Key, account: String?, on: Bool? = nil) {
        let before = queue.count
        queue.removeAll {
            $0.kind == key.kind && $0.tweetId == key.tweetId && $0.accountId == account && (on == nil || $0.on == on)
        }
        if queue.count != before { saveQueue() }
    }

    private func loadQueue() {
        guard let data = UserDefaults.standard.data(forKey: Self.queueKey),
              let decoded = try? JSONDecoder().decode([PendingAction].self, from: data) else {
            pendingCount = 0
            return
        }
        // Older builds stored no account id: such a tap cannot be attributed safely, and
        // replaying it as whoever is active now would be a wrong-account action.
        queue = decoded.filter { $0.accountId != nil }
        if queue.count != decoded.count {
            let dropped = decoded.count - queue.count
            saveQueue()
            Task { await RequestLog.shared.record(method: "-", url: nil, status: nil, durationMs: 0,
                                                 note: "dropped \(dropped) queued action(s) without an account") }
        }
        updatePendingCount()
    }

    private func saveQueue() {
        updatePendingCount()
        if let data = try? JSONEncoder().encode(queue) {
            UserDefaults.standard.set(data, forKey: Self.queueKey)
        }
    }

    private func updatePendingCount() {
        // @Published re-renders every observer on any write, equal or not.
        let n = queue.filter(belongsToActive).count
        if n != pendingCount { pendingCount = n }
    }
}

enum Haptics {
    static func click() {
        #if os(watchOS)
        if PerchSettings.isOn(PerchSettings.haptics) { WKInterfaceDevice.current().play(.click) }
        #endif
    }
    static func success() {
        #if os(watchOS)
        if PerchSettings.isOn(PerchSettings.haptics) { WKInterfaceDevice.current().play(.success) }
        #endif
    }
    static func retry() {
        #if os(watchOS)
        if PerchSettings.isOn(PerchSettings.haptics) { WKInterfaceDevice.current().play(.retry) }
        #endif
    }
    static func failure() {
        #if os(watchOS)
        if PerchSettings.isOn(PerchSettings.haptics) { WKInterfaceDevice.current().play(.failure) }
        #endif
    }
}

extension XError {
    /// Worth keeping the optimistic state and retrying: the request never got a
    /// real verdict from X.
    var isTransientWhileOffline: Bool {
        switch self {
        case .network, .server, .rateLimited:
            return true
        default:
            return false
        }
    }

    /// X's verdict on this very post; anything else says nothing about the tap.
    var isAboutThePost: Bool {
        switch self {
        case .forbidden, .graphQL: return true
        default: return false
        }
    }
}
