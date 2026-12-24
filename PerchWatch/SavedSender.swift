import CryptoKit
import Foundation
import WatchConnectivity
import XKit

/// Copies the saved posts to the iPhone, one way. The Watch sends its list; the iPhone
/// answers with the files it does not have, and only those follow. Both are queued by
/// watchOS, so neither app has to be open for the rest to arrive.
@MainActor
final class SavedSender {
    static let shared = SavedSender()

    /// Keys of the messages; `PhoneSync` and `SavedCopyStore` use the same ones.
    nonisolated static let key = "saved"
    /// The list the iPhone has received, so a launch with nothing new sends nothing.
    private static let deliveredKey = "perch.saved.delivered"
    private var delivered: String? {
        get { UserDefaults.standard.string(forKey: Self.deliveredKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.deliveredKey) }
    }

    /// True until this launch has compared its list with the delivered one.
    private var mayDiffer = true
    private var pending: Task<Void, Never>?

    private var session: WCSession? {
        guard WCSession.isSupported() else { return nil }
        let s = WCSession.default
        return s.activationState == .activated && s.isCompanionAppInstalled ? s : nil
    }

    /// The list changed. Sent a moment later: one save writes it several times.
    func changed() {
        mayDiffer = true
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await sendList()
        }
    }

    /// On screen, or the link came up: whatever could not be sent before.
    func resume() { if mayDiffer { changed() } }

    private func sendList() async {
        guard let session else { return }
        let store = SavedStore.shared
        let index = SavedIndex(posts: store.items, removed: store.removedIDs, sentAt: Date())
        // Nothing was ever saved: no list to send.
        guard !index.posts.isEmpty || !index.removed.isEmpty else { return }
        let made = await Task.detached(priority: .utility) { Self.write(index) }.value
        guard let (file, digest) = made else { return }
        let onTheWay = session.outstandingFileTransfers.filter { $0.file.metadata?[Self.key] as? String == "list" }
        // An older list must not arrive after this state, also when the iPhone already has this one.
        onTheWay.filter { $0.file.metadata?["digest"] as? String != digest }.forEach { $0.cancel() }
        guard digest != delivered, !onTheWay.contains(where: { $0.file.metadata?["digest"] as? String == digest }) else {
            mayDiffer = false
            try? FileManager.default.removeItem(at: file)
            return
        }
        mayDiffer = false
        session.transferFile(file, metadata: [Self.key: "list", "digest": digest])
    }

    /// The digest leaves the time out: the same posts are the same list.
    private nonisolated static func write(_ index: SavedIndex) -> (URL, String)? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let posts = try? encoder.encode(index.posts), let removed = try? encoder.encode(index.removed),
              let all = try? encoder.encode(index) else { return nil }
        let digest = SHA256.hash(data: posts + removed).map { String(format: "%02x", $0) }.joined()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("saved-\(UUID().uuidString).json")
        do { try all.write(to: file, options: .atomic) } catch { return nil }
        return (file, digest)
    }

    /// True: the message was about saved posts.
    func handle(_ message: [String: Any]) -> Bool {
        switch message[Self.key] as? String {
        case "ask":         // a new iPhone app: it has no list at all
            delivered = nil
            mayDiffer = true
            // At once: in the background there may be no three seconds.
            Task { await sendList() }
        case "want":
            guard let session, let names = message["names"] as? [String] else { return true }
            let onTheWay = Set(session.outstandingFileTransfers.map(\.file.fileURL.lastPathComponent))
            for file in SavedStore.shared.filesToCopy(names) where !onTheWay.contains(file.lastPathComponent) {
                session.transferFile(file, metadata: [Self.key: "file", "name": file.lastPathComponent])
            }
        default:
            return false
        }
        return true
    }

    /// A list was delivered, or given up. A failed picture is asked for again by the iPhone.
    func finished(list digest: String, delivered isDelivered: Bool) {
        if isDelivered { delivered = digest } else if digest != delivered { mayDiffer = true }
    }
}
