import Foundation
import Combine
import XKit

/// Offline copies of posts: the post's JSON, its avatar, its original photos and its
/// video (X's highest-bitrate MP4 with its best sound put in, see `SoundTrack`). Stored in Application Support (not Caches, which
/// the system may purge), so a saved post survives offline for good.
///
/// The post is listed immediately with its text; attachments download afterwards
/// (a plain Task while the app runs) and appear as they land.
@MainActor
final class SavedStore: ObservableObject {
    typealias SavedPost = XKit.SavedPost

    /// One named constant each (the Watch shares its storage with everything else).
    private enum Limit {
        /// A video bigger than this is saved in the next lower size, or not at all. Without the sound that
        /// is put in afterwards (1 MB a minute).
        static let videoBytes: Int64 = 1024 * 1024 * 1024
        /// Total budget for everything in `PerchSaved`.
        static let totalBytes: Int64 = 1024 * 1024 * 1024
        /// After these the video's own sound will do.
        static let soundAttempts = 3
        /// Download attempts before a missing attachment is given up on.
        static let attempts = 3
    }

    private enum SaveError: Error {
        case http(Int), tooBig, noRoom, watchFull
        /// No room: trying the others again is no use either.
        var isForAll: Bool {
            switch self {
            case .noRoom, .watchFull: return true
            case .http, .tooBig: return false
            }
        }
        var message: String {
            switch self {
            case .http(let code): return code == 404 || code == 403 ? "Media no longer available" : "Media unavailable (\(code))"
            case .tooBig: return "Video too large to save"
            case .noRoom: return "Saved posts are full (1 GB). Remove some to save more."
            case .watchFull: return "Your Watch is out of storage"
            }
        }
    }

    static let shared = SavedStore()

    @Published private(set) var items: [SavedPost] = [] {
        didSet { byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
    }
    /// Fast lookup for feed rows (`localPhoto` runs in every post's body).
    private var byID: [String: SavedPost] = [:]
    /// Ids whose attachments are still downloading.
    @Published private(set) var saving: Set<String> = []
    /// How many entries the index had when it was loaded. An empty in-memory list after
    /// a failed/corrupt load must never be written over a non-empty file.
    private var loadedCount = 0
    /// The index is on disk but could not be read (a start before the Watch was unlocked):
    /// nothing may be written over it until it has been.
    private var unread = false

    let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("saved.json") }

    private var resuming = false

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("PerchSaved", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
    }

    /// Attachments still missing (the app was suspended or killed while saving):
    /// download them again when the app comes on screen (never in a background launch),
    /// one post at a time (the Watch link is shared with the feed), unless they already
    /// failed for good.
    func resumeIncomplete() {
        readAgain()
        guard !resuming else { return }
        forgetMissingFiles()
        let pending = items.filter { (isIncomplete($0) || needsPoster($0)) && !isGivenUp($0) }
        guard !pending.isEmpty else { return }
        resuming = true
        Task {
            defer { resuming = false }
            for post in pending where isSaved(post.id) { await download(post).value }
        }
    }

    /// Names whose files are gone are dropped once per launch, so that they are fetched
    /// again: such a post showed grey boxes with no way to repair it.
    private func forgetMissingFiles() {
        guard !checkedFiles, !items.isEmpty,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        checkedFiles = true
        let present = Set(names)
        func isGone(_ name: String?) -> Bool {
            guard let name, !name.isEmpty else { return false }
            return !present.contains(name)
        }
        var changed = false
        for i in items.indices where !saving.contains(items[i].id) {
            var post = items[i]
            if isGone(post.avatarFile) { post.avatarFile = nil }
            if isGone(post.videoFile) { post.videoFile = nil }
            if isGone(post.posterFile) { post.posterFile = nil }
            post.mediaFiles = post.mediaFiles.map { isGone($0) ? "" : $0 }
            guard post.avatarFile != items[i].avatarFile || post.videoFile != items[i].videoFile
                    || post.posterFile != items[i].posterFile || post.mediaFiles != items[i].mediaFiles else { continue }
            items[i] = post
            changed = true
        }
        if changed { persist() }
    }

    private var checkedFiles = false

    /// What is missing, in words: a dropped connection used to say nothing at all.
    func problemText(_ post: SavedPost) -> String? {
        post.problem ?? (isIncomplete(post) ? "Not fully downloaded" : nil)
    }

    private func isGivenUp(_ post: SavedPost) -> Bool {
        post.problem != nil && (post.failedAttempts ?? 0) >= Limit.attempts
    }

    /// A video saved by a build that did not keep its still yet: the row would be blank
    /// with no connection. Only cosmetic, so it is not "incomplete" (no error shown).
    private func needsPoster(_ post: SavedPost) -> Bool {
        post.posterFile == nil && post.tweet.displayed.media.contains { $0.type != .photo }
    }

    private func isIncomplete(_ post: SavedPost) -> Bool {
        let media = post.tweet.displayed.media
        if post.avatarFile == nil, post.tweet.displayed.author.avatarURL != nil { return true }
        if post.mediaFiles.count != media.count { return true }
        for (i, m) in media.enumerated() where m.type == .photo && post.mediaFiles[i].isEmpty { return true }
        for (i, m) in media.enumerated() where m.type != .photo {
            if post.file(at: i) == nil { return true }
        }
        return false
    }

    /// Every file a post may have in the folder, each once. Also the ones not written down
    /// yet: a save that was killed half-way left them behind for good.
    private func fileNames(_ post: SavedPost) -> [String] {
        var names = Set([post.avatarFile, post.videoFile, post.posterFile].compactMap { $0 } + post.mediaFiles)
        names.formUnion(["avatar-\(post.id).jpg", "video-\(post.id).mp4", "poster-\(post.id).jpg"])
        for i in post.tweet.displayed.media.indices {
            names.formUnion(["img-\(post.id)-\(i).jpg", "video-\(post.id)-\(i).mp4", SavedPost.poster(post.id, i)])
        }
        names.remove("")
        return Array(names)
    }

    // MARK: Queries

    func isSaved(_ id: String) -> Bool { byID[id] != nil }
    func post(_ id: String) -> SavedPost? { byID[id] }

    /// The saved avatar, for rows that must work with no connection (no file check, like
    /// `localPhoto`).
    func localAvatar(tweetID: String) -> URL? {
        guard let name = byID[tweetID]?.avatarFile, !name.isEmpty else { return nil }
        return directory.appendingPathComponent(name)
    }

    /// The saved file behind one attachment, checked on disk: the viewer opens it instead
    /// of the network copy. nil = not saved (or not downloaded yet).
    func savedCopy(tweetID: String, index: Int) -> SavedCopy? {
        guard let post = byID[tweetID] else { return nil }
        let media = post.tweet.displayed.media
        guard media.indices.contains(index) else { return nil }
        if media[index].type == .photo {
            return fileURL(post.file(at: index)).map { SavedCopy(file: $0) }
        }
        return fileURL(post.file(at: index)).map {
            SavedCopy(file: $0, poster: fileURL(post.poster(at: index)))
        }
    }

    func savedCopies(tweetID: String) -> [SavedCopy?] {
        guard let post = byID[tweetID] else { return [] }
        return post.tweet.displayed.media.indices.map { savedCopy(tweetID: tweetID, index: $0) }
    }

    func fileURL(_ name: String?) -> URL? {
        guard let name, !name.isEmpty else { return nil }
        let url = directory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Local copy of a post's photo, for lists that should not re-download it.
    /// No file-system check here (it runs on the main thread for every feed
    /// row): files in the folder only disappear through `remove`.
    func localPhoto(tweetID: String, index: Int) -> URL? {
        guard let post = byID[tweetID] else { return nil }
        let media = post.tweet.displayed.media
        if media.indices.contains(index), media[index].type != .photo {
            // A video has no photo at its index: its saved still is the thumbnail,
            // so the row looks like a feed row even with no connection.
            guard let poster = post.poster(at: index) else { return nil }
            // Only a second video in one post (rare) has to be looked for on disk.
            return poster == post.posterFile ? directory.appendingPathComponent(poster) : fileURL(poster)
        }
        guard let name = post.file(at: index) else { return nil }
        return directory.appendingPathComponent(name)
    }

    /// The posts whose pictures come from here, so the same ones are not downloaded again.
    func withLocalPictures(_ items: [TimelineItem]) -> Set<String> {
        Set(items.flatMap(\.tweets).map(\.displayed.id).filter { localPhoto(tweetID: $0, index: 0) != nil })
    }

    // MARK: The iPhone's copy

    /// Removed by hand: the iPhone drops only these. A list that is merely shorter (a new
    /// Watch, an unreadable file) must not empty its copy.
    private(set) var removedIDs: [String] {
        get { UserDefaults.standard.stringArray(forKey: "perch.saved.removed") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "perch.saved.removed") }
    }

    /// The files the iPhone asked for that belong to a saved post and are here.
    func filesToCopy(_ names: [String]) -> [URL] {
        let known = items.reduce(into: Set<String>()) { $0.formUnion($1.possibleFiles) }
        return names.filter { known.contains($0) }.compactMap { fileURL($0) }
    }

    // MARK: Save / remove

    func toggle(_ tweet: XTweet) {
        readAgain()
        if isSaved(tweet.id) {
            remove(tweet.id)
        } else {
            save(tweet)
        }
    }

    func remove(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let post = items.remove(at: i)
        // Its download stops too: the link is shared with the feed.
        downloads.removeValue(forKey: id)?.task.cancel()
        saving.remove(id)
        for url in post.tweet.displayed.media.flatMap(\.mp4sToSave) { partial[url] = nil }
        for name in sounds.keys.filter({ $0.hasPrefix("video-" + id) }) { forgetSound(name) }
        for name in fileNames(post) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
        if items.isEmpty { loadedCount = 0 }
        removedIDs = Array((removedIDs.filter { $0 != id } + [id]).suffix(1000))
        persist()
    }

    private func save(_ tweet: XTweet) {
        let initial = SavedPost(tweet: tweet, savedAt: Date(), avatarFile: nil, mediaFiles: [], videoFile: nil)
        // Text is available offline right away; attachments follow.
        items.insert(initial, at: 0)
        removedIDs.removeAll { $0 == tweet.id }
        persist()
        download(initial)
    }

    /// One download per post, which `remove` can stop. The number tells a post that was
    /// removed and saved again from its first, cancelled download.
    private var downloads: [String: (run: Int, task: Task<Void, Never>)] = [:]
    private var lastRun = 0

    @discardableResult
    private func download(_ post: SavedPost) -> Task<Void, Never> {
        if let running = downloads[post.id] { return running.task }
        lastRun += 1
        let run = lastRun
        saving.insert(post.id)
        let task = Task {
            await downloadNow(post)
            guard downloads[post.id]?.run == run else { return }
            downloads[post.id] = nil
            saving.remove(post.id)
        }
        downloads[post.id] = (run, task)
        return task
    }

    /// Fetches whatever attachments `post` is still missing (files already on disk are
    /// skipped by `fetch`).
    private func downloadNow(_ post: SavedPost) async {
        let tweet = post.tweet
        let t = tweet.displayed
        var working = post
        var problem: SaveError?
        /// Something is missing only for now.
        var hiccup = false
        var written: [String] = []
        func get(_ fetching: () async throws -> String) async -> String? {
            do {
                let n = try await fetching()
                written.append(n)
                return n
            } catch SaveError.http(let code) where SavedPost.isPassing(status: code) {
                hiccup = true
                return nil
            } catch let e as SaveError {
                if problem == nil { problem = e }
                return nil
            } catch {
                hiccup = true
                // A full Watch looked like a network hiccup: no message, retried forever.
                if problem == nil, Self.isOutOfSpace(error) { problem = .watchFull }
                return nil
            }
        }
        // The feed's `_bigger` copy: the Saved rows show avatars at up to 88 px.
        if let avatar = t.author.avatarLargeURL ?? t.author.avatarURL,
           let name = await get({ try await fetch(avatar, as: "avatar-\(tweet.id).jpg") }) {
            working.avatarFile = name
        }
        /// Nice to have: never a reason to call the post incomplete.
        func still(_ url: URL, _ name: String) async -> String? {
            do {
                let n = try await fetch(url, as: name)
                written.append(n)
                return n
            } catch SaveError.http(let code) where code == 404 || code == 403 {
                return ""
            } catch { return nil }
        }
        var files: [String] = []
        let firstVideo = t.media.firstIndex { $0.type != .photo }
        for (index, media) in t.media.enumerated() {
            if Task.isCancelled { break }
            if media.type == .photo {
                files.append(await get { try await fetchPhoto(media, as: "img-\(tweet.id)-\(index).jpg") } ?? "")
            } else if index != firstVideo {
                let name = await get { try await fetchVideo(media, as: "video-\(tweet.id)-\(index).mp4") }
                files.append(name ?? "")
                if name != nil { _ = await still(media.feedURL, SavedPost.poster(tweet.id, index)) }
            } else {
                files.append("")
                if working.videoFile == nil,
                   let name = await get({ try await fetchVideo(media, as: "video-\(tweet.id).mp4") }) {
                    working.videoFile = name
                }
                // A still for the row. Generating one from the file is not possible on
                // watchOS (AVAssetImageGenerator is unavailable), so save X's own
                // thumbnail JPEG: it is the same image the feed shows.
                if working.posterFile == nil {
                    working.posterFile = await still(media.feedURL, "poster-\(tweet.id).jpg")
                }
            }
        }
        working.mediaFiles = files
        guard isSaved(tweet.id) else {
            // Removed while downloading: don't leave the files just written behind.
            for name in written { try? FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }
            return
        }
        // Removed and saved again: the new download finds these files and goes on.
        guard !Task.isCancelled else { return }
        if isIncomplete(working) {
            if let problem, hiccup, !problem.isForAll {
                // One attachment is gone and another only failed for now: that one is still wanted.
                working.problem = problem.message
            } else if let problem {
                working.failedAttempts = (working.failedAttempts ?? 0) + 1
                // A size/room problem never fixes itself: give up right away.
                if case .tooBig = problem { working.failedAttempts = Limit.attempts }
                if case .noRoom = problem { working.failedAttempts = Limit.attempts }
                if case .watchFull = problem { working.failedAttempts = Limit.attempts }
                working.problem = problem.message
            } else {
                // A network failure is not the post's fault: it must not consume the
                // three attempts (three offline launches used to abandon it for good).
                working.problem = nil
            }
        } else {
            working.failedAttempts = nil
            working.problem = nil
        }
        update(working)
    }


    private func update(_ post: SavedPost) {
        guard let i = items.firstIndex(where: { $0.id == post.id }) else { return }
        items[i] = post
        persist()
    }

    private static func isOutOfSpace(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        while let e = current {
            if e.domain == NSCocoaErrorDomain, e.code == NSFileWriteOutOfSpaceError { return true }
            if e.domain == NSPOSIXErrorDomain, e.code == Int(ENOSPC) { return true }
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    private func fetch(_ url: URL, as name: String) async throws -> String {
        let destination = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: destination.path) { return name }
        let temporary = try await pull(url)
        defer { try? FileManager.default.removeItem(at: temporary) }
        return try await keep(temporary, as: name)
    }

    private func keep(_ temporary: URL, as name: String) async throws -> String {
        let destination = directory.appendingPathComponent(name)
        if Self.size(of: temporary) + (await usage()).total > Limit.totalBytes { throw SaveError.noRoom }
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return name
    }

    private static func size(of file: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// X's original photo; older media without it fall back to 2048 px, then 1200 px.
    private func fetchPhoto(_ media: XMedia, as name: String) async throws -> String {
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) { return name }
        var last = SaveError.http(404)
        for size in ["orig", "large", "medium"] {
            do {
                return try await fetch(media.imageURL(size: size), as: name)
            } catch SaveError.http(let code) where [400, 403, 404, 410].contains(code) {
                last = SaveError.http(code)
            }
        }
        throw last
    }

    /// The highest-bitrate size with X's best sound; a lower size only when the highest will not fit.
    private func fetchVideo(_ media: XMedia, as name: String) async throws -> String {
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) { return name }
        var urls = media.mp4sToSave
        if urls.isEmpty, let other = media.playbackURL(maxBitrate: 0) { urls = [other] }
        guard !urls.isEmpty else { throw SaveError.http(404) }
        for url in urls {
            // Ask the size before pulling a 200 MB clip over a Bluetooth-relayed link.
            if let length = await Self.length(of: url), length > Limit.videoBytes { continue }
            // First, being the smaller part: when it breaks off, the video has not been loaded for nothing.
            let sound = try await fetchSound(of: media, as: name)
            let temporary = try await pull(url)
            defer { try? FileManager.default.removeItem(at: temporary) }
            if Self.size(of: temporary) > Limit.videoBytes { continue }
            if let sound { try await Self.put(sound, into: temporary) }
            let kept = try await keep(temporary, as: name)
            forgetSound(name)
            return kept
        }
        forgetSound(name)
        throw SaveError.tooBig
    }

    nonisolated private static func length(of url: URL) async -> Int64? {
        var head = URLRequest(url: url)
        head.httpMethod = "HEAD"
        guard let (_, response) = try? await URLSession.shared.data(for: head) else { return nil }
        return (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Length").flatMap { Int64($0) }
    }

    nonisolated private static func put(_ sound: URL, into video: URL) async throws {
        _ = try SoundTrack.put(sound, into: video)
    }

    /// The best sound of a video that is being saved: how far its parts are, by the video's file name.
    private struct Sound {
        let file: URL
        let parts: [URL]
        var done = 0
    }
    private var sounds: [String: Sound] = [:]
    private var soundFailures: [String: Int] = [:]

    private func forgetSound(_ name: String) {
        soundFailures[name] = nil
        if let sound = sounds.removeValue(forKey: name) { try? FileManager.default.removeItem(at: sound.file) }
    }

    /// X's best sound as one file, or nil when the video's own will do: a GIF, an older video without a
    /// separate one, or one that keeps failing.
    private func fetchSound(of media: XMedia, as name: String) async throws -> URL? {
        guard media.type == .video, let stream = media.streamURL,
              soundFailures[name, default: 0] < Limit.soundAttempts else { return nil }
        do {
            // The folder for temporary files may be emptied between two attempts.
            if let known = sounds[name], !FileManager.default.fileExists(atPath: known.file.path) { sounds[name] = nil }
            if sounds[name] == nil {
                let master = try await Self.text(stream)
                guard let list = SoundTrack.bestPlaylist(in: master, at: stream) else { return nil }
                let playlist = try await Self.text(list)
                guard let parts = SoundTrack.parts(in: playlist, at: list) else { return nil }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("sound-" + name)
                try Data().write(to: file)
                sounds[name] = Sound(file: file, parts: parts)
            }
            while let sound = sounds[name], sound.done < sound.parts.count {
                try Task.checkCancellation()
                let next = Array(sound.parts[sound.done..<min(sound.done + 6, sound.parts.count)])
                try await Self.append(next, to: sound.file)
                sounds[name]?.done += next.count
            }
            return sounds[name]?.file
        } catch SaveError.http(let code) where !SavedPost.isPassing(status: code) {
            return nil
        } catch {
            let code = (error as? URLError)?.code
            if !(error is CancellationError), code != .cancelled, code != .notConnectedToInternet {
                soundFailures[name, default: 0] += 1
            }
            throw error
        }
    }

    nonisolated private static func data(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SaveError.http(http.statusCode)
        }
        return data
    }

    nonisolated private static func text(_ url: URL) async throws -> String {
        String(decoding: try await data(url), as: UTF8.self)
    }

    /// Loads the parts side by side and writes them in their order: all of them or none.
    nonisolated private static func append(_ urls: [URL], to file: URL) async throws {
        let parts = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for (index, url) in urls.enumerated() {
                group.addTask {
                    let part = try await data(url)
                    return (index, part)
                }
            }
            var parts = [Data](repeating: Data(), count: urls.count)
            for try await (index, part) in group { parts[index] = part }
            return parts
        }
        let out = try FileHandle(forWritingTo: file)
        defer { try? out.close() }
        let end = try out.seekToEnd()
        do {
            for part in parts { try out.write(contentsOf: part) }
        } catch {
            try? out.truncate(atOffset: end)
            throw error
        }
    }

    /// What an interrupted download had already received, by address: a long video over
    /// Bluetooth began again from zero each time the wrist went down.
    private var partial: [URL: Data] = [:]

    private func pull(_ url: URL) async throws -> URL {
        do {
            let file: URL, response: URLResponse
            if let received = partial.removeValue(forKey: url) {
                (file, response) = try await URLSession.shared.download(resumeFrom: received)
            } else {
                (file, response) = try await URLSession.shared.download(from: url)
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                try? FileManager.default.removeItem(at: file)
                throw SaveError.http(http.statusCode)
            }
            return file
        } catch {
            if let received = (error as? URLError)?.downloadTaskResumeData { partial[url] = received }
            throw error
        }
    }

    /// The budget for everything in `PerchSaved` (for the usage line).
    var budgetBytes: Int64 { Limit.totalBytes }
    func isNearlyFull(_ used: Int64) -> Bool { used > Limit.totalBytes / 10 * 9 }

    /// Bytes in total and per post, read off the main thread.
    func usage() async -> (total: Int64, perPost: [String: Int64]) {
        let files = items.map { post in
            (post.id, fileNames(post))
        }
        let directory = self.directory
        return await withCheckedContinuation { continuation in
            DiskWriter.queue.async {
                let found = (try? FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
                var sizes: [String: Int64] = [:]
                var total: Int64 = 0
                for url in found {
                    let bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                    sizes[url.lastPathComponent] = bytes
                    total += bytes
                }
                let perPost = Dictionary(files.map { id, names in
                    (id, names.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) })
                }, uniquingKeysWith: { first, _ in first })
                continuation.resume(returning: (total, perPost))
            }
        }
    }

    /// Retry an attachment that was given up on (after freeing space).
    func retry(_ id: String) {
        guard var post = byID[id] else { return }
        post.failedAttempts = nil
        post.problem = nil
        update(post)
        download(post)
    }

    // MARK: Index

    #if DEBUG
    /// `-PerchFixtureClips YES`: the test clips as saved videos.
    func debugSave(_ posts: [SavedPost]) {
        items = posts + items.filter { old in !posts.contains { $0.id == old.id } }
    }
    #endif

    /// The index could not be read at launch: read it now, below what was saved meanwhile.
    private func readAgain() {
        guard unread else { return }
        let added = items
        load()
        guard !unread else { return }
        let stored = Set(items.map(\.id))
        items = added.filter { !stored.contains($0.id) } + items
        if !added.isEmpty { persist() }
    }

    private func load() {
        let data: Data
        do {
            data = try Data(contentsOf: indexURL)
        } catch {
            // No file: nothing was ever saved. Any other reason: the posts are still there.
            unread = (error as? CocoaError)?.code != .fileReadNoSuchFile
            return
        }
        unread = false
        guard !data.isEmpty else { return }
        do {
            items = try JSONDecoder().decode([SavedPost].self, from: data)
            loadedCount = items.count
            return
        } catch {
            // Name the field that broke: CodingError descriptions carry the key path,
            // and this line is readable in the app's Request log on the Watch.
            Task { await RequestLog.shared.record(method: "-", url: nil, status: nil, durationMs: 0,
                                                 note: "saved.json unreadable: \(error)") }
        }
        // One unreadable entry (an older schema, a truncated write) must not cost the
        // whole list, which the next persist() would then overwrite.
        let decoder = JSONDecoder()
        let raw = (try? JSONSerialization.jsonObject(with: data)) as? [Any] ?? []
        items = raw.compactMap { element in
            guard let bytes = try? JSONSerialization.data(withJSONObject: element) else { return nil }
            return try? decoder.decode(SavedPost.self, from: bytes)
        }
        loadedCount = items.count
        let lost = raw.count - items.count
        // Keep the unreadable file: the next persist() writes only the survivors.
        let backup = indexURL.deletingLastPathComponent()
            .appendingPathComponent("saved.corrupt-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.copyItem(at: indexURL, to: backup)
        let folder = directory          // the newest two backups are enough
        DiskWriter.queue.async { DiskWriter.trim(folder, prefix: "saved.corrupt-", keep: 2) }
        Task { await RequestLog.shared.record(method: "-", url: nil, status: nil, durationMs: 0,
                                             note: "saved.json: \(lost) unreadable entr\(lost == 1 ? "y" : "ies") skipped (backup kept, \(raw.count) entries were there)") }
    }

    private func persist() {
        // A load that could not read the file leaves `items` empty; writing that back
        // would turn a decode problem into permanent data loss (what the reader saw as
        // "all saved posts are gone"). Only an explicit removal of the last post may
        // write an empty index (remove() clears `loadedCount` for that).
        if unread || (items.isEmpty && loadedCount > 0) { return }
        SavedSender.shared.changed()
        let snapshot = items
        let url = indexURL
        DiskWriter.queue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
