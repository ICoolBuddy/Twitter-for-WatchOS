import CryptoKit
import Foundation
import WatchConnectivity
import XKit

/// Outcome of the last sync, written in one place each; the status line is derived from
/// it, so it reports what happened rather than what was attempted.
enum SyncStatus: Equatable {
    case idle
    case unavailable(String)
    case sent(Date)
    case failed(String)
}

/// The state of the link between this iPhone and the Watch, derived from the
/// WatchConnectivity session and the last receipt rather than from a send attempt.
enum WatchLinkState: Equatable {
    /// WatchConnectivity is not available on this device.
    case unsupported
    /// The link is still being set up: nothing is known about the Watch yet.
    case connecting
    /// No Apple Watch is paired with this iPhone.
    case noWatch
    /// Paired, but Perch is not installed on the Watch.
    case appNotInstalled
    /// Linked, but the Watch has not confirmed the latest state yet.
    case waiting
    /// The Watch confirmed the latest state this installation sent.
    case upToDate
}

/// iPhone side of WatchConnectivity: pushes accounts, endpoint config and transaction
/// material to the Watch, and answers the Watch's sync requests.
///
/// Sending is driven by the session store: whenever what the Watch receives changes
/// (accounts, active account, config version, signing material, override URL), one
/// coalesced send goes out. Nothing has to remember to call `syncNow()` after a change.
///
/// Channels, per Apple's WatchConnectivity docs: `updateApplicationContext` is the
/// state channel (latest wins, delivered when the Watch wakes, works while it is not
/// reachable); `sendMessage` is only a fast path while the Watch app is running.
/// `transferUserInfo` queues *every* dictionary, so it is not used for state.
@MainActor
final class PhoneSync: NSObject, ObservableObject, SyncChannel {
    static let shared = PhoneSync()

    @Published private(set) var status: SyncStatus = .idle
    @Published private(set) var lastSent: Date?
    /// Last fast-path delivery error (the context write may still have succeeded).
    @Published private(set) var messageError: String?

    /// The last payload the Watch said it applied. Without this the phone can only
    /// report what it *sent*, which is how a permanently stale Watch went unnoticed.
    @Published private(set) var lastAckSeq: UInt64 = 0
    @Published private(set) var lastAckAt: Date? = UserDefaults.standard.object(forKey: "perch.sync.ackAt") as? Date {
        didSet { UserDefaults.standard.set(lastAckAt, forKey: "perch.sync.ackAt") }
    }

    // MARK: Link state (derived, read-only)

    /// System state of the Watch connection, refreshed whenever WatchConnectivity
    /// reports a change. `isPaired` and `isWatchAppInstalled` are only meaningful on an
    /// activated session, so `refreshLinkState` clears them while it is inactive.
    @Published private(set) var isSupported = WCSession.isSupported()
    @Published private(set) var isActivated = false
    /// The first activation ended, whatever came of it.
    @Published private(set) var activationSettled = false
    @Published private(set) var isPaired = false
    @Published private(set) var isWatchAppInstalled = false

    /// The accounts the Watch last confirmed, as a digest. Every launch sends a fresh
    /// payload, so by sequence number alone an up-to-date Watch whose app is closed would
    /// read as "waiting" each time this app opens.
    private static let confirmedKey = "perch.sync.confirmedAccounts"
    private static func accountsDigest(_ accounts: [XAccount]) -> String {
        let raw = accounts.map { $0.id + ":" + $0.credentials.authToken }.joined(separator: "|")
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// When an account or its login last changed here; nil = not since this was first noted.
    private static let knownAccountsKey = "perch.sync.knownAccounts"
    private static let accountsChangedKey = "perch.sync.accountsChangedAt"
    private var accountsChangedAt: Date? { UserDefaults.standard.object(forKey: Self.accountsChangedKey) as? Date }
    private func noteAccounts(_ accounts: [XAccount]) {
        let defaults = UserDefaults.standard
        let digest = Self.accountsDigest(accounts), known = defaults.string(forKey: Self.knownAccountsKey)
        guard digest != known else { return }
        defaults.set(digest, forKey: Self.knownAccountsKey)
        if known != nil { defaults.set(Date(), forKey: Self.accountsChangedKey) }
    }

    /// The Watch confirmed the newest payload this installation sent, or an earlier one
    /// with the same accounts.
    var isConfirmed: Bool {
        if lastAckAt != nil, UserDefaults.standard.string(forKey: Self.confirmedKey) == Self.accountsDigest(AppModel.shared.accounts) {
            return true
        }
        guard lastSentSeq > 0, lastAckSeq > 0, lastAckAt != nil else { return false }
        return lastAckSeq >= lastSentSeq
    }

    /// What the Watch screen shows: the real link, not what the last attempt said.
    var linkState: WatchLinkState {
        #if DEBUG
        if let overridden = Self.debugLinkStateOverride { return overridden }
        #endif
        if !isSupported { return .unsupported }
        // Still activating: "open Perch on your Watch" would be a guess. Inactive later on,
        // or activation failed: the Watch may be right there.
        if !isActivated { return activationSettled ? .waiting : .connecting }
        if !isPaired { return .noWatch }
        if !isWatchAppInstalled { return .appNotInstalled }
        return isConfirmed ? .upToDate : .waiting
    }

    /// Re-reads pairing and install state. Never sends anything.
    func refreshLinkState() {
        guard let session else {
            if isSupported { isSupported = false }
            if isActivated { isActivated = false }
            return
        }
        if !isSupported { isSupported = true }
        let active = session.activationState == .activated
        if isActivated != active { isActivated = active }
        // Reading these on an inactive session is not defined; keep "not linked" until
        // the session reports that it is activated again.
        let paired = active && session.isPaired
        if isPaired != paired { isPaired = paired }
        let installed = active && session.isWatchAppInstalled
        if isWatchAppInstalled != installed { isWatchAppInstalled = installed }
    }

    #if DEBUG
    /// UI-test hook: `-PerchWatchLink unsupported|noWatch|appNotInstalled|waiting|upToDate`.
    private static var debugLinkStateOverride: WatchLinkState? {
        guard let raw = UserDefaults.standard.string(forKey: "PerchWatchLink") else { return nil }
        switch raw.lowercased() {
        case "unsupported": return .unsupported
        case "nowatch", "no-watch": return .noWatch
        case "appnotinstalled", "app-missing": return .appNotInstalled
        case "waiting": return .waiting
        case "uptodate", "up-to-date": return .upToDate
        default: return nil
        }
    }
    #endif

    var messageErrorText: String? { messageError }

    /// The live message is only a fast path: a closed Watch app is the normal case. By
    /// code, not by text (the text is in the phone's language).
    private static func describe(_ error: Error) -> String {
        let e = error as NSError
        if e.domain == WCErrorDomain, e.code == WCError.Code.notReachable.rawValue {
            return "The Watch app is closed. It updates when you open it."
        }
        return error.localizedDescription
    }

    var statusText: String {
        switch status {
        case .idle: return "Not synced yet"
        case .unavailable(let why): return why
        case .sent(let d):
            if lastAckSeq > 0, lastAckSeq >= lastSentSeq, let at = lastAckAt {
                return "Watch confirmed \(RelativeTime.ago(at))"
            }
            return "Sent to Watch \(RelativeTime.ago(d))"
        case .failed(let why): return why
        }
    }

    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    /// Everything the payload depends on, as one comparable value.
    private struct Fingerprint: Equatable {
        var accounts: [XAccount]
        var activeAccountId: String?
        var configUpdatedAt: String
        var materialAt: Date?
        var override: String?
    }

    private var lastFingerprint: Fingerprint?
    private var pendingSend: Task<Void, Never>?
    /// `start()` runs from `onAppear`: it must make exactly one observer, or every extra
    /// call duplicates every send.
    private var started = false
    /// Monotonic send counter (persisted): the Watch applies only newer payloads, so a
    /// stale re-delivered context (e.g. the pre-logout state) can never be applied again.
    private static let seqKey = "perch.sync.seq"
    private var seq: UInt64 {
        get { UInt64(UserDefaults.standard.string(forKey: Self.seqKey) ?? "") ?? 0 }
        set { UserDefaults.standard.set(String(newValue), forKey: Self.seqKey) }
    }
    private func nextSeq() -> UInt64 { let n = seq + 1; seq = n; return n }

    /// Identifies this installation. The Watch compares `(origin, seq)` pairs, so a
    /// reinstalled iPhone (whose counter restarts at 1) is applied instead of being
    /// silently dropped forever by a Watch holding a higher counter.
    private static let originKey = "perch.sync.origin"
    private var origin: String {
        if let s = UserDefaults.standard.string(forKey: Self.originKey), !s.isEmpty { return s }
        let s = UUID().uuidString
        UserDefaults.standard.set(s, forKey: Self.originKey)
        return s
    }

    /// The Watch asked for the full endpoint config (it has none or a different version).
    private var pendingWantConfig = false
    /// `Reset sync`: apply regardless of seq on the Watch, send the full config again.
    private var pendingReset = false
    /// Config version last delivered, so the ~35 KB config is sent only when it changed.
    /// Persisted: in memory it made every phone launch re-send the whole config.
    private static let configSentKey = "perch.sync.configSent"
    private var lastSentConfigUpdatedAt: String? {
        get { UserDefaults.standard.string(forKey: Self.configSentKey) }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: Self.configSentKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.configSentKey)
            }
        }
    }

    private var lastSentSeq: UInt64 = 0
    private var resendAttempts = 0
    private var lastResendAt = Date.distantPast

    func start() {
        guard !started else { return }
        started = true
        refreshLinkState()
        guard let session else { status = .unavailable("WatchConnectivity unsupported"); return }
        session.delegate = self
        session.activate()
        AppModel.shared.sync = self
        let store = AppModel.shared.store
        Task { [weak self] in
            await store.observe { [weak self] in
                Task { @MainActor in self?.storeChanged() }
            }
            self?.noteAccounts(await store.accounts)
        }
    }

    private func storeChanged() {
        Task { [weak self] in
            guard let self else { return }
            let fp = await self.fingerprint()
            self.noteAccounts(fp.accounts)
            guard fp != self.lastFingerprint else { return }
            self.lastFingerprint = fp
            self.scheduleSend()
        }
    }

    /// A failed context write must not be remembered as delivered: clear the fingerprint
    /// (the next store event retries) and try once more shortly, while the Watch is there.
    private func retrySoon() {
        lastFingerprint = nil
        guard AppModel.shared.isLoggedIn || logoutPending else { return }
        pendingSend?.cancel()
        pendingSend = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard let s = self.session, s.isWatchAppInstalled else { return }
            self.sendCurrentState()
        }
    }

    private func fingerprint() async -> Fingerprint {
        let store = AppModel.shared.store
        return Fingerprint(accounts: await store.accounts,
                           activeAccountId: await store.activeAccountId,
                           configUpdatedAt: await store.config.updatedAt,
                           materialAt: await store.material?.fetchedAt,
                           override: await store.remoteOverrideURL?.absoluteString)
    }

    /// A login writes accounts, then the profile, then the signing material within
    /// moments: send the newest state once. The window is a coalescing interval, not a
    /// wait for some other work to finish.
    private func scheduleSend() {
        pendingSend?.cancel()
        pendingSend = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            guard let p = await self.payload(), !Task.isCancelled else { return }
            if !self.send(p) { self.retrySoon() }
        }
    }

    /// "Sync to Watch now" and the Watch's request.
    func syncNow() { scheduleSend() }

    /// The repair path: forget what we believe the Watch has, resend everything
    /// (accounts, config, material) and tell it to drop its applied floor.
    func resetSync() {
        lastAckSeq = 0
        lastAckAt = nil
        resendAttempts = 0
        UserDefaults.standard.removeObject(forKey: Self.confirmedKey)
        lastSentConfigUpdatedAt = nil
        pendingWantConfig = true
        pendingReset = true
        lastFingerprint = nil
        scheduleSend()
    }

    func sendLogout() {
        pendingSend?.cancel()      // a queued update must never land after the logout
        pendingSend = nil
        logoutPending = true
        if !send(SyncPayload(command: .logout, seq: nextSeq(), origin: origin)) { retrySoon() }
    }

    /// The owner logged out here, but the Watch has not been told yet (its session was
    /// still activating). Persisted, so quitting the app does not leave the Watch logged
    /// in. Only a real logout sets it: an iPhone that is merely empty (a reinstall) must
    /// never log the Watch out by itself.
    private static let logoutPendingKey = "perch.sync.logoutPending"
    private var logoutPending: Bool {
        get { UserDefaults.standard.bool(forKey: Self.logoutPendingKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.logoutPendingKey) }
    }

    /// The session became usable: send the accounts, or the logout it missed.
    private func sendCurrentState() {
        if AppModel.shared.isLoggedIn { syncNow() } else if logoutPending { sendLogout() }
    }

    /// nil: nothing to say. An iPhone that is merely empty (new, restored, a first login
    /// that was turned down) must not log the Watch out; a real logout sets `logoutPending`.
    private func payload() async -> SyncPayload? {
        // Not before X has answered; `login` asks for a send when it is done.
        if AppModel.shared.isVerifyingLogin { return nil }
        let store = AppModel.shared.store
        let accounts = await store.accounts
        guard !accounts.isEmpty || logoutPending else { return nil }
        let seq = nextSeq()
        let o = origin
        let reset: Bool? = pendingReset ? true : nil
        if accounts.isEmpty {
            return SyncPayload(command: .logout, seq: seq, origin: o, reset: reset)
        }
        let cfg = await store.config
        let includeConfig = pendingWantConfig || pendingReset || cfg.updatedAt != lastSentConfigUpdatedAt
        return SyncPayload(command: .update, credentials: await store.credentials, accounts: accounts,
                           config: includeConfig ? cfg : nil, material: await store.material,
                           remoteOverrideURL: await store.remoteOverrideURL?.absoluteString,
                           remoteOverrideIsAuthoritative: true,
                           activeAccountId: await store.activeAccountId,
                           configUpdatedAt: cfg.updatedAt, seq: seq, origin: o, reset: reset)
    }

    @discardableResult
    private func send(_ p: SyncPayload) -> Bool {
        guard let session, session.activationState == .activated else {
            status = .unavailable("Watch session not active"); return false
        }
        guard session.isPaired else { status = .unavailable("No paired Apple Watch"); return false }
        guard session.isWatchAppInstalled else { status = .unavailable("Perch isn't installed on the Watch"); return false }
        let dict = p.dictionary()
        // Never send an empty context: it would replace the Watch's copy of the state.
        guard dict[SyncPayload.key] != nil else { status = .failed("Couldn't encode the session"); return false }
        var ok = true
        do {
            try session.updateApplicationContext(dict)
            lastSent = Date()
            lastSentSeq = p.seq ?? lastSentSeq
            status = .sent(Date())
            messageError = nil
            if p.config != nil {
                lastSentConfigUpdatedAt = p.configUpdatedAt
                pendingWantConfig = false
            }
            if p.reset == true { pendingReset = false }
            // Delivered, or overtaken by a new login.
            if logoutPending { logoutPending = false }
        } catch {
            // Too big for one context (64 KB): the accounts matter, the endpoint list can
            // wait (the Watch asks for it by version).
            if p.config != nil, (error as NSError).domain == WCErrorDomain,
               (error as NSError).code == WCError.Code.payloadTooLarge.rawValue {
                var smaller = p
                smaller.config = nil
                pendingWantConfig = false
                return send(smaller)
            }
            status = .failed("Context error: \(error.localizedDescription)")
            ok = false
        }
        if session.isReachable {        // the Watch app is running: apply it now
            session.sendMessage(dict, replyHandler: nil) { [weak self] error in
                Task { @MainActor in self?.messageError = Self.describe(error) }
            }
        }
        return ok
    }

    fileprivate func handleIncoming(_ message: [String: Any]) {
        if let ack = message["ack"] as? String, let applied = Self.parseIdentity(ack) {
            // A receipt from the previous installation (or another phone) says nothing
            // about what this one sent: comparing its seq would report "confirmed"
            // while the Watch holds an old account.
            guard applied.origin == origin else { return }
            lastAckSeq = applied.seq
            lastAckAt = Date()
            if applied.seq >= lastSentSeq {
                // Caught up. The repair budget is only for real mismatches: an ack that
                // is one behind is normal (the next payload went out first), and spending
                // the budget on it would disable the repair for the rest of the launch.
                resendAttempts = 0
                UserDefaults.standard.set(Self.accountsDigest(AppModel.shared.accounts), forKey: Self.confirmedKey)
            } else if resendAttempts < 3, Date().timeIntervalSince(lastResendAt) > 10 {
                resendAttempts += 1
                lastResendAt = Date()
                scheduleSend()
            }
            return
        }
        if message["request"] as? String == "sync" {
            // The Watch also asks when X has signed it out: does this login still work?
            // About the Watch's account: this iPhone's own may be another one.
            let expired = message["expired"] as? String
            Task {
                if let expired, AppModel.shared.accounts.contains(where: { $0.id == expired }) {
                    await AppModel.shared.switchAccount(to: expired)
                }
                AppModel.shared.recheckViewer()
            }
            if message["wantConfig"] as? Bool == true { pendingWantConfig = true }
            // The Watch tells us what it already has; resend when we are ahead.
            if let raw = message["applied"] as? String, let applied = Self.parseIdentity(raw),
               applied.seq < lastSentSeq {
                scheduleSend()
            } else {
                syncNow()
            }
        } else if let p = SyncPayload.from(dictionary: message), p.command == .logout {
            // A queued logout from an earlier session must not wipe a newer login.
            // By when the logins last changed: every launch sends, so "older than the last
            // send" undid a logout made while the two were apart.
            if let changed = accountsChangedAt, p.sentAt < changed { return }
            // Logging out on the Watch logs out the iPhone too. The .logout it sends back
            // changes nothing there, but replaces the stored context with the old accounts.
            Task { await AppModel.shared.logout() }
        }
    }

    /// "origin:seq" for both the Watch's ack and its sync request.
    private static func parseIdentity(_ raw: String) -> (origin: String, seq: UInt64)? {
        let parts = raw.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let seq = UInt64(parts[1]), seq > 0 else { return nil }
        return (String(parts[0]), seq)
    }
}

extension PhoneSync: WCSessionDelegate {
    /// A saved post's file, or the list of them.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard let kind = file.metadata?["saved"] as? String, let own = SavedCopyStore.takeOver(file.fileURL) else { return }
        let name = file.metadata?["name"] as? String
        Task { @MainActor in SavedCopyStore.shared.received(own, kind: kind, name: name) }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            self.activationSettled = true
            self.refreshLinkState()
            if activationState == .activated {
                self.sendCurrentState()
                SavedCopyStore.shared.askForMissing()
            } else {
                self.status = .unavailable("Inactive: \(error?.localizedDescription ?? "")")
            }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in self.refreshLinkState() }
    }

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
        Task { @MainActor in self.refreshLinkState() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.refreshLinkState()
            if session.isWatchAppInstalled {
                self.sendCurrentState()
                SavedCopyStore.shared.askForMissing()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let box = MessageBox(message)
        Task { @MainActor in self.handleIncoming(box.value) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        replyHandler(["ok": true])
        let box = MessageBox(message)
        Task { @MainActor in self.handleIncoming(box.value) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let box = MessageBox(userInfo)
        Task { @MainActor in self.handleIncoming(box.value) }
    }
}
