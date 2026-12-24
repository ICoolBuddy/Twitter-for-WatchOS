import Foundation

/// What the iPhone sends to the Watch over WatchConnectivity.
/// Encoded as a single `Data` blob under `SyncPayload.key` in the userInfo /
/// application context dictionaries.
public struct SyncPayload: Codable, Sendable, Equatable {
    public static let key = "perch.sync"

    public enum Command: String, Codable, Sendable {
        case update   // credentials/config/material changed
        case logout   // wipe everything
    }

    public var command: Command
    public var credentials: XCredentials?
    /// All accounts known to the iPhone. `nil` in payloads from older builds.
    public var accounts: [XAccount]?
    public var config: EndpointConfig?
    public var material: TransactionMaterial?
    public var remoteOverrideURL: String?
    /// True when `remoteOverrideURL` is the sender's current value, so `nil` means "cleared".
    /// Absent in payloads from older builds, where `nil` means "don't change it".
    public var remoteOverrideIsAuthoritative: Bool?
    /// The iPhone's active account; used only when the Watch has none yet (a fresh Watch
    /// adopts it instead of the oldest account). Absent in older payloads.
    public var activeAccountId: String?
    /// Version of the iPhone's endpoint config. The config itself is sent only when it
    /// changed or the Watch asked for it; a Watch whose version differs asks again.
    public var configUpdatedAt: String?
    /// Monotonic per-iPhone send counter. The Watch applies a payload only when this is
    /// newer than the last one it applied, so a re-delivered (stale) context — e.g. the
    /// pre-logout state — can never be applied twice. Absent in older payloads.
    public var seq: UInt64?
    /// Identifies the sending installation. `seq` is only comparable within one origin,
    /// so a reinstalled iPhone (whose counter restarts at 1) is still understood by a
    /// Watch that remembers a higher `seq` from the previous install.
    public var origin: String?
    /// Sent by the iPhone's "Reset sync": the Watch clears its applied floor and applies
    /// this payload unconditionally. Absent = a normal ordered payload.
    public var reset: Bool?
    public var sentAt: Date

    public init(command: Command, credentials: XCredentials? = nil, accounts: [XAccount]? = nil,
                config: EndpointConfig? = nil, material: TransactionMaterial? = nil,
                remoteOverrideURL: String? = nil, remoteOverrideIsAuthoritative: Bool? = nil,
                activeAccountId: String? = nil, configUpdatedAt: String? = nil,
                seq: UInt64? = nil, origin: String? = nil, reset: Bool? = nil,
                sentAt: Date = Date()) {
        self.command = command; self.credentials = credentials; self.accounts = accounts
        self.config = config; self.material = material
        self.remoteOverrideURL = remoteOverrideURL
        self.remoteOverrideIsAuthoritative = remoteOverrideIsAuthoritative
        self.activeAccountId = activeAccountId
        self.configUpdatedAt = configUpdatedAt
        self.seq = seq
        self.origin = origin
        self.reset = reset
        self.sentAt = sentAt
    }

    public func encoded() throws -> Data { try JSONEncoder.iso.encode(self) }

    public static func decode(_ data: Data) throws -> SyncPayload { try JSONDecoder.iso.decode(SyncPayload.self, from: data) }

    public func dictionary() -> [String: Any] {
        guard let d = try? encoded() else { return [:] }
        return [Self.key: d]
    }

    public static func from(dictionary: [String: Any]) -> SyncPayload? {
        guard let d = dictionary[key] as? Data else { return nil }
        return try? decode(d)
    }

    /// Applies the payload to a session store. Newer-wins for config.
    public func apply(to store: XSessionStore) async {
        switch command {
        case .logout:
            await store.wipe()
        case .update:
            let before = await store.activeAccountId
            if let accounts {
                await store.replaceAccounts(accounts)
                // First sync on a fresh Watch, or the Watch's own account is gone from the
                // iPhone: adopt the iPhone's account, not `accounts.first`.
                let kept = before.map { id in accounts.contains { $0.id == id } } ?? false
                if !kept, let id = activeAccountId, accounts.contains(where: { $0.id == id }) {
                    await store.setActiveAccount(id)
                }
            } else if let credentials {
                // Payload from an older iPhone build: a single account.
                _ = await store.upsertAccount(credentials, user: nil)
            }
            if let config {
                // The Watch may have read X's newer list itself ("Update endpoints"): an older
                // one from the iPhone only adds what is missing.
                let own = await store.config
                await store.setConfig(config.updatedAt >= own.updatedAt ? own.merging(config) : config.merging(own))
            }
            // The Watch renews its key itself when X turns one down: an older one from the
            // iPhone must not replace it.
            if let material {
                let own = await store.material
                if material.replaces(own) { await store.setMaterial(material) }
            }
            if remoteOverrideIsAuthoritative == true {
                await store.setRemoteOverrideURL(remoteOverrideURL.flatMap(URL.init(string:)))
            } else if let remoteOverrideURL {
                await store.setRemoteOverrideURL(URL(string: remoteOverrideURL))
            }
        }
    }
}

/// Fetches an `endpoints.json` override (e.g. a raw GitHub URL).
public enum RemoteOverride {
    public static func fetch(_ url: URL, transport: HTTPTransport = URLSessionTransport()) async throws -> EndpointConfig {
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await transport.send(req)
        await RequestLog.shared.record(method: "GET", url: url, status: resp.statusCode, durationMs: 0, note: "override")
        guard (200..<300).contains(resp.statusCode) else { throw XError.server(resp.statusCode) }
        do { return try EndpointConfig.decode(data) } catch { throw XError.decoding("endpoints.json: \(error)") }
    }
}

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
