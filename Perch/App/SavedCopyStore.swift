import Foundation
import WatchConnectivity
import XKit

/// The iPhone's copy of the posts saved on the Watch: the list and their files. The rules
/// for what a new list changes are in `SavedCopies` (XKit).
@MainActor
final class SavedCopyStore: ObservableObject {
    static let shared = SavedCopyStore()

    @Published private(set) var copies = SavedCopies()
    /// The files that have arrived.
    @Published private(set) var present: Set<String> = []

    var posts: [SavedPost] { copies.posts }

    /// The list is there but cannot be read (woken before the iPhone was unlocked):
    /// nothing may be written over it.
    private var unread = false
    #if DEBUG
    private var isFixture = false
    #endif

    /// Application Support: the system never empties it, and it is in the iPhone's backup.
    private nonisolated static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PerchSaved", isDirectory: true)
    }()
    private var directory = SavedCopyStore.folder
    private var listURL: URL { directory.appendingPathComponent("copies.json") }
    private nonisolated static let arrivalPrefix = "arriving-"

    private init() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
        tidy()
    }

    /// Once per launch: what an interrupted arrival left, the Watch's small copy next to the
    /// iPhone's own, and videos of 1.1.4 that went into the backup.
    private func tidy() {
        guard !unread else { return }
        let fm = FileManager.default
        for name in present where name.hasPrefix(Self.arrivalPrefix) {
            let file = directory.appendingPathComponent(name)
            let made = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            if Date().timeIntervalSince(made) > 3600 { try? fm.removeItem(at: file); present.remove(name) }
        }
        for attachment in posts.flatMap(\.attachments) { dropWatchCopy(of: attachment) }
        for name in present { keepOutOfBackup(name) }
    }

    /// The iPhone's own file is here: the Watch's small one of the same is not needed.
    private func dropWatchCopy(of attachment: SavedPost.Attachment) {
        guard present.contains(attachment.name), let small = attachment.watchFile, present.contains(small) else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(small))
        present.remove(small)
    }

    /// Hundreds of megabytes: not for the iPhone's backup.
    private func keepOutOfBackup(_ name: String) {
        guard name.hasSuffix(".mp4") else { return }
        var file = directory.appendingPathComponent(name)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    func has(_ name: String) -> Bool { present.contains(name) }

    private func load() {
        do {
            let data = try Data(contentsOf: listURL)
            unread = false
            if let stored = try? JSONDecoder().decode(SavedCopies.self, from: data) {
                copies = stored
            } else {
                // Not readable by this version: kept aside, and the Watch is asked again.
                try? FileManager.default.moveItem(at: listURL, to: directory.appendingPathComponent("unreadable.json"))
            }
        } catch {
            unread = (error as? CocoaError)?.code != .fileReadNoSuchFile
        }
        present = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
    }

    private func save() -> Bool {
        guard !unread, let data = try? JSONEncoder().encode(copies) else { return false }
        return (try? data.write(to: listURL, options: .atomic)) != nil
    }

    // MARK: From the Watch

    /// The system deletes the file as soon as its callback returns: it is moved out first.
    nonisolated static func takeOver(_ file: URL) -> URL? {
        let own = folder.appendingPathComponent(arrivalPrefix + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? FileManager.default.moveItem(at: file, to: own)) != nil else { return nil }
        // A move keeps the old date, and `tidy` removes what arrived long ago.
        try? FileManager.default.setAttributes([.creationDate: Date()], ofItemAtPath: own.path)
        return own
    }

    func received(_ file: URL, kind: String, name: String?) {
        defer { try? FileManager.default.removeItem(at: file) }      // whatever was not kept
        if unread { load() }
        guard !unread else { return }
        switch kind {
        case "list":
            guard let data = try? Data(contentsOf: file),
                  let index = try? JSONDecoder().decode(SavedIndex.self, from: data) else { return }
            let before = copies
            guard copies.apply(index) else { return }
            guard save() else { copies = before; return }
            deleteOrphans()
            askForMissing()
        case "file":
            // Only a name a post here uses: also what keeps it inside the folder.
            guard let name, copies.files.contains(name) else { return }
            let target = directory.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: target)
            if (try? FileManager.default.moveItem(at: file, to: target)) != nil {
                present.insert(name)
                keepOutOfBackup(name)
            }
        default: break
        }
    }

    /// Loads what is not here from X, and asks the Watch for the list when there is none yet,
    /// else for the files X no longer has.
    func askForMissing() {
        #if DEBUG
        if isFixture { return }
        #endif
        if unread { load() }
        guard !unread else { return }
        load(from: .shared)
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isWatchAppInstalled else { return }
        let message: [String: Any]
        if copies.appliedAt == nil {
            message = ["saved": "ask"]
        } else {
            // A message holds 64 KB; the rest is asked for the next time.
            let names = Array(copies.toAsk(having: present, gone: SavedDownloads.shared.gone).prefix(500))
            guard !names.isEmpty else { return }
            message = ["saved": "want", "names": names]
        }
        // Only the newest question counts.
        session.outstandingUserInfoTransfers.filter { $0.userInfo["saved"] != nil }.forEach { $0.cancel() }
        let box = MessageBox(message)
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil) { _ in WCSession.default.transferUserInfo(box.value) }
        } else {
            session.transferUserInfo(message)
        }
    }

    // MARK: On the iPhone

    func remove(_ id: String) {
        guard !unread else { return }
        copies.remove(id, at: Date())
        if save() { deleteOrphans() }
        load(from: .shared)        // stops the downloads of a removed post
    }

    // MARK: From X

    /// The iPhone loads everything itself: quicker than from the Watch, and sharper.
    private func load(from downloads: SavedDownloads) {
        downloads.load(copies.toLoad(having: present, gone: downloads.gone))
    }

    func downloaded(_ file: URL, name: String) {
        defer { try? FileManager.default.removeItem(at: file) }
        if unread { load() }
        guard copies.files.contains(name) else { return }
        let target = directory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: target)
        guard (try? FileManager.default.moveItem(at: file, to: target)) != nil else { return }
        present.insert(name)
        keepOutOfBackup(name)
        posts.flatMap(\.attachments).filter { $0.name == name }.forEach(dropWatchCopy)
    }

    /// The best file here: the iPhone's own, else the Watch's. nil: none yet.
    func url(_ attachment: SavedPost.Attachment?) -> URL? {
        guard let attachment else { return nil }
        return url(attachment.name) ?? url(attachment.watchFile)
    }

    /// False: neither X nor the Watch has it.
    func canArrive(_ attachment: SavedPost.Attachment) -> Bool {
        attachment.watchFile != nil || (attachment.url != nil && !SavedDownloads.shared.gone.contains(attachment.name))
    }

    /// Files no post here uses, except what is just arriving.
    private func deleteOrphans() {
        let keep = copies.files
        for name in present where !keep.contains(name) && name.contains("-") && !name.hasPrefix(Self.arrivalPrefix) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            present.remove(name)
        }
    }

    /// nil: not saved, or not here yet.
    func url(_ name: String?) -> URL? {
        guard let name, present.contains(name) else { return nil }
        return directory.appendingPathComponent(name)
    }

    /// Pictures and videos that are not here yet but can still come.
    var arriving: [SavedPost.Attachment] {
        posts.flatMap { post in post.tweet.displayed.media.indices.compactMap(post.attachment(at:)) }
            .filter { url($0) == nil && canArrive($0) }
    }

    #if DEBUG
    func debugShow(_ index: SavedIndex, files: [String: Data]) {
        isFixture = true
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("PerchSavedFixture", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, data) in files { try? data.write(to: directory.appendingPathComponent(name)) }
        copies = SavedCopies()
        copies.apply(index)
        present = Set(files.keys)
    }
    #endif
}
