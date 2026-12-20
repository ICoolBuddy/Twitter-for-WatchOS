import Foundation

/// The image cache `Shared/ImageLoader.swift` writes: decoded images in memory plus
/// downloaded bytes in `Caches/perch-img` (one `<FNV-1a 64 hash>.img` file per URL).
/// Settings needs a size and a way to clear it; the folder and the file naming live
/// in `ImageLoader` and are mirrored here because its `diskDir` is private.
enum ImageCacheStore {
    /// Must stay the same directory `ImageLoader` uses (`Caches/perch-img`).
    private static var directory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("perch-img", isDirectory: true)
    }

    /// Total bytes of cached images on disk (0 while the folder does not exist yet).
    static func sizeBytes() async -> Int64 {
        await Task.detached(priority: .utility) { sizeSync() }.value
    }

    /// Empties the decoded images in memory and deletes every cached image file.
    /// Returns the bytes freed. The folder itself stays, because `ImageLoader` writes
    /// into it without creating it again.
    @discardableResult
    static func clear() async -> Int64 {
        ImageLoader.shared.purge()
        return await Task.detached(priority: .utility) { clearSync() }.value
    }

    /// "12 MB", or "Empty" when nothing is cached. `.file` matches the Watch settings.
    static func format(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "Empty" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func sizeSync() -> Int64 {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])
        else { return 0 }
        var total: Int64 = 0
        for file in files {
            let size = ((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize) ?? 0
            total += Int64(size)
        }
        return total
    }

    private static func clearSync() -> Int64 {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])
        else { return 0 }
        let fm = FileManager.default
        var freed: Int64 = 0
        for file in files {
            let size = ((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize) ?? 0
            do {
                try fm.removeItem(at: file)
                freed += Int64(size)
            } catch {
                // A file the loader is writing at this moment may fail to delete; it
                // is still in the cache and the next clear removes it.
            }
        }
        return freed
    }
}
