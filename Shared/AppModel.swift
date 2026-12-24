import Foundation
import SwiftUI
import XKit
#if os(watchOS)
import WatchKit
#endif

/// Implemented by the platform-specific WatchConnectivity bridges.
@MainActor
protocol SyncChannel: AnyObject {
    /// iPhone: push the current state now (it also pushes by itself whenever the synced
    /// state changes). Watch: ask the iPhone for it.
    func syncNow()
    /// Tell the other device to log out too.
    func sendLogout()
    var statusText: String { get }
}

/// App-wide state shared by the iOS and watchOS apps.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let store: XSessionStore
    /// The only owner of the signing material download (client 404 retry + manual refresh).
    let materialProvider: TransactionMaterialProvider
    let posts = PostStateStore()

    @Published private(set) var isLoggedIn = false
    @Published private(set) var client: XClient
    @Published private(set) var accounts: [XAccount] = []
    @Published private(set) var activeAccountId: String? {
        didSet { DraftStore.account = activeAccountId }
    }
    @Published private(set) var badge = XBadgeCounts(notifications: 0, dms: 0)
    /// The active account's profile. Only `AppModel` fetches it (`loadViewer`).
    @Published private(set) var viewer: XUser?
    /// Why the last viewer fetch failed (nil after a success); `.relogin` means the
    /// session really is dead.
    @Published private(set) var viewerError: XError?
    @Published private(set) var endpointsUpdatedAt = ""
    @Published private(set) var materialSummary = "none"
    @Published private(set) var remoteOverrideURL: URL?
    /// X answered 401 for the active credentials. Cleared by the store when new or
    /// switched credentials arrive; the credentials themselves are never touched.
    @Published private(set) var sessionExpired = false
    @Published var busyMessage: String?
    /// True once the first `reloadState()` has read the stored session (before
    /// that `isLoggedIn` is false even for a logged-in user).
    @Published private(set) var stateLoaded = false

    weak var sync: SyncChannel?
    /// Platform hook run on logout (the Watch clears its offline caches).
    var onLogout: (() -> Void)?
    /// The active account changed (or was first read): per-account caches switch.
    var onActiveAccountChange: ((String?) -> Void)?
    /// An account was removed: its per-account caches must go.
    var onAccountRemoved: ((String) -> Void)?
    /// The account `viewer` belongs to (nil = no viewer).
    private var viewerAccountId: String?
    private var viewerTask: Task<Void, Never>?
    private var viewerLoadToken: UUID?
    private var lastBadgeFetch: Date = .distantPast
    private var refreshingEndpoints = false
    /// Bumped when the notifications were marked as seen.
    /// The account an unread count is being asked for right now.
    private var badgeRequest: String?
    /// Watch: the unread count the face shows for this account.
    var storedUnread: ((String) -> Int)?
    private var badgeStamp = 0
    /// Never poll X more often than this in the background.
    static let pollInterval: TimeInterval = 15 * 60
    #if DEBUG
    /// Set by `installDebugSession`: the screenshot harness owns the app state.
    private var hasDebugSession = false
    #endif

    private init() {
        PerchSettings.registerDefaults()
        let store = XSessionStore()
        self.store = store
        let provider = TransactionMaterialProvider(store: store)
        materialProvider = provider
        client = Self.makeClient(store: store, provider: provider)
        posts.attach(client)
        UserDefaults.standard.removeObject(forKey: "demoMode")  // left over from the removed demo mode
        Task { [weak self] in
            await store.observe { (event: XSessionEvent) in
                Task { @MainActor in await AppModel.shared.apply(event) }
            }
            // A launch in the background must not fetch the profile; `.active` does it then.
            #if os(watchOS)
            let onScreen = WKApplication.shared().applicationState != .background
            #else
            let onScreen = true
            #endif
            await self?.reloadState(loadsViewer: onScreen)
        }
    }

    var canBrowse: Bool { isLoggedIn }

    var activeAccount: XAccount? { accounts.first { $0.id == activeAccountId } }

    /// Updates only what a store event can have changed (a signing-key refresh does not
    /// republish the accounts, and a ct0 rotation emits nothing at all).
    func apply(_ event: XSessionEvent) async {
        switch event {
        case .material:
            await reloadMaterialSummary()
        case .sessionExpired:
            let expired = await store.sessionExpired
            if sessionExpired != expired { sessionExpired = expired }
            // Ask the iPhone once for fresh credentials; nothing is wiped here.
            if expired { sync?.syncNow() }
        case .credentials:
            // Nothing on screen shows ct0; the sync bridge hears the event and sends it.
            break
        case .accounts, .activeAccount, .config, .remoteOverride:
            await reloadState()
        }
    }

    /// Reads the stored session. Assigns only values that changed, so a burst of store
    /// events (one sync payload writes several things) does not redraw the whole app
    /// for each of them.
    /// `loadsViewer: false` in the background: a profile nobody is looking at can wait.
    func reloadState(loadsViewer: Bool = true) async {
        #if DEBUG
        if hasDebugSession { return }
        #endif
        await store.readAgainIfLocked()
        // Started before the first unlock: taken for a logout, the waiting taps were deleted.
        if await store.isUnread { return }
        let newAccounts = await store.accounts
        // Removed here or on the iPhone: nothing it cached may be read again.
        for gone in Set(accounts.map(\.id)).subtracting(newAccounts.map(\.id)) {
            TimelineDiskCache.clear(account: gone)
            onAccountRemoved?(gone)
        }
        if accounts != newAccounts { accounts = newAccounts }
        let newActive = await store.activeAccountId
        if activeAccountId != newActive {
            activeAccountId = newActive
            // In the same step: a client acts for one account only.
            rebuildClient()
            // The badge belongs to the account, not the device.
            // Until X answers, the count the watch face already shows for this account: a
            // relaunch in the background used to write "Nothing new" over it.
            badge = XBadgeCounts(notifications: newActive.flatMap { storedUnread?($0) } ?? 0, dms: 0)
            lastBadgeFetch = .distantPast
        }
        // Offline taps are queued per account: only the active one's replay, and the
        // queues of accounts that no longer exist are dropped.
        posts.setAccount(activeAccountId)
        posts.dropQueues(notIn: Set(newAccounts.map(\.id)))
        onActiveAccountChange?(activeAccountId)
        let creds = await store.credentials
        let wasLoggedIn = isLoggedIn
        if isLoggedIn != (creds != nil) { isLoggedIn = creds != nil }
        let updatedAt = await store.config.updatedAt
        if endpointsUpdatedAt != updatedAt { endpointsUpdatedAt = updatedAt }
        let override = await store.remoteOverrideURL
        if remoteOverrideURL != override { remoteOverrideURL = override }
        let expired = await store.sessionExpired
        if sessionExpired != expired { sessionExpired = expired }
        await reloadMaterialSummary()
        if wasLoggedIn != isLoggedIn { rebuildClient() }
        // The viewer belongs to one account: a synced/removed account change drops it.
        if viewerAccountId != activeAccountId { setViewer(nil, for: nil) }
        if viewer == nil, let cached = activeAccount?.user { setViewer(cached, for: activeAccountId) }
        if viewer == nil, canBrowse, loadsViewer { startViewerLoad() }
        if !stateLoaded { stateLoaded = true }
    }

    private func reloadMaterialSummary() async {
        let summary = await store.material.map { "\($0.source), \(RelativeTime.ago($0.fetchedAt))" } ?? "none"
        if materialSummary != summary { materialSummary = summary }
    }

    private static func makeClient(store: XSessionStore, account: String? = nil,
                                   provider: TransactionMaterialProvider) -> XClient {
        LiveXClient(store: store, account: account, refreshMaterial: { try await provider.material(force: true) })
    }

    private func rebuildClient() {
        client = Self.makeClient(store: store, account: activeAccountId, provider: materialProvider)
        posts.attach(client)
        setViewer(nil, for: nil)
    }

    private func setViewer(_ u: XUser?, for accountId: String?) {
        viewerTask?.cancel()
        viewerTask = nil
        if viewer != u { viewer = u }
        viewerAccountId = u == nil ? nil : accountId
        if u != nil { viewerError = nil }
    }

    // MARK: Account

    enum LoginOutcome: Equatable {
        /// X answered with the profile: the session works.
        case verified
        /// Saved, but X could not be asked (offline, rate limit, server): retried later.
        case unverified(XError)
        /// X rejected the cookies; the account was not kept.
        case rejected
    }

    /// Nothing goes to the Watch meanwhile: a first login that X then refused had already
    /// replaced the Watch's working one.
    private(set) var isVerifyingLogin = false

    /// Stores the account and verifies it with one authenticated request (the profile,
    /// which the account pickers need anyway). Only a definitive auth rejection removes
    /// it again; a 403 here usually means stale signing material, not a bad session.
    @discardableResult
    func login(_ creds: XCredentials) async -> LoginOutcome {
        isVerifyingLogin = true
        defer { isVerifyingLogin = false; sync?.syncNow() }
        // Re-entering an account that is already stored must not delete the working
        // one when the new cookies are rejected (the old ones are restored).
        let previous = await store.accounts.first { $0.id == XAccount.id(for: creds) }
        let activeBefore = await store.activeAccountId
        let expiredBefore = await store.sessionExpired ? await store.credentials?.authToken : nil
        let id = await store.upsertAccount(creds, user: previous?.user)
        rebuildClient()
        await reloadState()                  // starts the profile fetch (unless cached)
        // Non-nil = this login fetched the profile over the network (nil = it was cached).
        let profileFetch = viewerTask
        await profileFetch?.value
        // "Verified" needs one authenticated answer from X. A profile fetched just now is
        // that answer; a cached one proves nothing about the new cookies, so it is probed
        // (restoring a cached account used to report success on a dead session).
        var confirmed = profileFetch != nil && viewer != nil && viewerError == nil
        var probe: XError?
        if !confirmed {
            (confirmed, probe) = await probeSession()
        }
        // Signing material makes some endpoints (search) work; best effort.
        Task { try? await self.refreshMaterial() }
        // A definitive auth rejection from either path wins, whatever else happened.
        if viewerError == .unauthorized || viewerError == .notLoggedIn || probe == .unauthorized {
            if let previous {
                _ = await store.upsertAccount(previous.credentials, user: previous.user)
            } else {
                await store.removeAccount(id)
            }
            // Everything as it was: the account in use, and whether X had signed it out.
            if let activeBefore { await store.setActiveAccount(activeBefore) }
            if let expiredBefore { await store.markSessionExpired(forAuthToken: expiredBefore) }
            rebuildClient()
            await reloadState()
            return .rejected
        }
        // The same person under another id (cookies pasted without the user id): the Watch
        // would stay on the old login, which X has ended.
        if confirmed, activeAccountId == id, let uid = viewer?.id {
            for old in accounts where old.id != id && (old.id == uid || old.user?.id == uid) {
                await removeAccount(old.id)
            }
        }
        if confirmed, viewer != nil, activeAccountId == id { return .verified }
        return .unverified(probe ?? viewerError ?? .refused)
    }

    /// One authenticated request. The badge is the cheapest; when X no longer knows that
    /// query (its ID moved) the answer says nothing about the session, so the profile is
    /// asked for instead. The error is X's own, never an invented one.
    private func probeSession() async -> (confirmed: Bool, error: XError?) {
        do {
            _ = try await client.badgeCounts()
            return (true, nil)
        } catch {
            let e = XError.from(error)
            switch e {
            case .unauthorized, .network, .rateLimited, .server: return (false, e)
            default: break
            }
        }
        do {
            _ = try await client.viewer()
            return (true, nil)
        } catch {
            return (false, XError.from(error))
        }
    }

    /// Asks X about a login it could not confirm earlier ("not confirmed yet"), and on the
    /// iPhone whether a confirmed one still works: no screen there talks to X, so a session
    /// that X had ended read "Your Watch is ready" right after the Watch said to come here.
    /// A refusal arrives as `.sessionExpired` from the store.
    func recheckViewer() {
        guard canBrowse, !sessionExpired else { return }
        guard viewer != nil else { startViewerLoad(); return }
        guard !probing, Date().timeIntervalSince(lastProbe) > 5 else { return }
        probing = true
        lastProbe = Date()
        Task {
            _ = await probeSession()
            probing = false
        }
    }
    /// Ends when a profile that is being loaded is there, or has failed.
    func waitForViewer() async { await viewerTask?.value }

    private var probing = false
    private var lastProbe = Date.distantPast

    /// Switches the device-local active account. The other device keeps its own.
    /// Which timeline it opens on is the UI's decision (the Watch menu picks For You).
    func switchAccount(to id: String) async {
        guard id != activeAccountId else { return }
        #if DEBUG
        if hasDebugSession {
            posts.setAccount(id)
            activeAccountId = id
            return
        }
        #endif
        await store.setActiveAccount(id)
        // The client, the badge and the taps still on their way change hands there.
        await reloadState()
    }

    func removeAccount(_ id: String) async {
        let wasActive = activeAccountId == id
        await store.removeAccount(id)
        posts.dropQueue(accountId: id)
        if wasActive {
            badge = XBadgeCounts(notifications: 0, dms: 0)
            lastBadgeFetch = .distantPast
        }
        await reloadState()
        // The last one removed is a logout: the Watch is told now, or as soon as it can be
        // reached. An empty account list alone is not sent again if this attempt fails.
        if accounts.isEmpty { sync?.sendLogout() }
    }

    /// `propagate`: tell the other device to log out too (the iPhone's own sync would
    /// also send the empty state; the Watch can only tell the iPhone this way).
    func logout(propagate: Bool = true) async {
        await store.wipe()
        TimelineDiskCache.clearAll()
        posts.reset()
        posts.clearQueue()
        onLogout?()
        badge = XBadgeCounts(notifications: 0, dms: 0)
        setViewer(nil, for: nil)
        viewerError = nil
        await reloadState()
        if propagate { sync?.sendLogout() }
    }

    /// One viewer fetch at a time, owned here (screens don't ask for it).
    private func startViewerLoad() {
        guard viewerTask == nil else { return }
        let token = UUID()
        viewerLoadToken = token
        viewerTask = Task { [weak self] in
            await self?.loadViewer()
            // Only clear our own handle: a cancelled load must not clear the next one's.
            if self?.viewerLoadToken == token { self?.viewerTask = nil }
        }
    }

    /// Fetches the active account's profile and stores it with that account. A response
    /// that arrives after the account changed is dropped (it would otherwise be saved as
    /// the new account's profile).
    private func loadViewer() async {
        guard canBrowse, viewer == nil, let accountId = activeAccountId else { return }
        let client = self.client
        do {
            let v = try await client.viewer()
            guard !Task.isCancelled, accountId == activeAccountId else { return }
            viewer = v
            viewerAccountId = accountId
            viewerError = nil
            await store.updateUser(v, forAccount: accountId)
        } catch {
            guard !Task.isCancelled, accountId == activeAccountId else { return }
            viewerError = XError.from(error)
        }
    }

    /// Disk cache scope of a home timeline of the active account.
    func homeCacheScope(_ kind: HomeKind) -> TimelineCacheScope {
        .home(account: activeAccountId ?? "none", kind: kind)
    }

    // MARK: Endpoints & signing

    /// Remote override first (cheap), then scraping x.com's JS bundles.
    func refreshEndpoints(scrape: Bool = true) async throws {
        busyMessage = "Refreshing endpoints…"
        defer { busyMessage = nil }
        var lastError: Error?
        if let url = await store.remoteOverrideURL {
            do {
                let cfg = try await RemoteOverride.fetch(url)
                await store.mergeConfig(cfg)
            } catch { lastError = error }
        }
        if scrape {
            do {
                let base = await store.config
                let discovery = EndpointDiscovery()      // platform caps live in XKit
                let cfg = try await discovery.discover(base: base)
                await store.setConfig(cfg)
                lastError = nil
            } catch {
                if lastError == nil { lastError = error }
            }
        }
        await reloadState()
        if let lastError { throw lastError }
    }

    /// The "Fix it" button for a 404: X answers the same way for a renamed endpoint and for
    /// a rejected signing key, so renew both.
    func repairEndpoints() async throws {
        try await refreshEndpoints()
        if isLoggedIn { try? await refreshMaterial() }
    }

    /// X renames its private endpoints every few weeks (9 of 22 between 2026-11-17 and
    /// 12-20), and a stale one fails as "endpoint changed" until someone presses a button.
    /// The iPhone checks in the background when its list is older than two days, at most
    /// twice a day; the sync then hands the new list to the Watch.
    func refreshEndpointsIfStale() async {
        guard isLoggedIn, !refreshingEndpoints else { return }
        let key = "perch.endpoints.lastAutoRefresh"
        let last = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 12 * 3600 else { return }
        let updated = ISO8601DateFormatter().date(from: endpointsUpdatedAt) ?? .distantPast
        guard Date().timeIntervalSince(updated) > 48 * 3600 else { return }
        refreshingEndpoints = true
        defer { refreshingEndpoints = false }
        do {
            let found = try await EndpointDiscovery().discover(base: await store.config)
            await store.setConfig(found)
            UserDefaults.standard.set(Date(), forKey: key)
            await reloadState()
        } catch {
            // Offline is not a check: try again in ten minutes, not in twelve hours.
            UserDefaults.standard.set(Date().addingTimeInterval(-12 * 3600 + 600), forKey: key)
            await RequestLog.shared.record(method: "-", url: nil, status: nil, durationMs: 0,
                                           note: "automatic endpoint refresh failed: \(error)")
        }
    }

    func refreshMaterial() async throws {
        try await materialProvider.material(force: true)
        await reloadMaterialSummary()
    }

    func setRemoteOverride(_ s: String) async {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        await store.setRemoteOverrideURL(trimmed.isEmpty ? nil : URL(string: trimmed))
        await reloadState()
    }

    // MARK: Badge

    /// Throttled to one request per 15 minutes unless `force`.
    /// True when X answered for the account that is still active.
    @discardableResult
    func refreshBadge(force: Bool = false) async -> Bool {
        // The menu and the wrist raise can ask at the same moment: one request answers both.
        guard badgeRequest == nil || badgeRequest != activeAccountId else { return false }
        // Settings > Notifications > "Check for new ones": off means not one request, from
        // the menu, the wrist-raise and the background alike (they all come through here).
        guard canBrowse, PerchSettings.isOn(PerchSettings.checkNotifications) else { return false }
        guard force || abs(Date().timeIntervalSince(lastBadgeFetch)) > Self.pollInterval else { return false }
        let stamp = badgeStamp
        let account = activeAccountId
        badgeRequest = account
        defer { if badgeRequest == account { badgeRequest = nil } }
        do {
            let b = try await client.badgeCounts()
            // Read or switched while this was in flight: the answer is about the past.
            guard stamp == badgeStamp, account == activeAccountId else { return false }
            lastBadgeFetch = Date()
            if b != badge { badge = b }
            return true
        } catch {
            guard account == activeAccountId else { return false }
            // Retry in a minute, not in fifteen (a single failure used to freeze it).
            lastBadgeFetch = Date().addingTimeInterval(-Self.pollInterval + 60)
            return false
        }
    }

    /// The setting was switched off: no stale number stays behind.
    func forgetBadge() {
        badgeStamp += 1
        lastBadgeFetch = .distantPast
        if badge.notifications != 0 { badge.notifications = 0 }
    }

    func clearNotificationBadge(topCursor: String?) async {
        // Mark on X first: zeroing locally and swallowing the failure made the badge
        // come back on the next poll (the user had already read the list).
        guard let topCursor, !topCursor.isEmpty else { return }
        let account = activeAccountId
        do { try await client.markNotificationsSeen(topCursor: topCursor) }
        catch { return }
        guard account == activeAccountId else { return }
        badgeStamp += 1
        if badge.notifications != 0 { badge.notifications = 0 }
    }
}

#if DEBUG
extension AppModel {
    /// Screenshot/CI harness: behave as logged in with `client` and `viewer`, no network.
    func installDebugSession(client: XClient, viewer: XUser) {
        hasDebugSession = true
        let account = XAccount(
            credentials: XCredentials(authToken: "debug-auth-token", ct0: "debug-ct0", twid: "u=\(viewer.id)"),
            user: viewer)
        self.client = client
        posts.attach(client)
        posts.setAccount(account.id)
        accounts = [account]
        if UserDefaults.standard.bool(forKey: "PerchSecondAccount") {
            accounts.append(XAccount(credentials: XCredentials(authToken: "debug-auth-token-2", ct0: "debug-ct0-2",
                                                               twid: "u=990002"), user: nil))
        }
        activeAccountId = account.id
        isLoggedIn = true
        self.viewer = viewer
        viewerAccountId = account.id
        badge = XBadgeCounts(notifications: 0, dms: 0)
        stateLoaded = true
    }

    /// UI-test harness only: show the "session expired" state without touching the store.
    func debugSetSessionExpired(_ expired: Bool) {
        sessionExpired = expired
    }
}
#endif

/// WatchConnectivity dictionaries only contain property-list values; boxed to cross actors.
struct MessageBox: @unchecked Sendable {
    let value: [String: Any]
    init(_ v: [String: Any]) { value = v }
}
