import Foundation
import XKit

/// Videos already watched, so the next time they start at once and cost no data.
///
/// watchOS has no way to keep what the player streams, so a copy is loaded once the player
/// itself has everything (the link is free then). Bounded three ways: all videos together,
/// one video, and the room left on the Watch. In Caches: watchOS may empty it when it needs
/// the space.
@MainActor
final class VideoStore {
    static let shared = VideoStore()

    nonisolated private static let totalBytes: Int64 = 200 * 1024 * 1024
    nonisolated private static let videoBytes: Int64 = 40 * 1024 * 1024
    nonisolated private static let roomBytes: Int64 = 1024 * 1024 * 1024
    /// No cookies: the videos are on X's public file server.
    nonisolated private static let session = URLSession(configuration: .ephemeral)

    private let folder: URL? = {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("PerchVideos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    /// The one copy being loaded.
    private var current: (id: String, task: Task<Void, Never>)?

    /// The kept file, marked as used now.
    func file(for id: String) -> URL? {
        guard let url = url(id), FileManager.default.fileExists(atPath: url.path) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return url
    }

    func remove(_ id: String) {
        if let url = url(id) { try? FileManager.default.removeItem(at: url) }
    }

    /// - Parameter seconds: the video's length, to leave a long one alone before loading it.
    /// - Returns: false when another one is still being loaded: ask again later.
    func keep(_ id: String, from source: XVideoVariant, seconds: Double) -> Bool {
        guard !source.url.isFileURL, let folder, let target = url(id),
              !FileManager.default.fileExists(atPath: target.path),
              !ProcessInfo.processInfo.isLowPowerModeEnabled,
              Double(source.bitrate ?? 0) / 8 * seconds < Double(Self.videoBytes) else { return true }
        guard current == nil else { return current?.id == id }
        current = (id, Task {
            await Self.load(source.url, to: target, in: folder)
            if current?.id == id { current = nil }
        })
        return true
    }

    /// Another video starts: the link is for that one.
    func makeWay(for id: String) {
        guard let current, current.id != id else { return }
        current.task.cancel()
        self.current = nil
    }

    /// Logout or a removed account: what it watched may have been from a private account.
    func clear() {
        current?.task.cancel()
        current = nil
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return }
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    private func url(_ id: String) -> URL? {
        KeptFiles.name(for: id).flatMap { folder?.appendingPathComponent($0) }
    }

    nonisolated private static func load(_ source: URL, to target: URL, in folder: URL) async {
        guard hasRoom(folder), let (file, response) = try? await session.download(from: source) else { return }
        let fm = FileManager.default
        defer { try? fm.removeItem(at: file) }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) ?? 0
        guard !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200, size > 0, size <= videoBytes,
              // Cut off: a file that ends early would play and then stop.
              response.expectedContentLength <= 0 || response.expectedContentLength == size else { return }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []).map { url in
            let v = try? url.resourceValues(forKeys: keys)
            return KeptFiles.File(name: url.lastPathComponent, size: Int64(v?.fileSize ?? 0),
                                  lastUsed: v?.contentModificationDate ?? .distantPast)
        }
        for name in KeptFiles.toRemove(files, limit: totalBytes, incoming: size) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        // watchOS may have emptied Caches, folder and all.
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.moveItem(at: file, to: target)
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
    }

    nonisolated private static func hasRoom(_ folder: URL) -> Bool {
        guard let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        else { return false }
        return Int64(free) > roomBytes
    }
}
